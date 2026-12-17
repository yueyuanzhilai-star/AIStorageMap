using System;
using System.ComponentModel;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using Microsoft.Win32.SafeHandles;

namespace StorageMap.Windows
{
    // The transfer primitive does not authorize a provider path.
    internal sealed class WindowsCleanupTransfer
    {
        private static readonly Regex EntryName = new Regex(@"\A[0-9a-f]{16}_[01]\z", RegexOptions.CultureInvariant);
        private static readonly Regex RecoveryName = new Regex(@"\A[0-9a-f]{16}_[01]\.[0-9a-f]{64}\z", RegexOptions.CultureInvariant);
        private static readonly byte[] EntryMagic = { 0x30, 0x5c, 0x72, 0xa7, 0x1b, 0x6d, 0xfb, 0xfc };

        private readonly string workspace;
        private readonly Guid owner = Guid.NewGuid();

        internal WindowsCleanupTransfer(string workspace)
        {
            this.workspace = Path.GetFullPath(workspace);
        }

        internal sealed class Preview
        {
            internal readonly Guid Owner;
            internal readonly string Entry;
            internal readonly FileVersion Version;
            internal readonly Native.FileInfo Directory;

            internal Preview(Guid owner, string entry, FileVersion version, Native.FileInfo directory)
            {
                Owner = owner;
                Entry = entry;
                Version = version;
                Directory = directory;
            }

            internal long LogicalBytes { get { return Version.Length; } }
        }

        internal Preview Inspect(string entry, CancellationToken cancellation)
        {
            return Inspect(entry, null, cancellation);
        }

        internal Preview Inspect(string entry, byte[] knownSample, CancellationToken cancellation)
        {
            CheckName(entry, EntryName);
            using (var input = OpenDirectory("profile", "Code Cache", "js"))
            using (SafeFileHandle file = Native.OpenRelative(input.Handle, entry, false, false))
            {
                return new Preview(owner, entry, ReadVersion(file, cancellation, knownSample), Native.Information(input.Handle, true));
            }
        }

        internal string Stage(Preview preview, Func<bool> authorized, CancellationToken cancellation)
        {
            return Stage(preview, null, authorized, cancellation);
        }

        internal string Stage(Preview preview, byte[] knownSample, Func<bool> authorized, CancellationToken cancellation)
        {
            if (preview == null || preview.Owner != owner)
                throw new InvalidOperationException("This preview belongs to a different cleanup session.");

            RequireAuthorization(authorized, cancellation);
            using (var input = OpenDirectory("profile", "Code Cache", "js"))
            using (var recovery = OpenDirectory("recovery"))
            using (SafeFileHandle file = Native.OpenRelative(input.Handle, preview.Entry, false, true))
            {
                FileVersion observed = ReadVersion(file, cancellation, knownSample);
                Native.FileInfo sourceDirectory = Native.Information(input.Handle, true);
                if (!preview.Version.Matches(observed) || !SameIdentity(preview.Directory, sourceDirectory))
                    throw new IOException("The file changed after the preview.");

                EnsureSameVolume(observed, recovery.Handle);
                string receipt = preview.Entry + "." + observed.Digest;
                RequireAuthorization(authorized, cancellation);
                if (knownSample != null)
                {
                    var expected = new RecordedReceipt(preview.Entry, observed, sourceDirectory, Native.Information(recovery.Handle, true));
                    if (Exists(recovery.Handle, receipt))
                        throw new IOException("The recovery name is already in use.");
                    RecordedReceipt existing = ReadReceipt(recovery.Handle);
                    if (existing == null)
                        Native.WriteNewFile(recovery.Handle, ReceiptName, expected.Serialize());
                    else if (!expected.Matches(existing))
                        throw new IOException("The saved receipt does not match this sample.");
                    RequireAuthorization(authorized, cancellation);
                    Native.RequireSingleDataStream(file, knownSample.Length);
                }
                Native.Rename(file, recovery.Handle, receipt);
                return receipt;
            }
        }

        internal void Restore(string receipt, Func<bool> authorized, CancellationToken cancellation)
        {
            CheckName(receipt, RecoveryName);
            RequireAuthorization(authorized, cancellation);
            using (var input = OpenDirectory("profile", "Code Cache", "js"))
            using (var recovery = OpenDirectory("recovery"))
            using (SafeFileHandle file = Native.OpenRelative(recovery.Handle, receipt, false, true))
            {
                FileVersion observed = ReadVersion(file, cancellation);
                if (!String.Equals(receipt.Substring(19), observed.Digest, StringComparison.Ordinal))
                    throw new IOException("Recovery contents do not match this receipt.");

                EnsureSameVolume(observed, input.Handle);
                RequireAuthorization(authorized, cancellation);
                Native.Rename(file, input.Handle, receipt.Substring(0, 18));
            }
        }

        private const string ReceiptName = "receipt.v1";

