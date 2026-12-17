#requires -Version 5.1
[CmdletBinding()]
param([switch] $VerifyOnly)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($PSVersionTable.PSEdition -ne 'Desktop' -or [Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    throw 'Run this app in Windows PowerShell 5.1.'
}
if (-not $VerifyOnly -and [Threading.Thread]::CurrentThread.GetApartmentState() -ne [Threading.ApartmentState]::STA) {
    throw 'Start Windows PowerShell with -STA.'
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$sources = foreach ($fileName in @('StorageInventory.cs', 'WindowsCleanupTransfer.cs', 'WindowsCleanupPractice.cs',
    'WindowsLiveCleanupTransfer.cs', 'WindowsLiveCleanup.cs', 'InventoryWindow.cs',
    'WindowsCleanupPracticeWindow.cs', 'WindowsLiveCleanupWindow.cs')) {
    Join-Path $PSScriptRoot $fileName
}
$compilerOptions = New-Object System.CodeDom.Compiler.CompilerParameters
$compilerOptions.CompilerOptions = '/codepage:65001'
$compilerOptions.ReferencedAssemblies.AddRange([string[]] @(
    'System.dll', 'System.Core.dll', 'System.Drawing.dll', 'System.Windows.Forms.dll'
))
Add-Type -LiteralPath $sources -CompilerParameters $compilerOptions
if ($VerifyOnly) {
    Write-Output 'Windows application sources compiled.'
    return
}
[StorageMap.Windows.WindowsApp]::Run()
