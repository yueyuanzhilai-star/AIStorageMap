# AI Storage Map

[English](README.md) | **简体中文**

**AI Storage Map** 是一款零第三方依赖的原生桌面 AI 存储空间可视化与安全缓存管理工具，支持 **macOS**（SwiftUI + POSIX/Darwin 原生接口）与 **Windows**（系统内置 `.NET Framework` + WinForms / Win32 目录句柄事务）。

日常同时使用多款桌面 AI 客户端、IDE 编程插件、Agent CLI 与本地大模型时，着色器缓存、V8/WebAssembly 编译缓存、长会话记录、虚拟机镜像与模型权重很容易在后台悄悄累积数十 GB。通用清理工具往往要么漏掉新兴 AI 目录，要么把包含会话状态、离线凭据的目录一刀切误删。**AI Storage Map** 将**默认只读的存储透视**与**经代码签名及离线重建证明的安全缓存清理**严格分离。

<p align="center">
  <img src="docs/assets/overview-demo-zh.png" alt="AI Storage Map — 内置脱敏演示空间总览（macOS）" width="100%" />
</p>
<p align="center">
  <img src="docs/assets/detail-claude-demo-zh.png" alt="AI Storage Map — Claude 分层处理建议：Cowork 保留项与可预览清理缓存" width="100%" />
</p>

## 核心安全准则

- **默认只读发现**：扫描仅读取目录与文件元数据（`lstat` / Win32 文件属性），不打开聊天数据库、不读取对话正文、不跟随符号链接或重解析点，也不改动任何用户文件。硬链接与重叠路径按 `(device, inode)` 或 Win32 文件身份自动去重。
- **预览估值 ≠ 已实际释放空间**：界面、日志与导出报告严格区分**「可安全清理的预览估值」**与**「已实际释放的空间」**。将缓存移入同卷私有恢复区期间，数据仍完整保留在磁盘上以便随时逐字节还原，**绝不将扫描估值或同卷暂存量虚报为已释放空间**；仅在用户显式确认永久释放后才真正腾出磁盘容量。
- **三重清理准入门禁**：任一缓存目录只有同时通过以下三项校验，才会进入可预览清理范围：
  1. **官方代码签名核验**：校验客户端及内嵌引擎的 `CFBundleIdentifier` + `Team ID`（Windows 端校验发行者签名）。
  2. **语义化版本兼容门禁**：版本处于最低已验证基线版本及以上的同主版本区间内，避免跨主版本未知目录结构误判。
  3. **底层二进制结构与运行态核验**：已通过同版本上游 Electron/Chromium 离线缓存重建证明，且当前目标应用已退出、缓存索引处于正常关闭状态、分块长度与引用关系完整匹配。
- **绑定文件身份的私有恢复区**：暂存前记录目录与分块的设备号、`inode`、大小和摘要；跨重启恢复时若原位置已被客户端重新生成缓存，或暂存文件被外部改动，均会拒绝覆盖并保留现场。

## 已支持的 AI 工具与运行时

