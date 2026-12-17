# Dot-sourced only after the pinned Google outer installer and exact launcher have been verified.
. (Join-Path $PSScriptRoot 'AntigravityFixtureCrashEvents.ps1')

function Set-FixtureAccess([string] $Path, $Identity, $Rights, [bool] $Inherit) {
    $flags = [Security.AccessControl.InheritanceFlags]::None
    if ($Inherit) { $flags = [Security.AccessControl.InheritanceFlags] 'ContainerInherit, ObjectInherit' }
    $directoryAcl = Get-Acl -LiteralPath $Path
    $rule = [Security.AccessControl.FileSystemAccessRule]::new($Identity, $Rights, $flags,
        [Security.AccessControl.PropagationFlags]::None, [Security.AccessControl.AccessControlType]::Allow)
    $directoryAcl.SetAccessRule($rule)
    Set-Acl -LiteralPath $Path -AclObject $directoryAcl
}

function Assert-WorkbenchFirewall([string] $Group, [string[]] $Programs) {
    $profiles = @(Get-NetConnectionProfile)
    if ($profiles.Count -eq 0) { throw 'The active Windows firewall profiles were not identifiable.' }
    foreach ($network in $profiles) {
        $category = [string] $network.NetworkCategory
        if ($category -eq 'DomainAuthenticated') { $category = 'Domain' }
        if ([string] (Get-NetFirewallProfile -PolicyStore ActiveStore -Name $category).Enabled -ne 'True') {
            throw 'An active network profile was missing its firewall protection.'
        }
    }
    $remaining = [Collections.Generic.HashSet[string]]::new([string[]] $Programs, [StringComparer]::OrdinalIgnoreCase)
    $rules = @(Get-NetFirewallRule -Group $Group -PolicyStore ActiveStore)
    foreach ($rule in $rules) {
        $filter = @($rule | Get-NetFirewallApplicationFilter)
        if ($rule.Action -ne 'Block' -or $rule.Direction -ne 'Outbound' -or [string] $rule.Enabled -ne 'True' -or
            [string] $rule.Profile -ne 'Any' -or $filter.Count -ne 1 -or
            -not $remaining.Remove([Environment]::ExpandEnvironmentVariables($filter[0].Program))) {
            throw 'A workbench executable lacked its exact outbound firewall protection.'
        }
    }
    if ($remaining.Count -ne 0) { throw 'The complete workbench executable set was not blocked from outbound traffic.' }
}

