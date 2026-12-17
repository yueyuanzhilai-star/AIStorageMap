# Loaded only by the opt-in signed MSIX probe, after verifying package registration.

function Get-ClaudeFixturePrograms {
    $fixedRoot = Join-Path $package.InstallLocation 'app'
    Assert-RealDirectory $fixedRoot
    $archive = [IO.Compression.ZipFile]::OpenRead($packageFile)
    try {
        $paths = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($item in $archive.Entries) {
            $name = $item.FullName.Replace('\', '/')
            if (-not $name.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase)) { continue }
            if ($paths.Count -ge 64 -or $name -cnotmatch '\Aapp/(?:[a-zA-Z0-9_. -]{1,80}/){0,6}[a-zA-Z0-9_. -]{1,80}\.exe\z' -or
                @($name.Split('/') | Where-Object { $_ -match '\A\.{1,2}\z|[. ]\z' }).Count -ne 0 -or -not $paths.Add($name)) {
                throw 'The package has an unexpected executable layout.'
            }
            $path = Join-Path $package.InstallLocation ($name.Replace('/', '\'))
            Assert-RealDirectory ([IO.Path]::GetDirectoryName($path))
            $attributes = [IO.File]::GetAttributes($path)
            if (($attributes -band ([IO.FileAttributes]::Directory -bor [IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Offline)) -ne 0) {
                throw 'A packaged executable is not an ordinary file.'
            }
            $path
        }
        if (-not $paths.Contains('app/Claude.exe')) { throw 'The registered executable was missing from the signed package.' }
    }
    finally { $archive.Dispose() }
}

function Add-ClaudeFixtureOutboundRules([string] $Prefix, [Collections.Generic.List[string]] $CreatedRules) {
    $number = 0
    foreach ($program in @(Get-ClaudeFixturePrograms)) {
        $name = $Prefix + '-' + $number
        $number++
        $CreatedRules.Add($name)
        New-NetFirewallRule -Name $name -DisplayName $name -Program $program -Direction Outbound -Action Block -Profile Any -Enabled True | Out-Null
        @{ Name = $name; Program = $program }
    }
}

function Get-ClaudeLoopbackDocument([int] $Port) {
    $request = [Net.HttpWebRequest]::Create("http://127.0.0.1:$Port/json/list")
    $request.Proxy = $null
    $request.AllowAutoRedirect = $false
    $request.Timeout = 1500
    $request.ReadWriteTimeout = 1500
    $response = $request.GetResponse()
    try {
        if ([int] $response.StatusCode -ne 200 -or $response.ContentLength -gt 65536) {
            throw 'The fixture discovery response was unsupported.'
        }
        $reader = $response.GetResponseStream()
        try {
            $data = [IO.MemoryStream]::new()
            try {
                $buffer = New-Object byte[] 4096
                $timer = [Diagnostics.Stopwatch]::StartNew()
                while (($length = $reader.Read($buffer, 0, $buffer.Length)) -gt 0) {
                    if ($data.Length + $length -gt 65536 -or $timer.ElapsedMilliseconds -gt 1500) {
                        throw 'The fixture discovery response exceeded its limits.'
                    }
                    $data.Write($buffer, 0, $length)
                }
                $json = [Text.Encoding]::UTF8.GetString($data.ToArray())
            }
            finally { $data.Dispose() }
        }
        finally { $reader.Dispose() }
    }
    finally { $response.Dispose() }
    return (ConvertFrom-Json -InputObject $json)
}

function Get-ClaudeLocalPage($Documents, [string] $InstalledResourceDirectory) {
    $prefix = [IO.Path]::GetFullPath($InstalledResourceDirectory).TrimEnd('\') + '\'
    $mainPage = $prefix + 'app.asar\.vite\renderer\main_window\index.html'
    foreach ($item in $Documents) {
        if ($null -eq $item -or $null -eq $item.PSObject.Properties['type'] -or $item.type -cne 'page' -or
            $null -eq $item.PSObject.Properties['url'] -or $item.url -isnot [string] -or $item.url.Length -gt 2048 -or
            $null -eq $item.PSObject.Properties['id'] -or $item.id -isnot [string] -or $item.id -cnotmatch '\A[a-fA-F0-9]{32}\z') { continue }
        $url = $null
        if ([Uri]::TryCreate($item.url, [UriKind]::Absolute, [ref] $url) -and $url.IsFile -and
            $url.Host.Length -eq 0 -and $url.LocalPath.Length -le 512) {
            $full = [IO.Path]::GetFullPath($url.LocalPath)
            if ($full -ieq $mainPage) {
                [PSCustomObject] @{ Id = $item.id; Resource = $full.Substring($prefix.Length) }
            }
        }
    }
}

function Assert-ClaudeLoopbackListener([int] $Port) {
    $listeners = @(Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue)
    foreach ($listener in $listeners) {
        if ($listener.LocalAddress -cne '127.0.0.1' -or
            [StorageMap.RuleEvidence.HostedActivation]::CheckProcess($listener.OwningProcess, $appExecutable, $package.PackageFullName) -cne 'Match') {
            throw 'The debugging port was outside the exact loopback-only package scope.'
        }
    }
    if ($listeners.Count -gt 1) { throw 'The debugging port had multiple listeners.' }
    return ($listeners.Count -eq 1)
}

function Invoke-ClaudeLocalPageReload([int] $Port, [string] $Target) {
    if ($Target -cnotmatch '\A[a-fA-F0-9]{32}\z' -or -not (Assert-ClaudeLoopbackListener $Port)) {
        throw 'The attested loopback page was unavailable.'
    }
    $socket = [Net.WebSockets.ClientWebSocket]::new()
    $socket.Options.Proxy = $null
    $deadline = [Threading.CancellationTokenSource]::new(5000)
    try {
        [void] $socket.ConnectAsync([Uri] "ws://127.0.0.1:$Port/devtools/page/$Target", $deadline.Token).GetAwaiter().GetResult()
        $request = [Text.Encoding]::UTF8.GetBytes('{"id":1,"method":"Page.reload"}')
        [void] $socket.SendAsync([ArraySegment[byte]]::new($request), [Net.WebSockets.WebSocketMessageType]::Text,
            $true, $deadline.Token).GetAwaiter().GetResult()
        $buffer = New-Object byte[] 16384
        $reply = $socket.ReceiveAsync([ArraySegment[byte]]::new($buffer), $deadline.Token).GetAwaiter().GetResult()
        if (-not $reply.EndOfMessage -or $reply.MessageType -ne [Net.WebSockets.WebSocketMessageType]::Text) {
            throw 'The fixture reload response was unsupported.'
        }
        $result = ConvertFrom-Json -InputObject ([Text.Encoding]::UTF8.GetString($buffer, 0, $reply.Count))
        if ($null -eq $result.PSObject.Properties['id'] -or $result.id -ne 1 -or
            $null -eq $result.PSObject.Properties['result'] -or $null -ne $result.PSObject.Properties['error']) {
            throw 'The installed renderer did not accept the bounded reload.'
        }
    }
    finally { $socket.Dispose(); $deadline.Dispose() }
}

function Invoke-ClaudeFixtureRenderer([int] $Port, [ref] $ShippedPage) {
    Assert-ActiveFirewallProfiles
    foreach ($item in $outboundRules) { Assert-FixtureFirewallRule $item.Name $item.Program }
    $rules = @(Get-NetFirewallRule -Name $inboundRule -PolicyStore ActiveStore)
    $ports = @($rules | Get-NetFirewallPortFilter)
    if ($rules.Count -ne 1 -or $rules[0].Direction -ne 'Inbound' -or $rules[0].Action -ne 'Block' -or
        [string] $rules[0].Enabled -ne 'True' -or $ports.Count -ne 1 -or [string] $ports[0].LocalPort -ne [string] $Port) {
        throw 'The debugger port lacks its active inbound block.'
    }
    if (@(Get-ExactFixtureProcesses).Count -ne 0 -or @(Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue).Count -ne 0) {
        throw 'The isolated test process or its port was already active.'
    }
    $activationId = [StorageMap.RuleEvidence.HostedActivation]::Launch($package.PackageFamilyName + '!Claude',
        ('--remote-debugging-address=127.0.0.1 --remote-debugging-port=' + $Port))
    if ($activationId -eq 0) { throw 'The packaged fixture did not activate.' }

    try {
        $signedProcessObserved = $false
        $hasListener = $false
        $hasPage = $false
        $deadline = [DateTime]::UtcNow.AddSeconds(40)
        $resourceDirectory = Join-Path $package.InstallLocation 'app\resources'
        do {
            Start-Sleep -Milliseconds 750
            $signedProcessObserved = @(Get-ExactFixtureProcesses).Count -gt 0
            if (-not $signedProcessObserved -or -not (Assert-ClaudeLoopbackListener $Port)) { continue }
            $hasListener = $true
            $pages = @(Get-ClaudeLoopbackDocument $Port)
            $hasPage = $hasPage -or @($pages | Where-Object { $null -ne $_.PSObject.Properties['type'] -and $_.type -ceq 'page' }).Count -gt 0
            $localPages = @(Get-ClaudeLocalPage $pages $resourceDirectory)
            if ($localPages.Count -gt 1) { return 'ambiguousLocalPages' }
            if ($localPages.Count -eq 1) {
                $page = $localPages[0]
                if ($null -ne $ShippedPage.Value -and $ShippedPage.Value -cne $page.Resource) { return 'localPageChanged' }
                for ($reload = 0; $reload -lt 3; $reload++) {
                    if ($reload -gt 0) {
                        Start-Sleep -Seconds 2
                        if (-not (Assert-ClaudeLoopbackListener $Port)) { return 'listenerLost' }
                        $current = @(Get-ClaudeLocalPage @(Get-ClaudeLoopbackDocument $Port) $resourceDirectory)
                        if ($current.Count -ne 1 -or $current[0].Id -cne $page.Id -or $current[0].Resource -cne $page.Resource) {
                            return 'localPageChanged'
                        }
                    }
                    Invoke-ClaudeLocalPageReload $Port $page.Id
                }
                Start-Sleep -Seconds 5
                if (@(Get-ExactFixtureProcesses).Count -eq 0 -or -not (Assert-ClaudeLoopbackListener $Port)) { return 'listenerLost' }
                $current = @(Get-ClaudeLocalPage @(Get-ClaudeLoopbackDocument $Port) $resourceDirectory)
                if ($current.Count -ne 1 -or $current[0].Id -cne $page.Id -or $current[0].Resource -cne $page.Resource) {
                    return 'localPageChanged'
                }
                $ShippedPage.Value = $page.Resource
                return 'reloadedShippedPage'
            }
        } while ([DateTime]::UtcNow -lt $deadline)
        if ($hasPage) { return 'noApprovedLocalPage' }
        if ($hasListener) { return 'noPage' }
        if ($signedProcessObserved) { return 'noLoopbackListener' }
        return 'signedProcessNotRunning'
    }
    finally { Stop-ExactFixtureProcesses }
}

function Get-ClaudeStaticCacheLayout([string] $Cache) {
    if ([string]::IsNullOrEmpty($Cache)) { return 'notObserved' }
    foreach ($key in $roots.Keys) {
        $prefix = $roots[$key].TrimEnd('\') + '\'
        if (-not $Cache.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { continue }
        $relative = $Cache.Substring($prefix.Length)
        if ($relative -cnotmatch '\A(?:(?:Default|Partitions|Claude|claude|User Data|Profile)\\){0,4}Code Cache\\js\z') {
            return ($key + ':unrecognizedStaticLayout')
        }
        return ($key + ':' + $relative)
    }
    return 'outsideKnownFixtureRoots'
}

function Get-ClaudeFixtureCache([string] $Phase) {
    $detected = [StorageMap.RuleEvidence.FreshProfileDiscovery]::Search([string[]] $roots.Keys, [string[]] $roots.Values, $false)
    $marker = $null
    if ($detected.Markers -eq 1) { $marker = $detected.FirstMarkerPath }
    $layout = Get-ClaudeStaticCacheLayout $marker
    Write-Host ([ordered] @{ phase = $Phase; status = $detected.Status; markers = $detected.Markers;
        rootsPresent = $detected.RootsPresent; candidateEntries = $detected.CandidateEntries; layout = $layout;
        accessSkipped = $detected.AccessSkipped; linksOrPlaceholdersSkipped = $detected.LinksOrPlaceholdersSkipped;
        depthBoundaries = $detected.DepthBoundaries } | ConvertTo-Json -Compress)
    if ($detected.Status -ne 'one' -or $detected.Markers -ne 1 -or $detected.LinksOrPlaceholdersSkipped -ne 0 -or
        $detected.MatchedPath -cne $marker -or -not $layout.EndsWith('Code Cache\js', [StringComparison]::Ordinal)) { return $null }
    Assert-RealDirectory $marker
    return $marker
}

function Test-ClaudeLeafCompanion([string] $Path) {
    if ($Path -cnotmatch '\\[a-f0-9]{16}_0\z') { throw 'The fixture leaf has an unsupported primary name.' }
    $directory = [IO.Path]::GetDirectoryName($Path)
    $stem = [IO.Path]::GetFileNameWithoutExtension($Path).Substring(0, 17)
    $count = 0
    foreach ($item in [IO.Directory]::EnumerateFileSystemEntries($directory)) {
        $count++
        if ($count -gt 2048) { throw 'The fixture leaf census exceeded its limit.' }
        $name = [IO.Path]::GetFileName($item)
        if ($name -ieq ($stem + '1') -or $name -ieq ($stem + 's')) { return $true }
    }
    return $false
}

function Get-ClaudeLeafProof([string] $Path) {
    Assert-RealDirectory ([IO.Path]::GetDirectoryName($Path))
    if (Test-ClaudeLeafCompanion $Path) { throw 'The generated cache leaf has a companion.' }
    $streams = @(Get-Item -LiteralPath $Path -Stream '*')
    if ($streams.Count -ne 1 -or $streams[0].Stream -cne ':$DATA') {
        throw 'The generated cache leaf has unsupported streams.'
    }
    return [StorageMap.RuleEvidence.ShaderCacheEvidence]::CaptureJavaScriptLeaf($Path)
}

# This control run uses the same package executable blocks without a port or launch arguments.
function Invoke-ClaudeFixtureStartupTrace {
    $rulesPrefix = 'AIStorageMap-ClaudeShippedStartup-' + [Guid]::NewGuid().ToString('N')
    $createdRules = [Collections.Generic.List[string]]::new()
    $stage = 'networkSetup'
    try {
        $outboundRules = @(Add-ClaudeFixtureOutboundRules $rulesPrefix $createdRules)
        foreach ($item in $outboundRules) { Assert-FixtureFirewallRule $item.Name $item.Program }
        if (@(Get-ExactFixtureProcesses).Count -ne 0) { throw 'A signed fixture process was already active.' }

        $stage = 'plainActivation'
        $activationId = [StorageMap.RuleEvidence.HostedActivation]::Launch($package.PackageFamilyName + '!Claude')
        if ($activationId -eq 0) { throw 'The packaged fixture did not activate.' }
        $activationProcessObserved = $false
        $exactProcessObserved = $false
        try {
            $deadline = [DateTime]::UtcNow.AddSeconds(62)
            do {
                $activationCheck = [StorageMap.RuleEvidence.HostedActivation]::CheckProcess($activationId, $appExecutable, $package.PackageFullName)
                $activationProcessObserved = $activationProcessObserved -or $activationCheck -ceq 'Match'
                $live = @(Get-ExactFixtureProcesses).Count -gt 0
                $exactProcessObserved = $exactProcessObserved -or $live -or $activationProcessObserved
                if ($exactProcessObserved -and -not $live -and $activationCheck -ceq 'Exited') { break }
                Start-Sleep -Milliseconds 750
            } while ([DateTime]::UtcNow -lt $deadline)
            [ordered] @{ scope = 'signedClaudePlainStartup'; package = [string] $version;
                blockedExecutableCount = $outboundRules.Count; activationProcessObserved = $activationProcessObserved;
                exactProcessEverObserved = $exactProcessObserved; exactProcessLiveAtEnd = (@(Get-ExactFixtureProcesses).Count -gt 0) } |
                ConvertTo-Json -Compress
        }
        finally { Stop-ExactFixtureProcesses }

        $stage = 'staticLayout'
        Get-ClaudeFixtureCache 'plainStartup' | Out-Null
    }
    catch { throw ('The isolated Claude plain startup trace did not pass stage ' + $stage + '.') }
    finally {
        Stop-ExactFixtureProcesses
        foreach ($name in $createdRules) { Remove-NetFirewallRule -Name $name -ErrorAction SilentlyContinue }
    }
}

function Invoke-ClaudeShippedRendererProbe {
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
    try { $listener.Start(); $port = $listener.LocalEndpoint.Port }
    finally { $listener.Stop() }
    $rulesPrefix = 'AIStorageMap-ClaudeLocalRenderer-' + [Guid]::NewGuid().ToString('N')
    $inboundRule = $rulesPrefix + '-Inbound'
    $createdRules = [Collections.Generic.List[string]]::new()
    $stage = 'networkSetup'
    try {
        $outboundRules = @(Add-ClaudeFixtureOutboundRules $rulesPrefix $createdRules)
        $createdRules.Add($inboundRule)
        New-NetFirewallRule -Name $inboundRule -DisplayName $inboundRule -Protocol TCP -LocalPort $port -Direction Inbound -Action Block -Profile Any -Enabled True | Out-Null

        $stage = 'originalRenderer'
        $shippedPage = $null
        $status = Invoke-ClaudeFixtureRenderer $port ([ref] $shippedPage)
        Write-Host "Claude shipped renderer original $status"
        $cache = Get-ClaudeFixtureCache 'original'
        if ($status -ne 'reloadedShippedPage' -or [string]::IsNullOrEmpty($cache)) {
            throw 'The original fixture failed to populate a supported cache.'
        }
        $stage = 'originalCache'
        $census = @(Get-ChildItem -LiteralPath $cache -Force | Select-Object -First 2049)
        if ($census.Count -gt 2048) { throw 'The fixture leaf census exceeded its limit.' }
        $names = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($item in $census) { [void] $names.Add($item.Name) }
        $leaf = $census | Where-Object {
            if ($_.PSIsContainer -or $_.Name -cnotmatch '\A[a-f0-9]{16}_0\z' -or $_.Length -lt 4096) { return $false }
            $stem = $_.Name.Substring(0, 17)
            return -not ($names.Contains($stem + '1') -or $names.Contains($stem + 's'))
        } | Sort-Object -Property Name | Select-Object -First 1
        if ($null -eq $leaf) { throw 'The original file census contained no supported unpaired primary leaf.' }
        $original = Get-ClaudeLeafProof $leaf.FullName

        $stage = 'holdVerifiedLeaf'
        $holdRoot = Join-Path $env:LOCALAPPDATA ('StorageMapClaudeShippedFixture-' + [Guid]::NewGuid().ToString('N'))
        $drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($cache))
        if ($drive.DriveType -ne [IO.DriveType]::Fixed -or $drive.DriveFormat -cne 'NTFS' -or
            [IO.Path]::GetPathRoot($holdRoot) -ine $drive.Name -or (Test-ProfilePathPresent $holdRoot)) {
            throw 'The disposable holding path requires an unused same-volume NTFS location.'
        }
        [void] [IO.Directory]::CreateDirectory($holdRoot)
        Assert-RealDirectory $holdRoot
        $held = Join-Path $holdRoot $leaf.Name
        $neighbor = Join-Path ([IO.Path]::GetDirectoryName($cache)) ('storage-map-keep-' + [Guid]::NewGuid().ToString('N') + '.txt')
        $neighborStream = [IO.File]::Open($neighbor, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        try { $neighborStream.WriteByte(42); $neighborStream.Flush($true) }
        finally { $neighborStream.Dispose() }
        if (@(Get-ExactFixtureProcesses).Count -ne 0 -or -not $original.SameFile((Get-ClaudeLeafProof $leaf.FullName))) {
            throw 'The generated leaf did not stay closed and unchanged.'
        }
        [IO.File]::Move($leaf.FullName, $held)
        if ((Test-ProfilePathPresent $leaf.FullName) -or -not $original.SameFile((Get-ClaudeLeafProof $held))) {
            throw 'The holding step did not preserve the original leaf.'
        }

        $stage = 'rebuiltRenderer'
        $status = Invoke-ClaudeFixtureRenderer $port ([ref] $shippedPage)
        Write-Host "Claude shipped renderer rebuilt $status"
        $rebuiltCache = Get-ClaudeFixtureCache 'rebuilt'
        if ($status -ne 'reloadedShippedPage' -or $rebuiltCache -cne $cache) {
            throw 'The renderer did not repopulate the exact original cache location.'
        }
        $stage = 'rebuiltCache'
        $rebuilt = Get-ClaudeLeafProof $leaf.FullName
        $invalidNeighbor = [IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Directory -bor [IO.FileAttributes]::Offline
        if ($original.SameIdentity($rebuilt) -or -not $original.SameFile((Get-ClaudeLeafProof $held)) -or
            ([IO.File]::GetAttributes($neighbor) -band $invalidNeighbor) -ne 0 -or
            (Get-Item -LiteralPath $neighbor).Length -ne 1 -or [IO.File]::ReadAllBytes($neighbor)[0] -ne 42) {
            throw 'The rebuilt leaf, held original, or neighboring fixture did not match the expected outcome.'
        }
        [ordered] @{ scope = 'signedClaudeShippedLocalRenderer'; package = [string] $version;
            layout = (Get-ClaudeStaticCacheLayout $cache); sameLeafRegenerated = $true;
            originalLogicalBytes = $original.Length; rebuiltLogicalBytes = $rebuilt.Length;
            heldOriginalUnchanged = $true; adjacentFixtureUnchanged = $true } | ConvertTo-Json -Compress
    }
    catch { throw ('The isolated Claude renderer probe did not pass stage ' + $stage + '.') }
    finally {
        Stop-ExactFixtureProcesses
        foreach ($name in $createdRules) { Remove-NetFirewallRule -Name $name -ErrorAction SilentlyContinue }
    }
}