        internal sealed class RecordedState
        {
            internal readonly bool SourceReady, RestoreConflict;
            internal readonly RecordedReceipt Held;

            internal RecordedState(bool sourceReady, bool restoreConflict, RecordedReceipt held)
            {
                SourceReady = sourceReady;
                RestoreConflict = restoreConflict;
                Held = held;
            }
        }

        internal RecordedState ReadRecorded(string entry, byte[] sample, CancellationToken cancellation)
        {
            CheckName(entry, EntryName);
            cancellation.ThrowIfCancellationRequested();
            using (var input = OpenDirectory("profile", "Code Cache", "js"))
            using (var recovery = OpenDirectory("recovery"))
            {
                RecordedReceipt receipt = ReadReceipt(recovery.Handle);
                string heldName = entry + "." + Digest(sample);
                bool sourceExists = Exists(input.Handle, entry);
                SafeFileHandle held = TryOpenFile(recovery.Handle, heldName, false);
                using (held)
                {
                    if (receipt != null)
                        receipt.CheckScope(entry, sample, input.Handle, recovery.Handle);
                    if (held != null)
                    {
                        if (receipt == null || !receipt.Version.Matches(ReadVersion(held, cancellation, sample)))
                            throw new IOException("The saved sample does not match its receipt.");
                        return new RecordedState(false, sourceExists, receipt);
                    }
                }
                if (!sourceExists)
                {
                    if (receipt != null) throw new IOException("The file recorded in Recovery is missing.");
                    return new RecordedState(false, false, null);
                }
                using (SafeFileHandle source = Native.OpenRelative(input.Handle, entry, false, false))
                {
                    FileVersion observed = ReadVersion(source, cancellation, sample);
                    if (receipt != null && !receipt.Version.Matches(observed))
                        throw new IOException("The original does not match its receipt.");
                    return new RecordedState(true, false, null);
                }
            }
        }

        internal void RestoreRecorded(RecordedReceipt expected, byte[] sample, Func<bool> authorized, CancellationToken cancellation)
        {
            if (expected == null) throw new InvalidOperationException("There is no verified saved sample to restore.");
            RequireAuthorization(authorized, cancellation);
            using (var input = OpenDirectory("profile", "Code Cache", "js"))
            using (var recovery = OpenDirectory("recovery"))
            using (SafeFileHandle file = Native.OpenRelative(recovery.Handle, expected.HeldName, false, true))
            {
                RecordedReceipt receipt = ReadReceipt(recovery.Handle);
                if (receipt == null || !receipt.Matches(expected))
                    throw new IOException("The saved receipt changed. Check Recovery again.");
                receipt.CheckScope(expected.Entry, sample, input.Handle, recovery.Handle);
                if (!receipt.Version.Matches(ReadVersion(file, cancellation, sample)))
                    throw new IOException("The saved sample changed. Check Recovery again.");
                EnsureSameVolume(receipt.Version, input.Handle);
                RequireAuthorization(authorized, cancellation);
                Native.RequireSingleDataStream(file, sample.Length);
                Native.Rename(file, input.Handle, expected.Entry);
            }
        }

        internal void WriteSample(string entry, byte[] sample, CancellationToken cancellation)
        {
            CheckName(entry, EntryName);
            cancellation.ThrowIfCancellationRequested();
            using (var input = OpenDirectory("profile", "Code Cache", "js"))
                Native.WriteNewFile(input.Handle, entry, sample);
        }

        internal bool HasRecoveryEvidence(string entry, byte[] sample)
        {
            CheckName(entry, EntryName);
            try
            {
                using (var recovery = OpenDirectory("recovery"))
                    return Exists(recovery.Handle, ReceiptName) || Exists(recovery.Handle, entry + "." + Digest(sample));
            }
            catch (Win32Exception error)
            {
                if (!Native.IsMissing(error)) throw;
                return false;
            }
        }

