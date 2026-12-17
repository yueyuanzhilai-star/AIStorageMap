#requires -Version 5.1
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

if ($PSVersionTable.PSEdition -ne 'Desktop' -or [Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or
    $env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_ARCH -ne 'X64') {
    throw 'This evidence fixture requires a disposable GitHub-hosted Windows x64 runner and Windows PowerShell 5.1.'
}

$electronVersion = '44.9.3'
$chromiumVersion = '152.0.7977.167'
$archiveUrl = 'https://github.com/electron/electron/releases/download/v44.9.3/electron-v44.9.3-win32-x64.zip'
$archiveHash = '41A1FFA0541CB0F2C9B9FE920DD2CEF1793AD0EA2ADA1A9582958880F4D1B23C'
$root = Join-Path $env:LOCALAPPDATA ('StorageMapElectronEvidence-' + [Guid]::NewGuid().ToString('N'))
$drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($root))
if ($drive.DriveType -ne [IO.DriveType]::Fixed -or $drive.DriveFormat -cne 'NTFS') { throw 'The fixture requires a local NTFS profile drive.' }

$local = [IO.DirectoryInfo]::new($env:LOCALAPPDATA)
while ($null -ne $local) {
    if (-not $local.Exists -or ($local.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'The disposable profile location is unavailable or redirected.'
    }
    $local = $local.Parent
}
[void] [IO.Directory]::CreateDirectory($root)
foreach ($folder in @('home', 'temp', 'logs', 'artifacts', 'profile', 'profile\Code Cache', 'recovery')) {
    [void] [IO.Directory]::CreateDirectory((Join-Path $root $folder))
}
$entryPoint = Join-Path $root 'ElectronCacheFixture.cjs'
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'ElectronCacheFixture.cjs') -Destination $entryPoint
$neighbor = Join-Path $root 'profile\Code Cache\keep-fixture.txt'
[IO.File]::WriteAllText($neighbor, 'Do not touch this separate fixture file.')
$neighborHash = (Get-FileHash -LiteralPath $neighbor -Algorithm SHA256).Hash

$archive = Join-Path $root 'artifacts\electron.zip'
$runtime = Join-Path $root 'artifacts\runtime'
Write-Output 'Downloading the fixed official Electron Windows x64 fixture archive.'
Invoke-WebRequest -UseBasicParsing -TimeoutSec 180 -Uri $archiveUrl -OutFile $archive
if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -cne $archiveHash) {
    throw 'The upstream Electron Windows archive did not match its published SHA-256.'
}
Expand-Archive -LiteralPath $archive -DestinationPath $runtime
$executable = Join-Path $runtime 'electron.exe'
if (-not [IO.File]::Exists($executable)) { throw 'The verified Electron archive did not contain its expected executable.' }

$bridgeSource = Join-Path $root 'ElectronFixtureTransfer.cs'
$bridge = @'
using System;
using System.IO;
using System.Threading;

namespace StorageMap.Windows
{
    public static class ElectronCacheFixtureTransfer
    {
        private static readonly CancellationToken Never = CancellationToken.None;
        private static readonly Func<bool> Confirm = delegate { return true; };

        private static WindowsLiveCleanup Open(string root)
        {
            var transfer = new WindowsLiveCleanupTransfer(root, "electron-fixture-js",
                new[] { "profile", "Code Cache", "js" });
            return new WindowsLiveCleanup(transfer, () => WindowsLiveCleanup.Phase.Ready);
        }

        public static string PreviewSource(string root)
        {
            var preview = Open(root).Read(Never);
            if (preview.State != WindowsLiveCleanup.Phase.Ready || preview.EstimatedBytes <= 0)
                throw new IOException("The generated cache did not pass the product preview.");
            return preview.SourcePath;
        }

        public static string Stage(string root, string expected)
        {
            var service = Open(root);
            var preview = service.Read(Never);
            if (preview.State != WindowsLiveCleanup.Phase.Ready ||
                !String.Equals(expected, preview.SourcePath, StringComparison.OrdinalIgnoreCase))
                throw new IOException("The fixture preview selected another cache.");
            var held = service.Stage(preview, Confirm, Never);
            if (held.State != WindowsLiveCleanup.Phase.Held || held.EstimatedBytes != preview.EstimatedBytes)
                throw new IOException("The generated cache could not be retained.");
            return held.RecoveryPath;
        }

