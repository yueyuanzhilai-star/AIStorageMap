using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using Microsoft.Win32.SafeHandles;
using Native = StorageMap.Windows.WindowsCleanupTransfer.Native;
using DirectoryLease = StorageMap.Windows.WindowsCleanupTransfer.DirectoryLease;
using FileVersion = StorageMap.Windows.WindowsCleanupTransfer.FileVersion;

namespace StorageMap.Windows
{
    // The provider supplies the exact directory after verifying the installation and runtime.
    // This transaction handles one compiled leaf and never disposes of the source directory.
    internal sealed class WindowsLiveCleanupTransfer
    {
        internal enum CacheLayout { ChromiumJavaScript }

        private const string ReceiptName = "receipt.v1";
        private const string HeldName = "held.cache";
        private const string ReleaseIntentName = "release.v1";
        private const int EntryLimit = 2048;
        private const long MaxLeafBytes = 64L * 1024 * 1024;
        private static readonly Regex EntryName = new Regex(@"\A[0-9a-f]{16}_0\z", RegexOptions.CultureInvariant);
        private static readonly Regex RuleName = new Regex(@"\A[a-z][a-z0-9-]{0,63}\z", RegexOptions.CultureInvariant);
        private static readonly Regex HexDigest = new Regex(@"\A[0-9a-f]{64}\z", RegexOptions.CultureInvariant);

        private readonly string localAppData;
        private readonly string[] sourceParts, recoveryParts;
        private readonly string sourceDirectory, recoveryDirectory, scope;
        private readonly object gate = new object();
        private Preview pending;

        internal WindowsLiveCleanupTransfer(string localAppData, string ruleId, string[] providerSourceParts,
            CacheLayout layout = CacheLayout.ChromiumJavaScript)
        {
            if (String.IsNullOrEmpty(localAppData) || !Path.IsPathRooted(localAppData))
                throw new ArgumentException("An absolute local application data path is required.", "localAppData");
            if (ruleId == null || !RuleName.IsMatch(ruleId))
                throw new ArgumentException("A registered cache rule identifier is required.", "ruleId");
            if (layout != CacheLayout.ChromiumJavaScript || providerSourceParts == null || providerSourceParts.Length < 3 ||
                !String.Equals(providerSourceParts[providerSourceParts.Length - 2], "Code Cache", StringComparison.Ordinal) ||
                !String.Equals(providerSourceParts[providerSourceParts.Length - 1], "js", StringComparison.Ordinal) ||
                String.Equals(providerSourceParts[0], "AI Storage Map", StringComparison.OrdinalIgnoreCase) ||
                providerSourceParts.Any(part => !IsSafeComponent(part)))
                throw new ArgumentException("The provider must supply an exact compiled cache directory.", "providerSourceParts");

            this.localAppData = Path.GetFullPath(localAppData);
            sourceParts = (string[])providerSourceParts.Clone();
            recoveryParts = new[] { "AI Storage Map", "Live Cleanup Recovery", ruleId };
            sourceDirectory = Path.Combine(this.localAppData, Path.Combine(sourceParts));
            recoveryDirectory = Path.Combine(this.localAppData, Path.Combine(recoveryParts));
            using (SHA256 hash = SHA256.Create())
                scope = BitConverter.ToString(hash.ComputeHash(Encoding.UTF8.GetBytes(
                    ruleId + "\n" + sourceDirectory.ToUpperInvariant()
                ))).Replace("-", "").ToLowerInvariant();
        }

        internal sealed class Preview
        {
            internal readonly string SourcePath;
            internal readonly long EstimatedBytes, LogicalBytes;
            internal int EntryCount { get { return 1; } }

            internal readonly string Entry;
            internal readonly IList<string> Names;
            internal readonly Native.FileInfo SourceIdentity;
            internal readonly FileVersion Version;

