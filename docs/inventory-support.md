# 编辑器、工作数据与本地模型

这些规则用于 macOS 只读计量。只读扫描不打开应用、会话数据库、模型服务或用户项目，也不改变原始文件。只有独立验证过的缓存规则才进入清理流程。

| 工具 | 读取的默认位置 | 处理建议 |
| --- | --- | --- |
| ChatGPT / Codex | `~/.codex/sessions`、`~/.codex/archived_sessions` 及已确认归属的桌面应用目录 | 本机会话和归档列为工作记录并默认保留。已确认可重建的两个图形缓存各有独立清理规则。 |
| ChatGPT Classic | `~/Library/Caches/com.openai.chat/org.sparkle-project.Sparkle/PersistentDownloads` | 更新下载只读计量，按独立应用显示并标为待核实。 |
| Claude Desktop | `~/Library/Application Support/Claude` 下的已知目录，包括 Cowork 的本机任务和虚拟机文件 | Cowork 的运行环境与任务资料分别计量，均列为建议保留。Claude Code 辅助程序按原有运行组件计量。 |
| Cursor / Grok Build | `~/.cursor`、`~/Library/Application Support/Cursor`，以及项目下的 `agent-transcripts` | 识别使用原 Cursor 标识的签名 Grok Build 应用。单列会话、全局与工作区状态、已知缓存和日志。会话和状态默认保留。 |
| Devin Desktop / Windsurf | `~/Library/Application Support/Devin`、`~/Library/Application Support/Windsurf`、`~/.codeium/windsurf`、旧版与新版扩展目录 | 分别显示 IDE 历史、扩展和诊断占用。IDE 状态和历史默认保留。 |
| Antigravity | `~/.gemini/antigravity`、`~/Library/Application Support/Antigravity` | 将 `brain` 中会话和产物单独计入工作记录，其余状态默认保留。 |
| Antigravity IDE | `~/.gemini/antigravity-ide`、`~/.antigravity-ide`、`~/Library/Application Support/Antigravity IDE` | 作为独立应用计量。图形缓存和网页响应缓存分别显示。工作记录和其余应用资料默认保留。 |
| Trae | `~/Library/Application Support/Trae` 与 `~/.trae` | 编辑历史、全局/工作区状态默认保留；组件缓存、网页缓存与日志单独列为待核实；缺失应用包时仅以 `GPUCache` 与 `Code Cache/js` 计量可能残留。 |
| Zed | `~/Library/Application Support/Zed`、`~/Library/Caches/Zed`、`~/Library/Logs/Zed` | AI 对话与线程、Copilot/语言运行时及扩展默认保留；缓存与日志列为待核实并在应用未安装时用于残留提示。 |
| Continue | `~/.continue`（`sessions`、`index`、`logs`、`config.yaml`、`config.json`） | 会话与配置文件默认保留；本地代码索引缓存与日志列为待核实。 |
| Cline | `~/Library/Application Support/Code/User/globalStorage/saoudrizwan.claude-dev` 与 `~/.cline/data` | 严格限定扩展专属目录与 `~/.cline/data`（不触碰通用 VS Code 状态）；任务与检查点默认保留，缓存列为待核实。 |
| Roo Code | `~/Library/Application Support/Code/User/globalStorage/rooveterinaryinc.roo-cline` | 严格限定扩展专属目录；任务、检查点与设置默认保留，缓存列为待核实。 |
| OpenCode | `~/.local/share/opencode` 与 `~/.config/opencode` | 保存会话和凭证的混合状态默认保留。日志单独列为待核实。 |
| Hugging Face 本地缓存 | `~/.cache/huggingface/hub`、`datasets`、`xet`、`assets` | 严格排除 `~/.cache/huggingface/token` 等凭据文件；模型与数据集默认保留，`xet` 与 `assets` 缓存列为待核实。 |
| Ollama | `~/.ollama/models` 与 `~/.ollama/logs` | 模型单独显示并默认保留，日志单独列为待核实。 |
| LM Studio | `~/.lmstudio/models`、`conversations`、`config-presets` | 模型、会话和预设默认保留。仅识别文档所列现代默认位置。 |

