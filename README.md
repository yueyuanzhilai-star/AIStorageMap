# AI Storage Map

**English** | [简体中文](README.zh-CN.md)

**AI Storage Map** is a zero-dependency native desktop utility for inspecting, understanding, and safely managing the local disk footprint of AI desktop apps, coding CLIs, IDE agents, and local model runtimes on **macOS** (SwiftUI + POSIX/Darwin) and **Windows** (.NET Framework + WinForms / Win32 handle transactions).

Modern AI workflows silently accumulate tens of gigabytes across Electron/Chromium shader caches, compiled V8/WebAssembly caches, agent transcripts, VM bundles, and local GGUF/Ollama/Hugging Face weights. Most generic disk cleaners either miss AI-specific directories or blindly delete active state databases and offline caches. **AI Storage Map** separates **read-only storage visibility** from **cryptographically and structurally verified cache cleanup**.

<p align="center">
  <img src="docs/assets/overview-demo.png" alt="AI Storage Map — Sanitized Demo Storage Overview (macOS)" width="100%" />
</p>
<p align="center">
  <img src="docs/assets/detail-claude-demo.png" alt="AI Storage Map — Claude Location Review: Protected Cowork Runtime vs. Verified Previewable Cache" width="100%" />
</p>

## Design Principles & Safety Contract

- **Read-Only Discovery by Default**: Scanning reads directory and file metadata (`lstat` / Win32 file attributes) without opening chat databases, reading conversation contents, following symlinks/reparse points, or modifying user files. Hard links and overlapping roots are deduplicated by `(device, inode)` / Win32 file identity.
- **Preview Estimate ≠ Freed Disk Space**: Every screen and report strictly distinguishes **previewable reclaim estimates** from **actually freed space**. Moving a verified cache into the same-volume private Recovery vault keeps every byte recoverable on disk and is **never** counted or reported as freed disk space until you explicitly confirm permanent release.
- **Triple-Gated Cleanup Rules**: A directory only qualifies as previewable for cleanup when all three checks pass:
  1. **Publisher Code Signature**: Verified Apple `CFBundleIdentifier` + `Team ID` (or Authenticode publisher on Windows).
  2. **Semantic Version Compatibility Gate**: At or above the verified baseline within the same major app and embedded engine version.
  3. **Binary Cache Structure & Process Check**: Confirmed offline rebuildability with the matching upstream Electron/Chromium runtime, clean index shutdown state, exact block/chunk references, and target app not running.
- **Identity-Bound Recovery**: Before moving any verified cache or export archive, AI Storage Map records device/inode identities, file lengths, and digests. Cross-relaunch restoration refuses to overwrite newly regenerated caches or tampered files.

## Supported AI Tools & Runtimes

