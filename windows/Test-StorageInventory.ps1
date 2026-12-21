#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($PSVersionTable.PSEdition -ne 'Desktop' -or [Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    throw 'Run these fixture tests in Windows PowerShell 5.1.'
}

$source = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'StorageInventory.cs'), [Text.Encoding]::UTF8)
Add-Type -Language CSharp -TypeDefinition $source -ReferencedAssemblies @('System.dll', 'System.Core.dll')

function Assert-Equal($Actual, $Expected, [string] $Message) {
    if ($Actual -ne $Expected) { throw "$Message Expected $Expected, got $Actual." }
}

function Add-FixtureFile([string] $Path, [int] $Size) {
    [void] [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path))
    [IO.File]::WriteAllBytes($Path, (New-Object byte[] $Size))
}

$fixture = Join-Path ([IO.Path]::GetTempPath()) ('StorageMapTests-' + [Guid]::NewGuid().ToString('N'))
$profile = Join-Path $fixture 'profile'
$outside = Join-Path $fixture 'outside'
$sessionJunction = Join-Path $profile '.codex\sessions\redirect'
$rootLink = Join-Path $fixture 'profile-link'
$linkedApp = Join-Path $fixture 'linked-app'
$appJunction = Join-Path $linkedApp '.claude'
$linkedDesktop = Join-Path $fixture 'linked-desktop'
$desktopAncestorLink = Join-Path $linkedDesktop 'AppData'
$knownJunctions = [Collections.Generic.List[string]]::new()
$cancellation = [Threading.CancellationToken]::None
[void] [IO.Directory]::CreateDirectory($profile)
try {
    Add-FixtureFile (Join-Path $profile '.codex\sessions\2026\entry.jsonl') 600
    Add-FixtureFile (Join-Path $profile '.codex\archived_sessions\entry.jsonl') 300
    Add-FixtureFile (Join-Path $profile '.codex\history.jsonl') 100
    Add-FixtureFile (Join-Path $profile '.codex\config.toml') 70
    Add-FixtureFile (Join-Path $profile '.claude\projects\test-project\entry.jsonl') 200
    Add-FixtureFile (Join-Path $profile '.claude\file-history\session\snapshot') 40
    Add-FixtureFile (Join-Path $profile '.claude\history.jsonl') 10
    Add-FixtureFile (Join-Path $profile '.claude\settings.json') 20
    Add-FixtureFile (Join-Path $profile '.claude\other\not-a-cache.bin') 50
    Add-FixtureFile (Join-Path $profile 'unrelated\file.bin') 9000
    Add-FixtureFile (Join-Path $outside 'canary.bin') 8000

    [void] (New-Item -ItemType HardLink -Path (Join-Path $profile '.codex\copied-entry.jsonl') -Target (Join-Path $profile '.codex\sessions\2026\entry.jsonl'))
    [void] (New-Item -ItemType Junction -Path $sessionJunction -Target $outside)
    $knownJunctions.Add($sessionJunction)

    $report = [StorageMap.Windows.Scanner]::Scan($profile, $cancellation)
    Assert-Equal $report.ProfileReadable $true 'Fixture profile should be readable.'
    Assert-Equal $report.Apps.Count 2 'Only the supported app locations should be detected.'
    $codex = $report.Apps[0]
    $claude = $report.Apps[1]
    Assert-Equal $codex.Name 'Codex' 'Codex row should be present.'
    Assert-Equal $codex.Bytes 1070 'A duplicate hard link and the junction must add no bytes.'
    Assert-Equal $codex.Coverage 'Partial' 'A skipped junction must mark coverage as partial.'
    Assert-Equal $claude.Name 'Claude Code' 'Claude Code row should be present.'
    Assert-Equal $claude.Bytes 320 'Claude Code lengths should be counted only once.'
    Assert-Equal $claude.Coverage 'Complete' 'The non-linked profile should have complete coverage.'
    Assert-Equal (@($codex.Locations | Where-Object Area -eq WorkHistory).Count) 3 'Codex histories should stay protected and separate.'
    Assert-Equal (@($claude.Locations | Where-Object Area -eq WorkHistory).Count) 3 'Claude Code histories should stay protected and separate.'
    Assert-Equal ((Get-Item -LiteralPath (Join-Path $outside 'canary.bin')).Length) 8000 'The junction target should stay untouched.'

    $localDesktop = Join-Path $profile 'AppData\Local\Claude-Data'
    $roamingDesktop = Join-Path $profile 'AppData\Roaming\Claude'
    Add-FixtureFile (Join-Path $localDesktop 'session-record.jsonl') 60
    Add-FixtureFile (Join-Path $roamingDesktop 'Preferences') 40
    [void] (New-Item -ItemType HardLink -Path (Join-Path $roamingDesktop 'linked-session.jsonl') `
        -Target (Join-Path $localDesktop 'session-record.jsonl'))
    Add-FixtureFile (Join-Path $profile 'AppData\Local\Unrelated\state') 1000
    $desktopReport = [StorageMap.Windows.Scanner]::Scan($profile, $cancellation)
    Assert-Equal $desktopReport.Apps.Count 3 'Claude Desktop should appear separately from Claude Code.'
    Assert-Equal $desktopReport.Apps[1].Bytes 320 'The CLI totals should still contain only CLI data.'
    $desktop = $desktopReport.Apps[2]
    Assert-Equal $desktop.Name 'Claude Desktop' 'Desktop profiles should use the desktop label.'
    Assert-Equal $desktop.Bytes 100 'Known desktop roots should be measured once even when they share a hard link.'
    Assert-Equal $desktop.Locations.Count 2 'Local and roaming data should be listed separately.'
    Assert-Equal (@($desktop.Locations | Where-Object Area -eq OtherState).Count) 2 'Desktop state must stay protected.'

    [void] [IO.Directory]::CreateDirectory($linkedDesktop)
    Add-FixtureFile (Join-Path $outside 'Local\Claude-Data\should-not-be-read') 5000
    [void] (New-Item -ItemType Junction -Path $desktopAncestorLink -Target $outside)
    $knownJunctions.Add($desktopAncestorLink)
    $blockedDesktop = [StorageMap.Windows.Scanner]::Scan($linkedDesktop, $cancellation)
    Assert-Equal $blockedDesktop.Apps.Count 0 'A linked AppData ancestor must not be scanned as Claude Desktop.'

    [void] (New-Item -ItemType Junction -Path $rootLink -Target $profile)
    $knownJunctions.Add($rootLink)
    $blockedProfile = [StorageMap.Windows.Scanner]::Scan($rootLink, $cancellation)
    Assert-Equal $blockedProfile.ProfileReadable $false 'A linked profile root must not be followed.'
    Assert-Equal $blockedProfile.Apps.Count 0 'A linked profile must return no discovered data.'

    [void] [IO.Directory]::CreateDirectory($linkedApp)
    [void] (New-Item -ItemType Junction -Path $appJunction -Target $outside)
    $knownJunctions.Add($appJunction)
    $blockedApp = [StorageMap.Windows.Scanner]::Scan($linkedApp, $cancellation)
    Assert-Equal $blockedApp.Apps[0].Coverage 'NotScanned' 'A linked app root must be marked blocked.'
    Assert-Equal $blockedApp.Apps[0].Bytes 0 'A linked app root must return no bytes.'

    $cancelled = [Threading.CancellationTokenSource]::new()
    try {
        $cancelled.Cancel()
        $stopped = $false
        try { [void] [StorageMap.Windows.Scanner]::Scan($profile, $cancelled.Token) }
        catch { $stopped = $_.Exception.GetBaseException() -is [OperationCanceledException] }
        Assert-Equal $stopped $true 'A cancelled scan should stop before returning data.'
    }
    finally { $cancelled.Dispose() }

    $extendedProfile = Join-Path $fixture 'extended-profile'
    [void] [IO.Directory]::CreateDirectory($extendedProfile)
    Add-FixtureFile (Join-Path $extendedProfile 'AppData\Roaming\Trae\Code Cache\js\entry') 120
    Add-FixtureFile (Join-Path $extendedProfile '.continue\sessions\chat.json') 80
    Add-FixtureFile (Join-Path $extendedProfile 'AppData\Roaming\Code\User\globalStorage\saoudrizwan.claude-dev\tasks\t1\api_conversation_history.json') 150
    Add-FixtureFile (Join-Path $extendedProfile 'AppData\Roaming\Code\User\globalStorage\rooveterinaryinc.roo-cline\tasks\t2\ui_messages.json') 90
    Add-FixtureFile (Join-Path $extendedProfile '.cache\huggingface\hub\models--demo\blobs\weight') 512
    Add-FixtureFile (Join-Path $extendedProfile '.cache\huggingface\token') 64
    Add-FixtureFile (Join-Path $extendedProfile 'AppData\Roaming\Code\User\workspaceStorage\state.vscdb') 400
    $extendedReport = [StorageMap.Windows.Scanner]::Scan($extendedProfile, $cancellation)
    Assert-Equal $extendedReport.Apps.Count 5 'Expanded AI tools should be independently discovered on Windows.'
    $hf = $extendedReport.Apps | Where-Object Name -eq 'Hugging Face Cache'
    Assert-Equal $hf.Bytes 512 'Hugging Face auth token must remain outside the scanned cache footprint.'

    $agentProfile = Join-Path $fixture 'agent-ecosystem-profile'
    [void] [IO.Directory]::CreateDirectory($agentProfile)
    Add-FixtureFile (Join-Path $agentProfile 'AppData\Roaming\Block\goose\data\sessions\s1.db') 240
    Add-FixtureFile (Join-Path $agentProfile 'AppData\Roaming\Block\goose\config\secrets.yaml') 999
    Add-FixtureFile (Join-Path $agentProfile 'AppData\Local\ms-playwright\chromium-1161\chrome.exe') 400
    Add-FixtureFile (Join-Path $agentProfile 'AppData\Local\uv\cache\wheels-v1\pkg.whl') 300
    Add-FixtureFile (Join-Path $agentProfile 'AppData\Local\aider\tags.cache') 120
    Add-FixtureFile (Join-Path $agentProfile '.openhands\sessions\run1.json') 180
    $agentReport = [StorageMap.Windows.Scanner]::Scan($agentProfile, $cancellation)
    Assert-Equal $agentReport.Apps.Count 5 'Emerging AI agent and MCP cache tools should be discovered on Windows.'
    $goose = $agentReport.Apps | Where-Object Name -eq 'Goose'
    Assert-Equal $goose.Bytes 240 'Goose config secrets.yaml must remain strictly outside the scanned data footprint.'
    Assert-Equal (@($goose.Locations | Where-Object Area -eq WorkHistory).Count) 1 'Goose sessions should be classified as protected WorkHistory.'
    $openhands = $agentReport.Apps | Where-Object Name -eq 'OpenHands'
    Assert-Equal (@($openhands.Locations | Where-Object Area -eq WorkHistory).Count) 1 'OpenHands sessions should be classified as protected WorkHistory.'

    $inferenceProfile = Join-Path $fixture 'inference-ecosystem-profile'
    [void] [IO.Directory]::CreateDirectory($inferenceProfile)
    Add-FixtureFile (Join-Path $inferenceProfile '.local\share\opencode\opencode.db') 350
    Add-FixtureFile (Join-Path $inferenceProfile '.cache\opencode\models.bin') 150
    Add-FixtureFile (Join-Path $inferenceProfile 'AppData\Local\llama.cpp\qwen2.5-14b.gguf') 1024
    Add-FixtureFile (Join-Path $inferenceProfile 'Documents\ComfyUI\models\checkpoints\flux.safetensors') 2048
    Add-FixtureFile (Join-Path $inferenceProfile 'AppData\Roaming\ComfyUI\.env') 777
    Add-FixtureFile (Join-Path $inferenceProfile 'AppData\Roaming\Jan\data\models\llama3.gguf') 512
    Add-FixtureFile (Join-Path $inferenceProfile 'AppData\Roaming\Jan\data\settings\providers.json') 888
    Add-FixtureFile (Join-Path $inferenceProfile 'AppData\Roaming\Code\User\globalStorage\kilocode.kilo-code\tasks\t1\history.json') 220
    Add-FixtureFile (Join-Path $inferenceProfile '.cache\torch\hub\checkpoints\model.pt') 600
    Add-FixtureFile (Join-Path $inferenceProfile '.cache\whisper\large-v3.pt') 400
    $inferenceReport = [StorageMap.Windows.Scanner]::Scan($inferenceProfile, $cancellation)
    Assert-Equal $inferenceReport.Apps.Count 6 'Local inference, multimodal, and OpenCode XDG tools should be discovered on Windows.'
    $opencode = $inferenceReport.Apps | Where-Object Name -eq 'OpenCode'
    Assert-Equal $opencode.Bytes 500 'OpenCode should be measured from its cross-platform Unix XDG paths on Windows.'
    $comfyui = $inferenceReport.Apps | Where-Object Name -eq 'ComfyUI'
    Assert-Equal $comfyui.Bytes 2048 'ComfyUI root .env must remain strictly outside the scanned data footprint.'
    $jan = $inferenceReport.Apps | Where-Object Name -eq 'Jan'
    Assert-Equal $jan.Bytes 512 'Jan data\settings credentials must remain strictly outside the scanned data footprint.'
    $kilo = $inferenceReport.Apps | Where-Object Name -eq 'Kilo Code'
    Assert-Equal (@($kilo.Locations | Where-Object Area -eq WorkHistory).Count) 1 'Kilo Code tasks should be classified as protected WorkHistory.'
    $pytorch = $inferenceReport.Apps | Where-Object Name -eq 'PyTorch / Whisper Cache'
    Assert-Equal $pytorch.Bytes 1000 'PyTorch and Whisper local model caches should be combined accurately.'

    $envProfile = Join-Path $fixture 'env-override-profile'
    $envExternal = Join-Path $fixture 'env-external'
    [void] [IO.Directory]::CreateDirectory($envProfile)
    Add-FixtureFile (Join-Path $envExternal 'ollama-models\blobs\sha256-test') 1200
    Add-FixtureFile (Join-Path $envExternal 'hf-home\hub\models--demo\blobs\w') 800
    Add-FixtureFile (Join-Path $envExternal 'hf-home\datasets\d1\data.parquet') 400
    Add-FixtureFile (Join-Path $envExternal 'hf-home\token') 9999
    Add-FixtureFile (Join-Path $envExternal 'llama-cache\qwen.gguf') 600
    Add-FixtureFile (Join-Path $envExternal 'uv-cache\pkg.whl') 300
    $envOverrides = [Collections.Generic.Dictionary[string, string]]::new()
    $envOverrides['OLLAMA_MODELS'] = (Join-Path $envExternal 'ollama-models')
    $envOverrides['HF_HOME'] = (Join-Path $envExternal 'hf-home')
    $envOverrides['LLAMA_CACHE'] = (Join-Path $envExternal 'llama-cache')
    $envOverrides['UV_CACHE_DIR'] = (Join-Path $envExternal 'uv-cache')
    $envOverrides['PLAYWRIGHT_BROWSERS_PATH'] = '0'
    $envReport = [StorageMap.Windows.Scanner]::Scan($envProfile, $cancellation, $envOverrides)
    Assert-Equal $envReport.Apps.Count 4 'Custom environment variable overrides should discover local AI caches while ignoring PLAYWRIGHT_BROWSERS_PATH=0.'
    $envOllama = $envReport.Apps | Where-Object Name -eq 'Ollama'
    Assert-Equal $envOllama.Bytes 1200 'OLLAMA_MODELS custom directory should be measured.'
    $envHF = $envReport.Apps | Where-Object Name -eq 'Hugging Face Cache'
    Assert-Equal $envHF.Bytes 1200 'HF_HOME should scan only hub/datasets/xet/assets and strictly exclude token.'

    $runtimeProfile = Join-Path $fixture 'runtime-bloat-profile'
    [void] [IO.Directory]::CreateDirectory($runtimeProfile)
    Add-FixtureFile (Join-Path $runtimeProfile 'AppData\Local\OpenAI\Codex\runtimes\cua_node\node.exe') 2048
    Add-FixtureFile (Join-Path $runtimeProfile 'AppData\Local\OpenAI\Codex\Crashpad\pending\dump.dmp') 512
    Add-FixtureFile (Join-Path $runtimeProfile '.cache\codex-runtimes\staging\runtime.bin') 256
    Add-FixtureFile (Join-Path $runtimeProfile '.local\share\claude\versions\2.1.104') 1024
    $runtimeReport = [StorageMap.Windows.Scanner]::Scan($runtimeProfile, $cancellation)
    Assert-Equal $runtimeReport.Apps.Count 2 'Codex runtime/Crashpad staging and Claude CLI version directories should be discovered on Windows.'
    $rtCodex = $runtimeReport.Apps | Where-Object Name -eq 'Codex'
    Assert-Equal $rtCodex.Bytes 2816 'Codex Windows runtime cua_node, Crashpad, and codex-runtimes should all be measured.'
    $rtClaude = $runtimeReport.Apps | Where-Object Name -eq 'Claude Code'
    Assert-Equal $rtClaude.Bytes 1024 'Claude Code old CLI versions directory should be measured on Windows.'

    $cloudProfile = Join-Path $fixture 'cloud-placeholder-profile'
    [void] [IO.Directory]::CreateDirectory($cloudProfile)
    $cloudModel = Join-Path $cloudProfile 'Documents\ComfyUI\models\checkpoints\cloud-flux.safetensors'
    Add-FixtureFile $cloudModel 4096
    [IO.File]::SetAttributes($cloudModel, ([IO.File]::GetAttributes($cloudModel) -bor [IO.FileAttributes]::Offline))
    $cloudReport = [StorageMap.Windows.Scanner]::Scan($cloudProfile, $cancellation)
    Assert-Equal $cloudReport.Apps.Count 1 'ComfyUI cloud-only placeholder folder should be discovered cleanly.'
    $cloudComfy = $cloudReport.Apps[0]
    Assert-Equal $cloudComfy.Bytes 0 'Cloud-only placeholder must not inflate local logical bytes.'
    Assert-Equal $cloudComfy.AllocatedBytes 0 'Cloud-only placeholder must occupy 0 B locally.'
    Assert-Equal $cloudComfy.SparseSavingsBytes 0 'Cloud-only placeholder must not falsely inflate sparse savings.'
    Assert-Equal $cloudComfy.CloudOnlyFileCount 1 'Cloud-only placeholder count should be reported explicitly.'
    Assert-Equal $cloudComfy.CloudOnlyLogicalBytes 4096 'Cloud-only logical bytes should be captured from directory metadata without hydration.'
    Assert-Equal $cloudComfy.Coverage 'Complete' 'Skipped cloud-only placeholders must not degrade scan coverage to Partial.'

    $emergingProfile = Join-Path $fixture 'emerging-ecosystem-profile'
    $qwenCustom = Join-Path $fixture 'qwen-custom-home'
    [void] [IO.Directory]::CreateDirectory($emergingProfile)
    Add-FixtureFile (Join-Path $emergingProfile 'AppData\Roaming\Kiro\User\globalStorage\kiro.kiroagent\session.json') 512
    Add-FixtureFile (Join-Path $emergingProfile 'AppData\Roaming\Kiro\logs\main.log') 128
    Add-FixtureFile (Join-Path $emergingProfile '.aws\sso\cache\kiro-auth-token.json') 9999
    Add-FixtureFile (Join-Path $emergingProfile '.cache\amp\logs\threads\T-1.log') 256
    Add-FixtureFile (Join-Path $emergingProfile '.local\share\amp\threads\T-1.json') 144
    Add-FixtureFile (Join-Path $emergingProfile '.local\share\amp\secrets.json') 8888
    Add-FixtureFile (Join-Path $emergingProfile '.qwen\projects\p1\chat.jsonl') 300
    Add-FixtureFile (Join-Path $emergingProfile '.qwen\.env') 7777
    Add-FixtureFile (Join-Path $emergingProfile '.qwen\oauth_creds.json') 6666
    Add-FixtureFile (Join-Path $emergingProfile 'AppData\Local\warp\Warp\data\warp.sqlite') 450
    Add-FixtureFile (Join-Path $qwenCustom 'sessions\s1.jsonl') 200
    Add-FixtureFile (Join-Path $qwenCustom 'oauth_creds.json') 5555
    $qwenEnv = [Collections.Generic.Dictionary[string, string]]::new()
    $qwenEnv['QWEN_HOME'] = $qwenCustom
    $emergingReport = [StorageMap.Windows.Scanner]::Scan($emergingProfile, $cancellation, $qwenEnv)
    Assert-Equal $emergingReport.Apps.Count 4 'Kiro, Amp, Qwen Code, and Warp should be discovered on Windows.'
    $kiro = $emergingReport.Apps | Where-Object Name -eq 'Kiro'
    Assert-Equal $kiro.Bytes 640 'Kiro should measure agent storage and logs while excluding AWS SSO auth token.'
    $amp = $emergingReport.Apps | Where-Object Name -eq 'Amp'
    Assert-Equal $amp.Bytes 400 'Amp should measure cache and threads while strictly excluding secrets.json.'
    $qwen = $emergingReport.Apps | Where-Object Name -eq 'Qwen Code'
    Assert-Equal $qwen.Bytes 500 'Qwen Code should measure default and QWEN_HOME subdirectories while strictly excluding .env and oauth_creds.json.'
    $warp = $emergingReport.Apps | Where-Object Name -eq 'Warp'
    Assert-Equal $warp.Bytes 450 'Warp local data should be measured on Windows.'

    $bloatProfile = Join-Path $fixture 'runaway-bloat-profile'
    $fastembedCustom = Join-Path $fixture 'fastembed-custom'
    [void] [IO.Directory]::CreateDirectory($bloatProfile)
    Add-FixtureFile (Join-Path $bloatProfile 'AppData\Local\claude-cli-nodejs\proj-a\mcp-logs-github\2026.jsonl') 2048
    Add-FixtureFile (Join-Path $bloatProfile '.claude-mem\chroma\index.bin') 1024
    Add-FixtureFile (Join-Path $bloatProfile '.claude-mem\logs\worker.log') 256
    Add-FixtureFile (Join-Path $bloatProfile '.claude-mem\settings.json') 9999
    Add-FixtureFile (Join-Path $bloatProfile '.cache\chroma\onnx\model.onnx') 512
    Add-FixtureFile (Join-Path $fastembedCustom 'bge-small\model.onnx') 768
    $bloatEnv = [Collections.Generic.Dictionary[string, string]]::new()
    $bloatEnv['FASTEMBED_CACHE_PATH'] = $fastembedCustom
    $bloatReport = [StorageMap.Windows.Scanner]::Scan($bloatProfile, $cancellation, $bloatEnv)
    Assert-Equal $bloatReport.Apps.Count 3 'Claude MCP logs, Claude-Mem, and FastEmbed/Chroma should be discovered on Windows.'
    $bloatClaude = $bloatReport.Apps | Where-Object Name -eq 'Claude Code'
    Assert-Equal $bloatClaude.Bytes 2048 'Claude Code AppData\Local\claude-cli-nodejs MCP logs should be measured.'
    $bloatMem = $bloatReport.Apps | Where-Object Name -eq 'Claude-Mem'
    Assert-Equal $bloatMem.Bytes 1280 'Claude-Mem should measure chroma/logs while strictly excluding settings.json.'
    $bloatEmbed = $bloatReport.Apps | Where-Object Name -eq 'FastEmbed / Chroma Cache'
    Assert-Equal $bloatEmbed.Bytes 1280 'FastEmbed/Chroma should combine default cache and FASTEMBED_CACHE_PATH.'

    $gatewayProfile = Join-Path $fixture 'gateway-and-legacy-profile'
    $openClawCustom = Join-Path $fixture 'openclaw-custom-state'
    $modelScopeCustom = Join-Path $fixture 'modelscope-custom-cache'
    [void] [IO.Directory]::CreateDirectory($gatewayProfile)
    Add-FixtureFile (Join-Path $gatewayProfile '.openclaw\logs\openclaw-2026-12-20.log') 1024
    Add-FixtureFile (Join-Path $gatewayProfile '.openclaw\openclaw.json') 9999
    Add-FixtureFile (Join-Path $openClawCustom 'sessions\gw-1.jsonl') 512
    Add-FixtureFile (Join-Path $openClawCustom 'openclaw.json') 8888
    Add-FixtureFile (Join-Path $gatewayProfile '.cache\modelscope\hub\qwen\model.safetensors') 2048
    Add-FixtureFile (Join-Path $modelScopeCustom 'hub\deepseek\weights.bin') 1024
    Add-FixtureFile (Join-Path $gatewayProfile '.cache\lm-studio\models\org\legacy.gguf') 4096
    Add-FixtureFile (Join-Path $gatewayProfile '.lmstudio\extensions\backends\vendor\cuda\lib.dll') 2048
    Add-FixtureFile (Join-Path $gatewayProfile 'AppData\Local\Comfy-Desktop\ComfyUI-Shared\models\flux.safetensors') 3072
    $gatewayEnv = [Collections.Generic.Dictionary[string, string]]::new()
    $gatewayEnv['OPENCLAW_STATE_DIR'] = $openClawCustom
    $gatewayEnv['MODELSCOPE_CACHE'] = $modelScopeCustom
    $gatewayReport = [StorageMap.Windows.Scanner]::Scan($gatewayProfile, $cancellation, $gatewayEnv)
    Assert-Equal $gatewayReport.Apps.Count 4 'OpenClaw, ModelScope Cache, LM Studio legacy/backends, and ComfyUI-Shared should be discovered on Windows.'
    $gwOpenClaw = $gatewayReport.Apps | Where-Object Name -eq 'OpenClaw'
    Assert-Equal $gwOpenClaw.Bytes 1536 'OpenClaw should combine default logs and OPENCLAW_STATE_DIR sessions while excluding openclaw.json.'
    $gwModelScope = $gatewayReport.Apps | Where-Object Name -eq 'ModelScope Cache'
    Assert-Equal $gwModelScope.Bytes 3072 'ModelScope Cache should combine default hub and MODELSCOPE_CACHE.'
    $gwLMStudio = $gatewayReport.Apps | Where-Object Name -eq 'LM Studio'
    Assert-Equal $gwLMStudio.Bytes 6144 'LM Studio should measure legacy .cache\lm-studio\models and orphaned extensions\backends.'
    $gwComfy = $gatewayReport.Apps | Where-Object Name -eq 'ComfyUI'
    Assert-Equal $gwComfy.Bytes 3072 'ComfyUI should measure AppData\Local\Comfy-Desktop\ComfyUI-Shared.'

    $runnerProfile = Join-Path $fixture 'runner-and-rag-profile'
    $dockerModelsCustom = Join-Path $fixture 'docker-models-custom'
    [void] [IO.Directory]::CreateDirectory($runnerProfile)
    Add-FixtureFile (Join-Path $runnerProfile '.docker\models\blobs\sha256-qwen') 2048
    Add-FixtureFile (Join-Path $runnerProfile '.docker\config.json') 9999
    Add-FixtureFile (Join-Path $dockerModelsCustom 'blobs\sha256-llama') 1024
    Add-FixtureFile (Join-Path $runnerProfile 'AppData\Roaming\anythingllm-desktop\storage\models\downloaded\model.gguf') 4096
    Add-FixtureFile (Join-Path $runnerProfile 'AppData\Roaming\anythingllm-desktop\storage\lancedb\ws.lance') 512
    Add-FixtureFile (Join-Path $runnerProfile 'AppData\Roaming\anythingllm-desktop\storage\vector-cache\vec.json') 256
    Add-FixtureFile (Join-Path $runnerProfile 'AppData\Roaming\anythingllm-desktop\storage\anythingllm.db') 8888
    Add-FixtureFile (Join-Path $runnerProfile '.lmstudio\server-logs\2026-12.log') 384
    Add-FixtureFile (Join-Path $runnerProfile '.openclaw\agents\main\trace.jsonl') 640
    $runnerEnv = [Collections.Generic.Dictionary[string, string]]::new()
    $runnerEnv['MODELS_PATH'] = $dockerModelsCustom
    $runnerReport = [StorageMap.Windows.Scanner]::Scan($runnerProfile, $cancellation, $runnerEnv)
    Assert-Equal $runnerReport.Apps.Count 4 'Docker Model Runner, AnythingLLM, LM Studio server-logs, and OpenClaw agents should be discovered on Windows.'
    $rDocker = $runnerReport.Apps | Where-Object Name -eq 'Docker Model Runner'
    Assert-Equal $rDocker.Bytes 3072 'Docker Model Runner should combine .docker\models and MODELS_PATH while excluding .docker\config.json.'
    $rAnything = $runnerReport.Apps | Where-Object Name -eq 'AnythingLLM'
    Assert-Equal $rAnything.Bytes 4864 'AnythingLLM should measure models/lancedb/vector-cache while strictly excluding anythingllm.db.'
    $rLM = $runnerReport.Apps | Where-Object Name -eq 'LM Studio'
    Assert-Equal $rLM.Bytes 384 'LM Studio should measure .lmstudio\server-logs.'
    $rClaw = $runnerReport.Apps | Where-Object Name -eq 'OpenClaw'
    Assert-Equal $rClaw.Bytes 640 'OpenClaw should measure .openclaw\agents traces.'

    $speechRagProfile = Join-Path $fixture 'speech-and-rag-profile'
    $xdgWhisperCache = Join-Path $fixture 'xdg-whisper-cache'
    [void] [IO.Directory]::CreateDirectory($speechRagProfile)
    Add-FixtureFile (Join-Path $speechRagProfile 'AppData\Roaming\CherryStudio\Data\Files\attachment.pdf') 1024
    Add-FixtureFile (Join-Path $speechRagProfile 'AppData\Roaming\CherryStudio\GPUCache\shader.bin') 512
    Add-FixtureFile (Join-Path $speechRagProfile '.cherrystudio\bin\uv.exe') 256
    Add-FixtureFile (Join-Path $speechRagProfile 'AppData\Roaming\CherryStudio\Local Storage\leveldb\000001.ldb') 9999
    Add-FixtureFile (Join-Path $speechRagProfile 'AppData\Roaming\CherryStudio\config.json') 8888
    Add-FixtureFile (Join-Path $speechRagProfile 'AppData\Local\nomic.ai\GPT4All\orca-mini.gguf') 4096
    Add-FixtureFile (Join-Path $speechRagProfile '.cache\gpt4all\embed.gguf') 512
    Add-FixtureFile (Join-Path $xdgWhisperCache 'whisper\large-v3-turbo.pt') 2048
    $speechEnv = [Collections.Generic.Dictionary[string, string]]::new()
    $speechEnv['XDG_CACHE_HOME'] = $xdgWhisperCache
    $speechReport = [StorageMap.Windows.Scanner]::Scan($speechRagProfile, $cancellation, $speechEnv)
    Assert-Equal $speechReport.Apps.Count 3 'Cherry Studio, GPT4All, and XDG_CACHE_HOME\whisper should be discovered on Windows.'
    $rCherry = $speechReport.Apps | Where-Object Name -eq 'Cherry Studio'
    Assert-Equal $rCherry.Bytes 1792 'Cherry Studio should measure Data\Files, GPUCache, and .cherrystudio while excluding Local Storage and config.json.'
    $rGpt4All = $speechReport.Apps | Where-Object Name -eq 'GPT4All'
    Assert-Equal $rGpt4All.Bytes 4608 'GPT4All should combine AppData\Local\nomic.ai\GPT4All and .cache\gpt4all.'
    $rWhisper = $speechReport.Apps | Where-Object Name -eq 'PyTorch / Whisper Cache'
    Assert-Equal $rWhisper.Bytes 2048 'PyTorch / Whisper Cache should resolve XDG_CACHE_HOME\whisper on Windows.'

    $pinokioKaggleProfile = Join-Path $fixture 'pinokio-kaggle-profile'
    $kaggleCustom = Join-Path $fixture 'kagglehub-custom-cache'
    [void] [IO.Directory]::CreateDirectory($pinokioKaggleProfile)
    Add-FixtureFile (Join-Path $pinokioKaggleProfile 'pinokio\drive\models\flux.safetensors') 4096
    Add-FixtureFile (Join-Path $pinokioKaggleProfile 'pinokio\api\app1\weights.bin') 1024
    Add-FixtureFile (Join-Path $pinokioKaggleProfile 'pinokio\cache\Pip_Cache\pkg.whl') 512
    Add-FixtureFile (Join-Path $pinokioKaggleProfile 'AppData\Roaming\Pinokio\GPUCache\shader.bin') 256
    Add-FixtureFile (Join-Path $pinokioKaggleProfile 'AppData\Roaming\Pinokio\Local Storage\leveldb\000001.ldb') 9999
    Add-FixtureFile (Join-Path $pinokioKaggleProfile 'AppData\Roaming\Pinokio\config.json') 8888
    Add-FixtureFile (Join-Path $pinokioKaggleProfile '.cache\kagglehub\models\gemma\model.safetensors') 2048
    Add-FixtureFile (Join-Path $pinokioKaggleProfile '.kaggle\kaggle.json') 7777
    Add-FixtureFile (Join-Path $kaggleCustom 'datasets\demo\data.parquet') 1024
    $pkEnv = [Collections.Generic.Dictionary[string, string]]::new()
    $pkEnv['KAGGLEHUB_CACHE'] = $kaggleCustom
    $pkReport = [StorageMap.Windows.Scanner]::Scan($pinokioKaggleProfile, $cancellation, $pkEnv)
    Assert-Equal $pkReport.Apps.Count 2 'Pinokio and KaggleHub Cache should be discovered on Windows.'
    $rPinokio = $pkReport.Apps | Where-Object Name -eq 'Pinokio'
    Assert-Equal $rPinokio.Bytes 5888 'Pinokio should measure drive/api/cache/GPUCache while excluding Local Storage and config.json.'
    $rKaggle = $pkReport.Apps | Where-Object Name -eq 'KaggleHub Cache'
    Assert-Equal $rKaggle.Bytes 3072 'KaggleHub Cache should combine .cache\kagglehub and KAGGLEHUB_CACHE while excluding .kaggle\kaggle.json.'

        # Round 32: vLLM Cache ($VLLM_CACHE_ROOT) & Msty Studio (strictly excludes Local Storage / config.json)
    $vllmMstyProfile = Join-Path $fixture 'vllm-msty-profile'
    $vllmCustom = Join-Path $fixture 'custom-vllm-cache'
    Add-FixtureFile (Join-Path $vllmMstyProfile '.cache\vllm\torch_compile_cache\kernel.bin') 2048
    Add-FixtureFile (Join-Path $vllmCustom 'triton\cache.cubin') 1024
    Add-FixtureFile (Join-Path $vllmMstyProfile 'AppData\Roaming\MstyStudio\GPUCache\shader.bin') 512
    Add-FixtureFile (Join-Path $vllmMstyProfile 'AppData\Roaming\MstyStudio\logs\main.log') 256
    Add-FixtureFile (Join-Path $vllmMstyProfile 'AppData\Roaming\MstyStudio\Local Storage\leveldb\000001.ldb') 9999
    Add-FixtureFile (Join-Path $vllmMstyProfile 'AppData\Roaming\MstyStudio\config.json') 8888
    $vmEnv = [Collections.Generic.Dictionary[string, string]]::new()
    $vmEnv['VLLM_CACHE_ROOT'] = $vllmCustom
    $vmReport = [StorageMap.Windows.Scanner]::Scan($vllmMstyProfile, $cancellation, $vmEnv)
    Assert-Equal $vmReport.Apps.Count 2 'vLLM Cache and Msty Studio should be discovered on Windows.'
    $rVllm = $vmReport.Apps | Where-Object Name -eq 'vLLM Cache'
    Assert-Equal $rVllm.Bytes 3072 'vLLM Cache should combine .cache\vllm and VLLM_CACHE_ROOT.'
    $rMsty = $vmReport.Apps | Where-Object Name -eq 'Msty Studio'
    Assert-Equal $rMsty.Bytes 768 'Msty Studio should measure GPUCache and logs while excluding Local Storage and config.json.'

        # Round 33: Triton Cache ($TRITON_CACHE_DIR) & InvokeAI ($INVOKEAI_ROOT scoped to models/cache)
    $tiProfile = Join-Path $fixture 'triton-invoke-profile'
    $tritonCustom = Join-Path $fixture 'custom-triton-cache'
    $invokeCustom = Join-Path $fixture 'custom-invokeai-root'
    Add-FixtureFile (Join-Path $tiProfile '.triton\cache\kernel.cubin') 1024
    Add-FixtureFile (Join-Path $tritonCustom 'extra.ptx') 512
    Add-FixtureFile (Join-Path $tiProfile 'invokeai\models\sdxl.safetensors') 2048
    Add-FixtureFile (Join-Path $invokeCustom 'cache\tmp.bin') 256
    Add-FixtureFile (Join-Path $invokeCustom 'outputs\render.png') 9999
    Add-FixtureFile (Join-Path $invokeCustom 'databases\invokeai.db') 8888
    $tiEnv = [Collections.Generic.Dictionary[string, string]]::new()
    $tiEnv['TRITON_CACHE_DIR'] = $tritonCustom
    $tiEnv['INVOKEAI_ROOT'] = $invokeCustom
    $tiReport = [StorageMap.Windows.Scanner]::Scan($tiProfile, $cancellation, $tiEnv)
    Assert-Equal $tiReport.Apps.Count 2 'Triton Cache and InvokeAI should be discovered on Windows.'
    $rTriton = $tiReport.Apps | Where-Object Name -eq 'Triton Cache'
    Assert-Equal $rTriton.Bytes 1536 'Triton Cache should combine .triton\cache and TRITON_CACHE_DIR.'
    $rInvoke = $tiReport.Apps | Where-Object Name -eq 'InvokeAI'
    Assert-Equal $rInvoke.Bytes 2304 'InvokeAI should measure models/cache while excluding outputs and databases.'

        # Round 34: Pixi / Rattler Cache ($PIXI_CACHE_DIR) & Keras Cache ($KERAS_HOME scoped to models/datasets)
    $pk2Profile = Join-Path $fixture 'pixi-keras-profile'
    $pixiCustom = Join-Path $fixture 'custom-pixi-cache'
    $kerasCustom = Join-Path $fixture 'custom-keras-home'
    Add-FixtureFile (Join-Path $pk2Profile 'AppData\Local\rattler\cache\pkg.conda') 1024
    Add-FixtureFile (Join-Path $pixiCustom 'pkgs\torch.tar.bz2') 512
    Add-FixtureFile (Join-Path $pk2Profile '.keras\models\resnet50.h5') 2048
    Add-FixtureFile (Join-Path $kerasCustom 'datasets\cifar10.tar.gz') 256
    Add-FixtureFile (Join-Path $kerasCustom 'keras.json') 9999
    $pk2Env = [Collections.Generic.Dictionary[string, string]]::new()
    $pk2Env['PIXI_CACHE_DIR'] = $pixiCustom
    $pk2Env['KERAS_HOME'] = $kerasCustom
    $pk2Report = [StorageMap.Windows.Scanner]::Scan($pk2Profile, $cancellation, $pk2Env)
    Assert-Equal $pk2Report.Apps.Count 2 'Pixi / Rattler Cache and Keras Cache should be discovered on Windows.'
    $rPixi = $pk2Report.Apps | Where-Object Name -eq 'Pixi / Rattler Cache'
    Assert-Equal $rPixi.Bytes 1536 'Pixi / Rattler Cache should combine LocalAppData\rattler and PIXI_CACHE_DIR.'
    $rKeras = $pk2Report.Apps | Where-Object Name -eq 'Keras Cache'
    Assert-Equal $rKeras.Bytes 2304 'Keras Cache should measure models/datasets while excluding keras.json.'

        # Round 35: Conda / Mamba Cache ($CONDA_PKGS_DIRS), PaddleOCR / PaddleX ($PADDLE_PDX_CACHE_HOME) & EasyOCR / InsightFace
    $cpProfile = Join-Path $fixture 'conda-paddle-profile'
    $condaCustom = Join-Path $fixture 'custom-conda-pkgs'
    $paddleCustom = Join-Path $fixture 'custom-paddlex'
    Add-FixtureFile (Join-Path $cpProfile '.conda\pkgs\pytorch.conda') 2048
    Add-FixtureFile (Join-Path $cpProfile '.condarc') 9999
    Add-FixtureFile (Join-Path $condaCustom 'cuda.tar.bz2') 1024
    Add-FixtureFile (Join-Path $cpProfile '.paddlex\official_models\PP-OCRv5\model.pdparams') 1024
    Add-FixtureFile (Join-Path $paddleCustom 'doclayout.pdparams') 512
    Add-FixtureFile (Join-Path $cpProfile '.EasyOCR\model\craft.pth') 512
    Add-FixtureFile (Join-Path $cpProfile '.insightface\models\buffalo_l\det.onnx') 256
    $cpEnv = [Collections.Generic.Dictionary[string, string]]::new()
    $cpEnv['CONDA_PKGS_DIRS'] = $condaCustom
    $cpEnv['PADDLE_PDX_CACHE_HOME'] = $paddleCustom
    $cpReport = [StorageMap.Windows.Scanner]::Scan($cpProfile, $cancellation, $cpEnv)
    Assert-Equal $cpReport.Apps.Count 3 'Conda, PaddleOCR, and EasyOCR/InsightFace should be discovered on Windows.'
    $rConda = $cpReport.Apps | Where-Object Name -eq 'Conda / Mamba Cache'
    Assert-Equal $rConda.Bytes 3072 'Conda / Mamba Cache should combine .conda\pkgs and CONDA_PKGS_DIRS while excluding .condarc.'
    $rPaddle = $cpReport.Apps | Where-Object Name -eq 'PaddleOCR / PaddleX'
    Assert-Equal $rPaddle.Bytes 1536 'PaddleOCR / PaddleX should combine .paddlex\official_models and PADDLE_PDX_CACHE_HOME.'
    $rOcr = $cpReport.Apps | Where-Object Name -eq 'EasyOCR / InsightFace'
    Assert-Equal $rOcr.Bytes 768 'EasyOCR / InsightFace should combine .EasyOCR\model and .insightface\models.'

        # Round 36: pip Wheel Cache ($PIP_CACHE_DIR), NLTK Data ($NLTK_DATA) & TorchInductor/TFHub/Tiktoken
    $r36Profile = Join-Path $fixture 'pip-nltk-ml-profile'
    $pipCustom = Join-Path $fixture 'custom-pip-cache'
    $nltkCustom = Join-Path $fixture 'custom-nltk-data'
    $inductorCustom = Join-Path $fixture 'custom-inductor-cache'
    Add-FixtureFile (Join-Path $r36Profile 'AppData\Local\pip\Cache\wheels\torch.whl') 2048
    Add-FixtureFile (Join-Path $pipCustom 'transformers.whl') 1024
    Add-FixtureFile (Join-Path $r36Profile 'AppData\Roaming\nltk_data\tokenizers\punkt.zip') 512
    Add-FixtureFile (Join-Path $nltkCustom 'corpora\wordnet.zip') 256
    Add-FixtureFile (Join-Path $r36Profile '.cache\tfhub_modules\model.pb') 1024
    Add-FixtureFile (Join-Path $inductorCustom 'kernel.so') 512
    $r36Env = [Collections.Generic.Dictionary[string, string]]::new()
    $r36Env['PIP_CACHE_DIR'] = $pipCustom
    $r36Env['NLTK_DATA'] = $nltkCustom
    $r36Env['TORCHINDUCTOR_CACHE_DIR'] = $inductorCustom
    $r36Report = [StorageMap.Windows.Scanner]::Scan($r36Profile, $cancellation, $r36Env)
    Assert-Equal $r36Report.Apps.Count 3 'pip Wheel Cache, NLTK Data, and TorchInductor/TFHub/Tiktoken should be discovered on Windows.'
    $rPip = $r36Report.Apps | Where-Object Name -eq 'pip Wheel Cache'
    Assert-Equal $rPip.Bytes 3072 'pip Wheel Cache should combine LocalAppData\pip\Cache and PIP_CACHE_DIR.'
    $rNltk = $r36Report.Apps | Where-Object Name -eq 'NLTK Data'
    Assert-Equal $rNltk.Bytes 768 'NLTK Data should combine AppData\Roaming\nltk_data and NLTK_DATA.'
    $rMl = $r36Report.Apps | Where-Object Name -eq 'TorchInductor / TFHub / Tiktoken'
    Assert-Equal $rMl.Bytes 1536 'TorchInductor / TFHub / Tiktoken should combine .cache\tfhub_modules and TORCHINDUCTOR_CACHE_DIR.'

        # Round 37: Weights & Biases Cache ($WANDB_CACHE_DIR/$WANDB_DATA_DIR), FlashInfer/JAX ($FLASHINFER_WORKSPACE_BASE/$JAX_COMPILATION_CACHE_DIR) & Stanza/Gensim ($STANZA_RESOURCES_DIR/$GENSIM_DATA_DIR)
    $r37Profile = Join-Path $fixture 'wandb-flashinfer-nlp-profile'
    $wandbCacheCustom = Join-Path $fixture 'custom-wandb-cache'
    $wandbDataCustom = Join-Path $fixture 'custom-wandb-data'
    $fiBaseCustom = Join-Path $fixture 'custom-flashinfer-base'
    $jaxCustom = Join-Path $fixture 'custom-jax-cache'
    $stanzaCustom = Join-Path $fixture 'custom-stanza-resources'
    $gensimCustom = Join-Path $fixture 'custom-gensim-data'
    Add-FixtureFile (Join-Path $r37Profile '.cache\wandb\artifacts\obj.bin') 1024
    Add-FixtureFile (Join-Path $r37Profile '.cache\wandb-data\staging.tar') 512
    Add-FixtureFile (Join-Path $r37Profile '.netrc') 9999
    Add-FixtureFile (Join-Path $r37Profile '.config\wandb\settings') 8888
    Add-FixtureFile (Join-Path $wandbCacheCustom 'extra.bin') 256
    Add-FixtureFile (Join-Path $wandbDataCustom 'upload.bin') 256
    Add-FixtureFile (Join-Path $r37Profile '.cache\flashinfer\90a\kernel.cubin') 2048
    Add-FixtureFile (Join-Path $r37Profile '.cache\jax_cache\xla.bin') 1024
    Add-FixtureFile (Join-Path $fiBaseCustom '.cache\flashinfer\custom.cubin') 512
    Add-FixtureFile (Join-Path $jaxCustom 'autotune.bin') 512
    Add-FixtureFile (Join-Path $r37Profile 'stanza_resources\en\model.pt') 1024
    Add-FixtureFile (Join-Path $r37Profile 'gensim-data\glove.gz') 2048
    Add-FixtureFile (Join-Path $stanzaCustom 'zh\ner.pt') 512
    Add-FixtureFile (Join-Path $gensimCustom 'word2vec.bin') 512
    $r37Env = [Collections.Generic.Dictionary[string, string]]::new()
    $r37Env['WANDB_CACHE_DIR'] = $wandbCacheCustom
    $r37Env['WANDB_DATA_DIR'] = $wandbDataCustom
    $r37Env['FLASHINFER_WORKSPACE_BASE'] = $fiBaseCustom
    $r37Env['JAX_COMPILATION_CACHE_DIR'] = $jaxCustom
    $r37Env['STANZA_RESOURCES_DIR'] = $stanzaCustom
    $r37Env['GENSIM_DATA_DIR'] = $gensimCustom
    $r37Report = [StorageMap.Windows.Scanner]::Scan($r37Profile, $cancellation, $r37Env)
    Assert-Equal $r37Report.Apps.Count 3 'Weights & Biases Cache, FlashInfer / JAX Cache, and Stanza / Gensim Models should be discovered on Windows.'
    $rWandb = $r37Report.Apps | Where-Object Name -eq 'Weights & Biases Cache'
    Assert-Equal $rWandb.Bytes 2048 'Weights & Biases Cache should combine default and env caches while excluding .netrc and settings.'
    $rFiJax = $r37Report.Apps | Where-Object Name -eq 'FlashInfer / JAX Cache'
    Assert-Equal $rFiJax.Bytes 4096 'FlashInfer / JAX Cache should combine default caches, FLASHINFER_WORKSPACE_BASE\.cache\flashinfer, and JAX_COMPILATION_CACHE_DIR.'
    $rNlp = $r37Report.Apps | Where-Object Name -eq 'Stanza / Gensim Models'
    Assert-Equal $rNlp.Bytes 4096 'Stanza / Gensim Models should combine default directories with STANZA_RESOURCES_DIR and GENSIM_DATA_DIR.'

        # Round 38: Poetry Cache ($POETRY_CACHE_DIR), Coqui TTS / Bark ($TTS_HOME, $XDG_DATA_HOME, $XDG_CACHE_HOME) & BentoML Store ($BENTOML_HOME)
    $r38Profile = Join-Path $fixture 'poetry-tts-bentoml-profile'
    $poetryCustom = Join-Path $fixture 'custom-poetry-cache'
    $ttsHomeCustom = Join-Path $fixture 'custom-tts-home'
    $xdgDataCustom = Join-Path $fixture 'custom-xdg-data'
    $xdgCacheCustom = Join-Path $fixture 'custom-xdg-cache'
    $bentoCustom = Join-Path $fixture 'custom-bentoml-home'
    Add-FixtureFile (Join-Path $r38Profile 'AppData\Local\pypoetry\Cache\artifacts\torch.whl') 1024
    Add-FixtureFile (Join-Path $r38Profile 'AppData\Roaming\pypoetry\auth.toml') 9999
    Add-FixtureFile (Join-Path $r38Profile 'AppData\Roaming\pypoetry\config.toml') 8888
    Add-FixtureFile (Join-Path $poetryCustom 'virtualenvs\venv.bin') 512
    Add-FixtureFile (Join-Path $r38Profile 'AppData\Local\tts\xtts_v2\model.pth') 2048
    Add-FixtureFile (Join-Path $r38Profile '.cache\suno\bark_v0\text_2.pt') 1024
    Add-FixtureFile (Join-Path $ttsHomeCustom 'tts\vits\model.pth') 512
    Add-FixtureFile (Join-Path $xdgDataCustom 'tts\tacotron\model.pth') 256
    Add-FixtureFile (Join-Path $xdgCacheCustom 'suno\bark_v0\coarse_2.pt') 256
    Add-FixtureFile (Join-Path $r38Profile 'bentoml\models\llama3\model.safetensors') 2048
    Add-FixtureFile (Join-Path $r38Profile 'bentoml\bentos\svc\bento.yaml') 512
    Add-FixtureFile (Join-Path $r38Profile 'bentoml\.yatai.yaml') 9999
    Add-FixtureFile (Join-Path $r38Profile 'bentoml\configuration.yaml') 8888
    Add-FixtureFile (Join-Path $bentoCustom 'models\whisper\model.bin') 1024
    Add-FixtureFile (Join-Path $bentoCustom 'bentos\api\bento.tar') 512
    Add-FixtureFile (Join-Path $bentoCustom '.yatai.yaml') 7777
    $r38Env = [Collections.Generic.Dictionary[string, string]]::new()
    $r38Env['POETRY_CACHE_DIR'] = $poetryCustom
    $r38Env['TTS_HOME'] = $ttsHomeCustom
    $r38Env['XDG_DATA_HOME'] = $xdgDataCustom
    $r38Env['XDG_CACHE_HOME'] = $xdgCacheCustom
    $r38Env['BENTOML_HOME'] = $bentoCustom
    $r38Report = [StorageMap.Windows.Scanner]::Scan($r38Profile, $cancellation, $r38Env)
    Assert-Equal $r38Report.Apps.Count 3 'Poetry Cache, Coqui TTS / Bark, and BentoML Store should be discovered on Windows.'
    $rPoetry = $r38Report.Apps | Where-Object Name -eq 'Poetry Cache'
    Assert-Equal $rPoetry.Bytes 1536 'Poetry Cache should combine LocalAppData\pypoetry\Cache and POETRY_CACHE_DIR while excluding auth.toml and config.toml.'
    $rTts = $r38Report.Apps | Where-Object Name -eq 'Coqui TTS / Bark'
    Assert-Equal $rTts.Bytes 4096 'Coqui TTS / Bark should combine default models with TTS_HOME, XDG_DATA_HOME, and XDG_CACHE_HOME overrides.'
    $rBento = $r38Report.Apps | Where-Object Name -eq 'BentoML Store'
    Assert-Equal $rBento.Bytes 4096 'BentoML Store should measure models and bentos while excluding .yatai.yaml and configuration.yaml.'

        # Round 39: Tabby (TabbyML) ($TABBY_ROOT, $TABBY_MODEL_CACHE_ROOT), CuPy / Numba JIT Cache ($CUPY_CACHE_DIR, $NUMBA_CACHE_DIR, $XDG_CACHE_HOME\numba) & Flair / AllenNLP Models ($FLAIR_CACHE_ROOT, $ALLENNLP_CACHE_ROOT)
    $r39Profile = Join-Path $fixture 'tabby-cupy-flair-profile'
    $tabbyRootCustom = Join-Path $fixture 'custom-tabby-root'
    $tabbyModelsCustom = Join-Path $fixture 'custom-tabby-models'
    $cupyCustom = Join-Path $fixture 'custom-cupy-cache'
    $numbaCustom = Join-Path $fixture 'custom-numba-cache'
    $xdgNumbaCustom = Join-Path $fixture 'custom-xdg-numba'
    $flairCustom = Join-Path $fixture 'custom-flair-cache'
    $allennlpCustom = Join-Path $fixture 'custom-allennlp-cache'
    Add-FixtureFile (Join-Path $r39Profile '.tabby\models\StarCoder-1B\model.gguf') 2048
    Add-FixtureFile (Join-Path $r39Profile '.tabby\index\meta.json') 512
    Add-FixtureFile (Join-Path $r39Profile '.tabby\config.toml') 9999
    Add-FixtureFile (Join-Path $r39Profile '.tabby\ee\db.sqlite') 8888
    Add-FixtureFile (Join-Path $r39Profile '.tabby\events\2026.json') 7777
    Add-FixtureFile (Join-Path $tabbyRootCustom 'models\Qwen\model.gguf') 1024
    Add-FixtureFile (Join-Path $tabbyRootCustom 'index\seg.store') 256
    Add-FixtureFile (Join-Path $tabbyRootCustom 'config.toml') 6666
    Add-FixtureFile (Join-Path $tabbyModelsCustom 'DeepSeek\model.gguf') 256
    Add-FixtureFile (Join-Path $r39Profile '.cupy\kernel_cache\k1.cubin') 1024
    Add-FixtureFile (Join-Path $r39Profile '.cache\numba\fn.nbc') 512
    Add-FixtureFile (Join-Path $cupyCustom 'k2.cubin') 1024
    Add-FixtureFile (Join-Path $numbaCustom 'jit.nbi') 512
    Add-FixtureFile (Join-Path $xdgNumbaCustom 'numba\xdg.nbc') 1024
    Add-FixtureFile (Join-Path $r39Profile '.flair\models\ner.bin') 1024
    Add-FixtureFile (Join-Path $r39Profile '.allennlp\cache\model.tar.gz') 1024
    Add-FixtureFile (Join-Path $flairCustom 'embeddings\glove.bin') 1024
    Add-FixtureFile (Join-Path $allennlpCustom 'datasets\squad.json') 1024
    $r39Env = [Collections.Generic.Dictionary[string, string]]::new()
    $r39Env['TABBY_ROOT'] = $tabbyRootCustom
    $r39Env['TABBY_MODEL_CACHE_ROOT'] = $tabbyModelsCustom
    $r39Env['CUPY_CACHE_DIR'] = $cupyCustom
    $r39Env['NUMBA_CACHE_DIR'] = $numbaCustom
    $r39Env['XDG_CACHE_HOME'] = $xdgNumbaCustom
    $r39Env['FLAIR_CACHE_ROOT'] = $flairCustom
    $r39Env['ALLENNLP_CACHE_ROOT'] = $allennlpCustom
    $r39Report = [StorageMap.Windows.Scanner]::Scan($r39Profile, $cancellation, $r39Env)
    Assert-Equal $r39Report.Apps.Count 3 'Tabby (TabbyML), CuPy / Numba JIT Cache, and Flair / AllenNLP Models should be discovered on Windows.'
    $rTabby = $r39Report.Apps | Where-Object Name -eq 'Tabby (TabbyML)'
    Assert-Equal $rTabby.Bytes 4096 'Tabby (TabbyML) should combine default and env models/index while excluding config.toml, ee\db.sqlite, and events.'
    $rCupy = $r39Report.Apps | Where-Object Name -eq 'CuPy / Numba JIT Cache'
    Assert-Equal $rCupy.Bytes 4096 'CuPy / Numba JIT Cache should combine default caches with CUPY_CACHE_DIR, NUMBA_CACHE_DIR, and XDG_CACHE_HOME\numba.'
    $rFlair = $r39Report.Apps | Where-Object Name -eq 'Flair / AllenNLP Models'
    Assert-Equal $rFlair.Bytes 4096 'Flair / AllenNLP Models should combine default directories with FLAIR_CACHE_ROOT and ALLENNLP_CACHE_ROOT.'

        # Round 40: Docling Models ($DOCLING_ARTIFACTS_PATH, $XDG_CACHE_HOME\docling\models), Rembg / DeepFace Models ($REMBG_HOME, $XDG_DATA_HOME\rembg, $U2NET_HOME, $DEEPFACE_HOME\.deepface\weights) & CUDA / PyTorch Extensions Cache ($CUDA_CACHE_PATH, $TORCH_EXTENSIONS_DIR)
    $r40Profile = Join-Path $fixture 'docling-rembg-cuda-profile'
    $doclingArtCustom = Join-Path $fixture 'custom-docling-artifacts'
    $xdgDoclingCustom = Join-Path $fixture 'custom-xdg-docling'
    $rembgCustom = Join-Path $fixture 'custom-rembg-home'
    $xdgRembgCustom = Join-Path $fixture 'custom-xdg-rembg'
    $u2netCustom = Join-Path $fixture 'custom-u2net-home'
    $deepfaceCustom = Join-Path $fixture 'custom-deepface-home'
    $cudaCustom = Join-Path $fixture 'custom-cuda-cache'
    $torchExtCustom = Join-Path $fixture 'custom-torch-ext'
    Add-FixtureFile (Join-Path $r40Profile '.cache\docling\models\layout.onnx') 1024
    Add-FixtureFile (Join-Path $doclingArtCustom 'tableformer.bin') 1024
    Add-FixtureFile (Join-Path $xdgDoclingCustom 'docling\models\ocr.onnx') 1024
    Add-FixtureFile (Join-Path $r40Profile '.rembg\u2net.onnx') 512
    Add-FixtureFile (Join-Path $r40Profile '.u2net\silueta.onnx') 512
    Add-FixtureFile (Join-Path $r40Profile '.deepface\weights\vgg_face.h5') 512
    Add-FixtureFile (Join-Path $rembgCustom 'isnet.onnx') 512
    Add-FixtureFile (Join-Path $xdgRembgCustom 'rembg\bria.onnx') 512
    Add-FixtureFile (Join-Path $u2netCustom 'u2netp.onnx') 512
    Add-FixtureFile (Join-Path $deepfaceCustom '.deepface\weights\arcface.h5') 512
    Add-FixtureFile (Join-Path $deepfaceCustom 'ignored.json') 9999
    Add-FixtureFile (Join-Path $r40Profile 'AppData\Roaming\NVIDIA\ComputeCache\v0\kernel.cubin') 1024
    Add-FixtureFile (Join-Path $r40Profile '.nv\ComputeCache\ptx.bin') 512
    Add-FixtureFile (Join-Path $r40Profile '.cache\torch_extensions\py311\ext.pyd') 512
    Add-FixtureFile (Join-Path $cudaCustom 'jit.cubin') 1024
    Add-FixtureFile (Join-Path $torchExtCustom 'fused_adam.pyd') 1024
    $r40Env = [Collections.Generic.Dictionary[string, string]]::new()
    $r40Env['DOCLING_ARTIFACTS_PATH'] = $doclingArtCustom
    $r40Env['XDG_CACHE_HOME'] = $xdgDoclingCustom
    $r40Env['REMBG_HOME'] = $rembgCustom
    $r40Env['XDG_DATA_HOME'] = $xdgRembgCustom
    $r40Env['U2NET_HOME'] = $u2netCustom
    $r40Env['DEEPFACE_HOME'] = $deepfaceCustom
    $r40Env['CUDA_CACHE_PATH'] = $cudaCustom
    $r40Env['TORCH_EXTENSIONS_DIR'] = $torchExtCustom
    $r40Report = [StorageMap.Windows.Scanner]::Scan($r40Profile, $cancellation, $r40Env)
    Assert-Equal $r40Report.Apps.Count 3 'Docling Models, Rembg / DeepFace Models, and CUDA / PyTorch Extensions Cache should be discovered on Windows.'
    $rDocling = $r40Report.Apps | Where-Object Name -eq 'Docling Models'
    Assert-Equal $rDocling.Bytes 3072 'Docling Models should combine default cache with DOCLING_ARTIFACTS_PATH and XDG_CACHE_HOME\docling\models.'
    $rRembg = $r40Report.Apps | Where-Object Name -eq 'Rembg / DeepFace Models'
    Assert-Equal $rRembg.Bytes 3584 'Rembg / DeepFace Models should combine default weights with REMBG_HOME, XDG_DATA_HOME\rembg, U2NET_HOME, and DEEPFACE_HOME\.deepface\weights while excluding root files.'
    $rCuda = $r40Report.Apps | Where-Object Name -eq 'CUDA / PyTorch Extensions Cache'
    Assert-Equal $rCuda.Bytes 4096 'CUDA / PyTorch Extensions Cache should combine NVIDIA ComputeCache and torch_extensions with CUDA_CACHE_PATH and TORCH_EXTENSIONS_DIR.'

    # Round 41: SGLang Cache ($SGLANG_DG_CACHE_DIR, $XDG_CACHE_HOME\sglang), DSPy Cache ($DSPY_CACHEDIR) & Detectron2 / fvcore Cache ($FVCORE_CACHE)
    $r41Profile = Join-Path $fixture 'sglang-dspy-fvcore-profile'
    $sglangDgCustom = Join-Path $fixture 'custom-sglang-dg'
    $xdgSglangCustom = Join-Path $fixture 'custom-xdg-sglang'
    $dspyCustom = Join-Path $fixture 'custom-dspy-cache'
    $fvcoreCustom = Join-Path $fixture 'custom-fvcore-cache'
    Add-FixtureFile (Join-Path $r41Profile '.cache\sglang\jit_kernel.cubin') 1024
    Add-FixtureFile (Join-Path $sglangDgCustom 'deepgemm_fp8.dll') 1024
    Add-FixtureFile (Join-Path $xdgSglangCustom 'sglang\triton_cache.bin') 1024
    Add-FixtureFile (Join-Path $r41Profile '.dspy_cache\cache.db') 1024
    Add-FixtureFile (Join-Path $dspyCustom 'fanout.db') 1024
    Add-FixtureFile (Join-Path $r41Profile '.torch\iopath_cache\model_final.pkl') 1024
    Add-FixtureFile (Join-Path $r41Profile '.torch\fvcore_cache\mask_rcnn.pkl') 512
    Add-FixtureFile (Join-Path $fvcoreCustom 'retinanet.pkl') 512
    $r41Env = [Collections.Generic.Dictionary[string, string]]::new()
    $r41Env['SGLANG_DG_CACHE_DIR'] = $sglangDgCustom
    $r41Env['XDG_CACHE_HOME'] = $xdgSglangCustom
    $r41Env['DSPY_CACHEDIR'] = $dspyCustom
    $r41Env['FVCORE_CACHE'] = $fvcoreCustom
    $r41Report = [StorageMap.Windows.Scanner]::Scan($r41Profile, $cancellation, $r41Env)
    Assert-Equal $r41Report.Apps.Count 3 'SGLang Cache, DSPy Cache, and Detectron2 / fvcore Cache should be discovered on Windows.'
    $rSglang = $r41Report.Apps | Where-Object Name -eq 'SGLang Cache'
    Assert-Equal $rSglang.Bytes 3072 'SGLang Cache should combine default cache with SGLANG_DG_CACHE_DIR and XDG_CACHE_HOME\sglang.'
    $rDspy = $r41Report.Apps | Where-Object Name -eq 'DSPy Cache'
    Assert-Equal $rDspy.Bytes 2048 'DSPy Cache should combine default cache with DSPY_CACHEDIR.'
    $rFvcore = $r41Report.Apps | Where-Object Name -eq 'Detectron2 / fvcore Cache'
    Assert-Equal $rFvcore.Bytes 2048 'Detectron2 / fvcore Cache should combine .torch\iopath_cache, .torch\fvcore_cache, and FVCORE_CACHE.'

    # Round 42: LlamaIndex Cache ($LLAMA_INDEX_CACHE_DIR, $XDG_CACHE_HOME\llama_index), Crawl4AI Cache ($CRAWL4_AI_BASE_DIRECTORY scoped to .crawl4ai\cache & .crawl4ai\models) & scikit-learn Data ($SCIKIT_LEARN_DATA)
    $r42Profile = Join-Path $fixture 'llamaindex-crawl4ai-sklearn-profile'
    $liCustom = Join-Path $fixture 'custom-llamaindex'
    $xdgLiCustom = Join-Path $fixture 'custom-xdg-llamaindex'
    $crawlCustom = Join-Path $fixture 'custom-crawl4ai-base'
    $sklearnCustom = Join-Path $fixture 'custom-sklearn-data'
    Add-FixtureFile (Join-Path $r42Profile '.cache\llama_index\embed.bin') 1024
    Add-FixtureFile (Join-Path $r42Profile 'AppData\Local\llama_index\tiktoken.cache') 512
    Add-FixtureFile (Join-Path $liCustom 'qwen_embed.bin') 512
    Add-FixtureFile (Join-Path $xdgLiCustom 'llama_index\rerank.bin') 1024
    Add-FixtureFile (Join-Path $r42Profile '.crawl4ai\cache\page.html') 512
    Add-FixtureFile (Join-Path $r42Profile '.crawl4ai\models\bm25.bin') 512
    Add-FixtureFile (Join-Path $r42Profile '.crawl4ai\crawl4ai.db') 9999
    Add-FixtureFile (Join-Path $crawlCustom '.crawl4ai\cache\remote.html') 512
    Add-FixtureFile (Join-Path $crawlCustom '.crawl4ai\models\clf.onnx') 512
    Add-FixtureFile (Join-Path $crawlCustom '.crawl4ai\config.yml') 9999
    Add-FixtureFile (Join-Path $r42Profile 'scikit_learn_data\mnist.gz') 1024
    Add-FixtureFile (Join-Path $sklearnCustom '20news.pkz') 1024
    $r42Env = [Collections.Generic.Dictionary[string, string]]::new()
    $r42Env['LLAMA_INDEX_CACHE_DIR'] = $liCustom
    $r42Env['XDG_CACHE_HOME'] = $xdgLiCustom
    $r42Env['CRAWL4_AI_BASE_DIRECTORY'] = $crawlCustom
    $r42Env['SCIKIT_LEARN_DATA'] = $sklearnCustom
    $r42Report = [StorageMap.Windows.Scanner]::Scan($r42Profile, $cancellation, $r42Env)
    Assert-Equal $r42Report.Apps.Count 3 'LlamaIndex Cache, Crawl4AI Cache, and scikit-learn Data should be discovered on Windows.'
    $rLI = $r42Report.Apps | Where-Object Name -eq 'LlamaIndex Cache'
    Assert-Equal $rLI.Bytes 3072 'LlamaIndex Cache should combine default directories with LLAMA_INDEX_CACHE_DIR and XDG_CACHE_HOME\llama_index.'
    $rCrawl = $r42Report.Apps | Where-Object Name -eq 'Crawl4AI Cache'
    Assert-Equal $rCrawl.Bytes 2048 'Crawl4AI Cache should scope strictly to .crawl4ai\cache and .crawl4ai\models while excluding root databases and configs.'
    $rSklearn = $r42Report.Apps | Where-Object Name -eq 'scikit-learn Data'
    Assert-Equal $rSklearn.Bytes 2048 'scikit-learn Data should combine scikit_learn_data with SCIKIT_LEARN_DATA.'

    # Round 43: FiftyOne Zoo ($FIFTYONE_MODEL_ZOO_DIR, $FIFTYONE_DATASET_ZOO_DIR), Argos Translate ($ARGOS_PACKAGES_DIR, XDG_DATA_HOME, XDG_CACHE_HOME) & fastai Data & Models ($FASTAI_HOME scoped to archive, data, models)
    $r43Profile = Join-Path $fixture 'fiftyone-argos-fastai-profile'
    $foModelCustom = Join-Path $fixture 'custom-fo-models'
    $foDatasetCustom = Join-Path $fixture 'custom-fo-datasets'
    $argosPkgCustom = Join-Path $fixture 'custom-argos-pkg'
    $xdgDataCustom = Join-Path $fixture 'custom-xdg-data'
    $xdgCacheCustom = Join-Path $fixture 'custom-xdg-cache'
    $fastaiCustom = Join-Path $fixture 'custom-fastai-home'
    Add-FixtureFile (Join-Path $r43Profile 'fiftyone\__models__\rcnn.pth') 1024
    Add-FixtureFile (Join-Path $r43Profile '.fiftyone\config.json') 9999
    Add-FixtureFile (Join-Path $foModelCustom 'yolo.pt') 1024
    Add-FixtureFile (Join-Path $foDatasetCustom 'coco.json') 1024
    Add-FixtureFile (Join-Path $r43Profile '.local\share\argos-translate\packages\en_zh\model.bin') 1024
    Add-FixtureFile (Join-Path $r43Profile '.local\cache\argos-translate\downloads\en_zh.argosmodel') 512
    Add-FixtureFile (Join-Path $r43Profile '.config\argos-translate\settings.json') 9999
    Add-FixtureFile (Join-Path $argosPkgCustom 'fr_en\model.bin') 512
    Add-FixtureFile (Join-Path $xdgDataCustom 'argos-translate\packages\de_en\model.bin') 512
    Add-FixtureFile (Join-Path $xdgCacheCustom 'argos-translate\downloads\de_en.argosmodel') 512
    Add-FixtureFile (Join-Path $r43Profile '.fastai\archive\pets.tgz') 512
    Add-FixtureFile (Join-Path $r43Profile '.fastai\data\pets\img.jpg') 512
    Add-FixtureFile (Join-Path $r43Profile '.fastai\models\resnet.pth') 512
    Add-FixtureFile (Join-Path $r43Profile '.fastai\config.yml') 9999
    Add-FixtureFile (Join-Path $fastaiCustom 'archive\mnist.tgz') 512
    Add-FixtureFile (Join-Path $fastaiCustom 'data\mnist\t.bin') 512
    Add-FixtureFile (Join-Path $fastaiCustom 'models\convnext.pth') 512
    Add-FixtureFile (Join-Path $fastaiCustom 'config.yml') 9999
    $r43Env = [Collections.Generic.Dictionary[string, string]]::new()
    $r43Env['FIFTYONE_MODEL_ZOO_DIR'] = $foModelCustom
    $r43Env['FIFTYONE_DATASET_ZOO_DIR'] = $foDatasetCustom
    $r43Env['ARGOS_PACKAGES_DIR'] = $argosPkgCustom
    $r43Env['XDG_DATA_HOME'] = $xdgDataCustom
    $r43Env['XDG_CACHE_HOME'] = $xdgCacheCustom
    $r43Env['FASTAI_HOME'] = $fastaiCustom
    $r43Report = [StorageMap.Windows.Scanner]::Scan($r43Profile, $cancellation, $r43Env)
    Assert-Equal $r43Report.Apps.Count 3 'FiftyOne Zoo, Argos Translate, and fastai Data & Models should be discovered on Windows.'
    $rFO = $r43Report.Apps | Where-Object Name -eq 'FiftyOne Zoo'
    Assert-Equal $rFO.Bytes 3072 'FiftyOne Zoo should combine default __models__ with FIFTYONE_MODEL_ZOO_DIR and FIFTYONE_DATASET_ZOO_DIR while excluding .fiftyone\config.json.'
    $rArgos = $r43Report.Apps | Where-Object Name -eq 'Argos Translate'
    Assert-Equal $rArgos.Bytes 3072 'Argos Translate should combine default packages/downloads with ARGOS_PACKAGES_DIR and XDG overrides while excluding .config\argos-translate.'
    $rFastAI = $r43Report.Apps | Where-Object Name -eq 'fastai Data & Models'
    Assert-Equal $rFastAI.Bytes 3072 'fastai Data & Models should scope strictly to archive, data, and models while excluding config.yml.'

    # Round 44: TensorFlow Datasets ($TFDS_DATA_DIR), ONNX Hub / PyG ($ONNX_HOME\hub, $PYG_HOME) & ClearML Cache ($CLEARML_CACHE_DIR)
    $r44Profile = Join-Path $fixture 'tfds-onnx-clearml-profile'
    $tfdsCustom = Join-Path $fixture 'custom-tfds'
    $onnxCustom = Join-Path $fixture 'custom-onnx-home'
    $pygCustom = Join-Path $fixture 'custom-pyg-home'
    $clearmlCustom = Join-Path $fixture 'custom-clearml-cache'
    Add-FixtureFile (Join-Path $r44Profile 'tensorflow_datasets\mnist\train.tfrecord') 1024
    Add-FixtureFile (Join-Path $tfdsCustom 'cifar10\train.tfrecord') 1024
    Add-FixtureFile (Join-Path $r44Profile '.cache\onnx\hub\resnet.onnx') 1024
    Add-FixtureFile (Join-Path $r44Profile '.cache\pyg\cora\data.pt') 512
    Add-FixtureFile (Join-Path $onnxCustom 'hub\bert.onnx') 1024
    Add-FixtureFile (Join-Path $onnxCustom 'ignored.txt') 9999
    Add-FixtureFile (Join-Path $pygCustom 'ogbn\graph.pt') 512
    Add-FixtureFile (Join-Path $r44Profile '.clearml\cache\d1.zip') 1024
    Add-FixtureFile (Join-Path $r44Profile 'clearml.conf') 9999
    Add-FixtureFile (Join-Path $clearmlCustom 'model.bin') 1024
    $r44Env = [Collections.Generic.Dictionary[string, string]]::new()
    $r44Env['TFDS_DATA_DIR'] = $tfdsCustom
    $r44Env['ONNX_HOME'] = $onnxCustom
    $r44Env['PYG_HOME'] = $pygCustom
    $r44Env['CLEARML_CACHE_DIR'] = $clearmlCustom
    $r44Report = [StorageMap.Windows.Scanner]::Scan($r44Profile, $cancellation, $r44Env)
    Assert-Equal $r44Report.Apps.Count 3 'TensorFlow Datasets, ONNX Hub / PyG, and ClearML Cache should be discovered on Windows.'
    $rTfds = $r44Report.Apps | Where-Object Name -eq 'TensorFlow Datasets'
    Assert-Equal $rTfds.Bytes 2048 'TensorFlow Datasets should combine tensorflow_datasets with TFDS_DATA_DIR.'
    $rOnnx = $r44Report.Apps | Where-Object Name -eq 'ONNX Hub / PyG'
    Assert-Equal $rOnnx.Bytes 3072 'ONNX Hub / PyG should combine default caches with ONNX_HOME\hub and PYG_HOME while excluding ONNX_HOME root files.'
    $rClearML = $r44Report.Apps | Where-Object Name -eq 'ClearML Cache'
    Assert-Equal $rClearML.Bytes 2048 'ClearML Cache should combine .clearml\cache with CLEARML_CACHE_DIR while excluding clearml.conf.'

    # Round 45: CrewAI Storage ($CREWAI_STORAGE_DIR) & Gradio Temp Cache ($GRADIO_TEMP_DIR)
    $r45Profile = Join-Path $fixture 'crewai-gradio-profile'
    $crewCustom = Join-Path $fixture 'custom-crewai-storage'
    $gradioCustom = Join-Path $fixture 'custom-gradio-tmp'
    Add-FixtureFile (Join-Path $r45Profile 'AppData\Local\CrewAI\memory.sqlite') 1024
    Add-FixtureFile (Join-Path $crewCustom 'knowledge.db') 1024
    Add-FixtureFile (Join-Path $r45Profile '.cache\gradio\upload.tmp') 512
    Add-FixtureFile (Join-Path $r45Profile 'AppData\Local\gradio\cached.bin') 512
    Add-FixtureFile (Join-Path $gradioCustom 'preview.webp') 1024
    $r45Env = [Collections.Generic.Dictionary[string, string]]::new()
    $r45Env['CREWAI_STORAGE_DIR'] = $crewCustom
    $r45Env['GRADIO_TEMP_DIR'] = $gradioCustom
    $r45Report = [StorageMap.Windows.Scanner]::Scan($r45Profile, $cancellation, $r45Env)
    Assert-Equal $r45Report.Apps.Count 2 'CrewAI Storage and Gradio Temp Cache should be discovered on Windows.'
    $rCrew = $r45Report.Apps | Where-Object Name -eq 'CrewAI Storage'
    Assert-Equal $rCrew.Bytes 2048 'CrewAI Storage should combine AppData\Local\CrewAI with CREWAI_STORAGE_DIR.'
    $rGradio = $r45Report.Apps | Where-Object Name -eq 'Gradio Temp Cache'
    Assert-Equal $rGradio.Bytes 2048 'Gradio Temp Cache should combine .cache\gradio, AppData\Local\gradio, and GRADIO_TEMP_DIR.'

    # Round 46: Stability Matrix, n8n Local ($N8N_USER_FOLDER) & Langflow ($LANGFLOW_CONFIG_DIR, $LANGFLOW_KNOWLEDGE_BASES_DIR)
    $r46Profile = Join-Path $fixture 'sm-n8n-langflow-profile'
    $n8nCustom = Join-Path $fixture 'custom-n8n-folder'
    $lfConfigCustom = Join-Path $fixture 'custom-langflow-cfg'
    $lfKbCustom = Join-Path $fixture 'custom-langflow-kb'
    Add-FixtureFile (Join-Path $r46Profile 'AppData\Roaming\StabilityMatrix\Models\flux.safetensors') 2048
    Add-FixtureFile (Join-Path $r46Profile 'AppData\Roaming\StabilityMatrix\Packages\ComfyUI\venv.bin') 1024
    Add-FixtureFile (Join-Path $r46Profile 'AppData\Roaming\StabilityMatrix\Logs\app.log') 512
    Add-FixtureFile (Join-Path $r46Profile 'AppData\Roaming\StabilityMatrix\user-secrets.data') 9999
    Add-FixtureFile (Join-Path $r46Profile 'AppData\Roaming\StabilityMatrix\Images\render.png') 8888
    Add-FixtureFile (Join-Path $r46Profile '.n8n\binaryData\blob.bin') 1024
    Add-FixtureFile (Join-Path $r46Profile '.n8n\cache\nodes.json') 512
    Add-FixtureFile (Join-Path $r46Profile '.n8n\config') 9999
    Add-FixtureFile (Join-Path $r46Profile '.n8n\database.sqlite') 8888
    Add-FixtureFile (Join-Path $n8nCustom '.n8n\storage\exec.bin') 1024
    Add-FixtureFile (Join-Path $n8nCustom '.n8n\config') 7777
    Add-FixtureFile (Join-Path $r46Profile 'AppData\Local\langflow\langflow\Cache\flow.cache') 1024
    Add-FixtureFile (Join-Path $r46Profile 'AppData\Local\com.LangflowDesktop\logs\langflow.log') 512
    Add-FixtureFile (Join-Path $r46Profile 'AppData\Roaming\com.LangflowDesktop\data\.env') 9999
    Add-FixtureFile (Join-Path $lfConfigCustom 'cache.bin') 512
    Add-FixtureFile (Join-Path $lfKbCustom 'kb.parquet') 1024
    $r46Env = [Collections.Generic.Dictionary[string, string]]::new()
    $r46Env['N8N_USER_FOLDER'] = $n8nCustom
    $r46Env['LANGFLOW_CONFIG_DIR'] = $lfConfigCustom
    $r46Env['LANGFLOW_KNOWLEDGE_BASES_DIR'] = $lfKbCustom
    $r46Report = [StorageMap.Windows.Scanner]::Scan($r46Profile, $cancellation, $r46Env)
    Assert-Equal $r46Report.Apps.Count 3 'Stability Matrix, n8n Local, and Langflow should be discovered on Windows.'
    $rSM = $r46Report.Apps | Where-Object Name -eq 'Stability Matrix'
    Assert-Equal $rSM.Bytes 3584 'Stability Matrix should measure Models/Packages/Logs while excluding user-secrets.data and Images.'
    $rN8n = $r46Report.Apps | Where-Object Name -eq 'n8n Local'
    Assert-Equal $rN8n.Bytes 2560 'n8n Local should combine default and N8N_USER_FOLDER subdirectories while excluding config and database.sqlite.'
    $rLF = $r46Report.Apps | Where-Object Name -eq 'Langflow'
    Assert-Equal $rLF.Bytes 3072 'Langflow should combine default caches/logs with LANGFLOW_CONFIG_DIR and LANGFLOW_KNOWLEDGE_BASES_DIR while excluding data\.env.'

    # Round 47: Flowise ($BLOB_STORAGE_PATH, $LOG_PATH), Letta ($LETTA_DIR) & Open WebUI ($DATA_DIR)
    $r47Profile = Join-Path $fixture 'flowise-letta-openwebui-profile'
    $flowiseBlobCustom = Join-Path $fixture 'custom-flowise-blob'
    $flowiseLogCustom = Join-Path $fixture 'custom-flowise-logs'
    $lettaCustom = Join-Path $fixture 'custom-letta-dir'
    $openWebUICustom = Join-Path $fixture 'custom-openwebui-data'
    Add-FixtureFile (Join-Path $r47Profile '.flowise\storage\doc.bin') 1024
    Add-FixtureFile (Join-Path $r47Profile '.flowise\uploads\input.pdf') 512
    Add-FixtureFile (Join-Path $r47Profile '.flowise\logs\server.log') 256
    Add-FixtureFile (Join-Path $r47Profile '.flowise\encryption.key') 9999
    Add-FixtureFile (Join-Path $r47Profile '.flowise\database.sqlite') 8888
    Add-FixtureFile (Join-Path $flowiseBlobCustom 'flow-blob.bin') 512
    Add-FixtureFile (Join-Path $flowiseLogCustom 'error.log') 256
    Add-FixtureFile (Join-Path $r47Profile '.letta\logs\letta.log') 512
    Add-FixtureFile (Join-Path $r47Profile '.letta\chroma\index.bin') 1024
    Add-FixtureFile (Join-Path $r47Profile '.letta\credentials') 9999
    Add-FixtureFile (Join-Path $r47Profile '.letta\pg_uri') 8888
    Add-FixtureFile (Join-Path $r47Profile '.letta\sqlite.db') 7777
    Add-FixtureFile (Join-Path $lettaCustom 'mod-cache\pkg.bin') 512
    Add-FixtureFile (Join-Path $lettaCustom 'bin\tool.exe') 512
    Add-FixtureFile (Join-Path $lettaCustom 'settings.json') 6666
    Add-FixtureFile (Join-Path $r47Profile '.open-webui\cache\embed.bin') 1024
    Add-FixtureFile (Join-Path $r47Profile '.open-webui\uploads\file.pdf') 512
    Add-FixtureFile (Join-Path $r47Profile '.open-webui\webui.db') 9999
    Add-FixtureFile (Join-Path $r47Profile '.open-webui\.webui_secret_key') 8888
    Add-FixtureFile (Join-Path $openWebUICustom 'vector_db\chroma.sqlite3') 1024
    Add-FixtureFile (Join-Path $openWebUICustom 'webui.db') 7777
    Add-FixtureFile (Join-Path $openWebUICustom 'config.json') 6666
    $r47Env = [Collections.Generic.Dictionary[string, string]]::new()
    $r47Env['BLOB_STORAGE_PATH'] = $flowiseBlobCustom
    $r47Env['LOG_PATH'] = $flowiseLogCustom
    $r47Env['LETTA_DIR'] = $lettaCustom
    $r47Env['DATA_DIR'] = $openWebUICustom
    $r47Report = [StorageMap.Windows.Scanner]::Scan($r47Profile, $cancellation, $r47Env)
    Assert-Equal $r47Report.Apps.Count 3 'Flowise, Letta, and Open WebUI should be discovered on Windows.'
    $rFlowise = $r47Report.Apps | Where-Object Name -eq 'Flowise'
    Assert-Equal $rFlowise.Bytes 2560 'Flowise should combine default storage/uploads/logs with BLOB_STORAGE_PATH and LOG_PATH while excluding encryption.key and database.sqlite.'
    $rLetta = $r47Report.Apps | Where-Object Name -eq 'Letta'
    Assert-Equal $rLetta.Bytes 2560 'Letta should combine default and LETTA_DIR subdirectories while excluding credentials, pg_uri, settings.json, and sqlite.db.'
    $rOWUI = $r47Report.Apps | Where-Object Name -eq 'Open WebUI'
    Assert-Equal $rOWUI.Bytes 2560 'Open WebUI should combine default and DATA_DIR subdirectories while excluding webui.db, .webui_secret_key, and config.json.'

    # Round 48: Foundry Local, RamaLama ($RAMALAMA_STORE, $XDG_DATA_HOME\ramalama), Krita AI Diffusion & Podman AI Lab
    $r48Profile = Join-Path $fixture 'foundry-ramalama-krita-podman-profile'
    $ramalamaStoreCustom = Join-Path $fixture 'custom-ramalama-store'
    $ramalamaXdgCustom = Join-Path $fixture 'custom-ramalama-xdg'
    Add-FixtureFile (Join-Path $r48Profile '.foundry\cache\models\phi-4\model.onnx') 2048
    Add-FixtureFile (Join-Path $r48Profile '.foundry\config.json') 9999
    Add-FixtureFile (Join-Path $r48Profile '.local\share\ramalama\store\llama.gguf') 1024
    Add-FixtureFile (Join-Path $r48Profile 'AppData\Local\ramalama\store\qwen.gguf') 512
    Add-FixtureFile (Join-Path $r48Profile '.config\ramalama\ramalama.conf') 9999
    Add-FixtureFile (Join-Path $ramalamaStoreCustom 'models\mistral.gguf') 512
    Add-FixtureFile (Join-Path $ramalamaXdgCustom 'ramalama\store\gemma.gguf') 512
    Add-FixtureFile (Join-Path $r48Profile 'AppData\Roaming\krita\ai_diffusion\server\ComfyUI\models\flux.safetensors') 2048
    Add-FixtureFile (Join-Path $r48Profile 'AppData\Roaming\krita\ai_diffusion\logs\client.log') 512
    Add-FixtureFile (Join-Path $r48Profile 'AppData\Roaming\krita\ai_diffusion\settings.json') 9999
    Add-FixtureFile (Join-Path $r48Profile 'AppData\Roaming\krita\ai_diffusion\styles\custom.json') 8888
    Add-FixtureFile (Join-Path $r48Profile '.local\share\containers\podman-desktop\extensions-storage\redhat.ai-lab\models\granite.gguf') 2048
    Add-FixtureFile (Join-Path $r48Profile '.local\share\containers\podman-desktop\extensions-storage\redhat.ai-lab\user-catalog.json') 9999
    $r48Env = [Collections.Generic.Dictionary[string, string]]::new()
    $r48Env['RAMALAMA_STORE'] = $ramalamaStoreCustom
    $r48Env['XDG_DATA_HOME'] = $ramalamaXdgCustom
    $r48Report = [StorageMap.Windows.Scanner]::Scan($r48Profile, $cancellation, $r48Env)
    Assert-Equal $r48Report.Apps.Count 4 'Foundry Local, RamaLama, Krita AI Diffusion, and Podman AI Lab should be discovered on Windows.'
    $rFoundry = $r48Report.Apps | Where-Object Name -eq 'Foundry Local'
    Assert-Equal $rFoundry.Bytes 2048 'Foundry Local should scope strictly to .foundry\cache\models while excluding .foundry\config.json.'
    $rRama = $r48Report.Apps | Where-Object Name -eq 'RamaLama'
    Assert-Equal $rRama.Bytes 2560 'RamaLama should combine default stores with RAMALAMA_STORE and XDG_DATA_HOME\ramalama while excluding ramalama.conf.'
    $rKrita = $r48Report.Apps | Where-Object Name -eq 'Krita AI Diffusion'
    Assert-Equal $rKrita.Bytes 2560 'Krita AI Diffusion should measure server and logs while excluding settings.json and styles.'
    $rPodman = $r48Report.Apps | Where-Object Name -eq 'Podman AI Lab'
    Assert-Equal $rPodman.Bytes 2048 'Podman AI Lab should measure models while excluding user-catalog.json.'

    # Round 49: GitHub Copilot CLI, Mistral Vibe, Factory Droid
    $r49Profile = Join-Path $fixture 'r49-profile'
    $r49CopilotHome = Join-Path $fixture 'r49-copilot-home'
    $r49CopilotCache = Join-Path $fixture 'r49-copilot-cache'
    $r49XdgCache = Join-Path $fixture 'r49-xdg-cache'
    $r49VibeHome = Join-Path $fixture 'r49-vibe-home'
    Add-FixtureFile (Join-Path $r49Profile '.copilot\session-state\s1.json') 512
    Add-FixtureFile (Join-Path $r49Profile '.copilot\command-history-state\h1.json') 256
    Add-FixtureFile (Join-Path $r49Profile '.copilot\logs\cli.log') 256
    Add-FixtureFile (Join-Path $r49Profile '.copilot\plugin-data\p1.bin') 256
    Add-FixtureFile (Join-Path $r49Profile 'AppData\Local\copilot\c1.bin') 256
    Add-FixtureFile (Join-Path $r49Profile '.copilot\providers.json') 9999
    Add-FixtureFile (Join-Path $r49Profile '.copilot\config.json') 9999
    Add-FixtureFile (Join-Path $r49Profile '.copilot\mcp-oauth-config\oauth.json') 9999
    Add-FixtureFile (Join-Path $r49Profile '.copilot\mcp-secrets\secret.json') 9999
    Add-FixtureFile (Join-Path $r49Profile '.copilot\session-store.db') 9999
    Add-FixtureFile (Join-Path $r49CopilotHome 'session-state\s2.json') 512
    Add-FixtureFile (Join-Path $r49CopilotHome 'providers.json') 9999
    Add-FixtureFile (Join-Path $r49CopilotCache 'c2.bin') 512
    Add-FixtureFile (Join-Path $r49XdgCache 'copilot\c3.bin') 256

    Add-FixtureFile (Join-Path $r49Profile '.vibe\logs\session\s1.jsonl') 1024
    Add-FixtureFile (Join-Path $r49Profile '.vibe\.env') 9999
    Add-FixtureFile (Join-Path $r49Profile '.vibe\config.toml') 9999
    Add-FixtureFile (Join-Path $r49VibeHome 'logs\vibe.log') 512
    Add-FixtureFile (Join-Path $r49VibeHome '.env') 9999

    Add-FixtureFile (Join-Path $r49Profile '.factory\sessions\s1.jsonl') 1024
    Add-FixtureFile (Join-Path $r49Profile '.factory\logs\droid.log') 512
    Add-FixtureFile (Join-Path $r49Profile '.factory\cache\c1.bin') 512
    Add-FixtureFile (Join-Path $r49Profile '.factory\settings.json') 9999
    Add-FixtureFile (Join-Path $r49Profile '.factory\mcp.json') 9999
    Add-FixtureFile (Join-Path $r49Profile '.factory\hooks.json') 9999

    $r49Env = New-Object 'System.Collections.Generic.Dictionary[string,string]'
    $r49Env['COPILOT_HOME'] = $r49CopilotHome
    $r49Env['COPILOT_CACHE_HOME'] = $r49CopilotCache
    $r49Env['XDG_CACHE_HOME'] = $r49XdgCache
    $r49Env['VIBE_HOME'] = $r49VibeHome
    $r49Report = [StorageMap.Windows.Scanner]::Scan($r49Profile, $cancellation, $r49Env)

    $rCopilot = $r49Report.Apps | Where-Object Name -eq 'GitHub Copilot CLI'
    Assert-Equal $rCopilot.Bytes 2816 'GitHub Copilot CLI should measure safe subdirs and caches while excluding secrets and config.'

    $rVibe = $r49Report.Apps | Where-Object Name -eq 'Mistral Vibe'
    Assert-Equal $rVibe.Bytes 1536 'Mistral Vibe should measure logs and VIBE_HOME logs while excluding .env and config.toml.'

    $rDroid = $r49Report.Apps | Where-Object Name -eq 'Factory Droid'
    Assert-Equal $rDroid.Bytes 2048 'Factory Droid should measure sessions, logs, and cache while excluding settings.json, mcp.json, and hooks.json.'

    # Round 50: LocalAI, Crush, Auggie CLI
    $r50Profile = Join-Path $fixture 'r50-profile'
    $r50LocalAIBase = Join-Path $fixture 'r50-localai-base'
    $r50LocalAIModels = Join-Path $fixture 'r50-localai-models'
    $r50CrushData = Join-Path $fixture 'r50-crush-data'
    $r50XdgData = Join-Path $fixture 'r50-xdg-data'
    Add-FixtureFile (Join-Path $r50Profile 'AppData\Local\LocalAI\models\qwen.gguf') 1024
    Add-FixtureFile (Join-Path $r50Profile 'AppData\Local\LocalAI\backends\llama.dll') 512
    Add-FixtureFile (Join-Path $r50Profile 'AppData\Local\LocalAI\downloading\dl.part') 256
    Add-FixtureFile (Join-Path $r50Profile 'AppData\Local\LocalAI\configuration\api_keys.json') 9999
    Add-FixtureFile (Join-Path $r50Profile 'AppData\Local\LocalAI\data\chats.db') 9999
    Add-FixtureFile (Join-Path $r50LocalAIBase 'models\base.gguf') 512
    Add-FixtureFile (Join-Path $r50LocalAIBase 'configuration\secret.json') 9999
    Add-FixtureFile (Join-Path $r50LocalAIModels 'extra.gguf') 512

    Add-FixtureFile (Join-Path $r50Profile 'AppData\Local\crush\state.json') 1024
    Add-FixtureFile (Join-Path $r50Profile '.config\crush\crushrc') 9999
    Add-FixtureFile (Join-Path $r50CrushData 'sessions.db') 512
    Add-FixtureFile (Join-Path $r50XdgData 'crush\cache.json') 256

    Add-FixtureFile (Join-Path $r50Profile '.augment\sessions\s1.jsonl') 1024
    Add-FixtureFile (Join-Path $r50Profile '.augment\cache\idx.bin') 512
    Add-FixtureFile (Join-Path $r50Profile '.augment\logs\auggie.log') 512
    Add-FixtureFile (Join-Path $r50Profile '.augment\session.json') 9999
    Add-FixtureFile (Join-Path $r50Profile '.augment\settings.json') 9999

    $r50Env = New-Object 'System.Collections.Generic.Dictionary[string,string]'
    $r50Env['LOCALAI_BASE_PATH'] = $r50LocalAIBase
    $r50Env['LOCALAI_MODELS_PATH'] = $r50LocalAIModels
    $r50Env['CRUSH_GLOBAL_DATA'] = $r50CrushData
    $r50Env['XDG_DATA_HOME'] = $r50XdgData
    $r50Report = [StorageMap.Windows.Scanner]::Scan($r50Profile, $cancellation, $r50Env)

    $rLocalAI = $r50Report.Apps | Where-Object Name -eq 'LocalAI'
    Assert-Equal $rLocalAI.Bytes 2816 'LocalAI should measure models, backends, and downloading while excluding configuration and data.'

    $rCrush = $r50Report.Apps | Where-Object Name -eq 'Crush'
    Assert-Equal $rCrush.Bytes 1792 'Crush should measure AppData\Local\crush and env overrides while excluding crushrc.'

    $rAuggie = $r50Report.Apps | Where-Object Name -eq 'Auggie CLI'
    Assert-Equal $rAuggie.Bytes 2048 'Auggie CLI should measure sessions, cache, and logs while excluding session.json and settings.json.'

    # Round 51: JetBrains Junie, Pi Coding Agent, Chatbox
    $r51Profile = Join-Path $fixture 'r51-profile'
    $r51JunieHome = Join-Path $fixture 'r51-junie-home'
    $r51PiDir = Join-Path $fixture 'r51-pi-dir'
    $r51PiSessions = Join-Path $fixture 'r51-pi-sessions'
    Add-FixtureFile (Join-Path $r51Profile '.junie\sessions\s1\events.jsonl') 1024
    Add-FixtureFile (Join-Path $r51Profile '.junie\logs\junie.log') 512
    Add-FixtureFile (Join-Path $r51Profile '.junie\cache\update.zip') 512
    Add-FixtureFile (Join-Path $r51Profile '.junie\allowlist.json') 9999
    Add-FixtureFile (Join-Path $r51Profile '.junie\sandbox.json') 9999
    Add-FixtureFile (Join-Path $r51JunieHome 'sessions\s2.jsonl') 512
    Add-FixtureFile (Join-Path $r51JunieHome 'allowlist.json') 9999

    Add-FixtureFile (Join-Path $r51Profile '.pi\agent\sessions\s1.jsonl') 1024
    Add-FixtureFile (Join-Path $r51Profile '.pi\agent\auth.json') 9999
    Add-FixtureFile (Join-Path $r51PiDir 'sessions\s2.jsonl') 512
    Add-FixtureFile (Join-Path $r51PiDir 'auth.json') 9999
    Add-FixtureFile (Join-Path $r51PiSessions 's3.jsonl') 256

    Add-FixtureFile (Join-Path $r51Profile 'AppData\Roaming\xyz.chatboxapp.app\Cache\c1.bin') 1024
    Add-FixtureFile (Join-Path $r51Profile 'AppData\Roaming\xyz.chatboxapp.app\GPUCache\g1.bin') 512
    Add-FixtureFile (Join-Path $r51Profile 'AppData\Roaming\xyz.chatboxapp.app\config.json') 9999
    Add-FixtureFile (Join-Path $r51Profile 'AppData\Roaming\xyz.chatboxapp.app\IndexedDB\chats.ldb') 9999

    $r51Env = New-Object 'System.Collections.Generic.Dictionary[string,string]'
    $r51Env['JUNIE_HOME'] = $r51JunieHome
    $r51Env['PI_CODING_AGENT_DIR'] = $r51PiDir
    $r51Env['PI_CODING_AGENT_SESSION_DIR'] = $r51PiSessions
    $r51Report = [StorageMap.Windows.Scanner]::Scan($r51Profile, $cancellation, $r51Env)

    $rJunie = $r51Report.Apps | Where-Object Name -eq 'JetBrains Junie'
    Assert-Equal $rJunie.Bytes 2560 'JetBrains Junie should measure sessions, logs, cache, and JUNIE_HOME while excluding allowlist.json and sandbox.json.'

    $rPi = $r51Report.Apps | Where-Object Name -eq 'Pi Coding Agent'
    Assert-Equal $rPi.Bytes 1792 'Pi Coding Agent should measure sessions and env overrides while excluding auth.json.'

    $rChatbox = $r51Report.Apps | Where-Object Name -eq 'Chatbox'
    Assert-Equal $rChatbox.Bytes 1536 'Chatbox should measure rebuildable Electron caches while excluding config.json and IndexedDB.'

    # Round 52: Hermes Agent, Promptfoo, Rovo Dev CLI
    $r52Profile = Join-Path $fixture 'r52-profile'
    $r52HermesHome = Join-Path $fixture 'r52-hermes-home'
    $r52PromptfooCache = Join-Path $fixture 'r52-promptfoo-cache'
    $r52PromptfooConfig = Join-Path $fixture 'r52-promptfoo-config'
    Add-FixtureFile (Join-Path $r52Profile '.hermes\sessions\s1.jsonl') 1024
    Add-FixtureFile (Join-Path $r52Profile '.hermes\logs\hermes.log') 512
    Add-FixtureFile (Join-Path $r52Profile '.hermes\cache\c1.bin') 512
    Add-FixtureFile (Join-Path $r52Profile '.hermes\.env') 9999
    Add-FixtureFile (Join-Path $r52Profile '.hermes\SOUL.md') 9999
    Add-FixtureFile (Join-Path $r52Profile '.hermes\state.db') 9999
    Add-FixtureFile (Join-Path $r52HermesHome 'sessions\s2.jsonl') 512
    Add-FixtureFile (Join-Path $r52HermesHome '.env') 9999

    Add-FixtureFile (Join-Path $r52Profile '.promptfoo\cache\eval1.json') 1024
    Add-FixtureFile (Join-Path $r52Profile '.promptfoo\promptfoo.db') 9999
    Add-FixtureFile (Join-Path $r52Profile '.promptfoo\promptfoo.yaml') 9999
    Add-FixtureFile (Join-Path $r52PromptfooCache 'eval2.json') 512
    Add-FixtureFile (Join-Path $r52PromptfooConfig 'cache\eval3.json') 256
    Add-FixtureFile (Join-Path $r52PromptfooConfig 'promptfoo.db') 9999

    Add-FixtureFile (Join-Path $r52Profile '.rovodev\sessions\s1.jsonl') 1024
    Add-FixtureFile (Join-Path $r52Profile '.rovodev\logs\rovodev.log') 512
    Add-FixtureFile (Join-Path $r52Profile '.rovodev\cache\c1.bin') 512
    Add-FixtureFile (Join-Path $r52Profile '.rovodev\config.yml') 9999
    Add-FixtureFile (Join-Path $r52Profile '.rovodev\mcp.json') 9999

    $r52Env = New-Object 'System.Collections.Generic.Dictionary[string,string]'
    $r52Env['HERMES_HOME'] = $r52HermesHome
    $r52Env['PROMPTFOO_CACHE_PATH'] = $r52PromptfooCache
    $r52Env['PROMPTFOO_CONFIG_DIR'] = $r52PromptfooConfig
    $r52Report = [StorageMap.Windows.Scanner]::Scan($r52Profile, $cancellation, $r52Env)

    $rHermes = $r52Report.Apps | Where-Object Name -eq 'Hermes Agent'
    Assert-Equal $rHermes.Bytes 2560 'Hermes Agent should measure sessions, logs, cache, and HERMES_HOME while excluding .env, SOUL.md, and state.db.'

    $rPromptfoo = $r52Report.Apps | Where-Object Name -eq 'Promptfoo'
    Assert-Equal $rPromptfoo.Bytes 1792 'Promptfoo should measure cache and env overrides while excluding promptfoo.db and promptfoo.yaml.'

    $rRovoDev = $r52Report.Apps | Where-Object Name -eq 'Rovo Dev CLI'
    Assert-Equal $rRovoDev.Bytes 2048 'Rovo Dev CLI should measure sessions, logs, and cache while excluding config.yml and mcp.json.'

    # Round 53: Kimi Code CLI, Open Interpreter, Grok CLI
    $r53Profile = Join-Path $fixture 'r53-profile'
    $r53KimiShare = Join-Path $fixture 'r53-kimi-share'
    $r53InterpreterHome = Join-Path $fixture 'r53-interpreter-home'
    Add-FixtureFile (Join-Path $r53Profile '.kimi-code\sessions\s1.jsonl') 1024
    Add-FixtureFile (Join-Path $r53Profile '.kimi-code\logs\kimi.log') 512
    Add-FixtureFile (Join-Path $r53Profile '.kimi\cache\c1.bin') 512
    Add-FixtureFile (Join-Path $r53Profile '.kimi-code\config.toml') 9999
    Add-FixtureFile (Join-Path $r53Profile '.kimi\mcp.json') 9999
    Add-FixtureFile (Join-Path $r53KimiShare 'sessions\s2.jsonl') 512
    Add-FixtureFile (Join-Path $r53KimiShare 'config.toml') 9999

    Add-FixtureFile (Join-Path $r53Profile '.openinterpreter\sessions\s1.jsonl') 1024
    Add-FixtureFile (Join-Path $r53Profile '.openinterpreter\archived_sessions\a1.jsonl') 512
    Add-FixtureFile (Join-Path $r53Profile '.openinterpreter\logs\oi.log') 256
    Add-FixtureFile (Join-Path $r53Profile '.openinterpreter\auth.json') 9999
    Add-FixtureFile (Join-Path $r53Profile '.openinterpreter\logs_2.sqlite') 9999
    Add-FixtureFile (Join-Path $r53InterpreterHome 'sessions\s2.jsonl') 512
    Add-FixtureFile (Join-Path $r53InterpreterHome 'auth.json') 9999

    Add-FixtureFile (Join-Path $r53Profile '.grok\sessions\s1.jsonl') 1024
    Add-FixtureFile (Join-Path $r53Profile '.grok\logs\grok.log') 512
    Add-FixtureFile (Join-Path $r53Profile '.grok\cache\c1.bin') 512
    Add-FixtureFile (Join-Path $r53Profile '.grok\user-settings.json') 9999
    Add-FixtureFile (Join-Path $r53Profile '.grok\workspace-trust.json') 9999
    Add-FixtureFile (Join-Path $r53Profile '.grok\generated-media\img.png') 9999

    $r53Env = New-Object 'System.Collections.Generic.Dictionary[string,string]'
    $r53Env['KIMI_SHARE_DIR'] = $r53KimiShare
    $r53Env['INTERPRETER_HOME'] = $r53InterpreterHome
    $r53Report = [StorageMap.Windows.Scanner]::Scan($r53Profile, $cancellation, $r53Env)

    $rKimi = $r53Report.Apps | Where-Object Name -eq 'Kimi Code CLI'
    Assert-Equal $rKimi.Bytes 2560 'Kimi Code CLI should measure sessions, logs, cache, and KIMI_SHARE_DIR while excluding config.toml and mcp.json.'

    $rOI = $r53Report.Apps | Where-Object Name -eq 'Open Interpreter'
    Assert-Equal $rOI.Bytes 2304 'Open Interpreter should measure sessions, archived_sessions, logs, and INTERPRETER_HOME while excluding auth.json and logs_2.sqlite.'

    $rGrok = $r53Report.Apps | Where-Object Name -eq 'Grok CLI'
    Assert-Equal $rGrok.Bytes 2048 'Grok CLI should measure sessions, logs, and cache while excluding user-settings.json, workspace-trust.json, and generated-media.'

    # Round 54: Inspect AI, CodeBuddy, Arize Phoenix (100+ Windows Tools & 100 Env Overrides Milestone)
    $r54Profile = Join-Path $fixture 'r54-profile'
    $r54InspectCache = Join-Path $fixture 'r54-inspect-cache'
    $r54InspectLogs = Join-Path $fixture 'r54-inspect-logs'
    $r54XdgCache = Join-Path $fixture 'r54-xdg-cache'
    $r54CodeBuddyHome = Join-Path $fixture 'r54-codebuddy-home'
    $r54PhoenixDir = Join-Path $fixture 'r54-phoenix-dir'

    Add-FixtureFile (Join-Path $r54Profile 'AppData\Local\inspect_ai\Cache\gen1.json') 1024
    Add-FixtureFile (Join-Path $r54Profile '.cache\inspect_ai\gen2.json') 512
    Add-FixtureFile (Join-Path $r54InspectCache 'gen3.json') 512
    Add-FixtureFile (Join-Path $r54InspectLogs 'eval1.eval') 256
    Add-FixtureFile (Join-Path $r54XdgCache 'inspect_ai\gen4.json') 256

    Add-FixtureFile (Join-Path $r54Profile '.codebuddy\projects\p1.jsonl') 1024
    Add-FixtureFile (Join-Path $r54Profile '.codebuddy\logs\cb.log') 512
    Add-FixtureFile (Join-Path $r54Profile '.codebuddy\env.sh') 9999
    Add-FixtureFile (Join-Path $r54Profile '.codebuddy\.env') 9999
    Add-FixtureFile (Join-Path $r54CodeBuddyHome 'sessions\s2.jsonl') 512
    Add-FixtureFile (Join-Path $r54CodeBuddyHome 'env.sh') 9999

    Add-FixtureFile (Join-Path $r54Profile '.phoenix\traces\t1.parquet') 1024
    Add-FixtureFile (Join-Path $r54Profile '.phoenix\cache\c1.bin') 512
    Add-FixtureFile (Join-Path $r54Profile '.phoenix\phoenix.db') 9999
    Add-FixtureFile (Join-Path $r54Profile '.phoenix\.env') 9999
    Add-FixtureFile (Join-Path $r54PhoenixDir 'exports\e1.parquet') 512
    Add-FixtureFile (Join-Path $r54PhoenixDir 'phoenix.db') 9999

    $r54Env = New-Object 'System.Collections.Generic.Dictionary[string,string]'
    $r54Env['INSPECT_CACHE_DIR'] = $r54InspectCache
    $r54Env['INSPECT_LOG_DIR'] = $r54InspectLogs
    $r54Env['XDG_CACHE_HOME'] = $r54XdgCache
    $r54Env['CODEBUDDY_HOME'] = $r54CodeBuddyHome
    $r54Env['PHOENIX_WORKING_DIR'] = $r54PhoenixDir
    $r54Report = [StorageMap.Windows.Scanner]::Scan($r54Profile, $cancellation, $r54Env)

    $rInspect = $r54Report.Apps | Where-Object Name -eq 'Inspect AI'
    Assert-Equal $rInspect.Bytes 2560 'Inspect AI should measure caches and INSPECT_CACHE_DIR/INSPECT_LOG_DIR/XDG_CACHE_HOME.'

    $rCodeBuddy = $r54Report.Apps | Where-Object Name -eq 'CodeBuddy'
    Assert-Equal $rCodeBuddy.Bytes 2048 'CodeBuddy should measure projects, logs, and CODEBUDDY_HOME while excluding env.sh and .env.'

    $rPhoenix = $r54Report.Apps | Where-Object Name -eq 'Arize Phoenix'
    Assert-Equal $rPhoenix.Bytes 2048 'Arize Phoenix should measure traces, cache, and PHOENIX_WORKING_DIR exports while excluding phoenix.db and .env.'

    # Round 55: Fabric, ForgeCode, PearAI (120+ macOS Tools Milestone)
    $r55Profile = Join-Path $fixture 'r55-profile'
    $r55XdgConfig = Join-Path $fixture 'r55-xdg-config'

    Add-FixtureFile (Join-Path $r55Profile '.config\fabric\sessions\s1.json') 1024
    Add-FixtureFile (Join-Path $r55Profile '.config\fabric\logs\fabric.log') 512
    Add-FixtureFile (Join-Path $r55Profile '.config\fabric\.env') 9999
    Add-FixtureFile (Join-Path $r55Profile '.config\fabric\patterns\p1\system.md') 9999
    Add-FixtureFile (Join-Path $r55XdgConfig 'fabric\cache\c1.bin') 512
    Add-FixtureFile (Join-Path $r55XdgConfig 'fabric\.env') 9999

    Add-FixtureFile (Join-Path $r55Profile '.forge\sessions\s1.jsonl') 1024
    Add-FixtureFile (Join-Path $r55Profile 'forge\logs\forge.log') 512
    Add-FixtureFile (Join-Path $r55Profile '.forge\cache\c1.bin') 512
    Add-FixtureFile (Join-Path $r55Profile '.forge\.forge.db') 9999
    Add-FixtureFile (Join-Path $r55Profile '.forge\skills\s1.md') 9999

    Add-FixtureFile (Join-Path $r55Profile '.pearai\sessions\s1.json') 1024
    Add-FixtureFile (Join-Path $r55Profile 'AppData\Roaming\PearAI\Cache\c1.bin') 512
    Add-FixtureFile (Join-Path $r55Profile 'AppData\Roaming\PearAI\GPUCache\g1.bin') 512
    Add-FixtureFile (Join-Path $r55Profile '.pearai\config.json') 9999
    Add-FixtureFile (Join-Path $r55Profile 'AppData\Roaming\PearAI\User\globalStorage\state.vscdb') 9999

    $r55Env = New-Object 'System.Collections.Generic.Dictionary[string,string]'
    $r55Env['XDG_CONFIG_HOME'] = $r55XdgConfig
    $r55Report = [StorageMap.Windows.Scanner]::Scan($r55Profile, $cancellation, $r55Env)

    $rFabric = $r55Report.Apps | Where-Object Name -eq 'Fabric'
    Assert-Equal $rFabric.Bytes 2048 'Fabric should measure sessions, logs, and XDG_CONFIG_HOME cache while excluding .env and patterns.'

    $rForge = $r55Report.Apps | Where-Object Name -eq 'ForgeCode'
    Assert-Equal $rForge.Bytes 2048 'ForgeCode should measure sessions, logs, and cache while excluding .forge.db and skills.'

    $rPear = $r55Report.Apps | Where-Object Name -eq 'PearAI'
    Assert-Equal $rPear.Bytes 2048 'PearAI should measure sessions and Electron caches while excluding config.json and globalStorage.'

    # Round 56: Void, Oh My Pi, and ZCode read-only cache/session/log scopes & secret/DB exclusions
    $r56Profile = Join-Path $fixture 'r56-profile'
    Add-FixtureFile (Join-Path $r56Profile 'AppData\Roaming\Void\Cache\c1.bin') 1024
    Add-FixtureFile (Join-Path $r56Profile 'AppData\Roaming\Void\GPUCache\g1.bin') 512
    Add-FixtureFile (Join-Path $r56Profile 'AppData\Roaming\Void\logs\main.log') 512
    Add-FixtureFile (Join-Path $r56Profile 'AppData\Roaming\Void\User\globalStorage\state.vscdb') 9999
    Add-FixtureFile (Join-Path $r56Profile 'AppData\Roaming\Void\IndexedDB\db.ldb') 9999
    Add-FixtureFile (Join-Path $r56Profile 'AppData\Roaming\Void\analytics.json') 9999

    Add-FixtureFile (Join-Path $r56Profile '.omp\agent\sessions\s1.jsonl') 1024
    Add-FixtureFile (Join-Path $r56Profile '.omp\agent\logs\omp.log') 512
    Add-FixtureFile (Join-Path $r56Profile '.omp\agent\cache\c1.bin') 512
    Add-FixtureFile (Join-Path $r56Profile '.omp\agent\agent.db') 9999
    Add-FixtureFile (Join-Path $r56Profile '.omp\agent\auth.json') 9999
    Add-FixtureFile (Join-Path $r56Profile '.omp\agent\omp-web-auth.json') 9999
    Add-FixtureFile (Join-Path $r56Profile '.omp\omp-web\omp-desktop-signing.key') 9999

    Add-FixtureFile (Join-Path $r56Profile '.zcode\cli\log\cli.log') 512
    Add-FixtureFile (Join-Path $r56Profile '.zcode\cli\cache\c1.bin') 512
    Add-FixtureFile (Join-Path $r56Profile 'AppData\Roaming\ZCode\Cache\c1.bin') 512
    Add-FixtureFile (Join-Path $r56Profile 'AppData\Roaming\ZCode\GPUCache\g1.bin') 512
    Add-FixtureFile (Join-Path $r56Profile '.zcode\cli\db\db.sqlite') 9999
    Add-FixtureFile (Join-Path $r56Profile '.zcode\cli\config.json') 9999
    Add-FixtureFile (Join-Path $r56Profile 'AppData\Roaming\ZCode\User\globalStorage\state.vscdb') 9999

    $r56Report = [StorageMap.Windows.Scanner]::Scan($r56Profile, $cancellation)

    $rVoid = $r56Report.Apps | Where-Object Name -eq 'Void'
    Assert-Equal $rVoid.Bytes 2048 'Void should measure Electron caches and logs while excluding globalStorage, IndexedDB, and analytics.json.'

    $rOmp = $r56Report.Apps | Where-Object Name -eq 'Oh My Pi'
    Assert-Equal $rOmp.Bytes 2048 'Oh My Pi should measure sessions, logs, and cache while excluding agent.db, auth files, and signing key.'

    $rZcode = $r56Report.Apps | Where-Object Name -eq 'ZCode'
    Assert-Equal $rZcode.Bytes 2048 'ZCode should measure CLI/Desktop logs and Electron caches while excluding db.sqlite, config.json, and globalStorage.'

    # Round 57: Amazon Q, Qoder, and Browser Use (+ BROWSER_USE_CONFIG_DIR / BROWSER_USE_PROFILES_DIR)
    $r57Profile = Join-Path $fixture 'r57-profile'
    $r57BuConfig = Join-Path $fixture 'r57-bu-config'
    $r57BuProfiles = Join-Path $fixture 'r57-bu-profiles'

    Add-FixtureFile (Join-Path $r57Profile 'AppData\Local\amazon-q\logs\q.log') 1024
    Add-FixtureFile (Join-Path $r57Profile '.aws\amazonq\cache\c1.bin') 1024
    Add-FixtureFile (Join-Path $r57Profile 'AppData\Local\amazon-q\data.sqlite3') 9999
    Add-FixtureFile (Join-Path $r57Profile '.aws\amazonq\settings\mcp.json') 9999

    Add-FixtureFile (Join-Path $r57Profile '.qoder\logs\cli.log') 512
    Add-FixtureFile (Join-Path $r57Profile 'AppData\Roaming\Qoder\Cache\c1.bin') 1024
    Add-FixtureFile (Join-Path $r57Profile 'AppData\Roaming\Qoder\GPUCache\g1.bin') 512
    Add-FixtureFile (Join-Path $r57Profile 'AppData\Roaming\Qoder\User\globalStorage\state.vscdb') 9999
    Add-FixtureFile (Join-Path $r57Profile 'AppData\Roaming\Qoder\IndexedDB\db.ldb') 9999

    Add-FixtureFile (Join-Path $r57Profile '.config\browseruse\profiles\default\cache.bin') 512
    Add-FixtureFile (Join-Path $r57Profile '.config\browseruse\config.json') 9999
    Add-FixtureFile (Join-Path $r57BuConfig 'cache\c1.bin') 512
    Add-FixtureFile (Join-Path $r57BuConfig 'config.json') 9999
    Add-FixtureFile (Join-Path $r57BuProfiles 'p1\session.bin') 1024

    $r57Env = New-Object 'System.Collections.Generic.Dictionary[string,string]'
    $r57Env['BROWSER_USE_CONFIG_DIR'] = $r57BuConfig
    $r57Env['BROWSER_USE_PROFILES_DIR'] = $r57BuProfiles
    $r57Report = [StorageMap.Windows.Scanner]::Scan($r57Profile, $cancellation, $r57Env)

    $rAmazonQ = $r57Report.Apps | Where-Object Name -eq 'Amazon Q'
    Assert-Equal $rAmazonQ.Bytes 2048 'Amazon Q should measure logs and caches while excluding data.sqlite3 and mcp.json.'

    $rQoder = $r57Report.Apps | Where-Object Name -eq 'Qoder'
    Assert-Equal $rQoder.Bytes 2048 'Qoder should measure logs and Electron caches while excluding globalStorage and IndexedDB.'

    $rBrowserUse = $r57Report.Apps | Where-Object Name -eq 'Browser Use'
    Assert-Equal $rBrowserUse.Bytes 2048 'Browser Use should measure profiles, extensions, and caches across env overrides while excluding config.json.'

    # Round 58: Codebuff (+ CODEBUFF_DATA_DIR), Tabnine, and Mem0 (+ MEM0_DIR)
    $r58Profile = Join-Path $fixture 'r58-profile'
    $r58Codebuff = Join-Path $fixture 'r58-codebuff'
    $r58Mem0 = Join-Path $fixture 'r58-mem0'

    Add-FixtureFile (Join-Path $r58Profile '.config\manicode\chats\c1.json') 512
    Add-FixtureFile (Join-Path $r58Profile '.config\manicode\cache\c2.bin') 512
    Add-FixtureFile (Join-Path $r58Profile '.config\manicode\credentials.json') 9999
    Add-FixtureFile (Join-Path $r58Codebuff 'logs\cb.log') 1024
    Add-FixtureFile (Join-Path $r58Codebuff 'credentials.json') 9999

    Add-FixtureFile (Join-Path $r58Profile 'AppData\Roaming\TabNine\models\m1.bin') 1024
    Add-FixtureFile (Join-Path $r58Profile 'AppData\Roaming\TabNine\binaries\b1.exe') 512
    Add-FixtureFile (Join-Path $r58Profile 'AppData\Roaming\Code\User\globalStorage\tabnine.tabnine-vscode\binaries\b2.exe') 512
    Add-FixtureFile (Join-Path $r58Profile 'AppData\Roaming\TabNine\metrics.db') 9999
    Add-FixtureFile (Join-Path $r58Profile 'AppData\Roaming\TabNine\tabnine_config.json') 9999

    Add-FixtureFile (Join-Path $r58Profile '.mem0\cache\c1.bin') 1024
    Add-FixtureFile (Join-Path $r58Profile '.mem0\history.db') 9999
    Add-FixtureFile (Join-Path $r58Mem0 'vectors\v1.bin') 1024
    Add-FixtureFile (Join-Path $r58Mem0 'history.db') 9999
    Add-FixtureFile (Join-Path $r58Mem0 'config.json') 9999

    $r58Env = New-Object 'System.Collections.Generic.Dictionary[string,string]'
    $r58Env['CODEBUFF_DATA_DIR'] = $r58Codebuff
    $r58Env['MEM0_DIR'] = $r58Mem0
    $r58Report = [StorageMap.Windows.Scanner]::Scan($r58Profile, $cancellation, $r58Env)

    $rCodebuff = $r58Report.Apps | Where-Object Name -eq 'Codebuff'
    Assert-Equal $rCodebuff.Bytes 2048 'Codebuff should measure chats, cache, and CODEBUFF_DATA_DIR logs while excluding credentials.json.'

    $rTabnine = $r58Report.Apps | Where-Object Name -eq 'Tabnine'
    Assert-Equal $rTabnine.Bytes 2048 'Tabnine should measure models and binaries while excluding metrics.db and tabnine_config.json.'

    $rMem0 = $r58Report.Apps | Where-Object Name -eq 'Mem0'
    Assert-Equal $rMem0.Bytes 2048 'Mem0 should measure cache and MEM0_DIR vectors while excluding history.db and config.json.'

    # Round 59: Devin CLI (+ XDG_CACHE_HOME/devin), Sourcegraph Cody, and Plandex (+ PLANDEX_HOME)
    $r59Profile = Join-Path $fixture 'r59-profile'
    $r59XdgCache = Join-Path $fixture 'r59-xdg-cache'
    $r59Plandex = Join-Path $fixture 'r59-plandex'

    Add-FixtureFile (Join-Path $r59Profile '.cache\devin\c1.bin') 512
    Add-FixtureFile (Join-Path $r59Profile '.local\state\devin\s1.log') 512
    Add-FixtureFile (Join-Path $r59XdgCache 'devin\c2.bin') 1024
    Add-FixtureFile (Join-Path $r59Profile '.config\devin\auth.json') 9999
    Add-FixtureFile (Join-Path $r59Profile '.local\share\devin\cli\sessions.db') 9999

    Add-FixtureFile (Join-Path $r59Profile 'AppData\Roaming\Code\User\globalStorage\sourcegraph.cody-ai\cache\c1.bin') 1024
    Add-FixtureFile (Join-Path $r59Profile '.cache\cody\c2.bin') 1024
    Add-FixtureFile (Join-Path $r59Profile 'AppData\Roaming\Code\User\globalStorage\sourcegraph.cody-ai\cody_settings.json') 9999

    Add-FixtureFile (Join-Path $r59Profile '.plandex-home\cache\c1.bin') 1024
    Add-FixtureFile (Join-Path $r59Profile '.plandex-home\accounts.json') 9999
    Add-FixtureFile (Join-Path $r59Plandex 'logs\p.log') 1024
    Add-FixtureFile (Join-Path $r59Plandex 'auth.json') 9999

    $r59Env = New-Object 'System.Collections.Generic.Dictionary[string,string]'
    $r59Env['XDG_CACHE_HOME'] = $r59XdgCache
    $r59Env['PLANDEX_HOME'] = $r59Plandex
    $r59Report = [StorageMap.Windows.Scanner]::Scan($r59Profile, $cancellation, $r59Env)

    $rDevin = $r59Report.Apps | Where-Object Name -eq 'Devin CLI'
    Assert-Equal $rDevin.Bytes 2048 'Devin CLI should measure cache, state, and XDG_CACHE_HOME/devin while excluding .config/devin and sessions.db.'

    $rCody = $r59Report.Apps | Where-Object Name -eq 'Sourcegraph Cody'
    Assert-Equal $rCody.Bytes 2048 'Sourcegraph Cody should measure cache and logs while excluding cody_settings.json.'

    $rPlandex = $r59Report.Apps | Where-Object Name -eq 'Plandex'
    Assert-Equal $rPlandex.Bytes 2048 'Plandex should measure cache and PLANDEX_HOME logs while excluding accounts.json and auth.json.'

    # Round 60: AIChat, gptme, LLM CLI (120 Windows Tools Milestone)
    $r60Profile = Join-Path $fixture 'r60-profile'
    $r60AichatConfig = Join-Path $fixture 'r60-aichat-config'
    $r60AichatSessions = Join-Path $fixture 'r60-aichat-sessions'
    $r60AichatRags = Join-Path $fixture 'r60-aichat-rags'
    $r60GptmeLogs = Join-Path $fixture 'r60-gptme-logs'
    $r60XdgData = Join-Path $fixture 'r60-xdg-data'
    $r60LlmUserPath = Join-Path $fixture 'r60-llm-user-path'

    Add-FixtureFile (Join-Path $r60Profile 'AppData\Roaming\aichat\sessions\s1.yaml') 512
    Add-FixtureFile (Join-Path $r60Profile 'AppData\Roaming\aichat\rags\r1.yaml') 512
    Add-FixtureFile (Join-Path $r60Profile 'AppData\Roaming\aichat\config.yaml') 9999
    Add-FixtureFile (Join-Path $r60AichatConfig 'sessions\s2.yaml') 256
    Add-FixtureFile (Join-Path $r60AichatConfig 'config.yaml') 9999
    Add-FixtureFile (Join-Path $r60AichatSessions 's3.yaml') 256
    Add-FixtureFile (Join-Path $r60AichatRags 'r2.yaml') 512

    Add-FixtureFile (Join-Path $r60Profile 'AppData\Local\gptme\gptme\logs\c1\conversation.jsonl') 1024
    Add-FixtureFile (Join-Path $r60Profile '.config\gptme\config.toml') 9999
    Add-FixtureFile (Join-Path $r60GptmeLogs 'c2\conversation.jsonl') 512
    Add-FixtureFile (Join-Path $r60XdgData 'gptme\logs\c3\conversation.jsonl') 512

    Add-FixtureFile (Join-Path $r60Profile 'AppData\Roaming\io.datasette.llm\templates\t1.yaml') 512
    Add-FixtureFile (Join-Path $r60Profile 'AppData\Roaming\io.datasette.llm\gguf\m1.gguf') 512
    Add-FixtureFile (Join-Path $r60Profile 'AppData\Roaming\io.datasette.llm\keys.json') 9999
    Add-FixtureFile (Join-Path $r60Profile 'AppData\Roaming\io.datasette.llm\logs.db') 9999
    Add-FixtureFile (Join-Path $r60LlmUserPath 'llama-cpp\m2.gguf') 1024
    Add-FixtureFile (Join-Path $r60LlmUserPath 'keys.json') 9999
    Add-FixtureFile (Join-Path $r60LlmUserPath 'logs.db') 9999

    $r60Env = New-Object 'System.Collections.Generic.Dictionary[string,string]'
    $r60Env['AICHAT_CONFIG_DIR'] = $r60AichatConfig
    $r60Env['AICHAT_SESSIONS_DIR'] = $r60AichatSessions
    $r60Env['AICHAT_RAGS_DIR'] = $r60AichatRags
    $r60Env['GPTME_LOGS_HOME'] = $r60GptmeLogs
    $r60Env['XDG_DATA_HOME'] = $r60XdgData
    $r60Env['LLM_USER_PATH'] = $r60LlmUserPath
    $r60Report = [StorageMap.Windows.Scanner]::Scan($r60Profile, $cancellation, $r60Env)

    $rAichat = $r60Report.Apps | Where-Object Name -eq 'AIChat'
    Assert-Equal $rAichat.Bytes 2048 'AIChat should measure sessions, rags, and official env overrides while excluding config.yaml.'

    $rGptme = $r60Report.Apps | Where-Object Name -eq 'gptme'
    Assert-Equal $rGptme.Bytes 2048 'gptme should measure logs, GPTME_LOGS_HOME, and XDG_DATA_HOME/gptme/logs while excluding config.toml.'

    $rLlm = $r60Report.Apps | Where-Object Name -eq 'LLM CLI'
    Assert-Equal $rLlm.Bytes 2048 'LLM CLI should measure templates, gguf, and LLM_USER_PATH subdirs while excluding keys.json and logs.db.'

    # Round 61: MemPalace, AgentMemory, Shell-GPT
    $r61Profile = Join-Path $fixture 'r61-profile'
    $r61MempalacePath = Join-Path $fixture 'r61-mempalace-palace'
    $r61XdgData = Join-Path $fixture 'r61-xdg-data'
    $r61SgptChatCache = Join-Path $fixture 'r61-sgpt-chat-cache'
    $r61SgptCache = Join-Path $fixture 'r61-sgpt-cache'

    Add-FixtureFile (Join-Path $r61Profile '.mempalace\chroma\index.bin') 1024
    Add-FixtureFile (Join-Path $r61Profile '.mempalace\palace.db') 9999
    Add-FixtureFile (Join-Path $r61Profile '.mempalace\wings\default\hall_facts\f1.md') 9999
    Add-FixtureFile (Join-Path $r61MempalacePath 'drawers.bin') 1024

    Add-FixtureFile (Join-Path $r61Profile 'AppData\Roaming\agentmemory\cache\c1.bin') 512
    Add-FixtureFile (Join-Path $r61Profile 'AppData\Roaming\agentmemory\vectors\v1.bin') 512
    Add-FixtureFile (Join-Path $r61Profile 'AppData\Roaming\agentmemory\state_store.db') 9999
    Add-FixtureFile (Join-Path $r61XdgData 'agentmemory\logs\am.log') 1024

    Add-FixtureFile (Join-Path $r61Profile '.config\shell_gpt\chat_cache\c1.json') 512
    Add-FixtureFile (Join-Path $r61Profile '.config\shell_gpt\.sgptrc') 9999
    Add-FixtureFile (Join-Path $r61SgptChatCache 'c2.json') 512
    Add-FixtureFile (Join-Path $r61SgptCache 'req1.json') 1024

    $r61Env = New-Object 'System.Collections.Generic.Dictionary[string,string]'
    $r61Env['MEMPALACE_PALACE_PATH'] = $r61MempalacePath
    $r61Env['XDG_DATA_HOME'] = $r61XdgData
    $r61Env['CHAT_CACHE_PATH'] = $r61SgptChatCache
    $r61Env['CACHE_PATH'] = $r61SgptCache
    $r61Report = [StorageMap.Windows.Scanner]::Scan($r61Profile, $cancellation, $r61Env)

    $rMempalace = $r61Report.Apps | Where-Object Name -eq 'MemPalace'
    Assert-Equal $rMempalace.Bytes 2048 'MemPalace should measure chroma and MEMPALACE_PALACE_PATH while excluding palace.db and wings.'

    $rAgentMem = $r61Report.Apps | Where-Object Name -eq 'AgentMemory'
    Assert-Equal $rAgentMem.Bytes 2048 'AgentMemory should measure cache, vectors, and XDG_DATA_HOME logs while excluding state_store.db.'

    $rShellGpt = $r61Report.Apps | Where-Object Name -eq 'Shell-GPT'
    Assert-Equal $rShellGpt.Bytes 2048 'Shell-GPT should measure chat_cache, CHAT_CACHE_PATH, and CACHE_PATH while excluding .sgptrc.'

    # Round 62: DeepSeek Harness, ChromaDB Cache, LiteLLM Cache (140+ macOS Tools Milestone)
    $r62Profile = Join-Path $fixture 'r62-profile'
    $r62DshHome = Join-Path $fixture 'r62-dsh-home'
    $r62XdgCache = Join-Path $fixture 'r62-xdg-cache'
    $r62LitellmCache = Join-Path $fixture 'r62-litellm-cache'

    Add-FixtureFile (Join-Path $r62Profile '.dsh\sessions\s1\session.jsonl') 1024
    Add-FixtureFile (Join-Path $r62Profile '.dsh\profiles\web\cordis.patch.yml') 9999
    Add-FixtureFile (Join-Path $r62Profile '.dsh\auth.json') 9999
    Add-FixtureFile (Join-Path $r62DshHome 'logs\dsh.log') 1024
    Add-FixtureFile (Join-Path $r62DshHome 'auth.json') 9999

    Add-FixtureFile (Join-Path $r62Profile '.cache\chroma\onnx_models\all-MiniLM-L6-v2\model.onnx') 1024
    Add-FixtureFile (Join-Path $r62Profile '.cache\chroma\chroma.sqlite3') 9999
    Add-FixtureFile (Join-Path $r62XdgCache 'chroma\onnx_models\m2.onnx') 1024

    Add-FixtureFile (Join-Path $r62Profile '.litellm_cache\cache.db') 512
    Add-FixtureFile (Join-Path $r62Profile '.config\litellm\config.yaml') 9999
    Add-FixtureFile (Join-Path $r62LitellmCache 'c2.bin') 1024
    Add-FixtureFile (Join-Path $r62XdgCache 'litellm\c3.bin') 512

    $r62Env = New-Object 'System.Collections.Generic.Dictionary[string,string]'
    $r62Env['DSH_HOME'] = $r62DshHome
    $r62Env['XDG_CACHE_HOME'] = $r62XdgCache
    $r62Env['LITELLM_CACHE_DIR'] = $r62LitellmCache
    $r62Report = [StorageMap.Windows.Scanner]::Scan($r62Profile, $cancellation, $r62Env)

    $rDsh = $r62Report.Apps | Where-Object Name -eq 'DeepSeek Harness'
    Assert-Equal $rDsh.Bytes 2048 'DeepSeek Harness should measure sessions and DSH_HOME logs while excluding profiles and auth.json.'

    $rChroma = $r62Report.Apps | Where-Object Name -eq 'ChromaDB Cache'
    Assert-Equal $rChroma.Bytes 2048 'ChromaDB Cache should measure onnx_models and XDG_CACHE_HOME while excluding chroma.sqlite3.'

    $rLitellm = $r62Report.Apps | Where-Object Name -eq 'LiteLLM Cache'
    Assert-Equal $rLitellm.Bytes 2048 'LiteLLM Cache should measure .litellm_cache, LITELLM_CACHE_DIR, and XDG_CACHE_HOME while excluding config.yaml.'

    # Round 63: Composio, DVC Cache, MLflow
    $r63Profile = Join-Path $fixture 'r63-profile'
    $r63ComposioCache = Join-Path $fixture 'r63-composio-cache'
    $r63DvcSiteCache = Join-Path $fixture 'r63-dvc-site-cache'
    $r63MlflowArtifacts = Join-Path $fixture 'r63-mlflow-artifacts'
    $r63XdgCache = Join-Path $fixture 'r63-xdg-cache'

    Add-FixtureFile (Join-Path $r63Profile '.composio\cache\c1.bin') 512
    Add-FixtureFile (Join-Path $r63Profile '.composio\plugins\p1.js') 512
    Add-FixtureFile (Join-Path $r63Profile '.composio\user_data.json') 9999
    Add-FixtureFile (Join-Path $r63ComposioCache 'c2.bin') 1024

    Add-FixtureFile (Join-Path $r63Profile 'AppData\Local\iterative\dvc\Cache\obj1.bin') 512
    Add-FixtureFile (Join-Path $r63Profile '.config\dvc\config.local') 9999
    Add-FixtureFile (Join-Path $r63DvcSiteCache 'obj2.bin') 1024
    Add-FixtureFile (Join-Path $r63XdgCache 'dvc\obj3.bin') 512

    Add-FixtureFile (Join-Path $r63Profile '.cache\mlflow\m1.bin') 512
    Add-FixtureFile (Join-Path $r63Profile '.mlflow\credentials') 9999
    Add-FixtureFile (Join-Path $r63MlflowArtifacts 'model.pkl') 1024
    Add-FixtureFile (Join-Path $r63XdgCache 'mlflow\m2.bin') 512

    $r63Env = New-Object 'System.Collections.Generic.Dictionary[string,string]'
    $r63Env['COMPOSIO_CACHE_DIR'] = $r63ComposioCache
    $r63Env['DVC_SITE_CACHE_DIR'] = $r63DvcSiteCache
    $r63Env['MLFLOW_ARTIFACT_ROOT'] = $r63MlflowArtifacts
    $r63Env['XDG_CACHE_HOME'] = $r63XdgCache
    $r63Report = [StorageMap.Windows.Scanner]::Scan($r63Profile, $cancellation, $r63Env)

    $rComposio = $r63Report.Apps | Where-Object Name -eq 'Composio'
    Assert-Equal $rComposio.Bytes 2048 'Composio should measure cache, plugins, and COMPOSIO_CACHE_DIR while excluding user_data.json.'

    $rDvc = $r63Report.Apps | Where-Object Name -eq 'DVC Cache'
    Assert-Equal $rDvc.Bytes 2048 'DVC Cache should measure Cache, DVC_SITE_CACHE_DIR, and XDG_CACHE_HOME/dvc while excluding config.local.'

    $rMlflow = $r63Report.Apps | Where-Object Name -eq 'MLflow'
    Assert-Equal $rMlflow.Bytes 2048 'MLflow should measure cache, MLFLOW_ARTIFACT_ROOT, and XDG_CACHE_HOME/mlflow while excluding credentials.'

    # Round 64: Label Studio, ZenML, Weaviate Embedded (130+ Windows Tools Milestone)
    $r64Profile = Join-Path $fixture 'r64-profile'
    $r64LabelStudio = Join-Path $fixture 'r64-label-studio'
    $r64Zenml = Join-Path $fixture 'r64-zenml'
    $r64WeaviatePersist = Join-Path $fixture 'r64-weaviate-persist'
    $r64XdgCache = Join-Path $fixture 'r64-xdg-cache'
    $r64XdgData = Join-Path $fixture 'r64-xdg-data'

    Add-FixtureFile (Join-Path $r64Profile 'AppData\Local\label-studio\label-studio\media\img1.png') 512
    Add-FixtureFile (Join-Path $r64Profile 'AppData\Local\label-studio\label-studio\label_studio.sqlite3') 9999
    Add-FixtureFile (Join-Path $r64LabelStudio 'media\img2.png') 512
    Add-FixtureFile (Join-Path $r64LabelStudio 'export\batch.json') 1024
    Add-FixtureFile (Join-Path $r64LabelStudio 'label_studio.sqlite3') 9999

    Add-FixtureFile (Join-Path $r64Profile 'AppData\Local\zenml\local_stores\art1.bin') 512
    Add-FixtureFile (Join-Path $r64Profile 'AppData\Local\zenml\config.yaml') 9999
    Add-FixtureFile (Join-Path $r64Zenml 'local_stores\art2.bin') 1536
    Add-FixtureFile (Join-Path $r64Zenml 'config.yaml') 9999

    Add-FixtureFile (Join-Path $r64Profile '.cache\weaviate-embedded\weaviate.bin') 512
    Add-FixtureFile (Join-Path $r64WeaviatePersist 'index.db') 512
    Add-FixtureFile (Join-Path $r64XdgCache 'weaviate-embedded\bin2.bin') 512
    Add-FixtureFile (Join-Path $r64XdgData 'weaviate\shard1.bin') 512

    $r64Env = New-Object 'System.Collections.Generic.Dictionary[string,string]'
    $r64Env['LABEL_STUDIO_BASE_DATA_DIR'] = $r64LabelStudio
    $r64Env['ZENML_CONFIG_PATH'] = $r64Zenml
    $r64Env['PERSISTENCE_DATA_PATH'] = $r64WeaviatePersist
    $r64Env['XDG_CACHE_HOME'] = $r64XdgCache
    $r64Env['XDG_DATA_HOME'] = $r64XdgData
    $r64Report = [StorageMap.Windows.Scanner]::Scan($r64Profile, $cancellation, $r64Env)

    $rLabelStudio = $r64Report.Apps | Where-Object Name -eq 'Label Studio'
    Assert-Equal $rLabelStudio.Bytes 2048 'Label Studio should measure media and export directories while excluding label_studio.sqlite3.'

    $rZenml = $r64Report.Apps | Where-Object Name -eq 'ZenML'
    Assert-Equal $rZenml.Bytes 2048 'ZenML should measure local_stores while excluding config.yaml.'

    $rWeaviate = $r64Report.Apps | Where-Object Name -eq 'Weaviate Embedded'
    Assert-Equal $rWeaviate.Bytes 2048 'Weaviate Embedded should measure binary cache, PERSISTENCE_DATA_PATH, and XDG directories.'

    Write-Output 'Windows inventory fixture checks passed.'
}
finally {
    foreach ($junction in $knownJunctions) { [IO.Directory]::Delete($junction, $false) }
    Remove-Item -LiteralPath $fixture -Recurse -Force
}
