# 命令行工具的只读扫描

Claude Code 和 Gemini CLI 使用独立应用条目。扫描依据当前用户主目录中的已知数据位置，无需运行 CLI，也不会从数据目录推断已安装版本。符号链接不会作为识别依据，扫描不会跟随它们。

| 工具 | 会话与工作记录 | 需要保留的其他应用状态 |
| --- | --- | --- |
| Claude Code | `~/.claude/projects`、`file-history`、`history.jsonl` | `~/.claude` 的其他状态、设置与插件 |
| Gemini CLI | `~/.gemini/history`、`tmp/<项目>/chats`、`checkpoints`、`shell_history` | 已识别的 `tmp` 剩余内容、设置与扩展 |

Gemini CLI 的 `tmp` 可以包含会话、计划和检查点，因此使用「应用数据」或「会话与工作记录」分类。扫描按已知子目录计量，避免把共享根目录 `.gemini` 下其他工具的数据计给 Gemini CLI。已单独统计的工作记录不会重复计入父目录。

Gemini CLI 在 macOS 沙盒模式下也会使用 `~/.cache/.gemini` 存储运行数据。会话索引和总览支持此位置。所选项目的精确关联可在项目页主动核对。 [Gemini CLI v0.72.0 运行目录](https://github.com/google-gemini/gemini-cli/blob/v0.72.0/packages/core/src/config/storage.ts) · [项目会话核对](session-review.md#核对项目会话占用)

扫描读取目录项、文件大小和权限等元数据。源文件内容以及终端的自定义配置目录不在识别范围内。这个版本的清理规则只适用于经过重建验证的桌面缓存。

[Claude Code 本地数据目录](https://code.claude.com/docs/en/claude-directory#application-data) · [Gemini CLI 会话管理](https://geminicli.com/docs/cli/session-management/) · [Gemini CLI 检查点](https://geminicli.com/docs/cli/checkpointing/) · [Gemini CLI 设置与本地 Shell 历史](https://geminicli.com/docs/reference/configuration/)