| 工具 / 运行时 | macOS 支持范围 | Windows 支持范围 | 默认分级策略 |
| --- | --- | --- | --- |
| **ChatGPT / Codex**（`ChatGPT.app` 及 `~/.codex`） | 占用总览、会话冲突检测、项目级占用归属、已验证 `GPUCache` / `GraphiteDawnCache` / `DawnWebGPUCache` | 只读占用与会话统计（`%USERPROFILE%\.codex`） | 会话与应用状态**建议保留**；已验证图形缓存**可预览清理** |
| **ChatGPT Classic** | Sparkle 更新下载缓存只读计量与卸载残留识别 | — | **待核实**（只读） |
| **Claude Desktop**（含 Cowork 虚拟机与任务） | 占用总览、Cowork 稀疏镜像与任务资料拆分计量、已验证 `Code Cache/js`、`wasm`、`GPUCache`、`GraphiteDawnCache` | 只读占用统计（`Local\Claude-Data` 与 `Roaming\Claude`，与 CLI 分离） | Cowork 与状态**建议保留**；已验证缓存**可预览清理** |
| **Claude Code CLI**（`~/.claude`） | 主/子会话索引 + `Library/Caches/claude-cli-nodejs` 与 `.cache/claude-cli-nodejs` MCP 日志缓存（含 `$XDG_CACHE_HOME`） | 只读会话、CLI 版本与 `AppData\Local\claude-cli-nodejs` MCP 日志 | 会话**建议保留**；MCP/调试日志**待核实** |
| **Gemini 桌面版 & 网页版** | 原生桌面端目录计量 + Chrome 默认资料 `gemini.google.com` IndexedDB 只读统计 | — | **建议保留** / **待核实**（只读） |
| **Gemini CLI**（`~/.gemini` 及 `~/.cache/.gemini`） | 主会话与子会话组索引、项目级占用归属、外置盘整组备份与按原层级恢复 | — | **建议保留**（支持外置副本备份与恢复） |
| **Antigravity & Antigravity IDE** | 双标识独立识别、`brain` 工作记录单列、IDE 已验证 `Code Cache/js` 与 `GPUCache` | 安装包签名核验与隔离探测套件 | 工作记录与状态**建议保留**；已验证 IDE 缓存**可预览清理** |
| **Cursor / Grok Build** | 会话、全局/工作区状态、独立拆出 `state.vscdb.backup` 备用副本、已验证 `Code Cache/js` 与 `GPUCache` | 只读占用与项目记录统计（`Roaming\Cursor` 与 `.cursor`） | 会话与主库 `state.vscdb` **建议保留**；`state.vscdb.backup` **待核实** |
| **Trae**（`Trae.app` 及 `~/.trae`） | 编辑历史、全局/工作区状态、组件/网页缓存、诊断日志只读计量与残留检查 | 只读占用统计（`Roaming\Trae` 与 `.trae`） | 历史与状态**建议保留**；缓存与日志**待核实** |
| **Zed**（`Zed.app`） | AI 对话与线程、Copilot/语言运行时、扩展、系统缓存与日志只读计量及残留检查 | — | 对话与状态**建议保留**；缓存与日志**待核实** |
| **Continue**（`~/.continue`） | 会话记录、代码索引缓存、日志与配置文件只读拆分计量 | 只读会话与状态统计（`.continue`） | 会话与配置**建议保留**；索引与日志**待核实** |
| **Cline**（`saoudrizwan.claude-dev` 及 `~/.cline`） | 精确限定 VS Code 扩展 `tasks`/`checkpoints`/`cache` 与 `~/.cline/data`，不误扫通用 VS Code 数据 | 只读任务/检查点与扩展状态统计 | 任务与检查点**建议保留**；缓存**待核实** |
| **Roo Code**（`rooveterinaryinc.roo-cline`） | 精确限定 VS Code 扩展 `tasks`、`checkpoints`、`cache` 与配置只读计量 | 只读任务/检查点与扩展状态统计 | 任务与检查点**建议保留**；缓存**待核实** |
| **Devin Desktop / Windsurf** | 新旧目录归集、扩展与诊断日志只读计量 | — | **建议保留**（只读） |
| **OpenCode** | `~/.local/share/opencode` 与 `~/.config/opencode` | 只读 `.local\share\opencode` 与 `.cache\opencode`（跨平台 XDG 布局） | 状态**建议保留**；缓存与日志**待核实** |
| **Hugging Face 本地缓存**（`~/.cache/huggingface`） | 严格限定 `hub`、`datasets`、`xet` 与 `assets` 子目录（绝不触碰 `token` 凭据文件） | 严格限定 `hub`、`datasets`、`xet` 与 `assets` 只读统计 | 模型与数据集**建议保留**；传输缓存**待核实** |
| **Ollama** | 模型目录占用、签名核验回环服务清单、扣除共享权重后的独占释放量估算与标签移除 | 只读 `.ollama\models` 与 `logs` 统计 | 默认**建议保留**（仅经核验本地服务可确认移除） |
| **LM Studio** | 新旧模型路径（`.lmstudio/models` 与 `.cache/lm-studio/models`）、遗留 `extensions/backends` 运行时、`server-logs`、会话与预设占用 | 只读 `.lmstudio\models`、旧版 `.cache\lm-studio\models`、`extensions\backends`、`server-logs`、`conversations` 与 `config-presets` | 模型与会话**建议保留**；遗留后端运行时与 `server-logs` **待核实** |
| **llama.cpp** | `~/Library/Caches/llama.cpp` 与 `~/.cache/llama.cpp`（`-hf` GGUF 权重与 Metal/OpenCL 缓存） | 只读 `AppData\Local\llama.cpp` | 模型与缓存**建议保留**（只读） |
| **ComfyUI** | `~/Documents/ComfyUI/{models,output}` 与桌面端缓存/日志（严格排除根目录 `.env`/配置） | 只读 `Documents\ComfyUI\{models,output}`、`AppData\Local\Comfy-Desktop\ComfyUI-Shared` 与 `Roaming\ComfyUI` 缓存/日志 | 模型与输出**建议保留**；缓存与日志**待核实** |
| **Jan** | `Jan/data/{models,threads,logs}` 与 `jan/{models,threads,logs}`（严格排除 `settings/` 密钥） | 只读 `Roaming\Jan\data\{models,threads,logs}` 与 `jan\{models,threads,logs}`（排除 `settings`） | 模型与对话**建议保留**；日志与缓存**待核实** |
| **Kilo Code**（`kilocode.kilo-code`） | 精确限定 VS Code/Cursor/Windsurf 扩展 `tasks`、`checkpoints`、`cache` 与配置只读计量 | 只读 `kilocode.kilo-code` 扩展 `tasks`、`checkpoints`、`cache` | 任务与检查点**建议保留**；缓存**待核实** |
| **PyTorch / Whisper Cache** | `~/.cache/torch`、`~/.cache/whisper`（含 `$XDG_CACHE_HOME/whisper`）与 `~/.cache/clip` 本地 ML 模型与 Hub 缓存 | 只读 `.cache\torch`、`.cache\whisper`（含 `%XDG_CACHE_HOME%\whisper`）与 `.cache\clip` | 模型权重**建议保留**（只读） |
| **Goose** | 会话、本地 Whisper 模型、日志与桌面端缓存（严格排除 `~/.config/goose` 与 `Block/goose/config` 密钥目录） | 只读 `Block\goose\data`、`Goose` 与 `.local\share\goose`（排除 `config`） | 会话与模型**建议保留**；缓存与日志**待核实** |
| **Playwright / Browser MCP** | `~/Library/Caches/ms-playwright` 与 `~/.cache/ms-playwright` 无头浏览器及 MCP 配置缓存 | 只读 `AppData\Local\ms-playwright` | **待核实**（只读） |
| **uv Cache**（`uv` / `uvx` MCP） | `~/Library/Caches/uv` 与 `~/.cache/uv` 的 MCP 隔离环境与 Python AI 依赖缓存 | 只读 `AppData\Local\uv\cache` | **待核实**（只读） |
| **Aider** | `.aider/caches`、标签缓存与对话/输入历史（严格排除 `.aider.conf.yml` 与 `.env` 密钥） | 只读 `AppData\Local\aider` 与 `.aider\caches` | 历史**建议保留**；缓存**待核实** |
| **OpenHands** | `.openhands/sessions`、`.openhands/cache` 与 `.openhands-state` | 只读 `.openhands`（会话保护）与 `.openhands-state` | 会话与状态**建议保留**；缓存**待核实** |
| **Kiro**（`dev.kiro.desktop`） | `Kiro/User/globalStorage/kiro.kiroagent`、`workspaceStorage`、`History`、Electron 缓存、`logs` 与 `~/.kiro`（严格排除 `~/.aws/sso/cache/kiro-auth-token.json`） | 只读 `Roaming\Kiro\{kiro.kiroagent,workspaceStorage,logs,Cache,GPUCache,Code Cache\js}` 与 `.kiro` | Agent 会话与状态**建议保留**；缓存与日志**待核实** |
| **Amp** | `.local/share/amp/threads`、`.cache/amp` 与 `.cache/amp-desktop-updater`（严格排除 `secrets.json`） | 只读 `.local\share\amp\threads`、`.cache\amp` 与 `.cache\amp-desktop-updater`（排除 `secrets.json`） | 会话线程**建议保留**；缓存**待核实** |
| **Qwen Code**（支持 `QWEN_HOME`） | 严格限定 `.qwen/{projects,sessions,logs,cache,tmp}` 及 `QWEN_HOME` 覆盖（绝不触碰 `.env`、`oauth_creds.json`、`settings.json`） | 只读 `.qwen\{projects,sessions,logs,cache,tmp}` 及 `QWEN_HOME` 覆盖 | 会话**建议保留**；缓存与日志**待核实** |
| **Warp**（`dev.warp.Warp-Stable`） | `Application Support/dev.warp.Warp-Stable`、`Caches/dev.warp.Warp-Stable` 与 `Logs/warp.log` 及卸载残留检查 | 只读 `AppData\Local\warp\Warp\{data,logs}` | 应用状态**建议保留**；缓存与日志**待核实** |
| **Claude-Mem**（`~/.claude-mem`） | 严格限定 `claude-mem.db{,-wal,-shm}` + `chroma`/`vector-db` 与 `logs`（绝不触碰 `settings.json` 与 `.env`） | 只读 `.claude-mem\{chroma,vector-db,logs}`（排除 `settings.json` 与 `.env`） | SQLite 主库**建议保留**；ChromaDB/日志**待核实** |
| **FastEmbed / Chroma Cache** | `.cache/fastembed`、`Library/Caches/fastembed`、`.cache/chroma`、`Library/Caches/chroma` 及 `FASTEMBED_CACHE_PATH` | 只读 `.cache\fastembed`、`AppData\Local\fastembed`、`.cache\chroma`、`AppData\Local\chroma` 及 `FASTEMBED_CACHE_PATH` | 本地嵌入模型**建议保留**（只读） |
| **oMLX**（`~/.omlx`） | 严格限定 `.omlx/cache`（Apple Silicon SSD KV-Cache）与 `.omlx/logs`（绝不触碰 `settings.json`） | — | SSD KV 缓存与日志**待核实**（只读） |
| **OpenClaw**（支持 `OPENCLAW_STATE_DIR`） | 严格限定 `.openclaw/{agents,sessions,logs,tmp,cache}` 及 `OPENCLAW_STATE_DIR` 覆盖（绝不触碰 `openclaw.json` 与密钥） | 只读 `.openclaw\{agents,sessions,logs,tmp,cache}` 及 `OPENCLAW_STATE_DIR` 覆盖 | Agent 与会话**建议保留**；日志/临时/缓存**待核实** |
| **ModelScope 本地缓存**（支持 `MODELSCOPE_CACHE`） | `.cache/modelscope/{hub,datasets}` 及 `MODELSCOPE_CACHE` 覆盖（零凭据读取） | 只读 `.cache\modelscope\{hub,datasets}` 及 `MODELSCOPE_CACHE` 覆盖 | 本地模型与数据集**建议保留**（只读） |
| **Draw Things** | 沙盒容器 `Containers/com.liuliu.draw-things/Data/{Documents/Models,Library/Caches}`（严格排除 `Preferences` 与凭据） | — | 模型权重**建议保留**；缓存**待核实** |
| **Docker Model Runner**（支持 `MODELS_PATH`） | `.docker/models` 及 `MODELS_PATH` 覆盖（严格排除 `.docker/config.json` 镜像仓库鉴权） | 只读 `.docker\models` 及 `MODELS_PATH` 覆盖（排除 `.docker\config.json`） | 本地 GGUF OCI 模型**建议保留**（只读） |
| **AnythingLLM** | 严格限定 `anythingllm-desktop/storage/{models,lancedb,documents,direct-uploads,vector-cache,logs}`（绝不触碰 `anythingllm.db` 与 `.env`） | 只读 `AppData\Roaming\anythingllm-desktop\storage\{models,lancedb,documents,direct-uploads,vector-cache,logs}`（排除 `anythingllm.db`） | 模型/向量库/文档**建议保留**；`vector-cache` 与日志**待核实** |
| **Cherry Studio** | 严格限定 `CherryStudio/Data/Files`、可重建 Electron/WebGPU 缓存、`Library/Logs/CherryStudio` 与隐藏 `~/.cherrystudio` 运行时（绝不触碰 `Local Storage`、`IndexedDB`、`Preferences` 与 `config.json`） | 只读 `AppData\Roaming\CherryStudio\{Data\Files,Cache,Code Cache,GPUCache,DawnGraphiteCache,DawnWebGPUCache,blob_storage,Crashpad,logs}` 与 `.cherrystudio`（排除 `Local Storage` 与 `config.json`） | `Data/Files` 与运行时**建议保留**；缓存与日志**待核实** |
| **MacWhisper** | 直装版与 App Store 沙盒版 `MacWhisper/models` 及 `Caches/com.goodsnooze.MacWhisper`（严格排除设置、`Preferences` 与转写记录） | — | 转写模型**建议保留**；缓存**待核实** |
| **GPT4All** | `Library/Application Support/nomic.ai/GPT4All` 与 Python `~/.cache/gpt4all` 本地 GGUF 权重（零凭据） | 只读 `AppData\Local\nomic.ai\GPT4All` 与 `.cache\gpt4all` | 本地 GGUF 模型**建议保留**（只读） |
| **Pinokio** | `~/pinokio/{drive,api,bin,cache,logs}` 及可重建 `Application Support/Pinokio` Electron 缓存（严格排除 `Local Storage`、`IndexedDB`、`Preferences` 与 `config.json`） | 只读 `pinokio\{drive,api,bin,cache,logs}` 与 `AppData\Roaming\Pinokio` 缓存（排除 `Local Storage` 与 `config.json`） | `drive`/`api`/`bin` **建议保留**；缓存与日志**待核实** |
| **KaggleHub 缓存**（支持 `KAGGLEHUB_CACHE`） | `~/.cache/kagglehub` 及 `KAGGLEHUB_CACHE` 覆盖（绝不触碰 `~/.kaggle/kaggle.json` API 密钥） | 只读 `.cache\kagglehub` 及 `KAGGLEHUB_CACHE` 覆盖（排除 `.kaggle\kaggle.json`） | 本地模型与数据集**建议保留**（只读） |
| **Superwhisper** | 新旧路径 `~/superwhisper/{models,recordings}`、`~/Documents/superwhisper/{models,recordings}` 与 `Caches/com.superduper.superwhisper`（严格排除 `settings/`、`modes/` 与 `Preferences`） | — | 模型与录音**建议保留**；缓存**待核实** |