        private static RecordedReceipt ReadReceipt(SafeFileHandle recovery)
        {
            using (SafeFileHandle file = TryOpenFile(recovery, ReceiptName, false))
                return file == null ? null : RecordedReceipt.Deserialize(Native.ReadBounded(file, 256));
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

        private static void CheckName(string name, Regex allowed)
        {
            if (name == null || !allowed.IsMatch(name))
                throw new ArgumentException("The entry is outside the approved cache naming pattern.");
        }

        private static void RequireAuthorization(Func<bool> authorized, CancellationToken cancellation)
        {
            cancellation.ThrowIfCancellationRequested();
            if (authorized == null || !authorized())
                throw new OperationCanceledException("The cleanup operation was not authorized.");
        }

        private static void EnsureSameVolume(FileVersion file, SafeFileHandle destination)
        {
            if (file.Volume != Native.Information(destination, true).Volume)
                throw new IOException("The cleanup transfer must stay on the source volume.");
        }

        internal static bool SameIdentity(Native.FileInfo first, Native.FileInfo second)
        {
            return first.Volume == second.Volume && first.IndexHigh == second.IndexHigh && first.IndexLow == second.IndexLow &&
                first.Created.dwHighDateTime == second.Created.dwHighDateTime && first.Created.dwLowDateTime == second.Created.dwLowDateTime;
        }

        private DirectoryLease OpenDirectory(params string[] parts)
        {
            return OpenRootedDirectory(workspace, false, parts);
        }

        internal static DirectoryLease OpenRootedDirectory(string path, bool create, params string[] parts)
        {
            string drive = Path.GetPathRoot(path);
            if (drive == null || drive.Length != 3 || drive[1] != ':' || drive[2] != '\\' || !Native.IsFixedNtfs(drive))
                throw new IOException("This cleanup transaction requires a local NTFS volume.");

            var lease = new DirectoryLease(Native.OpenDrive(drive));
            try
            {
                foreach (string part in path.Substring(drive.Length).Split(new[] { '\\' }, StringSplitOptions.RemoveEmptyEntries))
                    lease.OpenChild(part);
                foreach (string part in parts)
                {
                    if (create) lease.EnsureChild(part);
                    else lease.OpenChild(part);
                }
                return lease;
            }
            catch
            {
                lease.Dispose();
                throw;
            }
        }

        internal sealed class DirectoryLease : IDisposable
        {
            private readonly List<SafeFileHandle> chain = new List<SafeFileHandle>();

            internal DirectoryLease(SafeFileHandle root) { chain.Add(root); }
            internal SafeFileHandle Handle { get { return chain[chain.Count - 1]; } }

            internal void OpenChild(string segment, bool list = false)
            {
                chain.Add(Native.OpenRelative(Handle, segment, true, false, list));
            }

            internal void EnsureChild(string segment)
            {
                try { OpenChild(segment); }
                catch (Win32Exception error)
                {
                    if (!Native.IsMissing(error)) throw;
                    chain.Add(Native.CreateDirectory(Handle, segment));
                }
            }

            public void Dispose()
            {
                for (int i = chain.Count - 1; i >= 0; i--) chain[i].Dispose();
            }
        }

        internal static FileVersion ReadVersion(SafeFileHandle file, CancellationToken cancellation, byte[] knownSample = null,
            long maximumLength = Int64.MaxValue, int? requiredEntryVersion = null)
        {
            Native.FileInfo before = Native.Information(file, false);
            if (knownSample != null && (before.SizeHigh != 0 || before.SizeLow != knownSample.Length))
                throw new IOException("The file is not the generated practice sample.");
            if (knownSample != null) Native.RequireSingleDataStream(file, knownSample.Length);
            var buffer = new byte[64 * 1024];
            long count = 0;
            using (SHA256 hash = SHA256.Create())
            {
                for (;;)
                {
                    cancellation.ThrowIfCancellationRequested();
                    int read = Native.Read(file, buffer);
                    if (read == 0) break;
                    if (count == 0)
                    {
                        if (read < EntryMagic.Length) throw new IOException("Unsupported cache header.");
                        for (int i = 0; i < EntryMagic.Length; i++)
                            if (buffer[i] != EntryMagic[i]) throw new IOException("Unsupported cache header.");
                        if (requiredEntryVersion.HasValue)
                        {
                            int offset = EntryMagic.Length;
                            if (read < offset + sizeof(int)) throw new IOException("Incomplete cache entry version.");
                            int version = buffer[offset] | (buffer[offset + 1] << 8) |
                                (buffer[offset + 2] << 16) | (buffer[offset + 3] << 24);
                            if (version != requiredEntryVersion.Value)
                                throw new IOException("Unsupported compiled cache entry version.");
                        }
                    }

                    count = checked(count + read);
                    if (count > maximumLength) throw new IOException("The cache entry exceeds the verification limit.");
                    hash.TransformBlock(buffer, 0, read, buffer, 0);
                }

                if (count < EntryMagic.Length) throw new IOException("The cache entry is empty.");
                hash.TransformFinalBlock(new byte[0], 0, 0);
                string digest = BitConverter.ToString(hash.Hash).Replace("-", "").ToLowerInvariant();
                var started = new FileVersion(before, digest);
                var ended = new FileVersion(Native.Information(file, false), digest);
                if (count != started.Length || !started.Matches(ended) ||
                    (knownSample != null && !String.Equals(digest, Digest(knownSample), StringComparison.Ordinal)))
                    throw new IOException("The cache entry changed while it was read.");
                return ended;
            }
        }

        private static string Digest(byte[] bytes)
        {
            using (SHA256 sha = SHA256.Create())
                return BitConverter.ToString(sha.ComputeHash(bytes)).Replace("-", "").ToLowerInvariant();
        }

        internal sealed class RecordedReceipt
        {
            private const int Format = 1;
            internal readonly string Entry;
            internal readonly FileVersion Version;
            private readonly Native.FileInfo source, recovery;
            internal string HeldName { get { return Entry + "." + Version.Digest; } }

            internal RecordedReceipt(string entry, FileVersion version, Native.FileInfo source, Native.FileInfo recovery)
            {
                Entry = entry;
                Version = version;
                this.source = source;
                this.recovery = recovery;
            }

            internal bool Matches(RecordedReceipt other)
            {
                return Entry == other.Entry && Version.Matches(other.Version) &&
                    SameIdentity(source, other.source) && SameIdentity(recovery, other.recovery);
            }

            internal void CheckScope(string entry, byte[] sample, SafeFileHandle sourceDirectory, SafeFileHandle recoveryDirectory)
            {
                if (Entry != entry || Version.Length != sample.Length || Version.Digest != Digest(sample) ||
                    !SameIdentity(source, Native.Information(sourceDirectory, true)) ||
                    !SameIdentity(recovery, Native.Information(recoveryDirectory, true)) ||
                    Version.Volume != source.Volume || Version.Volume != recovery.Volume)
                    throw new IOException("The original or Recovery location changed after confirmation.");
            }

            internal byte[] Serialize()
            {
                using (var stream = new MemoryStream())
                using (var writer = new BinaryWriter(stream))
                {
                    writer.Write(Format);
                    writer.Write(Encoding.ASCII.GetBytes(Entry));
                    Version.Write(writer);
                    WriteIdentity(writer, source);
                    WriteIdentity(writer, recovery);
                    return stream.ToArray();
                }
            }

            internal static RecordedReceipt Deserialize(byte[] data)
            {
                using (var stream = new MemoryStream(data))
                using (var reader = new BinaryReader(stream))
                {
                    if (reader.ReadInt32() != Format) throw new IOException("Unknown practice receipt version.");
                    string entry = Encoding.ASCII.GetString(reader.ReadBytes(18));
                    if (!EntryName.IsMatch(entry)) throw new IOException("Invalid practice receipt name.");
                    var receipt = new RecordedReceipt(entry, FileVersion.Read(reader), ReadIdentity(reader), ReadIdentity(reader));
                    if (stream.Position != stream.Length || !RecoveryName.IsMatch(receipt.HeldName))
                        throw new IOException("Invalid practice receipt contents.");
                    return receipt;
                }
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

        internal struct FileVersion
        {
            internal readonly uint Volume;
            internal readonly long Length;
            internal readonly string Digest;
            private readonly uint fileHigh, fileLow;
            private readonly uint modifiedHigh, modifiedLow;
            private readonly int createdHigh, createdLow;

            internal FileVersion(Native.FileInfo info, string digest)
            {
                Volume = info.Volume;
                Length = checked((long)(((ulong)info.SizeHigh << 32) | info.SizeLow));
                Digest = digest;
                fileHigh = info.IndexHigh;
                fileLow = info.IndexLow;
                modifiedHigh = unchecked((uint)info.Modified.dwHighDateTime);
                modifiedLow = unchecked((uint)info.Modified.dwLowDateTime);
                createdHigh = info.Created.dwHighDateTime;
                createdLow = info.Created.dwLowDateTime;
            }

            internal bool Matches(FileVersion other)
            {
                return Volume == other.Volume && Length == other.Length && Digest == other.Digest &&
                    fileHigh == other.fileHigh && fileLow == other.fileLow &&
                    modifiedHigh == other.modifiedHigh && modifiedLow == other.modifiedLow &&
                    createdHigh == other.createdHigh && createdLow == other.createdLow;
            }

            internal void Write(BinaryWriter writer)
            {
                writer.Write(Volume);
                writer.Write(Length);
                writer.Write(fileHigh);
                writer.Write(fileLow);
                writer.Write(modifiedHigh);
                writer.Write(modifiedLow);
                writer.Write(createdHigh);
                writer.Write(createdLow);
                writer.Write(Encoding.ASCII.GetBytes(Digest));
            }

            internal static FileVersion Read(BinaryReader reader)
            {
                var info = new Native.FileInfo();
                info.Volume = reader.ReadUInt32();
                long length = reader.ReadInt64();
                if (length < 0) throw new IOException("Invalid sample length.");
                info.SizeHigh = (uint)((ulong)length >> 32);
                info.SizeLow = unchecked((uint)length);
                info.IndexHigh = reader.ReadUInt32();
                info.IndexLow = reader.ReadUInt32();
                info.Modified.dwHighDateTime = reader.ReadInt32();
                info.Modified.dwLowDateTime = reader.ReadInt32();
                info.Created.dwHighDateTime = reader.ReadInt32();
                info.Created.dwLowDateTime = reader.ReadInt32();
                return new FileVersion(info, Encoding.ASCII.GetString(reader.ReadBytes(64)));
            }
        }

        internal static class Native
        {
            private const uint FixedDrive = 3, ReadAttributes = 0x80, Traverse = 0x20, ReadData = 1;
            private const uint ShareRead = 1, ShareWrite = 2, OpenExisting = 3;
            private const uint Delete = 0x10000, Synchronize = 0x100000;
            private const uint Directory = 0x10, ReparsePoint = 0x400, Offline = 0x1000;
            private const uint RecallOnOpen = 0x00040000, RecallOnDataAccess = 0x00400000;
            private const uint OpenFile = 0x40, SyncNonAlert = 0x20;
            private const uint NtOpenReparsePoint = 0x00200000, NtOpenNoRecall = 0x00400000;
            private const uint BackupSemantics = 0x02000000, OpenReparsePoint = 0x00200000;
            private const uint CaseInsensitive = 0x40, DontReparse = 0x1000;
            private const uint CreateOnly = 2, DirectoryFile = 1, NormalFile = 0x80;
            private const uint GenericWrite = 0x40000000;
            private const int FileStandardInfo = 1, FileDispositionInfo = 4, FileStreamInfo = 7;
            private const int FileIdBothDirectoryInfo = 10, FileIdBothDirectoryRestartInfo = 11;
            private const int FileRenameInformation = 10;

            [StructLayout(LayoutKind.Sequential)]
            internal struct FileInfo
            {
                internal uint Attributes;
                internal System.Runtime.InteropServices.ComTypes.FILETIME Created, Accessed, Modified;
                internal uint Volume, SizeHigh, SizeLow, LinkCount, IndexHigh, IndexLow;
            }

            [StructLayout(LayoutKind.Sequential)]
            private struct StandardInfo
            {
                internal long AllocationSize, EndOfFile;
                internal uint LinkCount;
                internal byte DeletePending, Directory;
            }

            [StructLayout(LayoutKind.Sequential)]
            private struct UnicodeString
            {
                internal ushort Length, MaximumLength;
                internal IntPtr Buffer;
            }

            [StructLayout(LayoutKind.Sequential)]
            private struct ObjectAttributes
            {
                internal int Length;
                internal IntPtr RootDirectory, Name;
                internal uint Attributes;
                internal IntPtr SecurityDescriptor, SecurityQualityOfService;
            }

            [StructLayout(LayoutKind.Sequential)]
            private struct IoStatus
            {
                internal IntPtr Status, Information;
            }

            [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
            private struct RenameBuffer
            {
                internal uint ReplaceIfExists;
                internal IntPtr Directory;
                internal uint Length;
                internal char FirstCharacter;
            }

            internal static bool IsFixedNtfs(string drive)
            {
                var fileSystem = new StringBuilder(32);
                uint serial, componentLength, flags;
                return GetDriveType(drive) == FixedDrive &&
                    GetVolumeInformation(drive, null, 0, out serial, out componentLength, out flags, fileSystem, fileSystem.Capacity) &&
                    String.Equals(fileSystem.ToString(), "NTFS", StringComparison.Ordinal);
            }

            internal static SafeFileHandle OpenDrive(string drive)
            {
                SafeFileHandle handle = CreateFile(@"\\?\" + drive, Traverse | ReadAttributes, ShareRead | ShareWrite,
                    IntPtr.Zero, OpenExisting, BackupSemantics | OpenReparsePoint, IntPtr.Zero);
                return CheckHandle(handle, true, Marshal.GetLastWin32Error(), "open volume root");
            }

            internal static SafeFileHandle OpenRelative(SafeFileHandle directory, string name, bool isDirectory,
                bool exclusiveDelete, bool list = false)
            {
                uint access = ReadAttributes | Synchronize | (isDirectory ? Traverse : ReadData);
                if (list) access |= ReadData; // FILE_LIST_DIRECTORY for a directory.
                uint sharing = exclusiveDelete ? 0 : ShareRead | ShareWrite;
                if (exclusiveDelete) access |= Delete;
                // CheckHandle verifies type after the no-follow, no-recall open.
                uint options = SyncNonAlert | NtOpenReparsePoint | NtOpenNoRecall;
                if (!isDirectory) options |= OpenFile;
                return AccessRelative(directory, name, isDirectory, access, sharing, options, false);
            }

            internal static SafeFileHandle CreateDirectory(SafeFileHandle directory, string name)
            {
                return AccessRelative(directory, name, true, ReadAttributes | Traverse | Synchronize,
                    ShareRead | ShareWrite, SyncNonAlert | DirectoryFile, true);
            }

            internal static void WriteNewFile(SafeFileHandle directory, string name, byte[] contents)
            {
                string temporary = ".practice-" + Guid.NewGuid().ToString("N") + ".tmp";
                using (SafeFileHandle file = AccessRelative(directory, temporary, false, ReadAttributes | GenericWrite | Delete | Synchronize,
                    0, SyncNonAlert | OpenFile, true))
                {
                    bool published = false;
                    try
                    {
                        uint written;
                        if (!WriteFile(file, contents, (uint)contents.Length, out written, IntPtr.Zero))
                            throw NativeFailure("write the practice sample or receipt", Marshal.GetLastWin32Error());
                        if (written != contents.Length) throw new IOException("The practice data write was incomplete.");
                        if (!FlushFileBuffers(file))
                            throw NativeFailure("flush the practice sample or receipt", Marshal.GetLastWin32Error());
                        Rename(file, directory, name);
                        published = true;
                    }
                    finally
                    {
                        if (!published)
                        {
                            int dispose = 1;
                            SetFileInformationByHandle(file, FileDispositionInfo, ref dispose, sizeof(int));
                        }
                    }
                }
            }

            private static SafeFileHandle AccessRelative(SafeFileHandle directory, string name, bool isDirectory,
                uint access, uint sharing, uint options, bool create)
            {
                if (name.Length == 0 || name.Length > 255 || name == "." || name == ".." ||
                    name.IndexOfAny(new[] { '\\', '/', ':', '\0' }) >= 0)
                    throw new IOException("Unsafe path component.");

                IntPtr text = Marshal.StringToHGlobalUni(name);
                IntPtr unicode = Marshal.AllocHGlobal(Marshal.SizeOf(typeof(UnicodeString)));
                try
                {
                    Marshal.StructureToPtr(new UnicodeString
                    {
                        Length = checked((ushort)(name.Length * 2)),
                        MaximumLength = checked((ushort)((name.Length + 1) * 2)),
                        Buffer = text
                    }, unicode, false);
                    var attributes = new ObjectAttributes
                    {
                        Length = Marshal.SizeOf(typeof(ObjectAttributes)),
                        RootDirectory = directory.DangerousGetHandle(),
                        Name = unicode,
                        Attributes = CaseInsensitive | DontReparse
                    };
                    IoStatus ioStatus;
                    IntPtr raw;
                    int status = create
                        ? NtCreateFile(out raw, access, ref attributes, out ioStatus, IntPtr.Zero,
                            isDirectory ? 0 : NormalFile, sharing, CreateOnly, options, IntPtr.Zero, 0)
                        : NtOpenFile(out raw, access, ref attributes, out ioStatus, sharing, options);
                    GC.KeepAlive(directory);
                    if (status < 0)
                        throw NtFailure(create ? "create an isolated item without replacing it" : "open an item relative to its held parent", status);
                    return CheckHandle(new SafeFileHandle(raw, true), isDirectory, 0, "validate relative file handle");
                }
                finally
                {
                    Marshal.FreeHGlobal(unicode);
                    Marshal.FreeHGlobal(text);
                }
            }

            internal static bool IsMissing(Win32Exception error)
            {
                return error.NativeErrorCode == 2 || error.NativeErrorCode == 3;
            }

            internal static string[] ListNames(SafeFileHandle directory, int limit, CancellationToken cancellation)
            {
                const int fileNameOffset = 104;
                const uint bufferSize = 32 * 1024;
                const int noMoreFiles = 18;
                var names = new List<string>();
                IntPtr buffer = Marshal.AllocHGlobal((int)bufferSize);
                try
                {
                    int kind = FileIdBothDirectoryRestartInfo;
                    while (true)
                    {
                        cancellation.ThrowIfCancellationRequested();
                        if (!GetFileInformationByHandleEx(directory, kind, buffer, bufferSize))
                        {
                            int error = Marshal.GetLastWin32Error();
                            if (error == noMoreFiles) break;
                            throw NativeFailure("list the held cache directory", error);
                        }
                        kind = FileIdBothDirectoryInfo;
                        int offset = 0;
                        while (true)
                        {
                            if (offset > (int)bufferSize - fileNameOffset)
                                throw new IOException("Invalid cache directory entry.");
                            IntPtr entry = IntPtr.Add(buffer, offset);
                            int next = Marshal.ReadInt32(entry);
                            int nameBytes = Marshal.ReadInt32(entry, 60);
                            int remaining = (int)bufferSize - offset;
                            if ((next != 0 && (next < fileNameOffset || next > remaining)) ||
                                nameBytes <= 0 || (nameBytes % 2) != 0 ||
                                nameBytes > (next == 0 ? remaining : next) - fileNameOffset)
                                throw new IOException("Invalid cache directory name.");
                            string name = Marshal.PtrToStringUni(IntPtr.Add(entry, fileNameOffset), nameBytes / 2);
                            if (name != "." && name != "..")
                            {
                                if (names.Count == limit) throw new IOException("The cache directory exceeds the preview limit.");
                                names.Add(name);
                            }
                            if (next == 0) break;
                            offset += next;
                        }
                    }
                    string[] sorted = names.ToArray();
                    Array.Sort(sorted, StringComparer.Ordinal);
                    return sorted;
                }
                finally { Marshal.FreeHGlobal(buffer); }
            }

            internal static long AllocatedLength(SafeFileHandle file, long logicalLength)
            {
                StandardInfo info;
                if (!GetFileInformationByHandleEx(file, FileStandardInfo, out info, (uint)Marshal.SizeOf(typeof(StandardInfo))))
                    throw NativeFailure("inspect the held allocation", Marshal.GetLastWin32Error());
                if (info.AllocationSize < 0 || info.EndOfFile != logicalLength ||
                    info.LinkCount != 1 || info.DeletePending != 0 || info.Directory != 0)
                    throw new IOException("The cache allocation could not be confirmed.");
                return info.AllocationSize;
            }

            internal static void DeleteHeldFile(SafeFileHandle file)
            {
                Information(file, false);
                byte dispose = 1;
                if (!SetFileInformationByHandleByte(file, FileDispositionInfo, ref dispose, sizeof(byte)))
                    throw NativeFailure("release the verified held item", Marshal.GetLastWin32Error());
            }

            internal static void RequireSingleDataStream(SafeFileHandle file, long length)
            {
                const string defaultStream = "::$DATA";
                const int streamNameOffset = 24;
                IntPtr buffer = Marshal.AllocHGlobal(4096);
                try
                {
                    if (!GetFileInformationByHandleEx(file, FileStreamInfo, buffer, 4096) ||
                        Marshal.ReadInt32(buffer) != 0 || Marshal.ReadInt32(buffer, 4) != defaultStream.Length * 2 ||
                        Marshal.ReadInt64(buffer, 8) != length ||
                        !String.Equals(Marshal.PtrToStringUni(IntPtr.Add(buffer, streamNameOffset), defaultStream.Length),
                            defaultStream, StringComparison.Ordinal))
                        throw new IOException("The practice sample has an unverified data stream.");
                }
                finally { Marshal.FreeHGlobal(buffer); }
            }

            internal static byte[] ReadBounded(SafeFileHandle file, int limit)
            {
                FileInfo before = Information(file, false);
                if (before.SizeHigh != 0 || before.SizeLow > limit)
                    throw new IOException("The practice receipt is too large.");
                using (var stream = new MemoryStream())
                {
                    byte[] buffer = new byte[limit + 1];
                    int count;
                    while ((count = Read(file, buffer)) != 0)
                    {
                        if (stream.Length + count > limit) throw new IOException("The practice receipt is too large.");
                        stream.Write(buffer, 0, count);
                    }
                    FileInfo after = Information(file, false);
                    if (stream.Length != before.SizeLow || !SameIdentity(before, after) || before.SizeLow != after.SizeLow ||
                        before.SizeHigh != after.SizeHigh || before.Modified.dwHighDateTime != after.Modified.dwHighDateTime ||
                        before.Modified.dwLowDateTime != after.Modified.dwLowDateTime)
                        throw new IOException("The practice receipt changed while it was read.");
                    return stream.ToArray();
                }
            }

            private static SafeFileHandle CheckHandle(SafeFileHandle handle, bool isDirectory, int openError, string operation)
            {
                try
                {
                    if (handle.IsInvalid) throw NativeFailure(operation, openError);
                    Information(handle, isDirectory);
                    return handle;
                }
                catch
                {
                    handle.Dispose();
                    throw;
                }
            }

            internal static FileInfo Information(SafeFileHandle file, bool isDirectory)
            {
                FileInfo result;
                if (!GetFileInformationByHandle(file, out result))
                    throw NativeFailure("inspect the held file identity", Marshal.GetLastWin32Error());
                if ((result.Attributes & (ReparsePoint | Offline | RecallOnOpen | RecallOnDataAccess)) != 0 ||
                    ((result.Attributes & Directory) != 0) != isDirectory ||
                    (result.IndexHigh == 0 && result.IndexLow == 0) || (!isDirectory && result.LinkCount != 1))
                    throw new IOException("Links, placeholders and unverified file identities are out of scope.");
                return result;
            }

            internal static int Read(SafeFileHandle file, byte[] buffer)
            {
                uint result;
                if (!ReadFile(file, buffer, (uint)buffer.Length, out result, IntPtr.Zero))
                {
                    int error = Marshal.GetLastWin32Error();
                    if (error == 38) return 0; // ERROR_HANDLE_EOF
                    throw NativeFailure("read the held cache entry", error);
                }
                return checked((int)result);
            }

            internal static void Rename(SafeFileHandle file, SafeFileHandle target, string leaf)
            {
                int directoryOffset = Marshal.OffsetOf(typeof(RenameBuffer), "Directory").ToInt32();
                int lengthOffset = Marshal.OffsetOf(typeof(RenameBuffer), "Length").ToInt32();
                int nameOffset = Marshal.OffsetOf(typeof(RenameBuffer), "FirstCharacter").ToInt32();
                byte[] text = Encoding.Unicode.GetBytes(leaf + "\0");
                // NT requires at least sizeof(FILE_RENAME_INFORMATION) plus the name length.
                // The structure can have alignment padding after its first WCHAR.
                int size = checked(Marshal.SizeOf(typeof(RenameBuffer)) + text.Length);
                IntPtr buffer = Marshal.AllocHGlobal(size);
                try
                {
                    Marshal.Copy(new byte[size], 0, buffer, size);
                    Marshal.WriteIntPtr(buffer, directoryOffset, target.DangerousGetHandle());
                    Marshal.WriteInt32(buffer, lengthOffset, text.Length - 2);
                    Marshal.Copy(text, 0, IntPtr.Add(buffer, nameOffset), text.Length);
                    // ReplaceIfExists stays false. The kernel resolves the leaf relative to the held directory.
                    IoStatus ioStatus;
                    int status = NtSetInformationFile(file, out ioStatus, buffer, (uint)size, FileRenameInformation);
                    GC.KeepAlive(target);
                    if (status < 0) throw NtFailure("rename the held cache entry without replacing the target", status);
                }
                finally { Marshal.FreeHGlobal(buffer); }
            }

            private static Win32Exception NativeFailure(string operation, int error)
            {
                return new Win32Exception(error, operation + " failed (Win32 " + error + "): " + new Win32Exception(error).Message);
            }

            private static Win32Exception NtFailure(string operation, int status)
            {
                int error = (int)RtlNtStatusToDosError(status);
                return NativeFailure(operation + " [NTSTATUS 0x" + unchecked((uint)status).ToString("X8") + "]", error);
            }

            [DllImport("kernel32.dll", EntryPoint = "GetDriveTypeW", CharSet = CharSet.Unicode, ExactSpelling = true)]
            private static extern uint GetDriveType(string drive);

            [DllImport("kernel32.dll", EntryPoint = "GetVolumeInformationW", CharSet = CharSet.Unicode, ExactSpelling = true)]
            [return: MarshalAs(UnmanagedType.Bool)]
            private static extern bool GetVolumeInformation(string root, StringBuilder name, int nameLength,
                out uint serial, out uint componentLength, out uint flags, StringBuilder fileSystem, int fileSystemLength);

            [DllImport("kernel32.dll", EntryPoint = "CreateFileW", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
            private static extern SafeFileHandle CreateFile(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);

            [DllImport("ntdll.dll")]
            private static extern int NtOpenFile(out IntPtr file, uint access, ref ObjectAttributes attributes, out IoStatus status, uint sharing, uint options);

            [DllImport("ntdll.dll")]
            private static extern int NtCreateFile(out IntPtr file, uint access, ref ObjectAttributes attributes, out IoStatus status,
                IntPtr allocationSize, uint fileAttributes, uint sharing, uint disposition, uint options, IntPtr extendedAttributes,
                uint extendedAttributesLength);

            [DllImport("ntdll.dll")]
            private static extern uint RtlNtStatusToDosError(int status);

            [DllImport("kernel32.dll", SetLastError = true)]
            [return: MarshalAs(UnmanagedType.Bool)]
            private static extern bool GetFileInformationByHandle(SafeFileHandle file, out FileInfo information);

            [DllImport("kernel32.dll", SetLastError = true)]
            [return: MarshalAs(UnmanagedType.Bool)]
            private static extern bool GetFileInformationByHandleEx(SafeFileHandle file, int kind, IntPtr information, uint size);

            [DllImport("kernel32.dll", SetLastError = true)]
            [return: MarshalAs(UnmanagedType.Bool)]
            private static extern bool GetFileInformationByHandleEx(SafeFileHandle file, int kind, out StandardInfo information, uint size);

            [DllImport("kernel32.dll", SetLastError = true)]
            [return: MarshalAs(UnmanagedType.Bool)]
            private static extern bool ReadFile(SafeFileHandle file, [Out] byte[] buffer, uint requested, out uint read, IntPtr overlapped);

            [DllImport("kernel32.dll", SetLastError = true)]
            [return: MarshalAs(UnmanagedType.Bool)]
            private static extern bool WriteFile(SafeFileHandle file, byte[] buffer, uint requested, out uint written, IntPtr overlapped);

            [DllImport("kernel32.dll", SetLastError = true)]
            [return: MarshalAs(UnmanagedType.Bool)]
            private static extern bool FlushFileBuffers(SafeFileHandle file);

            [DllImport("kernel32.dll", SetLastError = true)]
            [return: MarshalAs(UnmanagedType.Bool)]
            private static extern bool SetFileInformationByHandle(SafeFileHandle file, int kind, ref int information, uint size);

            [DllImport("kernel32.dll", EntryPoint = "SetFileInformationByHandle", SetLastError = true)]
            [return: MarshalAs(UnmanagedType.Bool)]
            private static extern bool SetFileInformationByHandleByte(SafeFileHandle file, int kind, ref byte information, uint size);

            [DllImport("ntdll.dll")]
            private static extern int NtSetInformationFile(SafeFileHandle file, out IoStatus status, IntPtr information, uint size, int kind);
        }
    }
}
