# Read-only diagnostics for the disposable workbench fixture. Never return event content.
function Read-FixtureEventXml([string] $Xml) {
    if ([string]::IsNullOrEmpty($Xml) -or $Xml.Length -gt 65536) { throw 'Unsupported event document.' }
    $settings = [Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing = [Xml.DtdProcessing]::Prohibit
    $settings.XmlResolver = $null
    $inputText = [IO.StringReader]::new($Xml)
    $reader = [Xml.XmlReader]::Create($inputText, $settings)
    try {
        $eventDocument = [Xml.XmlDocument]::new()
        $eventDocument.XmlResolver = $null
        $eventDocument.Load($reader)
    }
    finally {
        $reader.Dispose()
        $inputText.Dispose()
    }
    $namespace = [Xml.XmlNamespaceManager]::new($eventDocument.NameTable)
    $namespace.AddNamespace('e', 'http://schemas.microsoft.com/win/2004/08/events/event')
    $provider = $eventDocument.SelectSingleNode('/e:Event/e:System/e:Provider/@Name', $namespace)
    $eventId = $eventDocument.SelectSingleNode('/e:Event/e:System/e:EventID', $namespace)
    $timestamp = $eventDocument.SelectSingleNode('/e:Event/e:System/e:TimeCreated/@SystemTime', $namespace)
    $instant = [DateTimeOffset]::MinValue
    if ($null -eq $provider -or $null -eq $eventId -or $null -eq $timestamp -or
        -not [DateTimeOffset]::TryParse($timestamp.Value, [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::AssumeUniversal, [ref] $instant)) {
        throw 'Unsupported event system fields.'
    }
    $fields = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    foreach ($field in $eventDocument.SelectNodes('/e:Event/e:EventData/e:Data[@Name]', $namespace)) {
        $name = $field.GetAttribute('Name')
        if ([string]::IsNullOrEmpty($name) -or $fields.ContainsKey($name)) { throw 'Invalid or repeated event field.' }
        $fields.Add($name, $field.InnerText)
    }
    return [pscustomobject] @{ provider = $provider.Value; id = $eventId.InnerText; utc = $instant.UtcDateTime; fields = $fields }
}

function Get-FixtureModuleCategory([string] $Name, [string] $ModulePath, [string] $Executable, [string] $WindowsDirectory) {
    $separator = $Executable.LastIndexOf('\')
    if ($separator -lt 3 -or [string]::IsNullOrEmpty($Name) -or [string]::IsNullOrWhiteSpace($ModulePath)) { return }
    if ($Name -ieq $Executable.Substring($separator + 1) -and $ModulePath -ieq $Executable) { return 'workbenchImage' }

    $systemModules = @{
        'ntdll.dll' = 'windowsNativeRuntime'
        'kernel32.dll' = 'windowsWin32Runtime'
        'kernelbase.dll' = 'windowsWin32Runtime'
        'ucrtbase.dll' = 'windowsCRuntime'
        'd3d11.dll' = 'windowsGraphics'
        'dxgi.dll' = 'windowsGraphics'
        'dwrite.dll' = 'windowsGraphics'
    }
    if ($systemModules.ContainsKey($Name) -and $ModulePath -ieq ($WindowsDirectory.TrimEnd('\') + '\System32\' + $Name)) {
        return $systemModules[$Name]
    }
    $bundledModules = @{
        'chrome_elf.dll' = 'bundledChromiumStartup'
        'dxcompiler.dll' = 'bundledGraphics'
        'libegl.dll' = 'bundledGraphics'
        'libglesv2.dll' = 'bundledGraphics'
    }
    if ($bundledModules.ContainsKey($Name) -and $ModulePath -ieq ($Executable.Substring(0, $separator + 1) + $Name)) {
        return $bundledModules[$Name]
    }
}

function Resolve-FixtureCrashEvent([string[]] $ApplicationEvents, [string[]] $WerEvents, [uint32] $TargetPid,
    [string] $Executable, [DateTime] $StartUtc, [DateTime] $EndUtc, [uint32] $NativeExitCode, [string] $WindowsDirectory) {
    if ($ApplicationEvents.Count -gt 8 -or $WerEvents.Count -gt 8 -or $EndUtc -lt $StartUtc -or
        ($EndUtc - $StartUtc).TotalSeconds -gt 50) { return @{ status = 'limited' } }
    try {
        $faults = @($ApplicationEvents | ForEach-Object { Read-FixtureEventXml $_ } | Where-Object {
                if ($_.provider -cne 'Application Error' -or $_.id -cne '1000' -or $_.utc -lt $StartUtc -or $_.utc -gt $EndUtc -or
                    $_.fields['AppPath'] -ine $Executable) { return $false }
                $value = $_.fields['ProcessId']
                [uint32] $observed = 0
                if ($value -cmatch '^0[xX]([0-9a-fA-F]{1,8})$') { $observed = [Convert]::ToUInt32($Matches[1], 16) }
                elseif ($value -cmatch '^[0-9]{1,10}$' -and -not [uint32]::TryParse($value, [ref] $observed)) { return $false }
                return ($observed -ne 0 -and $observed -eq $TargetPid)
            })
        if ($faults.Count -eq 0) { return @{ status = 'missing' } }
        if ($faults.Count -ne 1) { return @{ status = 'ambiguous' } }
        $fault = $faults[0].fields
        $exceptionCode = $fault['ExceptionCode']
        if ($exceptionCode -cnotmatch '^(?:0[xX])?([0-9a-fA-F]{8})$') { return @{ status = 'unclassified' } }
        $hex = $Matches[1].ToUpperInvariant()
        if ([Convert]::ToUInt32($hex, 16) -ne $NativeExitCode) { return @{ status = 'ambiguous' } }
        $exceptions = @{
            '80000003' = 'breakpoint'
            'C0000005' = 'accessViolation'
            'C0000022' = 'accessDenied'
            'C0000135' = 'dependencyMissing'
            'C0000142' = 'dependencyInitialization'
            'C0000409' = 'fastFail'
            'C000001D' = 'illegalInstruction'
            'C0000374' = 'heapCorruption'
        }
        $module = Get-FixtureModuleCategory $fault['ModuleName'] $fault['ModulePath'] $Executable $WindowsDirectory
        if (-not $exceptions.ContainsKey($hex) -or -not $module) { return @{ status = 'unclassified' } }

        $linked = @()
        $reportId = [Guid]::Empty
        if ([Guid]::TryParse($fault['IntegratorReportId'], [ref] $reportId) -and $reportId -ne [Guid]::Empty) {
            $linked = @($WerEvents | ForEach-Object { Read-FixtureEventXml $_ } | Where-Object {
                    $werId = [Guid]::Empty
                    $_.provider -ceq 'Windows Error Reporting' -and $_.id -ceq '1001' -and $_.utc -ge $StartUtc -and $_.utc -le $EndUtc -and
                    [Guid]::TryParse($_.fields['ReportId'], [ref] $werId) -and $werId -eq $reportId
                })
        }
        if ($linked.Count -gt 1 -or ($linked.Count -eq 1 -and $linked[0].fields['EventName'] -cne 'APPCRASH')) {
            return @{ status = 'ambiguous' }
        }
        return [ordered] @{ status = 'matched'; exceptionCategory = $exceptions[$hex]; moduleCategory = $module; werLinked = $linked.Count -eq 1 }
    }
    catch { return @{ status = 'unavailable' } }
}

function Read-BoundedFixtureEvents([string] $Provider, [int] $Id, [DateTime] $StartUtc, [DateTime] $EndUtc) {
    try {
        Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = $Provider; Id = $Id; StartTime = $StartUtc; EndTime = $EndUtc } `
            -MaxEvents 9 -ErrorAction Stop | ForEach-Object { $_.ToXml() }
    }
    catch {
        if ($_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound,*') { throw }
    }
}

function Get-FixtureCrashEventEvidence([uint32] $TargetPid, [string] $Executable, [DateTime] $StartUtc,
    [DateTime] $ExitObservedUtc, [uint32] $NativeExitCode) {
    $end = $ExitObservedUtc.AddSeconds(2)
    $remainder = $end - [DateTime]::UtcNow
    if ($remainder.TotalMilliseconds -gt 0) { Start-Sleep -Milliseconds ([int] [Math]::Min(2000, $remainder.TotalMilliseconds)) }
    try {
        $application = @(Read-BoundedFixtureEvents 'Application Error' 1000 $StartUtc $end)
        $wer = @(Read-BoundedFixtureEvents 'Windows Error Reporting' 1001 $StartUtc $end)
        return Resolve-FixtureCrashEvent $application $wer $TargetPid $Executable $StartUtc $end $NativeExitCode $env:SystemRoot
    }
    catch { return @{ status = 'unavailable' } }
}