## 可视化交互与内置脱敏演示模式

- **三模式交互式存储地图、方格空间热力图与稀疏盘块对比**：主界面顶部并排展示**「受保护数据」**与**「可预览清理估值」**（明确标注「仅为预览估值 · 尚未释放空间」），支持一键切换**「按应用 / 按类别 / 空间热力图」**视图——其中**空间热力图**采用零依赖 Bruls–Huizing–van Wijk 方格树图算法，支持**全部应用 → 应用目录/类别**双层下钻、键盘 `Esc` 返回与完整 VoiceOver 无障碍播报；同时直观展示**「实际磁盘块与逻辑大小对比」**及**硬链接去重统计**（同时兼容 macOS APFS 稀疏虚拟机镜像与 Windows NTFS 稀疏/压缩文件，避免访达/资源管理器逻辑大小误判）。
- **内置脱敏演示模式（`--demo`）**：支持通过命令行 `--demo` 或在欢迎页、顶部栏、侧栏一键加载确定性的 10 款主流 AI 工具合成占用样本（约 `68.6 GB`，路径统一脱敏展示为 `~/...`），零磁盘读写、不写入本机历史趋势，并将清理体验安全引导至「清理演练」，方便功能自测与公开录屏截图。
- **清理演练（Cleanup Practice）**：在系统临时目录生成专用合成缓存样本，零风险体验「预览 → 确认暂存/清理 → 内容校验恢复」全流程。
- **项目级占用与关联并行 Git Worktree 透视**：选择任意本地开发目录，除了汇总构建产物、依赖、`.git` 体积与关联的 Codex / Gemini CLI 会话占用外，还支持一键只读核查挂载在该仓库 `.git/worktrees/*` 下的全部并行链接 Worktree（含仓库内 `.claude/worktrees` 与仓库外 `~/.codex/worktrees` / `~/.cursor/worktrees` / `~/conductor/workspaces` 等），直接拆出重复依赖/构建膨胀字节与未推送保护盾牌。
- **外置硬盘归档与导出包转移**：支持将会话组或最多 32 个 `ZIP` / 未压缩 POSIX `ustar` `TAR` 导出包备份至外置 APFS、HFS+ 或 exFAT 磁盘（exFAT 采用单文件 `.asmarchive` 格式并逐项回读校验），校验通过后方可暂存或释放本机原件。
- **本机趋势、快照对比（`--diff`）与菜单栏监控**：每日最多保存一份覆盖全部 48 类 AI/MCP 工具的不含路径匿名摘要（上限 365 天），支持在界面「存储趋势」或命令行 `--diff` 中对比任意两份快照，一眼定位最大增长工具、新增/移除工具与日均增幅，并可选开启菜单栏剩余空间显示与显著增长通知提醒。
- **隐私分级报告**：支持导出「标准报告」（省略原始路径）与「匿名报告」（同时隐去应用名称、版本与具体特征提示）。
- **活跃度感知数据账龄分层（`max(mtime, atime)` `7 天内` / `7–30 天` / `30–90 天` / `90 天以上`）**：复用扫描期 `fstatat` 元数据（零额外系统调用），按实际占用磁盘块的文件最近活动时间分层，并在总览条、应用详情页与 `--json` / `--markdown` 报告中自动区分不可变模型权重（「存盘超 30 天」并注明 APFS 延迟更新 `atime`）与滚动缓存（「30 天以上未活动」），仅作参考绝不改变保护规则。
- **桌面端只读模型层审计面板（Ollama & Hugging Face Hub）**：在 macOS 应用详情页直接可视化展示共享层、0 引用孤儿权重块、中断下载残留与游离快照独占体积，并提供一键复制官方 CLI 指引命令（`ollama list`、`huggingface-cli scan-cache` / `delete-cache`），严格坚持只读且 `已释放 0 B`。
- **零额外系统调用最大单文件排行榜（`--largest-files`）**：复用扫描期 `fstatat` 元数据，直接定位体积最大的单个文件（如稀疏 `rootfs.img`、Ollama GGUF 权重、Hugging Face 模型分片或异常膨胀的会话日志），覆盖总览页 Top 5 卡片、应用详情页 Top 8 卡片（支持只读「在访达中显示」）以及终端 `--largest-files`（支持 `--json`、`--markdown`、`--anonymize`，且 `freedBytes` 恒为 `0`）。
- **只读存储预算与 CLI 阈值门禁（`--max-gb`、`--max-previewable-gb`）**：在 macOS 总览页支持一键切换 `50 / 100 / 200 GB` 只读预算上限，终端支持任意 GiB 阈值检查——超限时完整输出 JSON/Markdown 报告并返回退出码 **`3`**，方便定时巡检或 Coding Agent 告警且绝不自动删文件（`freedBytes` 恒为 `0`）。
- **零额外系统调用跨工具疑似重复文件雷达（`--duplicates`）**：复用扫描期 `fstatat` 元数据，自动识别跨工具精确字节大小一致的不同 inode 文件（例如 LM Studio、Ollama、Hugging Face 重复存放的多 GB 模型权重），自动排除 POSIX 硬链接、绝不读取或哈希文件内容，且 `freedBytes` 恒为 `0`。
- **官方 AI 环境变量自定义目录自动发现（`OLLAMA_MODELS`、`HF_HOME`/`HF_HUB_CACHE`、`LLAMA_CACHE`、`TORCH_HOME`、`UV_CACHE_DIR`、`PLAYWRIGHT_BROWSERS_PATH`、`XDG_*`）**：双端（macOS 含 `--model-layers` 与桌面模型层审计面板 + Windows）自动追踪外置 SSD 或自定义目录下的模型与缓存，同时严格拒绝符号链接、宽泛系统根目录及 `$HF_HOME/token` 凭据文件。
- **只读 Time Machine 备份膨胀与排除属性审计（`--tm-audit` & 总览页桌面卡片）**：基于零依赖 Darwin POSIX `getxattr(..., XATTR_NOFOLLOW)` 检查 `com.apple.metadata:com_apple_backup_excludeItem` 及其父目录继承状态，同时覆盖 macOS 液态玻璃总览页**「时间机器备份审计」**卡片（支持单条与一键**复制全部 tmutil 命令**）及终端 `--tm-audit`，自动识别暴露在时间机器备份中的多 GB 可重下模型权重、缓存、日志与虚拟机运行镜像（`>= 10 MiB`），同时严格保留用户会话与应用状态不被建议排除（`freedBytes` 恒为 `0`，绝不自动执行 `tmutil`）。
- **只读 AI Agent Git Worktree 专项审计（`--worktrees`、总览页卡片与项目级透视）**：零依赖 Darwin POSIX（`lstat` / `openat(O_NOFOLLOW)` / `fstatat` / `libproc`）原生覆盖 **Codex**（`~/.codex/worktrees` 与 `$CODEX_HOME/worktrees`）、**Claude Code**（`~/.claude/worktrees` 及通过 `.git/worktrees/*/gitdir` 反向发现的仓库内 `<repo>/.claude/worktrees`）、**Cursor**（`~/.cursor/worktrees`）、**Conductor**（`~/conductor/workspaces`）与 **Windsurf**（`~/.windsurf/worktrees`）。零额外系统调用精确统计重复 `node_modules` / `.build` / `target` / `.venv` 的**依赖与构建膨胀字节**，支持**按代码仓库 / 按工作树**双视图透视，纯 POSIX 解析 Git `DIRC` v2/v3/v4 索引检测未提交改动（绝不触发 `git status` 改写索引时间）、零内容读取保护本地 `.env`/`.pem`/`.key` 凭据、通过 Darwin `proc_pidinfo` 识别活跃进程占用与近期孤儿工作树，自动屏蔽高风险工作树清理命令并彻底杜绝 `rm -rf` 与 `--force`（`freedBytes` 恒为 `0`）。
- **只读 AI 运行时暂存残留、CLI 旧版自动更新与 Crashpad 膨胀审计（`--runtime-versions` + 总览页卡片与 macOS/Windows 双端同步）**：零依赖 Darwin POSIX + `libproc`（`proc_pidpath`）原生巡检 `~/.local/share/claude/versions/*`、`~/.claude/remote/ccd-cli/*`、`~/.codex/computer-use/.refresh-*`（含 `$CODEX_HOME`）与 `~/.cache/codex-runtimes/*`，同步集成至液态玻璃总览卡片（支持一键**复制 Agent Markdown**），自动保护活跃软链、运行中进程、最新版本与 24 小时内暂存目录，绝不输出 `rm -rf`（`freedBytes` 恒为 `0`）；同步补全 macOS/Windows Codex `Crashpad`、Windows `%LOCALAPPDATA%\OpenAI\Codex\runtimes` 及 `CODEX_HOME` / `CLAUDE_CONFIG_DIR` 环境变量支持。
- **内置零依赖只读 MCP 服务端（`--mcp` / `--mcp-server`）**：原生实现 stdio JSON-RPC 2.0 Model Context Protocol 服务端，暴露 5 个严格只读工具（`scan_ai_storage`、`audit_model_layers`、`audit_git_worktrees`、`audit_runtime_versions`、`audit_time_machine`，全部标注 `readOnlyHint: true`、`destructiveHint: false`、`freedBytes: 0`），可直接接入 Claude Desktop、Claude Code、Codex、Cursor、Windsurf 与 Antigravity（配置示例见 [`llms.txt`](llms.txt)）。
- **零额外系统调用云端占位文件保护与 APFS 可清除空间诚实拆账**：直接通过 macOS `SF_DATALESS`（iCloud/FileProvider）与 Windows OneDrive `Offline`/`RecallOnOpen`/`RecallOnDataAccess` 属性跳过云端占位文件，绝不触发下载回源且不虚增本地占用或稀疏节省字节；菜单栏磁盘监控同步拆分显示 APFS 可清除空间与访达可用空间。
- **9 种语言原生本地化**：内置简体中文、繁体中文、英语、日语、韩语、德语、法语、西班牙语与巴西葡萄牙语（每种语言 `754` 条完整校验文案）。

