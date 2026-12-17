# 在原工具中查看会话

在「会话」中按应用、最近修改时间、大小或归档状态筛选，也可以输入项目文件夹名称或会话 ID。选择「空间占用最大优先」可以先核对大文件。展开一条会话后选择「在原工具中查看」。

| 来源 | 查看方式 |
| --- | --- |
| Codex | 普通会话使用完整 UUID 生成 `codex resume UUID`。已归档的会话在 Codex 的归档聊天列表中确认，系统找到 Codex 桌面应用时提供打开按钮。 [Codex CLI 源码](https://github.com/openai/codex/blob/main/codex-rs/tui/src/cli.rs) · [Codex 归档聊天](https://developers.openai.com/blog/mastering-codex-remote-for-engineering#8-keep-a-clean-chat-list) |
| Claude Code | 可按大小或父会话 ID 找到直接子会话及工作流子会话。查看子会话时，应用核对同一记录目录下的父会话文件，并生成指向该文件绝对路径的命令，由用户在原项目目录运行。父会话不可用时仍可在 Finder 定位子会话。 [Claude Code 会话恢复](https://code.claude.com/docs/en/sessions#resume-a-session) · [官方 SDK 的子会话目录](https://github.com/anthropics/claude-agent-sdk-python/blob/v0.2.189/src/claude_agent_sdk/_internal/sessions.py#L1375-L1386) |
| Gemini CLI | 在原项目运行 Gemini CLI，输入 `/resume`，在会话浏览器里比较 ID、日期及会话预览。主会话文件名包含短 ID。子会话详情提供可复制的父会话 ID，也可用它筛选同一父会话下的记录。Gemini 的删除操作还会移除相关计划、工具输出等数据。 [Gemini CLI 会话文档](https://geminicli.com/docs/cli/session-management/) · [v0.72.0 会话录制格式](https://github.com/google-gemini/gemini-cli/blob/v0.72.0/packages/core/src/services/chatRecordingService.ts#L753-L803) |

查看入口仅使用文件名和文件属性。打开系统终端或原应用时，AI Storage Map 不传入会话文件，也不自动执行复制的内容。命令可用性提示基于应用进程的 `PATH` 和常用安装位置，有自定义 shell 的用户可以切换到已配置的终端。此流程的测试使用无法普通读取的会话文件样本，不涉及真实会话内容或归档操作。

### Gemini CLI 原生操作验收

官方 `v0.72.0` 发布包的离线样本验证了 `/export-session` 可以导出当前主会话，独立工具文件不在导出内容中，目标路径已有文件时会被覆盖。原生导入写入了带新 ID 和时间戳的测试会话。测试全程使用隔离主目录。因没有登录凭据，已登录环境中的完整启动尚待验证。 [Gemini CLI 会话文档](https://geminicli.com/docs/cli/session-management/) · [原生导入与导出](https://github.com/google-gemini/gemini-cli/pull/26514)

同一版本的隔离样本复现了短 ID 前缀冲突。删除其中一个完整 ID 或应用过期保留规则时，也可能移除前八位相同的另一条较新会话及相关文件。AI Storage Map 的会话页保留逐文件查看及外置副本入口，原生删除和保留配置暂未接入。

### 归档 Gemini CLI 会话组

1. 展开 Gemini CLI 的 JSONL 主会话，点「复制会话及子会话…」，确认检查。应用读取所选及可能相关文件的首条记录，以完整会话标识核对归属。该记录可能含会话文字，界面只使用识别字段匹配文件。
2. 核对文件名单、子会话数量和预计复制大小。选择外置磁盘的目标文件夹，点「保存归档」才会写入副本。原文件留在原处。
3. 从「恢复副本」选择归档和目标文件夹。主会话恢复到新的归档目录，子会话恢复到其中按父会话完整 UUID 命名的子目录。恢复结果是单独的文件副本。

一次可保存一个主会话及最多 31 个直接记录的本地子会话。短 ID 相同的会话按完整标识区分。文件、归属或成员发生变化时，请重新检查。旧式 JSON 会话、无本地子会话的记录仍可单独保存。工具输出、日志、计划和其他附件位于独立目录，归档范围限于预览中列出的会话文件。 [Gemini CLI v0.72.0 会话录制实现](https://github.com/google-gemini/gemini-cli/blob/v0.72.0/packages/core/src/services/chatRecordingService.ts#L753-L842)

### Codex 原生归档验收

会话列表发现两个不同路径使用同一个完整 Codex 会话 ID 时，会给每个条目显示冲突提示。详情标明这次扫描找到的未归档和已归档文件数，并可在 Finder 分别定位和保存副本。发生冲突时，程序隐藏按 ID 打开的按钮，避免原工具选择另一份文件。

通过签名与下载摘要核验的 App Server `0.173.0`、本机客户端随附并经签名核验的 `0.171.0-alpha.13.2`，均在禁网的临时资料目录中完成指定合成会话的归档和取消归档。重启服务后恢复到原路径，文件内容逐字节一致，独立相邻会话未变化。另在两个方向分别放入不同内容的同目标文件，原生操作报告成功并覆盖目标原有内容。0.173.0 的两个接口也可处理选定会话的子会话。当前请求只能指定 `threadId`，无法绑定一组已确认的子会话或在文件操作时拒绝覆盖。因此界面保留在 Codex 中核对与另行保存外置副本的入口。 [原生归档](https://github.com/openai/codex/blob/rust-v0.173.0/codex-rs/app-server/src/request_processors/thread_processor.rs#L1877-L1959) · [原生恢复](https://github.com/openai/codex/blob/rust-v0.173.0/codex-rs/app-server/src/request_processors/thread_processor.rs#L2264-L2301) · [归档文件操作](https://github.com/openai/codex/blob/rust-v0.173.0/codex-rs/thread-store/src/local/archive_thread.rs#L90-L131) · [恢复文件操作](https://github.com/openai/codex/blob/rust-v0.173.0/codex-rs/thread-store/src/local/unarchive_thread.rs#L101-L167)

## 核对项目会话占用

先在「项目占用」选择文件夹，再点「核对会话占用」。应用分别显示 Codex 与 Gemini CLI 的会话文件数量和磁盘占用估算。已包含在所选项目里的会话文件略过，避免和项目占用重复计算。

同一项目经普通路径或 macOS 数据卷路径打开时，应用重新核对两个路径指向的目录身份，按实际目录归属计量。隔离测试验证两种打开方式均可核对正确的 Codex 与 Gemini CLI 会话，并排除名称相近的邻近项目。

- Codex 通过第一条会话元数据中的工作目录核对普通和已归档会话。
- Gemini CLI 核对 `projects.json` 和对应目录的 `.project_root`，计量主会话及 `chats/<父会话 UUID>/<子会话 UUID>.jsonl`。覆盖标准 `~/.gemini` 和 macOS 沙盒模式的 `~/.cache/.gemini`。会话正文不会被打开。缺少归属记载、标记有冲突或位置涉及符号链接时跳过。 [Gemini CLI v0.72.0 目录实现](https://github.com/google-gemini/gemini-cli/blob/v0.72.0/packages/core/src/config/storage.ts) · [Gemini CLI 项目登记实现](https://github.com/google-gemini/gemini-cli/blob/v0.72.0/packages/core/src/config/projectRegistry.ts)
- Claude Code 可以在会话列表按项目目录标签、会话 ID 或父会话 ID 查找。直接子会话与工作流子会话都按文件属性计量。签名版 CLI 在隔离环境中将两个不同项目映射到同一个目录标签，且工作树切换可能移动记录目录。项目页暂不按这类标签自动归集 Claude Code 历史会话。 [Claude Code 工作树记录位置](https://code.claude.com/docs/en/worktrees#transcript-location) · [官方 Agent SDK 实现](https://github.com/anthropics/claude-agent-sdk-python/blob/v0.2.189/src/claude_agent_sdk/_internal/sessions.py)
