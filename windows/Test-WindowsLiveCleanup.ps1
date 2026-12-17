#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($PSVersionTable.PSEdition -ne 'Desktop' -or [Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    throw 'Run the live cleanup fixture tests in Windows PowerShell 5.1.'
}

$runner = @'
using System;
using System.ComponentModel;
using System.IO;
using System.Linq;
using System.Threading;

namespace StorageMap.Windows
{
    internal static class LiveCleanupFixture
    {
        private static readonly CancellationToken Never = CancellationToken.None;
        private static readonly Func<bool> Allow = delegate { return true; };
        private static readonly Func<bool> Deny = delegate { return false; };
        private static readonly string[] CacheParts = { "Provider fixture", "Code Cache", "js" };
        private const string RuleId = "test-provider-compiled-js";
        private const string Entry = "0123456789abcdef_0";
        private static string local;

        internal static int Main(string[] arguments)
        {
            try
            {
                local = arguments[0];
                switch (arguments[1])
                {
                    case "stage": Stage(); break;
                    case "restore": Restore(); break;
                    case "release": ReleaseConflict(); break;
                    case "restage": RestageAfterRelease(); break;
                    case "stale": RejectChangedPreview(); break;
                    case "tamper": RejectReplacedRecovery(); break;
                    case "missing": RefuseUnrecordedRemoval(); break;
                    case "companion": PreserveCompanion(); break;
                    default: throw new ArgumentException("Unknown fixture action.");
                }
                return 0;
            }
            catch (Exception error)
            {
                Console.Error.WriteLine(error);
                return 1;
            }
        }

        private static WindowsLiveCleanup Create(Func<WindowsLiveCleanup.Phase> provider = null)
        {
            var transfer = new WindowsLiveCleanupTransfer(local, RuleId, CacheParts);
            return new WindowsLiveCleanup(transfer, provider ?? (() => WindowsLiveCleanup.Phase.Ready));
        }

        private static string Source()
        {
            return Path.Combine(Path.Combine(local, Path.Combine(CacheParts)), Entry);
        }

        private static string Protected()
        {
            return Path.Combine(local, "Provider fixture", "keep.txt");
        }

        private static string Companion(string ending)
        {
            return Path.Combine(Path.GetDirectoryName(Source()), Entry.Replace("_0", ending));
        }

        private static byte[] Data(byte marker)
        {
            var bytes = new byte[16 * 1024];
            byte[] header = { 0x30, 0x5c, 0x72, 0xa7, 0x1b, 0x6d, 0xfb, 0xfc };
            Array.Copy(header, bytes, header.Length);
            bytes[8] = 5;
            bytes[bytes.Length - 1] = marker;
            return bytes;
        }

        private static void Prepare()
        {
            Directory.CreateDirectory(Path.GetDirectoryName(Source()));
            File.WriteAllBytes(Source(), Data(7));
            File.WriteAllText(Protected(), "Keep this profile file.");
        }

        private static void Stage()
        {
            Prepare();
            var service = Create();
            var preview = service.Read(Never);
            Check(preview.State == WindowsLiveCleanup.Phase.Ready && preview.EstimatedBytes > 0 &&
                  preview.SourcePath == Source(), "Preview did not report the known leaf and its allocated size.");
            Check(!Directory.Exists(Path.Combine(local, "AI Storage Map")), "Read-only preview created product data.");
            ExpectRefusal(() => service.Stage(preview, Deny, Never));
            Check(File.Exists(Source()), "Refused confirmation moved the source.");
            var held = service.Stage(preview, Allow, Never);
            Check(held.State == WindowsLiveCleanup.Phase.Held && File.Exists(held.RecoveryPath) && !File.Exists(Source()),
                "Explicit confirmation did not move the known cache.");
            Check(File.ReadAllText(Protected()) == "Keep this profile file.", "The neighbor changed.");
        }