## 从源码构建与验证（macOS）

要求 **macOS 13.0+** 与 **Xcode**（纯原生 SwiftUI / 系统接口，无任何第三方依赖）：

```bash
bash scripts/build-app.sh
open "dist/AI Storage Map.app"

# 可选：直接以内置脱敏演示模式启动（适合功能自测与公开录屏截图）
open "dist/AI Storage Map.app" --args --demo
```

> 说明：本地构建脚本默认使用临时自签名（`codesign --sign -`），无需付费 Apple Developer ID 证书即可直接编译运行。

```bash
# 运行全部 378 项隔离样本单元测试
swift test

# 启动内置纯只读 MCP stdio 服务端供编程 Agent 原生调用（配置见 llms.txt）
"dist/AI Storage Map.app/Contents/MacOS/AIStorageMap" --mcp

# 终端无头输出结构化 JSON 或 Markdown 拆账报告（纯只读，支持 Coding Agent 直接调用，详见 llms.txt）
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

# 或通过 SwiftPM 直接运行只读扫描（超预算时仍输出完整报告并返回退出码 3）
swift run storage-map-check --demo --max-gb 50 --diff --model-layers --largest-files --duplicates --tm-audit --worktrees --runtime-versions --json

# 校验源码及应用包内 9 种语言 × 754 条文案的一致性与占位符格式
python3 scripts/check-localizations.py "dist/AI Storage Map.app"

# 运行模拟 Developer ID 签名与 Apple 公证全分支测试
bash scripts/test-package-notarized-macos.sh

# 运行零历史纯净开源快照导出与隐私门禁回归测试
bash scripts/test-export-clean-opensource.sh
```