| Tool / Runtime | macOS Coverage | Windows Coverage | Default Policy |
| --- | --- | --- | --- |
| **ChatGPT / Codex** (`ChatGPT.app` & `~/.codex`) | Footprint, sessions, conflict detection, project attribution, verified `GPUCache` / `GraphiteDawnCache` / `DawnWebGPUCache` | Read-only footprint & session breakdown (`%USERPROFILE%\.codex`) | Sessions & state **Keep**; verified graphics caches **Previewable** |
| **ChatGPT Classic** | Read-only Sparkle `PersistentDownloads` & leftover check | — | **Needs Verification** (read-only) |
| **Claude Desktop** (incl. Cowork VM & tasks) | Footprint, Cowork VM sparse image vs. task data split, verified `Code Cache/js`, `wasm`, `GPUCache`, `GraphiteDawnCache` | Read-only footprint (`Local\Claude-Data` & `Roaming\Claude` separated from CLI) | Cowork & app state **Keep**; verified caches **Previewable** |
| **Claude Code CLI** (`~/.claude`) | Main/subagent session indexing + `Library/Caches/claude-cli-nodejs` & `.cache/claude-cli-nodejs` MCP log caches (`$XDG_CACHE_HOME`) | Read-only sessions, CLI versions & `AppData\Local\claude-cli-nodejs` MCP logs | Sessions **Keep**; MCP/debug logs **Needs Verification** |
| **Gemini Desktop & Web** | Native macOS app footprint + Chrome default profile IndexedDB (`gemini.google.com`) | — | **Keep** / **Needs Verification** (read-only) |
| **Gemini CLI** (`~/.gemini` & `~/.cache/.gemini`) | Main + subagent group indexing, project attribution, verified external group archive & restore | — | **Keep** (external copy & restore supported) |
| **Antigravity & Antigravity IDE** | Separate bundle tracking, `brain` workspace records, verified IDE `Code Cache/js` & `GPUCache` | Installer & isolated fixture verification harness | Workspace & state **Keep**; verified IDE caches **Previewable** |
| **Cursor / Grok Build** | Sessions, global/workspace storage, separated `state.vscdb.backup` fallback copy, verified `Code Cache/js` & `GPUCache` | Read-only footprint (`Roaming\Cursor` & `.cursor`) | Sessions & `state.vscdb` **Keep**; `state.vscdb.backup` **Needs Verification** |
| **Trae** (`Trae.app` & `~/.trae`) | History, workspace/global state, read-only component/web caches, logs, and leftover check | Read-only footprint (`Roaming\Trae` & `.trae`) | History & state **Keep**; caches/logs **Needs Verification** |
| **Zed** (`Zed.app`) | Assistant conversations/threads, Copilot/language runtimes, extensions, caches/logs & leftover check | — | Conversations & state **Keep**; caches/logs **Needs Verification** |
| **Continue** (`~/.continue`) | Session transcripts, code index cache, logs, and configuration | Read-only footprint & sessions (`.continue`) | Sessions & config **Keep**; index/logs **Needs Verification** |
| **Cline** (`saoudrizwan.claude-dev` & `~/.cline`) | Scoped VS Code extension tasks/checkpoints/cache & CLI `~/.cline/data` | Read-only tasks/checkpoints & extension state | Tasks & checkpoints **Keep**; cache **Needs Verification** |
| **Roo Code** (`rooveterinaryinc.roo-cline`) | Scoped VS Code extension tasks, checkpoints, cache, and settings | Read-only tasks/checkpoints & extension state | Tasks & checkpoints **Keep**; cache **Needs Verification** |
| **Devin Desktop / Windsurf** | Legacy & current IDE history, extensions, diagnostics | — | **Keep** (read-only) |
| **OpenCode** | `~/.local/share/opencode` & `~/.config/opencode` | Read-only `.local\share\opencode` & `.cache\opencode` (Unix XDG layout) | State **Keep**; caches/logs **Needs Verification** |
| **Hugging Face Cache** (`~/.cache/huggingface`) | Scoped `hub`, `datasets`, `xet`, and `assets` footprint (never touches `token`) | Scoped `hub`, `datasets`, `xet`, and `assets` footprint | Models & datasets **Keep**; transfer caches **Needs Verification** |
| **Ollama** | Model store footprint, verified local loopback inventory, exclusive reclaim estimation & tag removal | Read-only `.ollama\models` & `logs` footprint | Models **Keep** unless explicitly removed via verified local daemon |
| **LM Studio** | Models (`.lmstudio/models` & legacy `.cache/lm-studio/models`), orphaned `extensions/backends` runtimes, `server-logs`, conversations, presets, loaded instance & context length inspection | Read-only `.lmstudio\models`, legacy `.cache\lm-studio\models`, `extensions\backends`, `server-logs`, `conversations`, & `config-presets` | Models/conversations **Keep**; backend runtimes & `server-logs` **Needs Verification** |
| **llama.cpp** | `~/Library/Caches/llama.cpp` & `~/.cache/llama.cpp` (`-hf` GGUF model & Metal/OpenCL caches) | Read-only `AppData\Local\llama.cpp` | Models & caches **Keep** (read-only) |
| **ComfyUI** | `~/Documents/ComfyUI/{models,output}` & Desktop logs/caches (excludes root `.env`/config) | Read-only `Documents\ComfyUI\{models,output}`, `AppData\Local\Comfy-Desktop\ComfyUI-Shared` & `Roaming\ComfyUI` caches/logs | Models & outputs **Keep**; caches/logs **Needs Verification** |
| **Jan** | `Jan/data/{models,threads,logs}` & `jan/{models,threads,logs}` (strictly excludes `settings/`) | Read-only `Roaming\Jan\data\{models,threads,logs}` & `jan\{models,threads,logs}` (excludes `settings`) | Models & threads **Keep**; logs/caches **Needs Verification** |
| **Kilo Code** (`kilocode.kilo-code`) | Scoped VS Code/Cursor/Windsurf extension `tasks`, `checkpoints`, `cache`, and `settings` | Read-only `kilocode.kilo-code` extension `tasks`, `checkpoints`, `cache` | Tasks & checkpoints **Keep**; cache **Needs Verification** |
| **PyTorch / Whisper Cache** | `~/.cache/torch`, `~/.cache/whisper` (`$XDG_CACHE_HOME/whisper`), & `~/.cache/clip` local ML weights/hub cache | Read-only `.cache\torch`, `.cache\whisper` (`%XDG_CACHE_HOME%\whisper`), & `.cache\clip` | Models **Keep** (read-only) |
| **Goose** | Sessions, Whisper models, logs & Electron caches (strictly excludes `~/.config/goose` & `Block/goose/config` secrets) | Read-only `Block\goose\data`, `Goose` & `.local\share\goose` (excludes `config`) | Sessions & models **Keep**; caches/logs **Needs Verification** |
| **Playwright / Browser MCP** | `~/Library/Caches/ms-playwright` & `~/.cache/ms-playwright` browser binaries and MCP profiles | Read-only `AppData\Local\ms-playwright` | **Needs Verification** (read-only) |
| **uv Cache** (`uv` / `uvx` MCP) | `~/Library/Caches/uv` & `~/.cache/uv` MCP server environments and Python AI wheel cache | Read-only `AppData\Local\uv\cache` | **Needs Verification** (read-only) |
| **Aider** | `.aider/caches`, tags caches, and chat/input history (strictly excludes `.aider.conf.yml` & `.env`) | Read-only `AppData\Local\aider` & `.aider\caches` | History **Keep**; caches **Needs Verification** |
| **OpenHands** | `.openhands/sessions`, `.openhands/cache`, and `.openhands-state` | Read-only `.openhands` (sessions protected) & `.openhands-state` | Sessions & state **Keep**; cache **Needs Verification** |
| **Kiro** (`dev.kiro.desktop`) | `Kiro/User/globalStorage/kiro.kiroagent`, `workspaceStorage`, `History`, Electron caches, `logs`, & `~/.kiro` (excludes `~/.aws/sso/cache/kiro-auth-token.json`) | Read-only `Roaming\Kiro\{kiro.kiroagent,workspaceStorage,logs,Cache,GPUCache,Code Cache\js}` & `.kiro` | Agent sessions & state **Keep**; caches/logs **Needs Verification** |
| **Amp** | `.local/share/amp/threads`, `.cache/amp`, & `.cache/amp-desktop-updater` (strictly excludes `secrets.json`) | Read-only `.local\share\amp\threads`, `.cache\amp`, & `.cache\amp-desktop-updater` (excludes `secrets.json`) | Threads **Keep**; caches **Needs Verification** |
| **Qwen Code** (`QWEN_HOME`) | Scoped `.qwen/{projects,sessions,logs,cache,tmp}` + `QWEN_HOME` override (strictly excludes `.env`, `oauth_creds.json`, `settings.json`) | Read-only `.qwen\{projects,sessions,logs,cache,tmp}` + `QWEN_HOME` override | Sessions **Keep**; caches/logs **Needs Verification** |
| **Warp** (`dev.warp.Warp-Stable`) | `Application Support/dev.warp.Warp-Stable`, `Caches/dev.warp.Warp-Stable`, & `Logs/warp.log` + leftover check | Read-only `AppData\Local\warp\Warp\{data,logs}` | App state **Keep**; cache/logs **Needs Verification** |
| **Claude-Mem** (`~/.claude-mem`) | Scoped `claude-mem.db{,-wal,-shm}` + `chroma`/`vector-db` & `logs` (strictly excludes `settings.json` & `.env`) | Read-only `.claude-mem\{chroma,vector-db,logs}` (excludes `settings.json` & `.env`) | SQLite DB **Keep**; ChromaDB/logs **Needs Verification** |
| **FastEmbed / Chroma Cache** | `.cache/fastembed`, `Library/Caches/fastembed`, `.cache/chroma`, `Library/Caches/chroma` + `FASTEMBED_CACHE_PATH` | Read-only `.cache\fastembed`, `AppData\Local\fastembed`, `.cache\chroma`, `AppData\Local\chroma` + `FASTEMBED_CACHE_PATH` | Local embedding models **Keep** (read-only) |
| **oMLX** (`~/.omlx`) | Scoped `.omlx/cache` (Apple Silicon SSD KV-cache) & `.omlx/logs` (strictly excludes `settings.json`) | — | SSD KV-cache & logs **Needs Verification** (read-only) |
| **OpenClaw** (`OPENCLAW_STATE_DIR`) | Scoped `.openclaw/{agents,sessions,logs,tmp,cache}` + `OPENCLAW_STATE_DIR` override (strictly excludes `openclaw.json` & secrets) | Read-only `.openclaw\{agents,sessions,logs,tmp,cache}` + `OPENCLAW_STATE_DIR` override | Agents & sessions **Keep**; logs/tmp/cache **Needs Verification** |
| **ModelScope Cache** (`MODELSCOPE_CACHE`) | `.cache/modelscope/{hub,datasets}` + `MODELSCOPE_CACHE` override (zero credentials) | Read-only `.cache\modelscope\{hub,datasets}` + `MODELSCOPE_CACHE` override | Local models & datasets **Keep** (read-only) |
| **Draw Things** | Sandboxed `Containers/com.liuliu.draw-things/Data/{Documents/Models,Library/Caches}` (strictly excludes `Preferences` & tokens) | — | Models **Keep**; caches **Needs Verification** |
| **Docker Model Runner** (`MODELS_PATH`) | `.docker/models` + `MODELS_PATH` override (strictly excludes `.docker/config.json` registry auth) | Read-only `.docker\models` + `MODELS_PATH` override (excludes `.docker\config.json`) | Local GGUF OCI models **Keep** (read-only) |
| **AnythingLLM** | Scoped `anythingllm-desktop/storage/{models,lancedb,documents,direct-uploads,vector-cache,logs}` (strictly excludes `anythingllm.db` & `.env`) | Read-only `AppData\Roaming\anythingllm-desktop\storage\{models,lancedb,documents,direct-uploads,vector-cache,logs}` (excludes `anythingllm.db`) | Models/LanceDB/docs **Keep**; `vector-cache`/logs **Needs Verification** |
| **Cherry Studio** | Scoped `CherryStudio/Data/Files`, rebuildable Electron/WebGPU caches, `Library/Logs/CherryStudio`, & hidden `~/.cherrystudio` runtimes (strictly excludes `Local Storage`, `IndexedDB`, `Preferences`, & `config.json`) | Read-only `AppData\Roaming\CherryStudio\{Data\Files,Cache,Code Cache,GPUCache,DawnGraphiteCache,DawnWebGPUCache,blob_storage,Crashpad,logs}` & `.cherrystudio` (excludes `Local Storage` & `config.json`) | `Data/Files` & runtimes **Keep**; caches/logs **Needs Verification** |
| **MacWhisper** | Direct & App Store sandboxed `MacWhisper/models` + `Caches/com.goodsnooze.MacWhisper` (strictly excludes settings, `Preferences`, & saved transcripts) | — | Models **Keep**; caches **Needs Verification** |
| **GPT4All** | `Library/Application Support/nomic.ai/GPT4All` & Python `~/.cache/gpt4all` local GGUF models (zero credentials) | Read-only `AppData\Local\nomic.ai\GPT4All` & `.cache\gpt4all` | Local GGUF models **Keep** (read-only) |
| **Pinokio** | `~/pinokio/{drive,api,bin,cache,logs}` & rebuildable `Application Support/Pinokio` Electron caches (strictly excludes `Local Storage`, `IndexedDB`, `Preferences`, & `config.json`) | Read-only `pinokio\{drive,api,bin,cache,logs}` & `AppData\Roaming\Pinokio` caches (excludes `Local Storage` & `config.json`) | `drive`/`api`/`bin` **Keep**; caches/logs **Needs Verification** |
| **KaggleHub Cache** (`KAGGLEHUB_CACHE`) | `~/.cache/kagglehub` + `KAGGLEHUB_CACHE` override (strictly excludes `~/.kaggle/kaggle.json` API credentials) | Read-only `.cache\kagglehub` + `KAGGLEHUB_CACHE` override (excludes `.kaggle\kaggle.json`) | Local models & datasets **Keep** (read-only) |
| **Superwhisper** | Current (`~/superwhisper/{models,recordings}`) & legacy (`~/Documents/superwhisper/{models,recordings}`) + `Caches/com.superduper.superwhisper` (strictly excludes `settings/`, `modes/`, & `Preferences`) | — | Models & recordings **Keep**; cache **Needs Verification** |

