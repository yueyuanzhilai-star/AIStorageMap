using System;
using System.ComponentModel;
using System.IO;
using System.Threading;

namespace StorageMap.Windows
{
    internal sealed class WindowsLiveCleanup
    {
        internal enum Phase
        {
            Ready, Unavailable, AppRunning, UnsupportedVersion, NotYetVerified,
            Held, RestoreConflict, NeedsAttention
        }

        internal sealed class Snapshot
        {
            internal Phase State { get; private set; }
            internal string SourcePath { get; private set; }
            internal string RecoveryPath { get; private set; }
            internal long EstimatedBytes { get; private set; }
            internal readonly WindowsLiveCleanupTransfer.Preview Preview;
            internal readonly WindowsLiveCleanupTransfer.RecoveryReceipt Receipt;

            internal Snapshot(Phase state, string sourcePath = null, string recoveryPath = null,
                long estimatedBytes = 0, WindowsLiveCleanupTransfer.Preview preview = null,
                WindowsLiveCleanupTransfer.RecoveryReceipt receipt = null)
            {
                State = state;
                SourcePath = sourcePath;
                RecoveryPath = recoveryPath;
                EstimatedBytes = estimatedBytes;
                Preview = preview;
                Receipt = receipt;
            }
        }

        private readonly WindowsLiveCleanupTransfer transfer;
        private readonly Func<Phase> inspectProvider;

        // No Windows vendor path is enabled until the signed application has
        // recreated a verified leaf at that exact location.
        internal WindowsLiveCleanup() : this(null, null) { }

        internal WindowsLiveCleanup(WindowsLiveCleanupTransfer transfer, Func<Phase> inspectProvider)
        {
            this.transfer = transfer;
            this.inspectProvider = inspectProvider;
        }

        internal Snapshot Read(CancellationToken cancellation)
        {
            cancellation.ThrowIfCancellationRequested();
            if (transfer == null) return new Snapshot(Phase.NotYetVerified);

            try
            {
                WindowsLiveCleanupTransfer.RecoveryState recovery = transfer.ReadRecovery(cancellation);
                if (recovery.Held != null)
                {
                    WindowsLiveCleanupTransfer.RecoveryReceipt receipt = recovery.Held;
                    return new Snapshot(recovery.RestoreConflict ? Phase.RestoreConflict : Phase.Held,
                        receipt.SourcePath, receipt.RecoveryPath, receipt.EstimatedBytes, receipt: receipt);
                }
            }
            catch (IOException) { return new Snapshot(Phase.NeedsAttention); }
            catch (Win32Exception) { return new Snapshot(Phase.NeedsAttention); }
            catch (UnauthorizedAccessException) { return new Snapshot(Phase.NeedsAttention); }

            Phase provider = inspectProvider();
            if (provider != Phase.Ready) return new Snapshot(provider);

            try
            {
                WindowsLiveCleanupTransfer.Preview preview = transfer.Inspect(cancellation);
                return new Snapshot(Phase.Ready, preview.SourcePath, estimatedBytes: preview.EstimatedBytes, preview: preview);
            }
            catch (IOException) { return new Snapshot(Phase.Unavailable); }
            catch (Win32Exception) { return new Snapshot(Phase.Unavailable); }
            catch (UnauthorizedAccessException) { return new Snapshot(Phase.Unavailable); }
        }

        internal Snapshot Stage(Snapshot expected, Func<bool> authorized, CancellationToken cancellation)
        {
            if (transfer == null || expected == null || expected.State != Phase.Ready || expected.Preview == null)
                throw new InvalidOperationException("Preview an available cache before confirming cleanup.");

            transfer.Stage(expected.Preview, () => IsAuthorized(authorized) && inspectProvider() == Phase.Ready, cancellation);
            return Read(cancellation);
        }

        internal Snapshot Restore(Snapshot expected, Func<bool> authorized, CancellationToken cancellation)
        {
            if (transfer == null || expected == null || expected.State != Phase.Held || expected.Receipt == null)
                throw new InvalidOperationException("There is no saved cache available for restoration.");

            transfer.Restore(expected.Receipt, () => IsAuthorized(authorized) && inspectProvider() == Phase.Ready, cancellation);
            return Read(cancellation);
        }

        internal Snapshot Release(Snapshot expected, Func<bool> authorized, CancellationToken cancellation)
        {
            if (transfer == null || expected == null ||
                (expected.State != Phase.Held && expected.State != Phase.RestoreConflict) || expected.Receipt == null)
                throw new InvalidOperationException("There is no saved cache available for release.");

            transfer.Release(expected.Receipt, () => IsAuthorized(authorized), cancellation);
            return Read(cancellation);
        }

        private static bool IsAuthorized(Func<bool> authorized)
        {
            return authorized != null && authorized();
        }
    }
}