            internal Preview(string sourcePath, string entry, string[] names, Native.FileInfo sourceIdentity,
                FileVersion version, long estimatedBytes)
            {
                SourcePath = sourcePath;
                Entry = entry;
                Names = Array.AsReadOnly(names);
                SourceIdentity = sourceIdentity;
                Version = version;
                LogicalBytes = version.Length;
                EstimatedBytes = estimatedBytes;
            }
        }

        internal sealed class RecoveryState
        {
            internal readonly RecoveryReceipt Held;
            internal readonly bool RestoreConflict;

            internal RecoveryState(RecoveryReceipt held, bool restoreConflict)
            {
                Held = held;
                RestoreConflict = restoreConflict;
            }
        }

        internal sealed class RecoveryReceipt
        {
            internal readonly string SourcePath, RecoveryPath;
            internal readonly long EstimatedBytes;
            internal long LogicalBytes { get { return Version.Length; } }

            internal readonly Guid Id;
            internal readonly string Entry, Scope;
            internal readonly FileVersion Version;
            internal readonly Native.FileInfo SourceIdentity, RecoveryIdentity;

            internal RecoveryReceipt(Guid id, string entry, string scope, FileVersion version, long estimatedBytes,
                Native.FileInfo sourceIdentity, Native.FileInfo recoveryIdentity, string sourceDirectory, string recoveryDirectory)
            {
                Id = id;
                Entry = entry;
                Scope = scope;
                Version = version;
                EstimatedBytes = estimatedBytes;
                SourceIdentity = sourceIdentity;
                RecoveryIdentity = recoveryIdentity;
                SourcePath = Path.Combine(sourceDirectory, entry);
                RecoveryPath = Path.Combine(recoveryDirectory, HeldName);
            }

            internal bool Matches(RecoveryReceipt other)
            {
                return other != null && Id == other.Id && Scope == other.Scope && Entry == other.Entry &&
                    EstimatedBytes == other.EstimatedBytes && Version.Matches(other.Version) &&
                    WindowsCleanupTransfer.SameIdentity(SourceIdentity, other.SourceIdentity) &&
                    WindowsCleanupTransfer.SameIdentity(RecoveryIdentity, other.RecoveryIdentity);
            }
        }

        internal Preview Inspect(CancellationToken cancellation)
        {
            lock (gate)
            {
                cancellation.ThrowIfCancellationRequested();
                pending = null;
                using (DirectoryLease input = OpenSource(true))
                {
                    Native.FileInfo directory = Native.Information(input.Handle, true);
                    string[] names = Native.ListNames(input.Handle, EntryLimit, cancellation);
                    foreach (EntryCandidate candidate in MeasureIndependentEntries(input.Handle, names, cancellation))
                    {
                        cancellation.ThrowIfCancellationRequested();
                        FileVersion version;
                        long allocated;
                        try
                        {
                            using (SafeFileHandle file = Native.OpenRelative(input.Handle, candidate.Name, false, false))
                            {
                                if (!WindowsCleanupTransfer.SameIdentity(candidate.Identity, Native.Information(file, false)))
                                    continue;
                                version = ReadEntry(file, cancellation);
                                allocated = Native.AllocatedLength(file, version.Length);
                            }
                        }
                        catch (Win32Exception) { continue; }
                        catch (IOException) { continue; }

                        if (version.Length != candidate.LogicalBytes || allocated != candidate.AllocatedBytes)
                            continue;
                        if (!SameDirectoryVersion(directory, Native.Information(input.Handle, true)))
                            throw new IOException("The cache directory changed during the preview.");
                        pending = new Preview(Path.Combine(sourceDirectory, candidate.Name), candidate.Name, names,
                            directory, version, allocated);
                        return pending;
                    }
                    throw new IOException("No standalone compiled cache entry was verified.");
                }
            }
        }