## 从源码启动与构建（Windows）

要求 **Windows 10/11**、Windows PowerShell 5.1 与系统内置 `.NET Framework`：

```powershell
# 直接从源码启动窗口
powershell.exe -NoProfile -STA -File .\windows\Start-StorageMap.ps1

# 或编译单文件便携版可执行程序（dist\windows\AI Storage Map.exe）
powershell.exe -NoProfile -File .\windows\Build-WindowsApp.ps1 -OutputDirectory .\dist\windows
```

Windows 隔离 NTFS 测试套件说明见 [windows/README.md](windows/README.md)。

## 技术文档导航

- [产品规划与验收矩阵](docs/roadmap-checklist.md) · [跨版本隔离验证记录](docs/release-validation.md)
- [macOS 缓存清理规则与离线重建证据](docs/cache-cleanup.md) · [详情页三级处理建议](docs/storage-review.md)
- [桌面客户端、本地模型与卸载残留识别范围](docs/inventory-support.md) · [命令行工具只读扫描](docs/cli-support.md)
- [会话浏览器与项目会话占用核对](docs/session-review.md) · [外置硬盘归档与 `.asmarchive` 格式](docs/external-archive.md)
- [本地模型管理（Ollama & LM Studio）](docs/local-model-management.md) · [存储趋势与菜单栏监控](docs/storage-trends.md)
- [12,000 文件隔离扫描性能基线](docs/performance.md) · [macOS 签名与公证脚本说明](docs/signing-macos.md)
- [贡献指南](CONTRIBUTING.md) · [安全策略](SECURITY.md) · [版本演进记录](CHANGELOG.md)

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
