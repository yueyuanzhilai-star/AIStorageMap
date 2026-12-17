namespace StorageMap.Windows
{
    using System;
    using System.ComponentModel;
    using System.IO;
    using System.Text;
    using System.Threading;

    internal sealed class WindowsCleanupPractice
    {
        private static readonly string[] WorkspaceParts = { "AI Storage Map", "Cleanup Practice v1" };
        private static readonly byte[] Sample = GenerateSample();
        internal const string SampleName = "0123456789abcdef_0";

        private readonly string localAppData;
        private readonly string workspace;
        private readonly WindowsCleanupTransfer transfer;

        internal enum Phase { Empty, Ready, Held, NeedsAttention }

        internal sealed class Snapshot
        {
            internal Phase State { get; private set; }
            internal long LogicalBytes { get; private set; }
            internal string SampleName { get { return WindowsCleanupPractice.SampleName; } }
            internal bool RestoreConflict { get; private set; }
            internal readonly WindowsCleanupTransfer.RecordedReceipt Receipt;

            internal Snapshot(Phase state, bool restoreConflict, WindowsCleanupTransfer.RecordedReceipt receipt)
            {
                State = state;
                RestoreConflict = restoreConflict;
                Receipt = receipt;
                LogicalBytes = state == Phase.Ready || receipt != null ? Sample.Length : 0;
            }
        }

        internal WindowsCleanupPractice() : this(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData)) { }

        // Isolated acceptance fixtures can exercise the same workflow in their own temporary LocalAppData.
        internal WindowsCleanupPractice(string localAppData)
        {
            if (String.IsNullOrEmpty(localAppData) || !Path.IsPathRooted(localAppData))
                throw new ArgumentException("An absolute local application data path is required.", "localAppData");
            this.localAppData = Path.GetFullPath(localAppData);
            workspace = Path.Combine(this.localAppData, WorkspaceParts[0], WorkspaceParts[1]);
            transfer = new WindowsCleanupTransfer(workspace);
        }

        internal Snapshot Read(CancellationToken cancellation)
        {
            cancellation.ThrowIfCancellationRequested();
            try
            {
                WindowsCleanupTransfer.RecordedState observed = transfer.ReadRecorded(SampleName, Sample, cancellation);
                if (observed.RestoreConflict) return new Snapshot(Phase.NeedsAttention, true, observed.Held);
                if (observed.Held != null) return new Snapshot(Phase.Held, false, observed.Held);
                return new Snapshot(observed.SourceReady ? Phase.Ready : Phase.Empty, false, null);
            }
            catch (Win32Exception error)
            {
                if (WindowsCleanupTransfer.Native.IsMissing(error))
                {
                    try
                    {
                        if (!transfer.HasRecoveryEvidence(SampleName, Sample)) return new Snapshot(Phase.Empty, false, null);
                    }
                    catch (Win32Exception) { }
                    catch (IOException) { }
                }
                return new Snapshot(Phase.NeedsAttention, false, null);
            }
            catch (IOException)
            {
                return new Snapshot(Phase.NeedsAttention, false, null);
            }
        }

        internal Snapshot Prepare(CancellationToken cancellation)
        {
            Snapshot initial = Read(cancellation);
            if (initial.State != Phase.Empty) return initial;
            using (WindowsCleanupTransfer.OpenRootedDirectory(localAppData, true, WorkspaceParts))
            using (WindowsCleanupTransfer.OpenRootedDirectory(workspace, true, "recovery"))
            using (WindowsCleanupTransfer.OpenRootedDirectory(workspace, true, "profile", "Code Cache", "js"))
            {
                cancellation.ThrowIfCancellationRequested();
                Snapshot current = Read(cancellation);
                if (current.State != Phase.Empty) return current;
                transfer.WriteSample(SampleName, Sample, cancellation);
            }
            return Read(cancellation);
        }

        internal WindowsCleanupTransfer.Preview Inspect(CancellationToken cancellation)
        {
            if (Read(cancellation).State != Phase.Ready)
                throw new IOException("The practice sample is not ready to preview.");
            return transfer.Inspect(SampleName, Sample, cancellation);
        }

        internal Snapshot Stage(WindowsCleanupTransfer.Preview preview, Func<bool> authorized, CancellationToken cancellation)
        {
            if (preview == null || preview.Entry != SampleName) throw new InvalidOperationException("A practice preview is required.");
            transfer.Stage(preview, Sample, authorized, cancellation);
            return Read(cancellation);
        }

        internal Snapshot Restore(Snapshot expected, Func<bool> authorized, CancellationToken cancellation)
        {
            if (expected == null || expected.State != Phase.Held)
                throw new InvalidOperationException("A verified saved sample is required.");
            transfer.RestoreRecorded(expected.Receipt, Sample, authorized, cancellation);
            return Read(cancellation);
        }

        private static byte[] GenerateSample()
        {
            const int sampleLength = 128 * 1024;
            var sample = new byte[sampleLength];
            byte[] header = { 0x30, 0x5c, 0x72, 0xa7, 0x1b, 0x6d, 0xfb, 0xfc };
            byte[] text = Encoding.ASCII.GetBytes("AI Storage Map Windows cleanup practice, generated sample only.\n");
            Buffer.BlockCopy(header, 0, sample, 0, header.Length);
            for (int index = header.Length; index < sample.Length; index++)
                sample[index] = text[(index - header.Length) % text.Length];
            return sample;
        }
    }
}