        internal RecoveryState ReadRecovery(CancellationToken cancellation)
        {
            lock (gate)
            {
                cancellation.ThrowIfCancellationRequested();
                using (DirectoryLease recovery = TryOpenRecovery())
                {
                    if (recovery == null) return Empty;
                    using (SafeFileHandle receiptFile = TryOpenFile(recovery.Handle, ReceiptName, false))
                    using (SafeFileHandle held = TryOpenFile(recovery.Handle, HeldName, false))
                    using (SafeFileHandle intent = TryOpenFile(recovery.Handle, ReleaseIntentName, false))
                    {
                        Guid? releasing = ReadReleaseIntent(intent);
                        if (receiptFile == null && held == null) return Empty;
                        if (receiptFile == null) throw new IOException("Recovery has a cache without a verified receipt.");
                        RecoveryReceipt receipt = ReadReceipt(receiptFile, recovery.Handle);
                        RequireMatchingIntent(releasing, receipt);
                        if (held == null)
                        {
                            if (releasing.HasValue) return Empty;
                            // A prepared move can be interrupted after writing its receipt.
                            if (!OriginalMatches(receipt, cancellation))
                                throw new IOException("The cache recorded in Recovery could not be found.");
                            return Empty;
                        }

                        RequireHeldVersion(held, receipt, cancellation);
                        return new RecoveryState(receipt, OriginalIsOccupied(receipt, cancellation));
                    }
                }
            }
        }

        internal RecoveryState Stage(Preview preview, Func<bool> authorized, CancellationToken cancellation)
        {
            lock (gate)
            {
                if (preview == null || !Object.ReferenceEquals(preview, pending))
                    throw new InvalidOperationException("Review a current cache preview before continuing.");
                RequireAuthorization(authorized, cancellation);
                using (DirectoryLease input = OpenSource(true))
                using (SafeFileHandle file = Native.OpenRelative(input.Handle, preview.Entry, false, true))
                {
                    FileVersion version = ReadEntry(file, cancellation);
                    if (!preview.Version.Matches(version) || preview.EstimatedBytes != Native.AllocatedLength(file, version.Length))
                        throw new IOException("The cache entry changed after preview.");
                    RequireUnchangedDirectory(input.Handle, preview, cancellation);

                    RequireAuthorization(authorized, cancellation);
                    using (DirectoryLease recovery = WindowsCleanupTransfer.OpenRootedDirectory(localAppData, true, recoveryParts))
                    {
                        if (Exists(recovery.Handle, HeldName))
                            throw new IOException("Restore or release the previous cache before staging another.");
                        Native.FileInfo recoveryIdentity = Native.Information(recovery.Handle, true);
                        if (version.Volume != recoveryIdentity.Volume)
                            throw new IOException("The cache and Recovery must be on the same NTFS volume.");

                        RecoveryReceipt receipt = PrepareReceipt(recovery.Handle, recoveryIdentity, preview, version);
                        using (SafeFileHandle journal = Native.OpenRelative(recovery.Handle, ReceiptName, false, true))
                        {
                            if (!receipt.Matches(ReadReceipt(journal, recovery.Handle)))
                                throw new IOException("The recovery receipt changed before the move.");
                            RequireAuthorization(authorized, cancellation);
                            RequireUnchangedDirectory(input.Handle, preview, cancellation);
                            Native.RequireSingleDataStream(file, version.Length);
                            Native.Rename(file, recovery.Handle, HeldName);
                        }
                        pending = null;
                        return new RecoveryState(receipt, false);
                    }
                }
            }
        }