## Interactive Storage Map & Sanitized Demo Mode

- **Three-Mode Interactive Composition Map, Squarified Space Treemap & Sparse Disk Accounting**: Switch between **By App**, **By Category**, and the interactive **Space Map** (Bruls–Huizing–van Wijk squarified treemap with two-level **All Apps → App Locations** drill-down, keyboard `Escape` back navigation, and full VoiceOver accessibility). Hover tiles or segments for live percentage inspection, filter with one-click category pills, compare **Protected Data** against **Previewable Estimate** (`Preview estimate · not freed yet`), and inspect **Disk Blocks vs. Logical Size** (highlighting unallocated sparse VM disk savings such as Claude Cowork `rootfs.img` and deduplicated hard-link counts on both macOS APFS and Windows NTFS).
- **Built-In Sanitized Demo Mode (`--demo`)**: Launch with `--demo` or click **Load Demo Data** from the welcome screen, header, or sidebar to render a deterministic 10-app (~`68.6 GB`) synthetic showcase under `~/...` with zero local disk reads/writes, zero trend pollution, and automatic routing of cleanup previews to **Cleanup Practice**—purpose-built for UI self-checks and public screenshots/screencasts.
- **Cleanup Practice Lab**: Generates isolated synthetic cache fixtures in a temporary directory so you can test preview, staging, and restoration without touching any real app directory.
- **Project-Level AI Footprint & Linked Git Worktrees**: Select a project folder to inspect build artifacts, dependencies, `.git` weight, associated Codex / Gemini CLI session disk usage, and all parallel linked git worktrees attached to `<project>/.git/worktrees/*` (both repo-local `.claude/worktrees` / `.worktrees` and external Codex / Cursor / Conductor / Windsurf worktrees, with duplicated build/deps bloat and push-safety shields).
- **External Drive Archive & Export Transfer**: Copy verified session groups or batch-transfer up to 32 `ZIP` / uncompressed POSIX `ustar` `TAR` exports to external APFS, HFS+, or exFAT volumes (using single-file `.asmarchive` packages on exFAT) with digest verification before staging or releasing local originals.
- **Local Storage Trends, Snapshot Diff (`--diff`) & Menu Bar Monitor**: Stores at most one path-free daily summary locally across all 48 AI/MCP tools (up to 365 days), compares any two saved snapshots to rank biggest growers, added/removed tools, and daily growth rate (in both SwiftUI **Storage Trends** and headless CLI `--diff`), and offers optional menu bar free-space display with opt-in growth alerts.
- **Privacy-Graded Reports**: Export **Standard** (omits raw file paths) or **Anonymized** (also omits app names, versions, and app-specific hints) local text reports.
- **Activity-Aware Data Age Stratification (`max(mtime, atime)` `<7d` / `7–30d` / `30–90d` / `>90d`)**: Groups allocated disk blocks by latest file activity (`max(mtime, atime)`) directly during the existing `fstatat` pass (zero extra syscalls) across the Overview strip, App Detail card, and `--json` / `--markdown` CLI output. Automatically distinguishes write-once immutable model weights (`30d+ On Disk` with APFS lazy-`atime` note) from rolling caches (`30d+ Inactive`) without ever changing protection rules.
- **Desktop Model Layer Inspector (`Ollama` & `Hugging Face Hub`)**: Surfaces shared layers, zero-ref orphaned blobs, interrupted downloads, and detached-snapshot exclusive bytes right inside the macOS App Detail view with one-click copyable official CLI guidance (`ollama list`, `huggingface-cli scan-cache` / `delete-cache`) and `0 B freed · Read-only` accounting.
- **Zero-Syscall Largest Individual Files Leaderboard (`--largest-files`)**: Pinpoints the biggest individual files (e.g., sparse `rootfs.img`, Ollama GGUF blobs, Hugging Face weights, or large session logs) directly from the existing `fstatat` scan pass across the Overview Top-5 card, App Detail Top-8 card (with read-only **Show in Finder**), and headless CLI `--largest-files` (`--json`, `--markdown`, `--anonymize`, `freedBytes: 0`).
- **Read-Only Storage Budget & CLI Threshold Gate (`--max-gb`, `--max-previewable-gb`)**: Set an optional local disk cap (`50 / 100 / 200 GB` presets in the macOS Overview gauge, or any GiB threshold in CLI). Emits the full diagnostic report and exits with code **`3`** when exceeded for cron, launchd, and coding-agent alerts while strictly keeping `freedBytes: 0`.
- **Zero-Syscall Cross-Tool Duplicate Candidate Radar (`--duplicates`)**: Spots multi-GB exact-size duplicate candidates across distinct inodes (e.g., the same GGUF model stored separately in LM Studio, Ollama, and Hugging Face Cache) during the existing `fstatat` scan pass while skipping POSIX hard links, never reading/hashing file contents, and keeping `freedBytes: 0`.
- **Official AI Environment Variable Overrides (`OLLAMA_MODELS`, `HF_HOME`, `LLAMA_CACHE`, `TORCH_HOME`, `UV_CACHE_DIR`, `PLAYWRIGHT_BROWSERS_PATH`, `XDG_*`)**: Automatically discovers custom or external-SSD model and cache directories across both macOS (including `--model-layers` & desktop Model Layers Inspector) and Windows while rejecting symlinks, broad OS roots, and `$HF_HOME/token` credentials.
- **Read-Only Time Machine Backup Bloat & Exclusion Audit (`--tm-audit` & Overview Desktop Card)**: Inspects Darwin POSIX `com.apple.metadata:com_apple_backup_excludeItem` xattrs (`getxattr` with `XATTR_NOFOLLOW`, walking ancestors safely) across re-downloadable AI models, caches, logs, and VM runtime images (`>= 10 MiB`) in both the macOS Liquid Glass **Time Machine Backup Audit** Overview card (with per-row and batch **Copy All tmutil Commands** buttons) and headless CLI `--tm-audit`, keeping user sessions and app state backed up (`freedBytes: 0`, never auto-runs `tmutil`).
- **Read-Only AI Agent Git Worktree Audit (`--worktrees`, Overview Card & Project Inspector)**: Pure zero-dependency Darwin POSIX (`lstat` / `openat(O_NOFOLLOW)` / `fstatat` / `libproc`) auditor for linked git worktrees across **Codex** (`~/.codex/worktrees` & `$CODEX_HOME/worktrees`), **Claude Code** (`~/.claude/worktrees` & repo-local `<repo>/.claude/worktrees` via `.git/worktrees/*/gitdir` sibling discovery), **Cursor** (`~/.cursor/worktrees`), **Conductor** (`~/conductor/workspaces`), and **Windsurf** (`~/.windsurf/worktrees`). Quantifies zero-syscall duplicated **Build & Deps Bloat** (`node_modules`, `.build`, `target`, `.venv`, `DerivedData`, `Pods`), aggregates parallel fan-out **By Repository**, parses Git `DIRC` v2/v3/v4 index metadata without touching `.git/index` mtime, guards non-regenerable local `.env`/`.pem`/`.key` files without reading contents, detects live processes via Darwin `proc_pidinfo`, and shields in-use, uncommitted, local-secret, unpushed, detached HEAD, locked, and recently active orphaned worktrees—never invoking `git`/`lsof` or emitting `rm -rf` / `--force` (`freedBytes: 0`).
- **Read-Only AI Runtime Staging, Old CLI Auto-Updater Versions & Crashpad Bloat Audit (`--runtime-versions` + Overview Card & macOS/Windows Parity)**: Pure zero-dependency Darwin POSIX + `libproc` (`proc_pidpath`) auditor surfaced in both the Liquid Glass Overview card (with one-click **Copy Markdown for Agent**) and headless CLI for `~/.local/share/claude/versions/*`, `~/.claude/remote/ccd-cli/*`, `~/.codex/computer-use/.refresh-*` (`$CODEX_HOME`), and `~/.cache/codex-runtimes/*`—shielding active symlinks, live processes, latest versions, and `< 24h` staging directories while flagging stale versions and staging leftovers with non-destructive `ls -ldh` inspection commands (never emitting `rm -rf`, `freedBytes: 0`). Also tracks Codex `Crashpad` & Windows `%LOCALAPPDATA%\OpenAI\Codex\runtimes`, plus `CODEX_HOME` and `CLAUDE_CONFIG_DIR` overrides.
- **Built-In Read-Only MCP Server (`--mcp` / `--mcp-server`)**: Zero-dependency stdio JSON-RPC 2.0 Model Context Protocol server exposing 5 strictly read-only tools (`scan_ai_storage`, `audit_model_layers`, `audit_git_worktrees`, `audit_runtime_versions`, `audit_time_machine`; all annotated `readOnlyHint: true`, `destructiveHint: false`, `freedBytes: 0`) for Claude Desktop, Claude Code, Codex, Cursor, Windsurf, and Antigravity (see [`llms.txt`](llms.txt)).
- **Zero-Syscall Cloud-Only / Dataless File Protection & Honest APFS Purgeable Breakdown**: Detects macOS `SF_DATALESS` (iCloud/FileProvider) and Windows OneDrive `Offline`/`RecallOnOpen`/`RecallOnDataAccess` placeholders directly from directory/stat metadata without ever opening or hydrating cloud files (`0 B` local, never inflating `sparseSavingsBytes`), and surfaces APFS purgeable vs. Finder available space in the macOS menu bar monitor.
- **9 Built-In Languages**: English, Simplified Chinese, Traditional Chinese, Japanese, Korean, German, French, Spanish, and Brazilian Portuguese (`754` verified strings per locale).

