# AI Storage Map for Windows

Windows 客户端使用系统内置 `.NET Framework` 和原生 Windows Forms 构建，零第三方运行时依赖。界面自动跟随 Windows 显示语言，内置简体中文、繁体中文和英文。

## 构建便携可执行文件

在项目根目录打开 Windows PowerShell 5.1，指定输出目录：

```powershell
powershell.exe -NoProfile -File .\windows\Build-WindowsApp.ps1 -OutputDirectory .\dist\windows
```

双击生成的 `AI Storage Map.exe` 即可运行（单文件可执行程序，仅依赖系统内置 `.NET Framework`）。构建脚本默认拒绝覆盖已有同名文件。

## 从源码直接启动

```powershell
powershell.exe -NoProfile -STA -File .\windows\Start-StorageMap.ps1
```

点击「开始扫描」可查看当前 Windows 用户默认路径下的 AI 工具占用明细，扫描支持随时取消。目前默认覆盖 11 类主流 AI 客户端、IDE 插件与本地模型目录，**对所有真实应用数据保持只读**：

| 应用 | 建议保留的工作记录 | 建议保留的其他状态 |
| --- | --- | --- |
| Codex | `%USERPROFILE%\.codex\sessions`、`archived_sessions`、`history.jsonl` | 默认 `.codex` 目录内的其他应用数据 |
| Claude Code | `%USERPROFILE%\.claude\projects`、`file-history`、`history.jsonl` | 默认 `.claude` 目录内的其他应用数据 |
| Claude Desktop | 已扫描的桌面版资料归入建议保留 | `AppData\Local\Claude-Data` 与 `AppData\Roaming\Claude`（与 Claude Code 分开计量） |
| Cursor | `%USERPROFILE%\.cursor\projects`、`AppData\Roaming\Cursor\projects` | `AppData\Roaming\Cursor` 与 `.cursor` 其他状态 |
| Trae | 已扫描的桌面配置与插件状态归入建议保留 | `AppData\Roaming\Trae` 与 `%USERPROFILE%\.trae` |
| Continue | `%USERPROFILE%\.continue\sessions` | `%USERPROFILE%\.continue` 其他配置与索引 |
| Cline | VS Code `globalStorage\saoudrizwan.claude-dev` 与 `.cline` 下的 `tasks`、`checkpoints` | 对应扩展专属目录其他状态（不扫描通用 VS Code 状态） |
| Roo Code | VS Code `globalStorage\rooveterinaryinc.roo-cline` 下的 `tasks`、`checkpoints` | 对应扩展专属目录其他状态 |
| Hugging Face Cache | — | `.cache\huggingface` 下的 `hub`、`datasets`、`xet`、`assets`（排除 `token` 凭据） |
| Ollama | — | `%USERPROFILE%\.ollama\models` 与 `logs`（排除私钥文件） |
| LM Studio | — | `%USERPROFILE%\.lmstudio\models`、`conversations` 与 `config-presets` |

计量口径为基于文件属性的逻辑大小；Win32 返回相同文件身份的多个硬链接仅计一次。遇到符号链接、Windows 重解析点（Reparse Points）、云端脱机占位文件、权限不足或超过目录深度上限时自动跳过并标记状态。

参考规范：[Codex 默认目录](https://developers.openai.com/codex/config-advanced) · [Codex 会话目录定义](https://github.com/openai/codex/blob/main/codex-rs/rollout/src/lib.rs) · [Claude Code 应用数据](https://code.claude.com/docs/en/claude-directory#application-data) · [Windows 重解析点规则](https://learn.microsoft.com/en-us/windows/win32/fileio/reparse-points-and-file-operations)

## 隔离样本自动化测试

以下测试仅在系统临时目录建立并清理隔离 NTFS 样本，绝不触碰真实用户资料：

```powershell
# 1. 扫描分类、硬链接去重、重解析点跳过与取消测试
powershell.exe -NoProfile -File .\windows\Test-StorageInventory.ps1

# 2. 清理演练跨进程暂存、恢复记录、同名冲突与身份保护测试
powershell.exe -NoProfile -File .\windows\Test-WindowsCleanupPractice.ps1

# 3. NTFS 目录句柄暂存事务与确认弹窗流程测试
powershell.exe -NoProfile -File .\windows\Test-WindowsCleanupTransfer.ps1
powershell.exe -NoProfile -File .\windows\Test-WindowsLiveCleanup.ps1
powershell.exe -NoProfile -File .\windows\Test-LiveCleanupWindow.ps1

# 4. 无界面编译校验与隐藏窗口交互回归
powershell.exe -NoProfile -File .\windows\Start-StorageMap.ps1 -VerifyOnly
powershell.exe -NoProfile -File .\windows\Test-InventoryWindow.ps1
```

## 清理演练与缓存事务边界

- **清理演练**：在应用自己的临时工作区（`%LOCALAPPDATA%\AI Storage Map\Cleanup Practice v1`）生成独立样本，用于体验「预览 → 移入同卷恢复区（此时仍占用磁盘空间）→ 跨重启身份核验恢复」的完整闭环。
- **真实缓存规则门禁**：底层按句柄移动事务（[Windows `FILE_RENAME_INFO`](https://learn.microsoft.com/en-us/windows/win32/api/winbase/ns-winbase-file_rename_info)）已就绪，但在目标 Windows 厂商客户端完成离线缓存重建闭环证明前，真实应用缓存清理入口保持关闭，详见 [Windows 清理验证说明](WindowsCleanupEvidence.md)。