        internal RecoveryState Restore(RecoveryReceipt expected, Func<bool> authorized, CancellationToken cancellation)
        {
            lock (gate)
            {
                RequireAuthorization(authorized, cancellation);
                using (DirectoryLease input = OpenSource(true))
                using (DirectoryLease recovery = WindowsCleanupTransfer.OpenRootedDirectory(localAppData, false, recoveryParts))
                using (SafeFileHandle journal = Native.OpenRelative(recovery.Handle, ReceiptName, false, true))
                using (SafeFileHandle held = Native.OpenRelative(recovery.Handle, HeldName, false, true))
                {
                    RecoveryReceipt receipt = RequireReceipt(expected, journal, recovery.Handle);
                    if (!WindowsCleanupTransfer.SameIdentity(receipt.SourceIdentity, Native.Information(input.Handle, true)))
                        throw new IOException("The original cache directory changed.");
                    using (SafeFileHandle intent = TryOpenFile(recovery.Handle, ReleaseIntentName, false))
                        RequireMatchingIntent(ReadReleaseIntent(intent), receipt);
                    RequireHeldVersion(held, receipt, cancellation);
                    if (HasRelatedEntry(Native.ListNames(input.Handle, EntryLimit, cancellation), receipt.Entry))
                        throw new IOException("A related cache entry already exists. Recovery was preserved.");
                    RequireAuthorization(authorized, cancellation);
                    if (HasRelatedEntry(Native.ListNames(input.Handle, EntryLimit, cancellation), receipt.Entry))
                        throw new IOException("A related cache entry appeared. Recovery was preserved.");
                    Native.RequireSingleDataStream(held, receipt.Version.Length);
                    Native.Rename(held, input.Handle, receipt.Entry);
                    RetireReceipt(journal);
                    pending = null;
                    return Empty;
                }
            }
        }

        internal RecoveryState Release(RecoveryReceipt expected, Func<bool> authorized, CancellationToken cancellation)
        {
            lock (gate)
            {
                RequireAuthorization(authorized, cancellation);
                using (DirectoryLease recovery = WindowsCleanupTransfer.OpenRootedDirectory(localAppData, false, recoveryParts))
                using (SafeFileHandle journal = Native.OpenRelative(recovery.Handle, ReceiptName, false, true))
                {
                    RecoveryReceipt receipt = RequireReceipt(expected, journal, recovery.Handle);
                    using (SafeFileHandle held = Native.OpenRelative(recovery.Handle, HeldName, false, true))
                    {
                        RequireHeldVersion(held, receipt, cancellation);
                        RequireAuthorization(authorized, cancellation);
                        EnsureReleaseIntent(recovery.Handle, receipt);
                        RequireAuthorization(authorized, cancellation);
                        Native.RequireSingleDataStream(held, receipt.Version.Length);
                        Native.DeleteHeldFile(held);
                    }
                    // Keep the matching intent and receipt until the next staging operation.
                    // Their presence explains the missing held file after a restart.
                    pending = null;
                    return Empty;
                }
            }
        }

        private static readonly RecoveryState Empty = new RecoveryState(null, false);

        private RecoveryReceipt PrepareReceipt(SafeFileHandle recovery, Native.FileInfo recoveryIdentity,
            Preview preview, FileVersion version)
        {
            using (SafeFileHandle file = TryOpenFile(recovery, ReceiptName, true))
            using (SafeFileHandle intent = TryOpenFile(recovery, ReleaseIntentName, true))
            {
                Guid? releasing = ReadReleaseIntent(intent);
                RecoveryReceipt original = file == null ? null : ReadReceipt(file, recovery);
                if (releasing.HasValue)
                {
                    if (original != null)
                    {
                        RequireMatchingIntent(releasing, original);
                        Native.DeleteHeldFile(file);
                        file.Dispose();
                    }
                    // Retire the receipt first so an interruption still leaves the release intent.
                    Native.DeleteHeldFile(intent);
                    intent.Dispose();
                }
                else if (original != null)
                {
                    if (original.Entry != preview.Entry || !original.Version.Matches(version) ||
                        original.EstimatedBytes != preview.EstimatedBytes ||
                        !WindowsCleanupTransfer.SameIdentity(original.SourceIdentity, preview.SourceIdentity))
                        throw new IOException("A previous receipt could not be reconciled. Recovery was preserved.");
                    return original;
                }
            }

            var receipt = new RecoveryReceipt(Guid.NewGuid(), preview.Entry, scope, version, preview.EstimatedBytes,
                preview.SourceIdentity, recoveryIdentity, sourceDirectory, recoveryDirectory);
            using (var stream = new MemoryStream())
            using (var writer = new BinaryWriter(stream))
            {
                writer.Write(1);
                writer.Write(receipt.Id.ToByteArray());
                writer.Write(Encoding.ASCII.GetBytes(scope));
                writer.Write(Encoding.ASCII.GetBytes(receipt.Entry));
                writer.Write(receipt.EstimatedBytes);
                receipt.Version.Write(writer);
                WriteIdentity(writer, receipt.SourceIdentity);
                WriteIdentity(writer, receipt.RecoveryIdentity);
                Native.WriteNewFile(recovery, ReceiptName, stream.ToArray());
            }
            return receipt;
        }