## Quick Start (macOS)

Requires **macOS 13.0+** and **Xcode** (zero external Swift package dependencies):

```bash
bash scripts/build-app.sh
open "dist/AI Storage Map.app"

# Optional: open directly in sanitized Demo Mode for UI preview / screen recording
open "dist/AI Storage Map.app" --args --demo
```

> Note: Locally built bundles use ad-hoc code signing (`codesign --sign -`) so anyone can build and run from source without a paid Apple Developer ID certificate.

### CLI Diagnostics, Runtime Version Audit (`--runtime-versions`), AI Agent Worktree Audit (`--worktrees`), Time Machine Audit (`--tm-audit`), Duplicate Radar (`--duplicates`), Storage Budget Gate (`--max-gb`), Model Layer Audit (`--model-layers`), Snapshot Diff (`--diff`), Largest Files (`--largest-files`), Agent Integration (`llms.txt`) & Test Suite

Both `storage-map-check` and the bundled `AIStorageMap` binary support zero-dependency headless reporting (`--json`, `--markdown`, `--model-layers`, `--diff`, `--largest-files`, `--duplicates`, `--tm-audit`, `--worktrees`, `--runtime-versions`, `--max-gb`, `--max-previewable-gb`, `--anonymize`, `--include-paths`, `--app`, `--top`) for terminal pipelines and local coding agents (see [`llms.txt`](llms.txt)):

