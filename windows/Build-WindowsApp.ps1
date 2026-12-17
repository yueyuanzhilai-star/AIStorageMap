#requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory = $true)] [ValidateNotNullOrEmpty()] [string] $OutputDirectory)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($PSVersionTable.PSEdition -ne 'Desktop' -or [Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    throw 'Build this app in Windows PowerShell 5.1.'
}

$compiler = Join-Path ([Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()) 'csc.exe'
if (-not [IO.File]::Exists($compiler)) {
    throw 'The Windows .NET Framework C# compiler was not found.'
}

$provider = $null
$drive = $null
$directory = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath(
    $OutputDirectory, [ref] $provider, [ref] $drive
)
if ($provider.Name -ne 'FileSystem') {
    throw 'Choose a filesystem directory for the Windows application.'
}

$name = 'AI Storage Map.exe'
$destination = Join-Path $directory $name
if ([IO.File]::Exists($destination) -or [IO.Directory]::Exists($destination)) {
    throw "An item named $name already exists in the output directory. Choose an empty destination."
}

$staging = Join-Path $directory ('.storage-map-build-' + [Guid]::NewGuid().ToString('N'))
[void] [IO.Directory]::CreateDirectory($staging)
try {
    $staged = Join-Path $staging $name
    $compilerArguments = @(
        '/nologo', '/target:winexe', '/platform:anycpu', '/optimize+', '/codepage:65001',
        '/main:StorageMap.Windows.WindowsApp', "/out:$staged",
        '/reference:System.dll', '/reference:System.Core.dll',
        '/reference:System.Drawing.dll', '/reference:System.Windows.Forms.dll'
    )
    $compilerArguments += @('StorageInventory.cs', 'WindowsCleanupTransfer.cs', 'WindowsCleanupPractice.cs',
        'WindowsLiveCleanupTransfer.cs', 'WindowsLiveCleanup.cs', 'InventoryWindow.cs',
        'WindowsCleanupPracticeWindow.cs', 'WindowsLiveCleanupWindow.cs') | ForEach-Object { Join-Path $PSScriptRoot $_ }
    & $compiler @compilerArguments
    if ($LASTEXITCODE -ne 0 -or -not [IO.File]::Exists($staged)) {
        throw "Windows application compilation failed with exit code $LASTEXITCODE."
    }

    # Moving with no overwrite also protects an output added during compilation.
    [IO.File]::Move($staged, $destination)
}
finally {
    [IO.Directory]::Delete($staging, $true)
}

Write-Output $destination