        private void EnsureReleaseIntent(SafeFileHandle recovery, RecoveryReceipt receipt)
        {
            using (SafeFileHandle file = TryOpenFile(recovery, ReleaseIntentName, false))
            {
                if (file != null)
                {
                    RequireMatchingIntent(ReadReleaseIntent(file), receipt);
                    return;
                }
            }
            using (var stream = new MemoryStream())
            using (var writer = new BinaryWriter(stream))
            {
                writer.Write(1);
                writer.Write(receipt.Id.ToByteArray());
                writer.Write(Encoding.ASCII.GetBytes(scope));
                Native.WriteNewFile(recovery, ReleaseIntentName, stream.ToArray());
            }
        }

        private Guid? ReadReleaseIntent(SafeFileHandle file)
        {
            if (file == null) return null;
            const int length = 4 + 16 + 64;
            byte[] body = Native.ReadBounded(file, length);
            Native.RequireSingleDataStream(file, body.Length);
            if (body.Length != length) throw new IOException("Invalid recovery release intent.");
            using (var stream = new MemoryStream(body))
            using (var reader = new BinaryReader(stream))
            {
                int format = reader.ReadInt32();
                var id = new Guid(reader.ReadBytes(16));
                string recordedScope = Encoding.ASCII.GetString(reader.ReadBytes(64));
                if (format != 1 || id == Guid.Empty || recordedScope != scope)
                    throw new IOException("The recovery release intent did not match this cache rule.");
                return id;
            }
        }

        private static void RequireMatchingIntent(Guid? releasing, RecoveryReceipt receipt)
        {
            if (releasing.HasValue && releasing.Value != receipt.Id)
                throw new IOException("The recovery release intent did not match the saved receipt.");
        }

        private RecoveryReceipt ReadReceipt(SafeFileHandle file, SafeFileHandle recovery)
        {
            byte[] body = Native.ReadBounded(file, 512);
            Native.RequireSingleDataStream(file, body.Length);
            using (var stream = new MemoryStream(body))
            using (var reader = new BinaryReader(stream))
            {
                if (reader.ReadInt32() != 1) throw new IOException("Unsupported recovery receipt.");
                byte[] id = reader.ReadBytes(16);
                if (id.Length != 16) throw new IOException("Incomplete recovery receipt.");
                string recordedScope = Encoding.ASCII.GetString(reader.ReadBytes(64));
                string entry = Encoding.ASCII.GetString(reader.ReadBytes(18));
                long estimatedBytes = reader.ReadInt64();
                FileVersion version = FileVersion.Read(reader);
                Native.FileInfo source = ReadIdentity(reader);
                Native.FileInfo destination = ReadIdentity(reader);

                if (stream.Position != stream.Length || recordedScope != scope || !EntryName.IsMatch(entry) ||
                    estimatedBytes < 0 || version.Length < 24 || version.Length > MaxLeafBytes || !HexDigest.IsMatch(version.Digest) ||
                    version.Volume != source.Volume || version.Volume != destination.Volume ||
                    !WindowsCleanupTransfer.SameIdentity(destination, Native.Information(recovery, true)))
                    throw new IOException("The recovery receipt did not match the verified cache rule.");

                return new RecoveryReceipt(new Guid(id), entry, recordedScope, version, estimatedBytes,
                    source, destination, sourceDirectory, recoveryDirectory);
            }
        }