```bash
# Run all 386 isolated unit tests
swift test

# Start the built-in 100% read-only MCP stdio server for coding agents (see llms.txt for mcpServers config)
"dist/AI Storage Map.app/Contents/MacOS/AIStorageMap" --mcp

# Emit structured JSON or GitHub-ready Markdown reports (100% read-only, freedBytes = 0)
"dist/AI Storage Map.app/Contents/MacOS/AIStorageMap" --json --include-paths
"dist/AI Storage Map.app/Contents/MacOS/AIStorageMap" --markdown --top 5
"dist/AI Storage Map.app/Contents/MacOS/AIStorageMap" --markdown --model-layers
"dist/AI Storage Map.app/Contents/MacOS/AIStorageMap" --markdown --diff
"dist/AI Storage Map.app/Contents/MacOS/AIStorageMap" --markdown --largest-files
"dist/AI Storage Map.app/Contents/MacOS/AIStorageMap" --markdown --duplicates
"dist/AI Storage Map.app/Contents/MacOS/AIStorageMap" --markdown --tm-audit
"dist/AI Storage Map.app/Contents/MacOS/AIStorageMap" --markdown --worktrees
"dist/AI Storage Map.app/Contents/MacOS/AIStorageMap" --markdown --runtime-versions
"dist/AI Storage Map.app/Contents/MacOS/AIStorageMap" --markdown --max-gb 100 --max-previewable-gb 10
"dist/AI Storage Map.app/Contents/MacOS/AIStorageMap" --markdown --anonymize

# Or invoke via SwiftPM (exits 3 when budget is exceeded, still emits full report)
swift run storage-map-check --demo --max-gb 50 --diff --model-layers --largest-files --duplicates --tm-audit --worktrees --runtime-versions --json

# Validate all 754 localized strings across 9 languages (source + built .app)
python3 scripts/check-localizations.py "dist/AI Storage Map.app"

# Run simulated Developer ID signing & notarization workflow tests
bash scripts/test-package-notarized-macos.sh

# Run clean zero-history open-source snapshot & forensic gate tests
bash scripts/test-export-clean-opensource.sh
```

