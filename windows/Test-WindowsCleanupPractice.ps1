#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($PSVersionTable.PSEdition -ne 'Desktop' -or [Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    throw 'Run the practice tests in Windows PowerShell 5.1.'
}

$compiler = Join-Path ([Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()) 'csc.exe'
$runner = @'
namespace StorageMap.Windows
{
    using System;
    using System.ComponentModel;
    using System.IO;
    using System.Linq;
    using System.Threading;

    internal static class PracticeFixture
    {
        private static readonly CancellationToken Never = CancellationToken.None;
        private static readonly Func<bool> Allow = delegate { return true; };
        private static readonly Func<bool> Deny = delegate { return false; };

        internal static int Main(string[] args)
        {
            try
            {
                string local = args[0];
                switch (args[1])
                {
                    case "stage": Stage(local); break;
                    case "restore": Restore(local); break;
                    case "adversarial": Adversarial(local); break;
                    case "junction": Junction(local); break;
                    case "scratch": InterruptedScratch(local); break;
                    default: throw new ArgumentException("Unknown fixture phase.");
                }
                return 0;
            }
            catch (Exception error)
            {
                Console.Error.WriteLine(error);
                return 1;
            }
        }

        private static WindowsCleanupPractice CreateReady(string local)
        {
            Directory.CreateDirectory(local);
            var practice = new WindowsCleanupPractice(local);
            Check(practice.Read(Never).State == WindowsCleanupPractice.Phase.Empty &&
                  !Directory.Exists(Workspace(local)), "Reading an empty practice workspace must not create files.");
            Check(practice.Prepare(Never).State == WindowsCleanupPractice.Phase.Ready, "Prepare created no usable sample.");
            return practice;
        }

        private static void Stage(string local)
        {
            var practice = CreateReady(local);
            byte[] original = File.ReadAllBytes(Source(local));
            var preview = practice.Inspect(Never);
            Check(preview.LogicalBytes == original.Length && Directory.GetFiles(Recovery(local)).Length == 0,
                  "Preview wrote a recovery item or displayed the wrong size.");
            Reject<OperationCanceledException>(delegate { practice.Stage(preview, Deny, Never); });
            Check(File.Exists(Source(local)) && Directory.GetFiles(Recovery(local)).Length == 0, "Denied Stage changed data.");

            int attempts = 0;
            Reject<OperationCanceledException>(delegate
            {
                practice.Stage(preview, delegate { return ++attempts < 3; }, Never);
            });
            Check(practice.Read(Never).State == WindowsCleanupPractice.Phase.Ready &&
                  File.Exists(Source(local)), "Cancelled confirmation after receipt creation changed the sample.");
            Check(practice.Stage(practice.Inspect(Never), Allow, Never).State == WindowsCleanupPractice.Phase.Held,
                  "Stage could not safely reuse the matching prepared receipt.");
            Check(!File.Exists(Source(local)) && File.ReadAllBytes(Held(local)).SequenceEqual(original), "Stage changed the sample bytes.");
            File.WriteAllBytes(Path.Combine(local, "expected-sample.bin"), original);
        }

        private static void Restore(string local)
        {
            var practice = new WindowsCleanupPractice(local);
            var saved = practice.Read(Never);
            Check(saved.State == WindowsCleanupPractice.Phase.Held, "A separate process did not discover the saved sample.");
            string held = Held(local);
            byte[] preserved = File.ReadAllBytes(Path.Combine(local, "expected-sample.bin"));
            Reject<OperationCanceledException>(delegate { practice.Restore(saved, Deny, Never); });
            File.WriteAllBytes(Source(local), new byte[] { 9, 8, 7 });
            var conflict = practice.Read(Never);
            Check(conflict.State == WindowsCleanupPractice.Phase.NeedsAttention && conflict.RestoreConflict,
                  "A same-name conflict was not surfaced.");
            Reject<Win32Exception>(delegate { practice.Restore(saved, Allow, Never); });
            Check(File.ReadAllBytes(Source(local)).SequenceEqual(new byte[] { 9, 8, 7 }) &&
                  File.ReadAllBytes(held).SequenceEqual(preserved), "The conflict changed either file.");
            File.Delete(Source(local));
            Check(practice.Restore(practice.Read(Never), Allow, Never).State == WindowsCleanupPractice.Phase.Ready &&
                  !File.Exists(held) && File.ReadAllBytes(Source(local)).SequenceEqual(preserved), "Original bytes were not restored.");
        }

        private static void Adversarial(string local)
        {
            var practice = CreateReady(local);
            var ready = practice.Inspect(Never);
            byte[] regenerated = File.ReadAllBytes(Source(local));
            string original = Source(local) + ".preserved";
            File.Move(Source(local), original);
            File.WriteAllBytes(Source(local), regenerated);
            Reject<IOException>(delegate { practice.Stage(ready, Allow, Never); });
            Check(File.ReadAllBytes(original).SequenceEqual(regenerated) && Directory.GetFiles(Recovery(local)).Length == 0,
                  "A byte-identical replacement was treated as the previewed file.");

            var saved = practice.Stage(practice.Inspect(Never), Allow, Never);
            string sourceDirectory = Path.GetDirectoryName(Source(local));
            Directory.Move(sourceDirectory, sourceDirectory + ".preserved");
            Directory.CreateDirectory(sourceDirectory);
            var restarted = new WindowsCleanupPractice(local);
            Check(restarted.Read(Never).State == WindowsCleanupPractice.Phase.NeedsAttention, "A replaced original directory was accepted.");
            Reject<IOException>(delegate { restarted.Restore(saved, Allow, Never); });
            Check(!File.Exists(Source(local)), "Restore wrote into a replacement directory.");
            Directory.Delete(sourceDirectory);
            Directory.Move(sourceDirectory + ".preserved", sourceDirectory);

            string held = Held(local);
            string moved = held + ".preserved";
            File.Move(held, moved);
            File.Copy(moved, held);
            restarted = new WindowsCleanupPractice(local);
            Check(restarted.Read(Never).State == WindowsCleanupPractice.Phase.NeedsAttention, "An identical replacement held inode was accepted.");
            Reject<IOException>(delegate { restarted.Restore(saved, Allow, Never); });
            File.Delete(held);
            File.Move(moved, held);
            File.Delete(Path.Combine(Recovery(local), "receipt.v1"));
            Check(restarted.Read(Never).State == WindowsCleanupPractice.Phase.NeedsAttention, "An unrecorded held file was accepted.");
            Reject<IOException>(delegate { restarted.Restore(saved, Allow, Never); });
            Check(File.ReadAllBytes(held).SequenceEqual(regenerated) && !File.Exists(Source(local)), "The unrecorded held sample changed.");
        }

        private static void Junction(string local)
        {
            var practice = new WindowsCleanupPractice(local);
            Check(practice.Read(Never).State == WindowsCleanupPractice.Phase.NeedsAttention &&
                  practice.Prepare(Never).State == WindowsCleanupPractice.Phase.NeedsAttention,
                  "A junction was allowed as the practice workspace.");
            string outside = Path.Combine(local, "outside");
            Check(Directory.GetFileSystemEntries(outside).Length == 0, "Prepare wrote into the junction target.");
        }

        private static void InterruptedScratch(string local)
        {
            string sourceDirectory = Path.GetDirectoryName(Source(local));
            string recovery = Recovery(local);
            Directory.CreateDirectory(sourceDirectory);
            Directory.CreateDirectory(recovery);
            string name = ".practice-0123456789abcdef0123456789abcdef.tmp";
            string interruptedSample = Path.Combine(sourceDirectory, name);
            string interruptedReceipt = Path.Combine(recovery, name);
            byte[] partial = { 0x30, 0x5c, 0x72 };
            File.WriteAllBytes(interruptedSample, partial);
            File.WriteAllBytes(interruptedReceipt, partial);

            var practice = new WindowsCleanupPractice(local);
            Check(practice.Read(Never).State == WindowsCleanupPractice.Phase.Empty, "An interrupted write became a sample or receipt.");
            Check(practice.Prepare(Never).State == WindowsCleanupPractice.Phase.Ready, "Interrupted scratch blocked preparing the sample.");
            var saved = practice.Stage(practice.Inspect(Never), Allow, Never);
            Check(saved.State == WindowsCleanupPractice.Phase.Held && File.Exists(Held(local)), "Interrupted scratch blocked publishing Recovery.");
            Check(practice.Restore(saved, Allow, Never).State == WindowsCleanupPractice.Phase.Ready, "Interrupted scratch blocked restoration.");
            Check(File.ReadAllBytes(interruptedSample).SequenceEqual(partial) && File.ReadAllBytes(interruptedReceipt).SequenceEqual(partial),
                  "The app changed a scratch file it did not hold.");
        }

        private static string Workspace(string local) { return Path.Combine(local, @"AI Storage Map\Cleanup Practice v1"); }
        private static string Recovery(string local) { return Path.Combine(Workspace(local), "recovery"); }
        private static string Source(string local)
        {
            return Path.Combine(Workspace(local), @"profile\Code Cache\js", WindowsCleanupPractice.SampleName);
        }
        private static string Held(string local) { return Directory.GetFiles(Recovery(local), WindowsCleanupPractice.SampleName + ".*").Single(); }

        private static void Reject<T>(Action action) where T : Exception
        {
            try { action(); }
            catch (T) { return; }
            throw new InvalidOperationException("Expected refusal: " + typeof(T).Name);
        }

        private static void Check(bool condition, string message)
        {
            if (!condition) throw new InvalidOperationException(message);
        }
    }
}
'@

$fixture = Join-Path ([IO.Path]::GetTempPath()) ('StorageMapPractice-' + [Guid]::NewGuid().ToString('N'))
$junction = Join-Path $fixture 'linked\AI Storage Map\Cleanup Practice v1'
[void] [IO.Directory]::CreateDirectory($fixture)
try {
    $source = Join-Path $fixture 'PracticeFixture.cs'
    $binary = Join-Path $fixture 'PracticeFixture.exe'
    [IO.File]::WriteAllText($source, $runner, [Text.Encoding]::UTF8)
    $compilerArguments = @(
        '/nologo', '/target:exe', '/platform:anycpu', '/langversion:5', '/codepage:65001',
        '/main:StorageMap.Windows.PracticeFixture', "/out:$binary", '/reference:System.dll', '/reference:System.Core.dll',
        (Join-Path $PSScriptRoot 'WindowsCleanupTransfer.cs'), (Join-Path $PSScriptRoot 'WindowsCleanupPractice.cs'), $source
    )
    & $compiler @compilerArguments
    if ($LASTEXITCODE -ne 0) { throw 'Windows practice fixtures did not compile.' }

    $normal = Join-Path $fixture 'normal'
    & $binary $normal 'stage'
    if ($LASTEXITCODE -ne 0) { throw 'Could not stage the sample in a separate process.' }
    & $binary $normal 'restore'
    if ($LASTEXITCODE -ne 0) { throw 'Could not discover and restore the sample after restart.' }
    & $binary (Join-Path $fixture 'adversarial') 'adversarial'
    if ($LASTEXITCODE -ne 0) { throw 'Windows practice replacement or receipt checks failed.' }
    & $binary (Join-Path $fixture 'interrupted') 'scratch'
    if ($LASTEXITCODE -ne 0) { throw 'Interrupted practice scratch file checks failed.' }

    $outside = Join-Path $fixture 'linked\outside'
    [void] [IO.Directory]::CreateDirectory($outside)
    [void] [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($junction))
    [void] (New-Item -ItemType Junction -Path $junction -Target $outside)
    & $binary (Join-Path $fixture 'linked') 'junction'
    if ($LASTEXITCODE -ne 0) { throw 'Windows practice junction checks failed.' }
    Write-Output 'Windows cleanup practice passed real NTFS stage, process restart, restore, and refusal checks.'
}
finally {
    if ([IO.Directory]::Exists($junction)) { [IO.Directory]::Delete($junction, $false) }
    [IO.Directory]::Delete($fixture, $true)
}