        private static void Restore()
        {
            var service = Create();
            var held = service.Read(Never);
            Check(held.State == WindowsLiveCleanup.Phase.Held && File.Exists(held.RecoveryPath),
                "A new process did not verify the saved cache.");
            ExpectRefusal(() => service.Restore(held, Deny, Never));
            Check(!File.Exists(Source()) && File.Exists(held.RecoveryPath), "Refused restore changed the cache.");
            Check(service.Restore(held, Allow, Never).State == WindowsLiveCleanup.Phase.Ready,
                "A confirmed restore did not return to a ready preview.");
            Check(File.ReadAllBytes(Source()).SequenceEqual(Data(7)) && !File.Exists(held.RecoveryPath),
                "Restore did not preserve the original bytes.");
        }

        private static void ReleaseConflict()
        {
            var service = Create();
            var held = service.Read(Never);
            Check(held.State == WindowsLiveCleanup.Phase.Held, "The saved cache was not found.");
            File.WriteAllBytes(Source(), Data(8));
            var conflict = service.Read(Never);
            Check(conflict.State == WindowsLiveCleanup.Phase.RestoreConflict, "A rebuilt source was not flagged.");
            ExpectRefusal(() => service.Restore(conflict, Allow, Never));
            ExpectRefusal(() => service.Release(conflict, Deny, Never));
            Check(File.Exists(held.RecoveryPath), "Refused operations removed the saved original.");
            service.Release(conflict, Allow, Never);
            Check(!File.Exists(held.RecoveryPath) && File.ReadAllBytes(Source()).SequenceEqual(Data(8)),
                "Confirmed release removed something other than the saved original.");
            Check(File.ReadAllText(Protected()) == "Keep this profile file.", "The protected file changed.");
        }

        private static void RestageAfterRelease()
        {
            var service = Create();
            var preview = service.Read(Never);
            Check(preview.State == WindowsLiveCleanup.Phase.Ready,
                "A completed release prevented a future preview after restart.");
            var held = service.Stage(preview, Allow, Never);
            Check(held.State == WindowsLiveCleanup.Phase.Held && !File.Exists(Source()),
                "A terminal receipt blocked staging a newly generated leaf.");
            Check(File.ReadAllBytes(held.RecoveryPath).SequenceEqual(Data(8)), "A stale receipt selected the previous leaf.");
        }

        private static void RejectChangedPreview()
        {
            Prepare();
            bool closed = true;
            var service = Create(() => closed ? WindowsLiveCleanup.Phase.Ready : WindowsLiveCleanup.Phase.AppRunning);
            var preview = service.Read(Never);
            closed = false;
            ExpectRefusal(() => service.Stage(preview, Allow, Never));
            Check(File.ReadAllBytes(Source()).SequenceEqual(Data(7)), "A running provider did not stop confirmation.");
            closed = true;

            preview = service.Read(Never);
            File.WriteAllBytes(Source(), Data(9));
            ExpectRefusal(() => service.Stage(preview, Allow, Never));
            Check(File.ReadAllBytes(Source()).SequenceEqual(Data(9)), "Confirmation changed a stale cache.");

            preview = service.Read(Never);
            string sidecar = Companion("_1");
            File.WriteAllBytes(sidecar, Data(10));
            ExpectRefusal(() => service.Stage(preview, Allow, Never));
            Check(File.ReadAllBytes(Source()).SequenceEqual(Data(9)) && File.Exists(sidecar),
                "Confirmation moved part of a cache entry that gained a companion.");
            Check(service.Read(Never).State == WindowsLiveCleanup.Phase.Unavailable,
                "A subsequent preview offered the already-paired leaf.");
        }

        private static void RejectReplacedRecovery()
        {
            var service = Create();
            var held = service.Read(Never);
            Check(held.State == WindowsLiveCleanup.Phase.Held, "The saved cache was not found.");
            string untouched = held.RecoveryPath + ".retained";
            File.Move(held.RecoveryPath, untouched);
            File.WriteAllBytes(held.RecoveryPath, Data(7));
            ExpectRefusal(() => service.Restore(held, Allow, Never));
            ExpectRefusal(() => service.Release(held, Allow, Never));
            Check(!File.Exists(Source()) && File.Exists(untouched) && File.Exists(held.RecoveryPath),
                "An identical replacement caused the saved item or replacement to be moved.");
        }