function Assert-PhysicalFixturePath([string] $FixtureRoot, [string] $Path) {
    if (-not $Path.StartsWith($FixtureRoot + '\', [StringComparison]::OrdinalIgnoreCase)) {
        throw 'The generated cache was outside the isolated fixture.'
    }
    $current = $FixtureRoot
    foreach ($part in $Path.Substring($FixtureRoot.Length + 1).Split('\')) {
        $current = Join-Path $current $part
        $attributes = [IO.File]::GetAttributes($current)
        $unavailable = [int] ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Offline -bor
            [IO.FileAttributes]::Device) -bor 0x00040000 -bor 0x00400000
        if (([int] $attributes -band $unavailable) -ne 0) { throw 'The generated cache involved a link or nonlocal file.' }
    }
}

function Test-FixtureSimpleJsFile([string] $File) {
    $inputFile = [IO.File]::Open($File, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        if ($inputFile.Length -lt 4096 -or $inputFile.Length -gt 64MB) { return $false }
        if (-not [StorageMap.Windows.AntigravityFixtureContainer]::IsSingleLink($inputFile.SafeFileHandle)) { return $false }
        $reader = [IO.BinaryReader]::new($inputFile)
        return $reader.ReadUInt64() -eq [UInt64]::Parse('FCFB6D1BA7725C30', [Globalization.NumberStyles]::HexNumber)
    }
    finally { $inputFile.Dispose() }
}

function Get-FixtureStartupSignals([string] $Scratch) {
    $selected = @((Join-Path $Scratch 'electron_debug.log'))
    $logRoot = Join-Path $Scratch 'profile\logs'
    $skipped = 0
    if ([IO.Directory]::Exists($logRoot)) {
        try {
            Assert-PhysicalFixturePath $Scratch $logRoot
            $rounds = @([IO.Directory]::EnumerateDirectories($logRoot) | Select-Object -First 4)
            foreach ($round in $rounds) {
                if ([IO.Path]::GetFileName($round) -cmatch '^20[0-9]{6}T[0-9]{6}$') {
                    $selected += Join-Path $round 'main.log'
                }
            }
        }
        catch { $skipped++ }
    }

    $patterns = [ordered] @{
        accessDenied = '\b(?:EACCES|EPERM|STATUS_ACCESS_DENIED|ERROR_ACCESS_DENIED|0xc0000022)\b|access is denied|permission denied'
        sandboxFailure = '(?:sandbox|appcontainer).{0,100}(?:failed|fatal|denied|error)|(?:failed|fatal|denied|error).{0,100}(?:sandbox|appcontainer)'
        moduleLoadFailure = 'cannot find module|ERR_MODULE_NOT_FOUND|STATUS_DLL_NOT_FOUND|0xc0000135|unable to load.{0,100}(?:library|dll)'
        profileFailure = '(?:user.data|profile|temporary directory).{0,100}(?:failed|denied|unwritable)|(?:failed|denied|unwritable).{0,100}(?:user.data|profile|temporary directory)'
        startupException = '\b(?:uncaught exception|unhandled rejection|unhandled exception|fatal error)\b'
    }
    $matchesFound = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $logsRead = 0
    foreach ($file in $selected) {
        if (-not [IO.File]::Exists($file)) { continue }
        try {
            Assert-PhysicalFixturePath $Scratch $file
            $stream = [IO.File]::Open($file, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
            try {
                if (-not [StorageMap.Windows.AntigravityFixtureContainer]::IsSingleLink($stream.SafeFileHandle)) {
                    $skipped++
                    continue
                }
                $reader = [IO.BinaryReader]::new($stream)
                $snippet = [Text.Encoding]::UTF8.GetString($reader.ReadBytes(65536))
                $logsRead++
                foreach ($name in $patterns.Keys) {
                    if ($snippet -match $patterns[$name]) { [void] $matchesFound.Add($name) }
                }
            }
            finally { $stream.Dispose() }
        }
        catch { $skipped++ }
    }
    return [ordered] @{ logsRead = $logsRead; skipped = $skipped; signals = @($matchesFound | Sort-Object) }
}

function Invoke-WorkbenchRound($Container, [string] $Executable, [string[]] $Programs, [string] $Arguments,
    [string] $Scratch, [string] $EnvironmentBlock, [string] $FirewallGroup) {
    Assert-WorkbenchFirewall $FirewallGroup $Programs
    if ((Get-FileHash -LiteralPath $Executable -Algorithm SHA256).Hash -cne $launcherHash) {
        throw 'The launcher changed after its verified extraction.'
    }
    $launchStartedUtc = [DateTime]::UtcNow
    $running = $Container.Launch($Executable, $Arguments, $Scratch, $EnvironmentBlock, $Programs)
    $targetPid = [uint32] $running.Id
    Write-Output 'The exact workbench resumed after its suspended zero-capability AppContainer token was verified.'
    $earlyExitCode = $null
    $exitObservedUtc = $null
    try {
        $deadline = [DateTime]::UtcNow.AddSeconds(37)
        do {
            Start-Sleep -Milliseconds 850
            if ($running.LauncherExited) {
                $exitObservedUtc = [DateTime]::UtcNow
                $earlyExitCode = $running.ExitCode
                break
            }
            $running.VerifyProcesses()
        } while ([DateTime]::UtcNow -lt $deadline)
        if ($null -eq $earlyExitCode) {
            $appProcess = Get-Process -Id $running.Id -ErrorAction SilentlyContinue
            if ($null -ne $appProcess -and -not $appProcess.HasExited -and $appProcess.CloseMainWindow()) {
                [void] $appProcess.WaitForExit(3500)
            }
        }
    }
    finally { $running.Dispose() }
    if ($null -ne $earlyExitCode) {
        $startup = Get-FixtureStartupSignals $Scratch
        $startup['nativeExitCode'] = '0x{0:X8}' -f $earlyExitCode
        if ($StartupFileDiagnostics) {
            $startup['windowsFaultEvent'] = Get-FixtureCrashEventEvidence $targetPid $Executable $launchStartedUtc $exitObservedUtc $earlyExitCode
        }
        Write-Output ('Isolated workbench startup evidence ' + ($startup | ConvertTo-Json -Compress))
        throw 'The exact launcher exited before the isolated startup interval completed.'
    }
}

function Invoke-AntigravityFixtureRuntime([string] $Executable, [string] $OutputRoot, [string[]] $PayloadFiles) {
    if (-not $ProbeRuntime -or $env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {
        throw 'Workbench launch requires the explicitly selected disposable runtime probe.'
    }
    foreach ($previousProfile in @(
            (Join-Path $env:APPDATA 'Antigravity IDE'), (Join-Path $env:APPDATA 'Antigravity'),
            (Join-Path $env:LOCALAPPDATA 'Antigravity IDE'), (Join-Path $env:LOCALAPPDATA 'Antigravity'),
            (Join-Path $env:USERPROFILE '.antigravity'), (Join-Path $env:USERPROFILE '.gemini\antigravity'))) {
        if ([IO.Directory]::Exists($previousProfile) -or [IO.File]::Exists($previousProfile)) {
            throw 'The hosted runner unexpectedly contains an existing Antigravity state.'
        }
    }
    $programs = @($PayloadFiles | Where-Object { $_ -match '\.(exe|com|scr)$' } | ForEach-Object { Join-Path $OutputRoot $_ })
    if ($programs.Count -eq 0 -or $programs.Count -gt 128 -or $programs -notcontains $Executable) {
        throw 'The executable payload did not fit the bounded firewall allowlist.'
    }
    Add-Type -Path (Join-Path $PSScriptRoot 'AntigravityFixtureContainer.cs')
    # Share the exact cache signatures and bounded metadata scanner used by the Claude probe.
    $tokens = $parseErrors = $null
    $trustedSource = Join-Path $PSScriptRoot 'Test-ClaudeWindowsRuleEvidence.ps1'
    $tree = [Management.Automation.Language.Parser]::ParseFile($trustedSource, [ref] $tokens, [ref] $parseErrors)
    $embedded = $tree.Find({ param($node)
            $node -is [Management.Automation.Language.StringConstantExpressionAst] -and $node.Value.Contains('public sealed class ShaderCacheEvidence')
        }, $true)
    if ($parseErrors.Count -ne 0 -or $null -eq $embedded) { throw 'The shared fixture cache verifier could not be read.' }
    Add-Type -Language CSharp -TypeDefinition $embedded.Value

    $scratch = Join-Path $root 'runtime-fixture'
    foreach ($directory in @($scratch, (Join-Path $scratch 'profile'), (Join-Path $scratch 'extensions'),
            (Join-Path $scratch 'project'), (Join-Path $scratch 'hold'), (Join-Path $scratch 'roaming'),
            (Join-Path $scratch 'local'), (Join-Path $scratch 'temp'))) {
        [void] [IO.Directory]::CreateDirectory($directory)
    }
    $profile = Join-Path $scratch 'profile'
    $fixture = Join-Path $scratch 'project'
    $arguments = '--disable-extensions --disable-telemetry --skip-welcome --skip-release-notes --new-window ' +
        '--user-data-dir="' + $profile + '" --extensions-dir="' + (Join-Path $scratch 'extensions') + '" "' + $fixture + '"'
    if ($StartupFileDiagnostics) {
        $arguments += ' --enable-logging=file --log-file="' + (Join-Path $scratch 'electron_debug.log') + '"'
    }
    # Build a new environment block. No inherited Electron, Node, preload, auth or proxy settings reach the app.
    $environment = @{
        SystemRoot = $env:SystemRoot
        windir = $env:windir
        SystemDrive = $env:SystemDrive
        ComSpec = $env:ComSpec
        APPDATA = (Join-Path $scratch 'roaming')
        LOCALAPPDATA = (Join-Path $scratch 'local')
        TEMP = (Join-Path $scratch 'temp')
        TMP = (Join-Path $scratch 'temp')
    }
    $environmentBlock = (($environment.Keys | Sort-Object | ForEach-Object { $_ + '=' + $environment[$_] }) -join "`0") + "`0"
    $name = 'StorageMapAntigravity' + [Guid]::NewGuid().ToString('N')
    $container = [StorageMap.Windows.AntigravityFixtureContainer]::new($name)
    try {
        $sid = [Security.Principal.SecurityIdentifier]::new($container.Sid)
        Set-FixtureAccess $root $sid ([Security.AccessControl.FileSystemRights] 'Traverse, ReadAttributes') $false
        Set-FixtureAccess $OutputRoot $sid ([Security.AccessControl.FileSystemRights]::ReadAndExecute) $true
        Set-FixtureAccess $scratch $sid ([Security.AccessControl.FileSystemRights]::Modify) $true
        & (Join-Path $env:SystemRoot 'System32\icacls.exe') $scratch '/setintegritylevel' '(OI)(CI)L' '/Q' | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'Could not configure the disposable scratch directory integrity label.' }
        $index = 0
        foreach ($executablePath in $programs) {
            $ruleName = $name + '-' + $index
            New-NetFirewallRule -Name $ruleName -DisplayName $ruleName -Group $name -Program $executablePath `
                -Direction Outbound -Action Block -Profile Any -Enabled True | Out-Null
            $index++
        }
        Write-Output ('Prepared {0} firewall-covered workbench executables and a fresh zero-capability AppContainer.' -f $programs.Count)
        Invoke-WorkbenchRound $container $Executable $programs $arguments $scratch $environmentBlock $name

        $kinds = [string[]] @('ExplicitFreshProfile')
        $roots = [string[]] @($profile)
        $js = [StorageMap.RuleEvidence.FreshProfileDiscovery]::Search($kinds, $roots, $false)
        $gpu = [StorageMap.RuleEvidence.FreshProfileDiscovery]::Search($kinds, $roots, $true)
        Write-Output ('Isolated vendor cache discovery JS={0}, JS candidates={1}, GPU={2}, GPU directories={3}.' -f
            $js.Status, $js.CandidateEntries, $gpu.Status, $gpu.Markers)

        if ($js.Status -eq 'one') {
            Assert-PhysicalFixturePath $scratch $js.MatchedPath
            $file = Get-ChildItem -LiteralPath $js.MatchedPath -File | Where-Object { $_.Name -cmatch '^[a-f0-9]{16}_0$' } |
                Sort-Object Length -Descending | Select-Object -First 1
            if ($null -ne $file) {
                Assert-PhysicalFixturePath $scratch $file.FullName
                if (Test-FixtureSimpleJsFile $file.FullName) {
                    $held = Join-Path $scratch 'hold\js-entry'
                    $digest = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
                    [IO.File]::Move($file.FullName, $held)
                    Invoke-WorkbenchRound $container $Executable $programs $arguments $scratch $environmentBlock $name
                    Assert-PhysicalFixturePath $scratch $file.FullName
                    if (-not (Test-FixtureSimpleJsFile $file.FullName) -or (Get-FileHash -LiteralPath $held -Algorithm SHA256).Hash -cne $digest) {
                        throw 'The isolated workbench did not regenerate its verified JS entry or its held copy changed.'
                    }
                    Write-Output 'Antigravity IDE regenerated the same isolated verified JavaScript cache leaf.'
                    return
                }
            }
        }
        if ($gpu.Status -eq 'one') {
            Assert-PhysicalFixturePath $scratch $gpu.MatchedPath
            $original = [StorageMap.RuleEvidence.ShaderCacheEvidence]::Capture($gpu.MatchedPath)
            Write-Output ('Isolated vendor GPU shape={0}, files={1}, index entries={2}.' -f $original.Status, $original.Files, $original.IndexEntries)
            if ($original.Status -eq 'verified') {
                $held = Join-Path $scratch 'hold\GPUCache'
                [IO.Directory]::Move($gpu.MatchedPath, $held)
                Invoke-WorkbenchRound $container $Executable $programs $arguments $scratch $environmentBlock $name
                Assert-PhysicalFixturePath $scratch $gpu.MatchedPath
                $rebuilt = [StorageMap.RuleEvidence.ShaderCacheEvidence]::Capture($gpu.MatchedPath)
                $retained = [StorageMap.RuleEvidence.ShaderCacheEvidence]::Capture($held)
                if ($rebuilt.Status -ne 'verified' -or -not $original.HasSameFiles($retained)) {
                    throw 'The isolated workbench did not rebuild its verified GPU cache or its held copy changed.'
                }
                Write-Output 'Antigravity IDE rebuilt its complete isolated verified GPU shader cache.'
                return
            }
        }
        throw 'The isolated vendor process did not produce an eligible cache for a rebuild test.'
    }
    finally {
        $container.Dispose()
        Get-NetFirewallRule -Group $name -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    }
}