        public static void Restore(string root)
        {
            var service = Open(root);
            var held = service.Read(Never);
            if (service.Restore(held, Confirm, Never).State != WindowsLiveCleanup.Phase.Ready)
                throw new IOException("The restored cache could not be previewed again.");
        }

        public static void ReleaseAfterRebuild(string root, string expected)
        {
            var service = Open(root);
            var held = service.Read(Never);
            if (held.State != WindowsLiveCleanup.Phase.RestoreConflict ||
                !String.Equals(expected, held.SourcePath, StringComparison.OrdinalIgnoreCase))
                throw new IOException("A regenerated leaf was not recognized as a restore conflict.");
            var current = service.Release(held, Confirm, Never);
            if (current.State != WindowsLiveCleanup.Phase.Ready ||
                !String.Equals(expected, current.SourcePath, StringComparison.OrdinalIgnoreCase))
                throw new IOException("The rebuilt cache did not pass preview after release.");
        }
    }
}
'@
[IO.File]::WriteAllText($bridgeSource, $bridge, [Text.Encoding]::UTF8)
Add-Type -LiteralPath @(
    (Join-Path $PSScriptRoot 'WindowsCleanupTransfer.cs'),
    (Join-Path $PSScriptRoot 'WindowsLiveCleanupTransfer.cs'),
    (Join-Path $PSScriptRoot 'WindowsLiveCleanup.cs'),
    $bridgeSource
) -ReferencedAssemblies @('System.dll', 'System.Core.dll')

function Assert-FixtureFirewall([string] $Name) {
    $profiles = @(Get-NetConnectionProfile)
    if ($profiles.Count -eq 0) { throw 'Could not verify active firewall profiles.' }
    foreach ($profile in $profiles) {
        $category = [string] $profile.NetworkCategory
        if ($category -eq 'DomainAuthenticated') { $category = 'Domain' }
        if ([string] (Get-NetFirewallProfile -PolicyStore ActiveStore -Name $category).Enabled -ne 'True') {
            throw 'The fixture requires an active firewall for each current network profile.'
        }
    }
    $rules = @(Get-NetFirewallRule -Name $Name -PolicyStore ActiveStore)
    $filters = @($rules | Get-NetFirewallApplicationFilter)
    if ($rules.Count -ne 1 -or $rules[0].Action -ne 'Block' -or $rules[0].Direction -ne 'Outbound' -or
        [string] $rules[0].Enabled -ne 'True' -or $filters.Count -ne 1 -or
        [Environment]::ExpandEnvironmentVariables($filters[0].Program) -ine $executable) {
        throw 'The specific Electron fixture executable is not protected by its outbound firewall rule.'
    }
}

function Get-FixtureProcesses {
    Get-CimInstance Win32_Process -Filter "Name='electron.exe'" |
        Where-Object { $_.ExecutablePath -ieq $executable }
}

function Invoke-Renderer([string] $Round) {
    Assert-FixtureFirewall $rule
    if (@(Get-FixtureProcesses).Count -ne 0) { throw 'A prior test process is still using the fixture.' }
    $resultPath = Join-Path $root ($Round + '.json')
    $settings = New-Object Diagnostics.ProcessStartInfo
    $settings.FileName = $executable
    $settings.Arguments = '"' + $entryPoint + '"'
    $settings.WorkingDirectory = $root
    $settings.UseShellExecute = $false
    $settings.EnvironmentVariables.Clear()
    foreach ($name in @('SystemRoot', 'windir', 'SystemDrive', 'ComSpec')) {
        $value = [Environment]::GetEnvironmentVariable($name)
        if (-not [string]::IsNullOrEmpty($value)) { $settings.EnvironmentVariables[$name] = $value }
    }
    $settings.EnvironmentVariables['STORAGE_MAP_ELECTRON_FIXTURE_RESULT'] = $resultPath
    $process = [Diagnostics.Process]::Start($settings)
    try {
        if (-not $process.WaitForExit(35000)) {
            $process.Kill()
            [void] $process.WaitForExit(4000)
            throw 'The isolated Electron renderer exceeded the fixture time limit.'
        }
        if ($process.ExitCode -ne 0 -or -not [IO.File]::Exists($resultPath)) {
            throw ('The owned fixture renderer did not complete its calculation. Exit code ' + $process.ExitCode + '.')
        }
    }
    finally { $process.Dispose() }
    $until = [DateTime]::UtcNow.AddSeconds(6)
    while (@(Get-FixtureProcesses).Count -ne 0) {
        if ([DateTime]::UtcNow -ge $until) { throw 'A fixture subprocess still holds the test profile.' }
        Start-Sleep -Milliseconds 250
    }
    $result = [IO.File]::ReadAllText($resultPath) | ConvertFrom-Json
    if ($result.electron -cne $electronVersion -or $result.chromium -cne $chromiumVersion -or $result.result -ne 360825) {
        throw 'The fixture did not use the exact upstream runtime or calculate the expected result.'
    }
}