在本机以目录元数据确认了 Claude Desktop `4.23118.0` 的工作记录、运行组件，以及 Antigravity 与 Antigravity IDE `2.9.0` 各自的默认数据。应用名相近的两个客户端使用不同的安装包标识和存放位置。Cursor、Windsurf、OpenCode、Ollama 和 LM Studio 的计量由隔离测试样本覆盖。自定义存放位置、共享目录链接、云端历史和宿主机上其他工具的宽泛目录不计入这些规则。

Antigravity IDE 的应用资料目录与保留范围见 [Google Antigravity IDE 设置说明](https://antigravity.google/docs/ide-settings)。清理预览还会独立核实安装包、引擎版本和所选缓存的实际文件。

Devin Desktop 延续 Windsurf IDE。应用详情按已知旧版、新版目录归集，趋势沿用同一产品记录，当前用于只读统计。签名版 Grok Build `3.32.25` 沿用 Cursor 的应用标识和内部资料命名，两个已验证的缓存可以预览清理。全局状态和工作区状态可包含本地会话，均保留。 [Devin Desktop 官方迁移说明](https://docs.devin.ai/desktop/devin-desktop-faq#what-local-file-paths-does-the-application-read-from-and-write-to) · [Cursor 更名公告](https://forum.cursor.com/t/cursor-is-now-grok-build/179623) · [Cursor 全局状态说明](https://forum.cursor.com/t/conversation-data-missing-missing-blobs-on-multiple-agent-chats-cursor-3-27-22-macos/177044/5) · [Cursor 工作区状态说明](https://forum.cursor.com/t/no-source-control-providers-registered-after-restart-resolved-by-deleting-workspacestorage/158919/21)

原生 Gemini 桌面版将 CFNetwork 响应数据库及其辅助文件、`fsCachedData` 和 WebKit `NetworkCache` 标为网页资源缓存。缺少网络时这些内容可能仍有用途，扫描只计量占用。WebKit `WebsiteData` 和 HTTP 状态继续归入建议保留。

## ChatGPT Work 与 Codex 工作记录

本机签名核验过的 `ChatGPT.app` 使用 `com.openai.codex`，把 Chat、Work 和 Codex 放在同一桌面应用里。已确认的安装和数据目录只计入一次。应用详情会说明 Work 的本机占用暂无法单独计量。已知的 Codex 本机会话和归档路径继续作为工作记录计量，受保护的会话内容和云端历史不参与清理。Work 的账号记忆和本机 Codex 记忆各有保存机制。 [桌面应用迁移说明](https://help.openai.com/en/articles/20001276-moving-to-the-new-chatgpt-desktop-app) · [Work 与 Codex 的使用范围](https://help.openai.com/en/articles/20001275-chatgpt-work-and-codex) · [记忆机制](https://learn.chatgpt.com/docs/customization/memories)

## Claude Cowork 本机占用

Claude 详情将 `~/Library/Application Support/Claude/vm_bundles/claudevm.bundle/rootfs.img` 单列为 Cowork 运行环境。相邻的 `sessiondata.img` 和 `~/Library/Application Support/Claude/local-agent-mode-sessions` 归为 Cowork 任务资料。两项按实际分配块只读计量，列为建议保留。预热下载、其他虚拟机布局和未识别文件仍由所属的 Claude 应用资料计量。

签名核验过的 Claude Desktop `4.23118.0` 随附代码区分了系统镜像、会话盘和下载准备目录。该版本的镜像清单标注某本机系统镜像的逻辑大小为 10 GiB，实际文件占用取决于设备的分配块。虚拟机分类、稀疏镜像实际分配块计量和保护逻辑均通过隔离样本核对。这一分项的计量范围限于本机已识别的路径。 [Anthropic 本机虚拟机架构](https://www.anthropic.com/research/how-we-contain-claude) · [Cowork 本机任务与云端切换](https://support.claude.com/en/articles/15520349-use-claude-cowork-on-web-desktop-and-mobile) · [本机任务目录](https://support.claude.com/en/articles/13947068-assign-tasks-from-anywhere-in-claude-cowork)

## 存储历史

Antigravity IDE 与 Antigravity 各自计入本地存储历史，分别汇总总占用和变化。只有完整扫描才记录日期、应用标识和分配字节数。隔离测试重新打开存储历史后，单独读取到 Antigravity IDE 的模拟增长，并核对 Antigravity 的同期占用保持一致。

## 可能残留

残留页先核对 `/Applications` 和 `~/Applications` 的直属应用及其中可解析的替身，再显示明确归属且已经测量的目录。改名或通过替身找到的同标识应用仍视为已安装。遇到应用目录无法读取、安装包标识无法确认或替身无法解析时，界面会提示安装状态待核查，并提供存储详情入口。

Antigravity IDE 的残留统计限于 `~/Library/Application Support/Antigravity IDE/GPUCache` 和 `~/Library/Application Support/Antigravity IDE/Code Cache/js`。这两个位置已有 [macOS 只读核对和同版本引擎样本](cache-cleanup.md)。网页响应缓存、相邻目录、会话和扩展继续按原分类列在应用存储详情内。Antigravity IDE 的会话和工作目录归属另见 [Google Antigravity Hooks](https://antigravity.google/docs/hooks#managing-hooks-in-antigravity-ide)。残留页的目录与估算只供查看。

ChatGPT / Codex 的残留页只汇总已测量的 `~/Library/Caches/com.openai.codex`、`~/Library/Application Support/Codex/Default/GPUCache` 和 `~/Library/HTTPStorages/com.openai.codex`。须在安装清单完整且未找到对应桌面应用时才展示。存在 Codex 本机会话时，常规存储详情仍会显示会话和其他已知占用。会话、整个应用资料目录以及 Graphite 和其他用户配置的缓存均不计入残留合计。残留页只读，HTTP 存储仍受保护。独立清理范围见 [macOS 缓存清理](cache-cleanup.md)。

ChatGPT Classic 使用 `com.openai.chat`，与新版 ChatGPT 的应用标识独立。核验了官方 Classic `1.2026.183` 的签名和随附 Sparkle `2.8.1`，并通过该版本的源码核对更新下载路径。安装清单完整、未找到 Classic，且测得上述路径占用时，才列为可能残留。正在安装的更新目录、会话、账户资料和其他应用状态不计入这一项。计量与两个应用同名安装时的区分识别均由隔离样本验证。 [OpenAI 桌面应用迁移说明](https://help.openai.com/en/articles/20001276-moving-to-the-new-chatgpt-desktop-app) · [Sparkle 本机缓存路径](https://github.com/sparkle-project/Sparkle/blob/2.8.1/Sparkle/SPULocalCacheDirectory.m#L17-L30) · [Sparkle 更新下载子目录](https://github.com/sparkle-project/Sparkle/blob/2.8.1/Downloader/SPUDownloader.m#L122-L125)

口径依据见 [Claude Desktop 本地任务目录](https://support.claude.com/en/articles/13947068-assign-tasks-from-anywhere-in-claude-cowork)、[Cursor 状态目录](https://forum.cursor.com/t/unable-to-update-cursor-to-latest-version-both-nightly-and-stable/167614/7)、[Cursor 会话文件](https://forum.cursor.com/t/cant-access-chat-history-since-latest-update/158688/8)、[Windsurf IDE 配置](https://docs.windsurf.com/de/windsurf/cascade/hooks)、[Antigravity 会话和产物](https://antigravity.google/docs/hooks)、[Antigravity macOS 安装信息](https://formulae.brew.sh/api/cask/antigravity.json)、[OpenCode 默认数据库](https://opencode.ai/docs/cli/providers/#storage)、[OpenCode 日志](https://opencode.ai/docs/troubleshooting)、[Ollama 默认模型目录](https://docs.ollama.com/faq)、[LM Studio 模型目录](https://lmstudio.ai/docs/app/advanced/import-model)和 [LM Studio 会话](https://beta.lmstudio.ai/docs/app/basics/chat)。
