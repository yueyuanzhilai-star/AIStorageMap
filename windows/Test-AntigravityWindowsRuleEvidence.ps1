#requires -Version 5.1
[CmdletBinding()]
param([switch] $VerifyFullExtraction, [switch] $ProbeRuntime, [switch] $StartupFileDiagnostics)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

if ($PSVersionTable.PSEdition -ne 'Desktop' -or [Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or
    $env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_ARCH -ne 'X64') {
    throw 'This probe requires Windows PowerShell 5.1 on a disposable GitHub-hosted Windows x64 runner.'
}
if ($StartupFileDiagnostics -and -not $ProbeRuntime) { throw 'Startup file logging requires the explicit runtime probe.' }

$installerUrl = 'https://edgedl.me.gvt1.com/edgedl/release2/j0qc3/antigravity/stable/2.9.0-4671306730438656/windows-x64/Antigravity%20IDE.exe'
$installerHash = '48D8281011643270EE4D19219C7BCBCF8C7BCF37B8F0C637493062A48DE1E453'
$launcherHash = 'A8E181F9CDBBC69445AD3E169CF9A693974880391C55A286C360FD4AD4916A0D'
$extractorUrl = 'https://github.com/UserUnknownFactor/innoextract_win/releases/download/670/innoextract670.zip'
$extractorHash = '79B69B9B1FCD98F42CCD4B245EFDF6A03BCFB674BA6AF482F5A46891C9ED4D14'
$nonce = [Guid]::NewGuid().ToString('N')
$root = Join-Path $env:LOCALAPPDATA ('StorageMapAntigravityEvidence-' + $nonce)
$drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($root))
if ($drive.DriveType -ne [IO.DriveType]::Fixed -or $drive.DriveFormat -cne 'NTFS') {
    throw 'The disposable evidence directory requires a local NTFS volume.'
}
for ($directory = [IO.DirectoryInfo]::new($env:LOCALAPPDATA); $null -ne $directory; $directory = $directory.Parent) {
    if (-not $directory.Exists -or ($directory.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'The disposable evidence location is unavailable or redirected.'
    }
}
# The pinned reader uses traditional Windows path limits. Use a fresh short root for
# the full payload on this disposable runner instead of changing system path policy.
if ($VerifyFullExtraction -or $ProbeRuntime) {
    $root = Join-Path $drive.RootDirectory.FullName ('SM-' + $nonce.Substring(0, 8))
}
[void] (New-Item -ItemType Directory -Path $root)

function Find-SignTool {
    $known = Get-Command signtool.exe -ErrorAction SilentlyContinue
    if ($known) { return $known.Source }
    $sdk = Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Windows Kits\10\bin'
    foreach ($folder in (Get-ChildItem -LiteralPath $sdk -Directory | Sort-Object Name -Descending)) {
        $candidate = Join-Path $folder.FullName 'x64\signtool.exe'
        if ([IO.File]::Exists($candidate)) { return $candidate }
    }
    throw 'The Windows SDK SignTool could not be located.'
}

function Assert-GoogleSignature([string] $File, [string] $Kind, [switch] $ReportIdentity) {
    & $signTool verify /pa /q $File
    $signToolExitCode = $LASTEXITCODE
    $signature = Get-AuthenticodeSignature -LiteralPath $File
    if ($ReportIdentity) {
        $versions = [Diagnostics.FileVersionInfo]::GetVersionInfo($File)
        $trustEvidence = [ordered] @{
            signToolExitCode = $signToolExitCode
            authenticodeStatus = [string] $signature.Status
            signerPresent = $null -ne $signature.SignerCertificate
            sha256 = (Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash
            productVersion = @($versions.ProductVersion | Where-Object { $_ -cmatch '^[A-Za-z0-9. +_-]{1,40}$' })
            fileVersion = @($versions.FileVersion | Where-Object { $_ -cmatch '^[A-Za-z0-9. +_-]{1,40}$' })
        } | ConvertTo-Json -Compress
        Write-Output "Extracted launcher trust evidence $trustEvidence"
    }
    if ($signToolExitCode -ne 0) { throw "Windows SignTool did not trust the $Kind signature." }
    if ($signature.Status -ne 'Valid' -or $null -eq $signature.SignerCertificate -or
        $signature.SignerCertificate.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::SimpleName, $false) -cne 'Google LLC' -or
        $signature.SignerCertificate.Subject -notmatch '(?:^|,\s*)O=Google LLC(?:,|$)') {
        throw "The $Kind did not have a valid Google LLC signer."
    }
}

function Invoke-InertExtractor([string] $Stage, [string[]] $Arguments) {
    $settings = New-Object Diagnostics.ProcessStartInfo
    $settings.FileName = $extractor
    $settings.WorkingDirectory = $root
    $settings.Arguments = ($Arguments | ForEach-Object {
            if ($_ -match '["\x00-\x1F]' -or $_.EndsWith('\')) { throw 'An extractor argument was invalid.' }
            '"' + $_ + '"'
        }) -join ' '
    $settings.UseShellExecute = $false
    $settings.RedirectStandardOutput = $true
    $settings.RedirectStandardError = $true
    $settings.StandardOutputEncoding = [Text.Encoding]::UTF8
    $settings.StandardErrorEncoding = [Text.Encoding]::UTF8
    $process = [Diagnostics.Process]::Start($settings)
    try {
        $readOutput = $process.StandardOutput.ReadToEndAsync()
        $readError = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit(120000)) {
            $process.Kill()
            [void] $process.WaitForExit(4000)
            throw "The inert extractor timed out at $Stage."
        }
        $diagnostic = $readError.GetAwaiter().GetResult()
        if ($process.ExitCode -ne 0 -or -not [string]::IsNullOrWhiteSpace($diagnostic)) {
            $line = (($diagnostic -split '\r?\n') | Select-Object -First 1)
            if ($line.Length -gt 240) { $line = $line.Substring(0, 240) }
            throw ('The inert extractor rejected {0} with exit {1}. {2}' -f $Stage, $process.ExitCode, $line)
        }
        $output = $readOutput.GetAwaiter().GetResult()
        if ($output.Length -gt 8MB) { throw "The inert extractor returned too much data at $Stage." }
        return $output
    }
    finally { $process.Dispose() }
}

function ConvertTo-OwnedArchivePath([string] $Path, [string] $ExpectedRoot) {
    $parts = $Path.Replace('/', '\').Split('\')
    if ($parts.Count -lt 1 -or $parts.Count -gt 40 -or $parts[0] -ine $ExpectedRoot) {
        throw 'The archive listing contained an unexpected root or depth.'
    }

    # The pinned extractor removes braces and substitutes '$' for ':'. These are
    # filenames under our extraction root, never evaluated Inno Setup expressions.
    $rawCodeRoot = $ExpectedRoot -ceq '{code:GetDestDir}'
    $normalizedCodeRoot = 'code$GetDestDir'
    $allowedCodeLeaves = @{
        '{code:GetExeBasename}' = 'code$GetExeBasename'
        '{code:GetVisualElementsManifest}' = 'code$GetVisualElementsManifest'
        '{code:GetBinDirApplicationFilename}' = 'code$GetBinDirApplicationFilename'
        '{code:GetBinDirApplicationCmdFilename}' = 'code$GetBinDirApplicationCmdFilename'
        '{code:GetBinDirTunnelApplicationFilename}' = 'code$GetBinDirTunnelApplicationFilename'
    }
    for ($index = 1; $index -lt $parts.Count; $index++) {
        $part = $parts[$index]
        if ($rawCodeRoot -and $index -eq ($parts.Count - 1) -and $allowedCodeLeaves.ContainsKey($part)) {
            $parts[$index] = $allowedCodeLeaves[$part]
            continue
        }
        if ($rawCodeRoot -and $part -cmatch '^\{code:([A-Za-z][A-Za-z0-9]{0,63})\}$') {
            throw ('The archive contains an unsupported path placeholder: ' + $Matches[1])
        }
        if ($part.Length -eq 0 -or $part.Length -gt 255 -or $part -match '[<>:"|?*\x00-\x1F\x7F]' -or
            $part.EndsWith('.') -or $part.EndsWith(' ') -or $part.StartsWith(' ') -or
            $part -match '^(?:CON|PRN|AUX|NUL|CONIN\$|CONOUT\$|COM[1-9\u00B9\u00B2\u00B3]|LPT[1-9\u00B9\u00B2\u00B3])(?:\..*)?$' -or
            $part -match '[{}]' -or ($rawCodeRoot -and $part.StartsWith('code$', [StringComparison]::OrdinalIgnoreCase))) {
            throw 'The archive listing contained an unsafe Windows path component.'
        }
    }
    $parts[0] = if ($rawCodeRoot -or $ExpectedRoot -ceq $normalizedCodeRoot) { $normalizedCodeRoot }
    elseif ($ExpectedRoot -ceq '{tmp}') { 'temporary' }
    elseif ($ExpectedRoot -ceq '{app}' -or $ExpectedRoot -ceq 'app') { 'app' }
    else { throw 'The archive root was not explicitly allowlisted.' }
    return ($parts -join '\')
}

function Read-ArchiveFiles([string] $Listing, [string] $ExpectedRoot, [switch] $AllowEmpty, [ref] $Directories) {
    $lines = @($Listing -split '\r?\n' | Where-Object { $_.Length -gt 0 })
    if ($lines.Count -gt 50000) { throw 'The archive listing exceeded its entry limit.' }
    $files = New-Object 'System.Collections.Generic.Dictionary[string,long]' ([StringComparer]::OrdinalIgnoreCase)
    $listedDirectories = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    [long] $total = 0
    foreach ($line in $lines) {
        if ($line.EndsWith('/') -or $line.EndsWith('\')) {
            $directory = ConvertTo-OwnedArchivePath $line.Substring(0, $line.Length - 1) $ExpectedRoot
            if (-not $listedDirectories.Add($directory)) { throw 'The archive listing repeated a directory path.' }
            continue
        }
        if ($line -cnotmatch '^(?<length>0|[1-9][0-9]{0,9}) (?<name>.+)$') {
            throw 'The archive file listing did not have the expected length and name format.'
        }
        [long] $length = $Matches.length
        $total += $length
        if ($length -gt 800MB -or $total -gt 2GB) { throw 'The archive listing exceeded the declared size limits.' }
        $name = ConvertTo-OwnedArchivePath $Matches.name $ExpectedRoot
        if ($name.IndexOf('\') -lt 0 -or $files.ContainsKey($name)) { throw 'The archive listing contained an ambiguous file path.' }
        $files.Add($name, $length)
    }
    if ($files.Count -eq 0 -and -not $AllowEmpty) { throw 'The archive did not list any files beneath its program root.' }
    if ($null -ne $Directories) { $Directories.Value = $listedDirectories }
    return ,$files
}

function Write-LayoutEntries([string] $Scope, $Entries) {
    $sample = @($Entries.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 8 | ForEach-Object {
            $name = $_.Key
            if ($name.Length -gt 180) { $name = $name.Substring(0, 100) + '...' + $name.Substring($name.Length - 72) }
            [ordered] @{ path = $name; bytes = $_.Value }
        })
    $details = [ordered] @{ scope = $Scope; listedFiles = $Entries.Count; largestFiles = $sample } | ConvertTo-Json -Compress
    Write-Output "Public installer layout details $details"
}

function Read-VerifiedProgramListing([string] $RawRoot, [string] $NormalizedRoot, [switch] $AllowEmpty, [ref] $Directories) {
    $rawArguments = $options + @('--list-sizes', '--dump', '--include', ('\' + $RawRoot), $installer)
    $listArguments = $options + @('--list-sizes', '--include', ('\' + $NormalizedRoot), $installer)
    $rawDirs = $normalizedDirs = $null
    $raw = Read-ArchiveFiles (Invoke-InertExtractor 'raw-list' $rawArguments) $RawRoot -AllowEmpty:$AllowEmpty -Directories ([ref] $rawDirs)
    $files = Read-ArchiveFiles (Invoke-InertExtractor 'normalized-list' $listArguments) $NormalizedRoot -AllowEmpty:$AllowEmpty -Directories ([ref] $normalizedDirs)
    if ($raw.Count -ne $files.Count -or -not $rawDirs.SetEquals($normalizedDirs)) { throw 'The raw and normalized program archive lists differed.' }
    foreach ($name in $files.Keys) {
        if (-not $raw.ContainsKey($name) -or $raw[$name] -ne $files[$name]) {
            throw 'The archive normalized a program entry to an unapproved Windows path.'
        }
    }
    if ($null -ne $Directories) { $Directories.Value = $normalizedDirs }
    return ,$files
}

function Assert-OwnedExtract([string] $OutputRoot, [string[]] $Selection, $ArchiveFiles, $ListedDirectories) {
    $expectedFiles = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $expectedDirs = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($name in $Selection) { [void] $expectedFiles.Add($name) }
    foreach ($name in @($Selection) + @($ListedDirectories)) {
        for ($parent = [IO.Path]::GetDirectoryName($name); $parent; $parent = [IO.Path]::GetDirectoryName($parent)) {
            [void] $expectedDirs.Add($parent)
        }
    }
    foreach ($directory in $ListedDirectories) { [void] $expectedDirs.Add($directory) }
    $pending = New-Object 'System.Collections.Generic.Stack[string]'
    $pending.Push($OutputRoot)
    while ($pending.Count -gt 0) {
        foreach ($path in [IO.Directory]::EnumerateFileSystemEntries($pending.Pop())) {
            $relative = $path.Substring($OutputRoot.Length + 1)
            $attributes = [IO.File]::GetAttributes($path)
            $unavailable = [int] ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Offline -bor
                [IO.FileAttributes]::Device) -bor 0x00040000 -bor 0x00400000
            if (([int] $attributes -band $unavailable) -ne 0) {
                throw 'The isolated extraction contained a link or unsupported file.'
            }
            if (($attributes -band [IO.FileAttributes]::Directory) -ne 0) {
                if (-not $expectedDirs.Remove($relative)) { throw 'The extractor wrote an unlisted directory.' }
                $pending.Push($path)
            }
            elseif (-not $expectedFiles.Remove($relative) -or ([IO.FileInfo]::new($path)).Length -ne $ArchiveFiles[$relative]) {
                throw 'The extractor wrote an unlisted file or a file length did not match the archive.'
            }
        }
    }
    if ($expectedFiles.Count -ne 0 -or $expectedDirs.Count -ne 0) { throw 'The extracted file set did not match the allowlist.' }
}

function Assert-ExtractorPathBudget([string] $OutputRoot, $ArchiveFiles, $ListedDirectories) {
    $prefixLength = $OutputRoot.Length + 1
    $longestFile = 0
    $longestDirectory = $OutputRoot.Length
    foreach ($name in $ArchiveFiles.Keys) {
        $longestFile = [Math]::Max($longestFile, $prefixLength + $name.Length)
        $longestDirectory = [Math]::Max($longestDirectory, $prefixLength + $name.LastIndexOf('\'))
    }
    foreach ($name in $ListedDirectories) {
        $longestDirectory = [Math]::Max($longestDirectory, $prefixLength + $name.Length)
    }
    Write-Output ('Exact unpack path lengths: longest file {0}, longest directory {1}.' -f $longestFile, $longestDirectory)
    if ($longestFile -gt 259 -or $longestDirectory -gt 247) {
        throw 'The pinned extraction cannot fit the archive in the disposable path budget.'
    }
}

function Assert-X64Program([string] $File) {
    $stream = [IO.File]::OpenRead($File)
    $reader = [IO.BinaryReader]::new($stream)
    try {
        if ($reader.ReadUInt16() -ne 0x5A4D) { throw 'The extracted program has no expected PE header.' }
        $stream.Position = 60
        $header = $reader.ReadUInt32()
        if ($header -lt 64 -or $header -gt ($stream.Length - 6)) { throw 'The extracted program has an invalid PE offset.' }
        $stream.Position = $header
        if ($reader.ReadUInt32() -ne 0x00004550 -or $reader.ReadUInt16() -ne 0x8664) { throw 'The extracted program is not Windows x64.' }
    }
    finally { $reader.Dispose() }
}

$installer = Join-Path $root 'pinned-installer.exe'
$toolArchive = Join-Path $root 'pinned-extractor.zip'
$toolRoot = Join-Path $root 'tool'
$outputRoot = Join-Path $root 'p'
Write-Output 'Downloading the pinned official Antigravity IDE Windows installer and pinned archive reader.'
Invoke-WebRequest -UseBasicParsing -MaximumRedirection 0 -TimeoutSec 180 -Uri $installerUrl -OutFile $installer
Invoke-WebRequest -UseBasicParsing -TimeoutSec 90 -Uri $extractorUrl -OutFile $toolArchive
if ((Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash -cne $installerHash -or
    (Get-FileHash -LiteralPath $toolArchive -Algorithm SHA256).Hash -cne $extractorHash) {
    throw 'A download did not match its pinned SHA-256.'
}
$signTool = Find-SignTool
Assert-GoogleSignature $installer 'installer'
Write-Output 'Windows Authenticode verified the pinned Google LLC installer. The installer will be treated as archive data.'
Expand-Archive -LiteralPath $toolArchive -DestinationPath $toolRoot
$extractor = Join-Path $toolRoot 'innoextract.exe'
if (-not [IO.File]::Exists($extractor)) { throw 'The pinned archive reader was missing its executable.' }
$options = @('--no-extract-unknown', '--no-gog-galaxy', '--exclude-temp', '--collisions=error', '--silent', '--color=0', '--progress=0')
$dataVersion = (Invoke-InertExtractor 'data-version' @('--data-version', '--silent', '--color=0', $installer)).Trim()
if ($dataVersion -cnotmatch '^6\.4\.0\.1(?: \(unicode\))?$') { throw 'The installer data version did not match the verified Inno Setup metadata.' }

$identityRoot = 'app'
$listedDirs = $null
$files = Read-VerifiedProgramListing '{app}' $identityRoot -Directories ([ref] $listedDirs)

$artifactPaths = @($files.Keys | Where-Object {
        $_ -match '(?:Antigravity[^\\]*\.exe|\\product\.json|\\app\.asar|\.(?:7z|zip|msi|nupkg))$'
    } | Sort-Object | Select-Object -First 12 | ForEach-Object {
        if ($_.Length -gt 180) { $_.Substring(0, 100) + '...' + $_.Substring($_.Length - 72) } else { $_ }
    })
$layout = [ordered] @{
    listedProgramFiles = $files.Count
    candidateArtifacts = $artifactPaths
    rootExecutables = @($files.Keys | Where-Object { $_ -match '^app\\[^\\]+\.exe$' } | Sort-Object | Select-Object -First 6)
} | ConvertTo-Json -Compress
Write-Output "Public installer layout $layout"

$main = @($files.Keys | Where-Object { $_ -match '^app\\(?:[^\\]+\\){0,4}Antigravity(?:[ _-]?IDE)?\.exe$' })
$product = @($files.Keys | Where-Object { $_ -match '^app\\(?:[^\\]+\\){0,4}resources\\app\\product\.json$' })
if ($main.Count -eq 0 -and $product.Count -eq 0) {
    $identityRoot = 'code$GetDestDir'
    $files = Read-VerifiedProgramListing '{code:GetDestDir}' $identityRoot -AllowEmpty -Directories ([ref] $listedDirs)
    Write-LayoutEntries 'literalCodeDestination' $files
    $main = @($files.Keys | Where-Object { $_ -ceq 'code$GetDestDir\Antigravity IDE.exe' -and $files[$_] -eq 210848768 })
    $product = @($files.Keys | Where-Object { $_ -match '^code\$GetDestDir\\(?:[^\\]+\\){0,4}resources\\app\\product\.json$' })
}
if ($main.Count -ne 1 -or $product.Count -ne 1 -or $files[$product[0]] -gt 1MB) {
    throw ('No unique expected main executable and product manifest. Main candidates: {0}; manifest candidates: {1}.' -f $main.Count, $product.Count)
}
$programRoot = [IO.Path]::GetDirectoryName($main[0]) + '\'
if (-not $product[0].StartsWith($programRoot, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'The launcher and product manifest did not share the same verified program root.'
}
$identityFiles = @($main[0], $product[0])
$package = $product[0].Substring(0, $product[0].Length - 'product.json'.Length) + 'package.json'
if ($files.ContainsKey($package) -and $files[$package] -le 1MB) { $identityFiles += $package }
$runtimeVersion = $identityRoot + '\version'
if ($files.ContainsKey($runtimeVersion) -and $files[$runtimeVersion] -le 1024) { $identityFiles += $runtimeVersion }
[void] [IO.Directory]::CreateDirectory($outputRoot)
$extractArguments = $options + @('--extract', '--test', '--output-dir', $outputRoot)
$fullExtraction = $VerifyFullExtraction -or $ProbeRuntime
if ($fullExtraction) {
    if ($identityRoot -cne 'code$GetDestDir' -or $files.Count -ne 40591) { throw 'The full payload did not match the observed pinned archive layout.' }
    Assert-ExtractorPathBudget $outputRoot $files $listedDirs
    $extractArguments += @('--include', ('\' + $identityRoot))
    [void] (Invoke-InertExtractor 'verified-full-extraction' ($extractArguments + @($installer)))
    Assert-OwnedExtract $outputRoot ([string[]] $files.Keys) $files $listedDirs
}
else {
    foreach ($name in $identityFiles) { $extractArguments += @('--include', ('\' + $name)) }
    [void] (Invoke-InertExtractor 'selected-extraction' ($extractArguments + @($installer)))
    Assert-OwnedExtract $outputRoot $identityFiles $files @()
}

$program = Join-Path $outputRoot $main[0]
Assert-X64Program $program
if (-not $fullExtraction) { Assert-GoogleSignature $program 'extracted main program' -ReportIdentity }
else {
    $launcherSignature = Get-AuthenticodeSignature -LiteralPath $program
    if ($launcherSignature.Status -ne 'NotSigned' -or $null -ne $launcherSignature.SignerCertificate -or
        (Get-FileHash -LiteralPath $program -Algorithm SHA256).Hash -cne $launcherHash) {
        throw 'The launcher did not match the exact unsigned bytes from the verified Google outer installer.'
    }
}
$manifest = [IO.File]::ReadAllText((Join-Path $outputRoot $product[0])) | ConvertFrom-Json
$productNames = @('nameLong', 'nameShort' | ForEach-Object {
        $property = $manifest.PSObject.Properties[$_]
        if ($null -ne $property) { $property.Value }
    })
$fileVersion = [Diagnostics.FileVersionInfo]::GetVersionInfo($program)
$publicIdentity = [ordered] @{
    productNames = @($productNames | Where-Object { $_ -is [string] -and $_ -cmatch '^[A-Za-z0-9 ._-]{1,40}$' })
    productVersion = @($fileVersion.ProductVersion | Where-Object { $_ -cmatch '^[A-Za-z0-9. +_-]{1,40}$' })
    fileVersion = @($fileVersion.FileVersion | Where-Object { $_ -cmatch '^[A-Za-z0-9. +_-]{1,40}$' })
} | ConvertTo-Json -Compress
Write-Output "Signed main executable identity $publicIdentity"
if ($productNames -cnotcontains 'Antigravity IDE') { throw 'The extracted product manifest did not identify Antigravity IDE.' }
if ($fileVersion.ProductVersion -cnotmatch '^2\.9\.0(?:[.\-+ ].*)?$' -and $fileVersion.FileVersion -cnotmatch '^2\.9\.0(?:[.\-+ ].*)?$') {
    throw 'The signed main executable version metadata did not match the pinned release.'
}
$electron = $null
if ($identityFiles -contains $runtimeVersion) {
    $electron = [IO.File]::ReadAllText((Join-Path $outputRoot $runtimeVersion)).Trim()
    if ($electron -cnotmatch '^[0-9]+\.[0-9]+\.[0-9]+(?:[-+][a-zA-Z0-9.\-]+)?$') { throw 'The optional runtime-version file was invalid.' }
}
$workbenchVersion = $null
if ($identityFiles -contains $package) {
    $packageInfo = [IO.File]::ReadAllText((Join-Path $outputRoot $package)) | ConvertFrom-Json
    $versionProperty = $packageInfo.PSObject.Properties['version']
    if ($null -ne $versionProperty -and $versionProperty.Value -cmatch '^[0-9]+\.[0-9]+\.[0-9]+(?:[-+][a-zA-Z0-9.\-]+)?$') {
        $workbenchVersion = $versionProperty.Value
    }
}

[ordered] @{
    scope = $(if ($fullExtraction) { 'verifiedFullExtraction' } else { 'signedReadOnlyExtraction' })
    product = 'Antigravity IDE'
    release = '2.9.0'
    architecture = 'x64'
    installerData = $dataVersion
    identityLayout = $identityRoot
    listedProgramFiles = $files.Count
    extractedIdentityFiles = $identityFiles.Count
    extractedFiles = $(if ($fullExtraction) { $files.Count } else { $identityFiles.Count })
    signedInstaller = $true
    signedMainProgram = -not $fullExtraction
    launcherSha256 = (Get-FileHash -LiteralPath $program -Algorithm SHA256).Hash
    runtimeVersionFile = $electron
    workbenchPackageVersion = $workbenchVersion
    runtimeExecuted = $false
} | ConvertTo-Json -Compress

if ($ProbeRuntime) {
    . (Join-Path $PSScriptRoot 'Invoke-AntigravityFixtureRuntime.ps1')
    Invoke-AntigravityFixtureRuntime $program $outputRoot ([string[]] $files.Keys)
}