$rule = 'StorageMapElectronFixture-' + [Guid]::NewGuid().ToString('N')
New-NetFirewallRule -Name $rule -DisplayName $rule -Program $executable -Direction Outbound -Action Block -Profile Any -Enabled True | Out-Null
try {
    Write-Output 'Generating JS cache from the owned, offline renderer fixture.'
    Invoke-Renderer 'first'
    $source = [StorageMap.Windows.ElectronCacheFixtureTransfer]::PreviewSource($root)
    $leaf = Get-Item -LiteralPath $source
    if ($leaf.Length -lt 4096) { throw 'Electron did not generate a populated JS cache entry.' }

    $observedBytes = $leaf.Length
    $originalHash = (Get-FileHash -LiteralPath $leaf.FullName -Algorithm SHA256).Hash
    $held = [StorageMap.Windows.ElectronCacheFixtureTransfer]::Stage($root, $source)
    if ([IO.File]::Exists($leaf.FullName) -or (Get-FileHash -LiteralPath $held -Algorithm SHA256).Hash -cne $originalHash) {
        throw 'The first stage did not preserve the exact generated cache bytes.'
    }
    [StorageMap.Windows.ElectronCacheFixtureTransfer]::Restore($root)
    if ([IO.File]::Exists($held) -or (Get-FileHash -LiteralPath $leaf.FullName -Algorithm SHA256).Hash -cne $originalHash) {
        throw 'A fresh fixture transfer instance did not restore the exact generated cache bytes.'
    }

    $held = [StorageMap.Windows.ElectronCacheFixtureTransfer]::Stage($root, $source)
    if ([IO.File]::Exists($leaf.FullName)) { throw 'The restored generated entry was not staged again.' }
    Write-Output 'Re-running the same offline renderer with one exact JS file held out.'
    Invoke-Renderer 'second'
    if (-not [IO.File]::Exists($leaf.FullName)) { throw 'Electron did not recreate the exact missing JS cache leaf.' }
    $rebuilt = Get-Item -LiteralPath $source
    $rebuiltBytes = $rebuilt.Length
    if ($rebuiltBytes -lt 4096 -or (Get-FileHash -LiteralPath $held -Algorithm SHA256).Hash -cne $originalHash -or
        (Get-FileHash -LiteralPath $neighbor -Algorithm SHA256).Hash -cne $neighborHash) {
        throw 'The generated file was empty, the retained cache changed, or the adjacent fixture file was affected.'
    }
    $rebuiltHash = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
    [StorageMap.Windows.ElectronCacheFixtureTransfer]::ReleaseAfterRebuild($root, $source)
    if ([IO.File]::Exists($held) -or (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -cne $rebuiltHash) {
        throw 'Release did not preserve the regenerated cache.'
    }

    [ordered] @{
        scope = 'upstreamElectronFixture'
        cache = 'JavaScript'
        electron = $electronVersion
        chromium = $chromiumVersion
        nativeRoundTrip = $true
        independentlyConfirmedRelease = $true
        sameLeafRegenerated = $true
        originalLogicalBytes = $observedBytes
        rebuiltLogicalBytes = $rebuiltBytes
    } | ConvertTo-Json -Compress
}
finally {
    # Keep the block in place if a test process is unexpectedly still running.
    if (@(Get-FixtureProcesses).Count -eq 0) { Remove-NetFirewallRule -Name $rule -ErrorAction SilentlyContinue }
}