        private static void RefuseUnrecordedRemoval()
        {
            var service = Create();
            var held = service.Read(Never);
            Check(held.State == WindowsLiveCleanup.Phase.Held, "The saved cache was not found.");
            File.Delete(held.RecoveryPath);
            Check(service.Read(Never).State == WindowsLiveCleanup.Phase.NeedsAttention,
                "A missing held file with no release intent was treated as a completed release.");
        }

        private static void PreserveCompanion()
        {
            var service = Create();
            var held = service.Read(Never);
            Check(held.State == WindowsLiveCleanup.Phase.Held, "The saved cache was not found.");
            string companion = Companion("_s");
            File.WriteAllBytes(companion, Data(10));
            Check(service.Read(Never).State == WindowsLiveCleanup.Phase.RestoreConflict,
                "A rebuilt companion was not recognized as a restore conflict.");
            ExpectRefusal(() => service.Restore(held, Allow, Never));
            Check(File.Exists(companion) && File.Exists(held.RecoveryPath) && !File.Exists(Source()),
                "Attempted restoration merged a saved entry with a newly-created companion.");
        }

        private static void ExpectRefusal(Action action)
        {
            try { action(); }
            catch (OperationCanceledException) { return; }
            catch (UnauthorizedAccessException) { return; }
            catch (InvalidOperationException) { return; }
            catch (IOException) { return; }
            catch (Win32Exception) { return; }
            throw new InvalidOperationException("A guarded fixture action was incorrectly accepted.");
        }

        private static void Check(bool condition, string message)
        {
            if (!condition) throw new InvalidOperationException(message);
        }
    }
}
'@

$compiler = Join-Path ([Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()) 'csc.exe'
$root = Join-Path ([IO.Path]::GetTempPath()) ('StorageMapLiveCleanup-' + [Guid]::NewGuid().ToString('N'))
[void] [IO.Directory]::CreateDirectory($root)
try {
    $fixtureSource = Join-Path $root 'LiveCleanupFixture.cs'
    $binary = Join-Path $root 'LiveCleanupFixture.exe'
    [IO.File]::WriteAllText($fixtureSource, $runner, [Text.Encoding]::UTF8)
    $compilerArguments = @(
        '/nologo', '/target:exe', '/platform:anycpu', '/langversion:5', '/codepage:65001',
        '/main:StorageMap.Windows.LiveCleanupFixture', "/out:$binary", '/reference:System.dll', '/reference:System.Core.dll',
        (Join-Path $PSScriptRoot 'WindowsCleanupTransfer.cs'), (Join-Path $PSScriptRoot 'WindowsLiveCleanupTransfer.cs'),
        (Join-Path $PSScriptRoot 'WindowsLiveCleanup.cs'), $fixtureSource
    )
    & $compiler @compilerArguments
    if ($LASTEXITCODE -ne 0) { throw 'The live cleanup fixture failed to compile.' }

    function Invoke-Fixture([string] $Folder, [string] $Phase) {
        & $binary (Join-Path $root $Folder) $Phase
        if ($LASTEXITCODE -ne 0) { throw "The live cleanup fixture failed in phase $Phase." }
    }

    Invoke-Fixture 'restore' 'stage'
    Invoke-Fixture 'restore' 'restore'
    Invoke-Fixture 'release' 'stage'
    Invoke-Fixture 'release' 'release'
    Invoke-Fixture 'release' 'restage'
    Invoke-Fixture 'changed' 'stale'
    Invoke-Fixture 'replaced' 'stage'
    Invoke-Fixture 'replaced' 'tamper'
    Invoke-Fixture 'missing' 'stage'
    Invoke-Fixture 'missing' 'missing'
    Invoke-Fixture 'companion' 'stage'
    Invoke-Fixture 'companion' 'companion'
    Write-Output 'Verified native NTFS previews, confirmation gates, cross-process restoration and release, companion conflicts, and replacement refusal.'
}
finally {
    [IO.Directory]::Delete($root, $true)
}