        private RecoveryReceipt RequireReceipt(RecoveryReceipt expected, SafeFileHandle file, SafeFileHandle recovery)
        {
            RecoveryReceipt actual = ReadReceipt(file, recovery);
            if (!actual.Matches(expected))
                throw new IOException("The recovery receipt changed. Review the saved cache again.");
            return actual;
        }

        private static void RequireHeldVersion(SafeFileHandle file, RecoveryReceipt receipt, CancellationToken cancellation)
        {
            FileVersion actual = ReadEntry(file, cancellation);
            if (!receipt.Version.Matches(actual) || receipt.EstimatedBytes != Native.AllocatedLength(file, actual.Length))
                throw new IOException("The saved cache no longer matches the recovery receipt.");
        }

        private bool OriginalMatches(RecoveryReceipt receipt, CancellationToken cancellation)
        {
            using (DirectoryLease input = OpenSource(false))
            using (SafeFileHandle source = TryOpenFile(input.Handle, receipt.Entry, false))
                return source != null &&
                    WindowsCleanupTransfer.SameIdentity(receipt.SourceIdentity, Native.Information(input.Handle, true)) &&
                    receipt.Version.Matches(ReadEntry(source, cancellation));
        }

        private bool OriginalIsOccupied(RecoveryReceipt receipt, CancellationToken cancellation)
        {
            try
            {
                using (DirectoryLease input = OpenSource(true))
                    return !WindowsCleanupTransfer.SameIdentity(receipt.SourceIdentity, Native.Information(input.Handle, true)) ||
                        HasRelatedEntry(Native.ListNames(input.Handle, EntryLimit, cancellation), receipt.Entry);
            }
            catch (Win32Exception) { return true; }
            catch (IOException) { return true; }
        }

        private DirectoryLease OpenSource(bool list)
        {
            DirectoryLease input = WindowsCleanupTransfer.OpenRootedDirectory(localAppData, false,
                sourceParts.Take(sourceParts.Length - 1).ToArray());
            try
            {
                input.OpenChild(sourceParts[sourceParts.Length - 1], list);
                return input;
            }
            catch
            {
                input.Dispose();
                throw;
            }
        }

        private DirectoryLease TryOpenRecovery()
        {
            try { return WindowsCleanupTransfer.OpenRootedDirectory(localAppData, false, recoveryParts); }
            catch (Win32Exception error)
            {
                if (!Native.IsMissing(error)) throw;
                return null;
            }
        }

        private static FileVersion ReadEntry(SafeFileHandle file, CancellationToken cancellation)
        {
            Native.FileInfo before = Native.Information(file, false);
            if (before.SizeHigh != 0 || before.SizeLow < 24 || before.SizeLow > MaxLeafBytes)
                throw new IOException("Unsupported compiled cache entry size.");
            Native.RequireSingleDataStream(file, before.SizeLow);
            FileVersion version = WindowsCleanupTransfer.ReadVersion(
                file, cancellation, maximumLength: MaxLeafBytes, requiredEntryVersion: 5);
            Native.RequireSingleDataStream(file, version.Length);
            return version;
        }

        private static void RetireReceipt(SafeFileHandle journal)
        {
            // The mutation already succeeded. If journal retirement fails, leave the
            // identity-bound receipt for a subsequent read instead of reporting a false rollback.
            try { Native.DeleteHeldFile(journal); }
            catch (Win32Exception) { }
            catch (IOException) { }
        }

        private static SafeFileHandle TryOpenFile(SafeFileHandle directory, string name, bool exclusive)
        {
            try { return Native.OpenRelative(directory, name, false, exclusive); }
            catch (Win32Exception error)
            {
                if (!Native.IsMissing(error)) throw;
                return null;
            }
        }

        private static bool Exists(SafeFileHandle directory, string name)
        {
            using (SafeFileHandle file = TryOpenFile(directory, name, false)) return file != null;
        }

