#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($PSVersionTable.PSEdition -ne 'Desktop' -or [Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    throw 'Run these fixture tests in Windows PowerShell 5.1.'
}

$core = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'WindowsCleanupTransfer.cs'), [Text.Encoding]::UTF8)
$fixtureCode = @'
namespace StorageMap.Windows
{
    using System;
    using System.ComponentModel;
    using System.IO;
    using System.Linq;
    using System.Threading;

    public static class WindowsCleanupTransferFixture
    {
        private const string Entry = "0123456789abcdef_0";
        private static readonly byte[] Chunk = { 0x30, 0x5c, 0x72, 0xa7, 0x1b, 0x6d, 0xfb, 0xfc, 1, 2, 3, 4 };
        private static readonly Func<bool> Allow = delegate { return true; };
        private static readonly CancellationToken Never = CancellationToken.None;

        public static void Run(string fixture)
        {
            string root = Path.Combine(fixture, "normal");
            string source = Path.Combine(root, @"profile\Code Cache\js", Entry);
            string recovery = Path.Combine(root, "recovery");
            string neighbor = Path.Combine(root, @"profile\Code Cache\wasm\keep");
            string cookies = Path.Combine(root, @"profile\Cookies");
            Write(source, Chunk);
            Write(neighbor, new byte[] { 10, 20, 30 });
            Write(cookies, new byte[] { 40, 50, 60 });
            Directory.CreateDirectory(recovery);
            DateTime modified = File.GetLastWriteTimeUtc(source);

            var transfer = new WindowsCleanupTransfer(root);
            WindowsCleanupTransfer.Preview preview = transfer.Inspect(Entry, Never);
            Assert(preview.LogicalBytes == Chunk.Length && Equal(source, Chunk) && !Directory.EnumerateFileSystemEntries(recovery).Any(),
                "The preview must be read-only.");
            Blocked<ArgumentException>(delegate { transfer.Inspect(@"..\wasm\keep", Never); }, "Traversal name");
            Blocked<ArgumentException>(delegate { transfer.Inspect(Entry + ":stream", Never); }, "Alternate stream");
            Blocked<InvalidOperationException>(delegate { new WindowsCleanupTransfer(root).Stage(preview, Allow, Never); }, "Foreign authorization");
            Blocked<OperationCanceledException>(delegate { transfer.Stage(preview, delegate { return false; }, Never); }, "Denied authorization");
            using (var cancelled = new CancellationTokenSource())
            {
                cancelled.Cancel();
                Blocked<OperationCanceledException>(delegate { transfer.Stage(preview, Allow, cancelled.Token); }, "Cancelled confirmation");
            }

            int confirmations = 0;
            Blocked<OperationCanceledException>(delegate
            {
                transfer.Stage(preview, delegate { return ++confirmations == 1; }, Never);
            }, "Revoked final confirmation");
            Assert(confirmations == 2 && Equal(source, Chunk), "Revocation before mutation must leave the source unchanged.");

            using (FileStream inUse = new FileStream(source, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                Blocked<Win32Exception>(delegate { transfer.Stage(preview, Allow, Never); }, "Existing reader");
            Assert(Equal(source, Chunk), "A locked file must stay in place.");

            byte[] changed = (byte[])Chunk.Clone();
            changed[changed.Length - 1] ^= 1;
            Write(source, changed);
            File.SetLastWriteTimeUtc(source, modified);
            Blocked<IOException>(delegate { transfer.Stage(preview, Allow, Never); }, "Content mutation with same size and timestamp");
            Assert(Equal(source, changed), "A changed source must stay in place.");
            Write(source, Chunk);

            preview = transfer.Inspect(Entry, Never);
            string anticipated = Entry + "." + preview.Version.Digest;
            string recoveryFile = Path.Combine(recovery, anticipated);
            Write(recoveryFile, new byte[] { 1, 1 });
            Blocked<Win32Exception>(delegate { transfer.Stage(preview, Allow, Never); }, "Stage must not overwrite a recovery entry");
            Assert(Equal(source, Chunk) && Equal(recoveryFile, new byte[] { 1, 1 }), "Recovery collision damaged a file.");
            File.Delete(recoveryFile);

            string receipt = transfer.Stage(preview, Allow, Never);
            Assert(receipt == anticipated && !File.Exists(source) && Equal(recoveryFile, Chunk), "Stage did not move the cache entry exactly once.");
            Assert(Equal(neighbor, new byte[] { 10, 20, 30 }) && Equal(cookies, new byte[] { 40, 50, 60 }), "Stage affected app state.");
            var restarted = new WindowsCleanupTransfer(root);
            Blocked<OperationCanceledException>(delegate { restarted.Restore(receipt, delegate { return false; }, Never); }, "Denied restore");
            Write(source, changed);
            Blocked<Win32Exception>(delegate { restarted.Restore(receipt, Allow, Never); }, "Restore must not overwrite a regenerated cache");
            Assert(Equal(source, changed) && Equal(recoveryFile, Chunk), "Regeneration collision damaged a file.");
            File.Delete(source);
            Write(recoveryFile, changed);
            Blocked<IOException>(delegate { restarted.Restore(receipt, Allow, Never); }, "Tampered recovery entry");
            Assert(!File.Exists(source) && Equal(recoveryFile, changed), "An invalid archive must stay in recovery.");
            Write(recoveryFile, Chunk);
            restarted.Restore(receipt, Allow, Never);
            Assert(Equal(source, Chunk) && !File.Exists(recoveryFile), "Restart recovery did not restore the original bytes.");

            var hardlinks = new WindowsCleanupTransfer(Path.Combine(fixture, "hardlink"));
            Blocked<IOException>(delegate { hardlinks.Inspect(Entry, Never); }, "Hard link");
            var junction = new WindowsCleanupTransfer(Path.Combine(fixture, "junction"));
            try
            {
                junction.Inspect(Entry, Never);
                throw new InvalidOperationException("Reparse-point root was not rejected.");
            }
            catch (Win32Exception) { }
            catch (IOException) { }
            Assert(Equal(Path.Combine(fixture, "other", Entry), Chunk), "The junction target changed.");

            string bad = Path.Combine(root, @"profile\Code Cache\js\ffffffffffffffff_1");
            Write(bad, new byte[Chunk.Length]);
            Blocked<IOException>(delegate { restarted.Inspect("ffffffffffffffff_1", Never); }, "Unsupported file contents");
        }

        private static void Write(string path, byte[] contents)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            File.WriteAllBytes(path, contents);
        }

        private static bool Equal(string path, byte[] expected)
        {
            return File.Exists(path) && File.ReadAllBytes(path).SequenceEqual(expected);
        }

        private static void Blocked<T>(Action action, string title) where T : Exception
        {
            try { action(); }
            catch (T) { return; }
            throw new InvalidOperationException(title + " was not rejected.");
        }

        private static void Assert(bool condition, string message)
        {
            if (!condition) throw new InvalidOperationException(message);
        }
    }
}
'@
Add-Type -Language CSharp -TypeDefinition ("" + $core + [Environment]::NewLine + $fixtureCode) -ReferencedAssemblies @('System.dll', 'System.Core.dll')

$fixture = Join-Path ([IO.Path]::GetTempPath()) ('StorageMapCleanup-' + [Guid]::NewGuid().ToString('N'))
$entry = '0123456789abcdef_0'
$junction = Join-Path $fixture 'junction\profile\Code Cache\js'
$linkedEntry = Join-Path $fixture ("hardlink\profile\Code Cache\js\" + $entry)
$target = Join-Path $fixture 'other'
[void] [IO.Directory]::CreateDirectory($fixture)

try {
    [void] [IO.Directory]::CreateDirectory($target)
    [void] [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($junction))
    [void] [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($linkedEntry))
    $chunk = [byte[]] (0x30, 0x5c, 0x72, 0xa7, 0x1b, 0x6d, 0xfb, 0xfc, 1, 2, 3, 4)
    $targetFile = Join-Path $target $entry
    [IO.File]::WriteAllBytes($targetFile, $chunk)
    [void] (New-Item -ItemType HardLink -Path $linkedEntry -Target $targetFile)
    [void] (New-Item -ItemType Junction -Path $junction -Target $target)
    try { [StorageMap.Windows.WindowsCleanupTransferFixture]::Run($fixture) }
    catch {
        [Console]::Error.WriteLine($_.Exception.GetBaseException().ToString())
        throw
    }
    Write-Output 'Windows cleanup transfer fixture checks passed.'
}
finally {
    if ([IO.Directory]::Exists($junction)) { [IO.Directory]::Delete($junction, $false) }
    [IO.Directory]::Delete($fixture, $true)
}