## Quick Start (Windows)

Requires **Windows 10/11** with Windows PowerShell 5.1 and built-in `.NET Framework` (zero external dependencies):

```powershell
# Launch directly from source
powershell.exe -NoProfile -STA -File .\windows\Start-StorageMap.ps1

# Or build a standalone portable executable (dist\windows\AI Storage Map.exe)
powershell.exe -NoProfile -File .\windows\Build-WindowsApp.ps1 -OutputDirectory .\dist\windows
```

See [windows/README.md](windows/README.md) for isolated NTFS test suites.

## Repository Layout

- `Package.swift` — Zero-dependency Swift Package manifest (`StorageCore`, `AIStorageMap`, `storage-map-check`, `StorageCoreTests`)
- `Sources/StorageCore/` — Read-only scanner, signature & semantic version gates, Chromium/Electron cache parsers, handle-verified recovery vault, session/project attribution, external archive engine, local model inventory, and sanitized demo generator
- `Sources/StorageMapApp/` — Native SwiftUI/AppKit macOS desktop interface
- `Sources/StorageMapCheck/` — Read-only CLI summary executable
- `Resources/` — `Info.plist`, vector-generated `AppIcon.icns`, and 9 `.lproj` localization tables
- `Tests/StorageCoreTests/` — 386 isolated unit tests
- `llms.txt` — Read-only headless CLI reference for Claude Code, Codex, Cursor, and Gemini CLI agents
- `windows/` — Native C# / WinForms client and isolated NTFS transaction tests
- `scripts/` — Build, localization audit, synthetic storage benchmark, notarized packaging, and clean open-source snapshot export scripts
- `docs/` — Detailed technical specifications and isolated verification records

## Documentation

- [Roadmap & Verification Matrix](docs/roadmap-checklist.md)
- [macOS Cache Cleanup Rules & Rebuild Proofs](docs/cache-cleanup.md)
- [Supported Desktop Editors, Runtimes & Leftover Rules](docs/inventory-support.md)
- [Session Browser & Project Attribution](docs/session-review.md)
- [External Drive Archive & Portable `.asmarchive` Format](docs/external-archive.md)
- [Local Model Management (Ollama & LM Studio)](docs/local-model-management.md)
- [Scanner Benchmark (`12,000`-File Isolated Suite)](docs/performance.md)
- [Contributing Guidelines](CONTRIBUTING.md) · [Security Policy](SECURITY.md) · [Changelog](CHANGELOG.md)

## License

Released under the [MIT License](LICENSE).