        private static bool SameDirectoryVersion(Native.FileInfo first, Native.FileInfo second)
        {
            return WindowsCleanupTransfer.SameIdentity(first, second) &&
                first.Modified.dwHighDateTime == second.Modified.dwHighDateTime &&
                first.Modified.dwLowDateTime == second.Modified.dwLowDateTime;
        }

        private static void RequireUnchangedDirectory(SafeFileHandle directory, Preview preview, CancellationToken cancellation)
        {
            if (!SameDirectoryVersion(preview.SourceIdentity, Native.Information(directory, true)) ||
                !preview.Names.SequenceEqual(Native.ListNames(directory, EntryLimit, cancellation), StringComparer.Ordinal))
                throw new IOException("The cache directory changed after preview.");
        }

        private sealed class EntryCandidate
        {
            internal readonly string Name;
            internal readonly Native.FileInfo Identity;
            internal readonly long LogicalBytes, AllocatedBytes;

            internal EntryCandidate(string name, Native.FileInfo identity, long allocated)
            {
                Name = name;
                Identity = identity;
                LogicalBytes = identity.SizeLow;
                AllocatedBytes = allocated;
            }
        }

        private static IEnumerable<EntryCandidate> MeasureIndependentEntries(SafeFileHandle directory, string[] names,
            CancellationToken cancellation)
        {
            var counts = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
            foreach (string name in names)
            {
                if (name.Length < 16) continue;
                string hash = name.Substring(0, 16);
                int count;
                counts.TryGetValue(hash, out count);
                counts[hash] = count + 1;
            }

            var entries = new List<EntryCandidate>();
            foreach (string name in names)
            {
                cancellation.ThrowIfCancellationRequested();
                if (!EntryName.IsMatch(name) || counts[name.Substring(0, 16)] != 1) continue;
                try
                {
                    using (SafeFileHandle file = Native.OpenRelative(directory, name, false, false))
                    {
                        Native.FileInfo info = Native.Information(file, false);
                        if (info.SizeHigh != 0 || info.SizeLow < 24 || info.SizeLow > MaxLeafBytes) continue;
                        entries.Add(new EntryCandidate(name, info, Native.AllocatedLength(file, info.SizeLow)));
                    }
                }
                catch (Win32Exception) { }
                catch (IOException) { }
            }
            return entries.OrderByDescending(entry => entry.AllocatedBytes)
                .ThenByDescending(entry => entry.LogicalBytes)
                .ThenBy(entry => entry.Name, StringComparer.Ordinal);
        }

        private static bool HasRelatedEntry(string[] names, string entry)
        {
            string hash = entry.Substring(0, 16);
            return names.Any(name => name.StartsWith(hash, StringComparison.OrdinalIgnoreCase));
        }

        private static void RequireAuthorization(Func<bool> authorized, CancellationToken cancellation)
        {
            cancellation.ThrowIfCancellationRequested();
            if (authorized == null || !authorized())
                throw new OperationCanceledException("This cache operation was not authorized.");
            cancellation.ThrowIfCancellationRequested();
        }

        private static bool IsSafeComponent(string part)
        {
            return !String.IsNullOrEmpty(part) && part.Length <= 255 && part != "." && part != ".." &&
                part.IndexOfAny(Path.GetInvalidFileNameChars()) < 0 && part == part.TrimEnd(' ', '.');
        }

        private static void WriteIdentity(BinaryWriter writer, Native.FileInfo identity)
        {
            writer.Write(identity.Volume);
            writer.Write(identity.IndexHigh);
            writer.Write(identity.IndexLow);
            writer.Write(identity.Created.dwHighDateTime);
            writer.Write(identity.Created.dwLowDateTime);
        }

        private static Native.FileInfo ReadIdentity(BinaryReader reader)
        {
            var identity = new Native.FileInfo();
            identity.Volume = reader.ReadUInt32();
            identity.IndexHigh = reader.ReadUInt32();
            identity.IndexLow = reader.ReadUInt32();
            identity.Created.dwHighDateTime = reader.ReadInt32();
            identity.Created.dwLowDateTime = reader.ReadInt32();
            return identity;
        }
    }
}
