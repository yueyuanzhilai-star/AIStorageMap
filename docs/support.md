# macOS 第一阶段识别范围

以下为 macOS 端核心桌面 AI 客户端的安装包标识、基线版本与默认本地数据目录。核对只读取安装包版本信息与目录元数据。目录分类供用户理解占用，所有数据都按只读处理。

| 界面显示 | 安装包标识及基线版本 | 已核对的根目录 |
| --- | --- | --- |
| ChatGPT / Codex | `com.openai.codex`，ChatGPT.app 26.1120.50957 | `~/.codex`（含 `sessions`、`archived_sessions`、`cache`、`tmp`）、`~/Library/Application Support/Codex`、`~/Library/Application Support/com.openai.codex`、`~/Library/Caches/com.openai.codex`、`~/Library/HTTPStorages/com.openai.codex` |
| Claude | `com.anthropic.claudefordesktop`，Claude.app 4.23118.0 | `~/Library/Application Support/Claude`（含 `Cache`、`Code Cache`、`GPUCache`）、`~/Library/Caches/com.anthropic.claudefordesktop`、`~/Library/HTTPStorages/com.anthropic.claudefordesktop`、`~/Library/Logs/Claude` |
| Gemini 桌面版 | `com.google.GeminiMacOS`，Gemini.app 1.150.3.1601 | `~/Library/Application Support/com.google.GeminiMacOS`、`~/Library/Caches/com.google.GeminiMacOS`（含 `Logs`）、`~/Library/HTTPStorages/com.google.GeminiMacOS`、`~/Library/WebKit/com.google.GeminiMacOS` |

ChatGPT 与 Codex 的数据合并显示，避免对共用目录重复计量。即使未找到对应的桌面安装包，本地存在标准 Codex 会话目录时也可以识别为「Codex 本地数据」，此时版本留空。

当前识别范围是系统和用户的 Applications 文件夹及上表约定的本地数据目录。扫描器逐级检查路径，遇到符号链接、非目录的中间位置或读权限问题时，会报告未能扫描的位置。报告提供实际分配空间的估算值和文件逻辑大小。

旧版独立 ChatGPT、Claude Code、Gemini CLI、浏览器站点数据和自定义存储位置待验证，其他 macOS 版本也需要单独验收。
