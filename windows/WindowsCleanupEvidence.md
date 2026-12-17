# Windows 清理验收范围

托管 Windows 已使用和 Claude 安装包一致的官方 Electron 44.9.3 / Chromium 152.0.7977.167，在断网的合成应用中生成真实 JavaScript 缓存。单个 163,392 字节的文件通过原生暂存、重新创建清理器后恢复及再次暂存。重启相同引擎后，相同文件名重新生成同样大小的缓存，隔离副本保持原样。此证据覆盖引擎和 NTFS 操作。厂商应用自身的缓存重建待验证。

Windows 试用版对真实应用资料只读计量。清理演练使用程序生成的独立样本，已通过确认、暂存、跨进程恢复及同名冲突验收。待验收的实际规则是 Claude Desktop x64 的 Chromium JavaScript 编译缓存，范围限于该编译缓存。 [Electron 生成代码缓存说明](https://www.electronjs.org/docs/latest/api/session#sessetcodecachepathpath) · [Chromium JavaScript 与 WASM 缓存目录](https://chromium.googlesource.com/chromium/src/+/4d028f1266f84e97733b73c8ffe451e529a3bf01/content/browser/code_cache/generated_code_cache_context.cc)

## 已核对的包元数据

- 从 [Anthropic 官方 x64 发布文件](https://downloads.claude.ai/releases/win32/x64/4.23118.0/Claude-8175c354eda704cea00fdeddfa69cea329dd321a.msix) 计算了完整文件的 SHA-256。脚本固定该 URL 和指纹，不使用会随发布变动的下载地址。Anthropic 的 Windows 部署文档说明了按用户注册 MSIX 的方式。[Anthropic 部署说明](https://support.claude.com/en/articles/12622703-deploy-claude-desktop-for-windows)
- AppxManifest.xml 声明 Claude 4.23118.0.0、x64、Anthropic, PBC 发行者和 Claude.exe 完全信任入口。签名元数据包含 DigiCert 签发的 Anthropic 代码签名证书。Appx 清单将本地 AppData 下的 Claude-Data 目录排除在文件系统虚拟化之外。清单只给出目录线索。安装签名信任、实际缓存目录和再生成仍由 Windows 验收脚本核查。[Microsoft MSIX 文件虚拟化说明](https://learn.microsoft.com/en-us/windows/msix/desktop/desktop-to-uwp-behind-the-scenes#file-system) · [Microsoft 签名验证](https://learn.microsoft.com/en-us/windows/win32/seccrypto/using-signtool-to-verify-a-file-signature)
- 托管 Windows 已复核固定的 SHA-256，使用 Windows SignTool 通过签名验证，并在一次性账户注册、启动并核对了同一 x64 版本的进程身份。离线启动后，在两个可访问的预设资料目录中找到一个 `Code Cache\js` 目录，其中没有匹配的缓存块。本次没有移出任何文件，重建仍待验证。

## 独立验证

- Test-WindowsCleanupTransfer.ps1 已在托管 Windows 的临时 NTFS 样本通过单个缓存块的只读预览、摘要及文件身份复核、撤销确认、已打开文件、路径越界、链接、暂存冲突、重新创建清理器后恢复和同名恢复冲突。源和目标通过本地目录句柄解析，移动由 Windows 内核执行并禁止覆盖。现有客户端在清理演练中使用这层机制。 [Microsoft 目录句柄相对路径](https://learn.microsoft.com/en-us/windows/win32/api/ntdef/ns-ntdef-_object_attributes#members) · [Microsoft 按句柄重命名](https://learn.microsoft.com/en-us/windows/win32/api/winbase/ns-winbase-file_rename_info)
- Test-ClaudeWindowsRuleEvidence.ps1 仅供全新的 GitHub 托管 Windows x64 运行器手动执行。默认只下载核对封装，加入 `-ProbeRuntime` 才在无现有 Claude 安装或资料的运行器中安装并启动，保持该程序出站封锁及未登录状态。应用关闭后，仅在三个预先确定的 Claude 资料目录内查找 `Code Cache\js`。探测仅读取目录及文件元数据，跳过重解析点、云端占位和已知历史目录，最多检查五层及 2,048 个条目，搜索预算为四秒。日志记录状态、计数和资料目录类别。它分别报告未找到目录、有目录但没有候选缓存、唯一候选目录、多个候选目录、跳过无法访问的目录和达到搜索限制。
- 只有探测发现唯一符合命名模式的候选目录并核对缓存文件头，才在该一次性环境中移出缓存目录，检查同一版本是否重新生成。找到候选目录和验证整目录重建分别记为独立结果。生产测试仍需核对实际用户版本、权限和安装渠道。
- `-ProbeRuntime -CacheTarget GpuShader` 独立验证图形着色器缓存，沿用同一官方包、资料目录范围、进程身份和出站封锁。探测只考虑唯一的 `GPUCache`，要求文件集恰好为 `index` 与 `data_0` 至 `data_3`，无链接、占位或额外文件，且文件头、块号和有内容的索引均符合已知格式。目录为空、只有索引、无索引条目或文件结构不同会分别记录状态并结束。合格样本才移入同卷暂存，再启动同一版本，要求在原位置重建有内容的完整缓存，并核对暂存文件身份与摘要。Windows 产品清理规则仍待验证。[Chromium 图形缓存目录](https://chromium.googlesource.com/chromium/src/+/309bb102c2d41cedfcc25f9c6fce92afe31b6c51/gpu/ipc/host/gpu_disk_cache.cc) · [Chromium 索引与块文件格式](https://github.com/chromium/chromium/blob/main/net/disk_cache/blockfile/disk_format.h) · [块文件头](https://github.com/chromium/chromium/blob/main/net/disk_cache/blockfile/disk_format_base.h)
- 托管 Windows 的图形缓存探测在允许范围内找到唯一的嵌套 `GPUCache`，文件名恰好匹配五个预期文件。原生句柄读取确认索引采用 Chromium v3 格式，条目数为 0。测试据此停止，未移动任何文件，未验证其余块文件头或缓存重建。
- Claude 官方 Windows x64 MSIX 内的 `app/version` 声明 Electron `44.9.3`。`Test-ElectronWindowsCacheEvidence.ps1` 为此固定使用官方同版本 Windows x64 Electron 及其 SHA-256 校验值。脚本只在一次性 Windows 托管环境运行自制的离线页面，使用程序级出站封锁和独立资料目录。它核对页面计算结果和真实生成的 JavaScript 缓存文件头，验证单文件暂存和从新实例恢复，再移出同一文件，检查是否在原位置重新生成，并核对暂存副本和相邻文件。此证据覆盖上游引擎与 Windows 文件操作。Claude 自身的缓存规则仍需要其正式程序的目录、非空样本与重建证据。[Electron 44.9.3](https://releases.electronjs.org/release/v44.9.3) · [该版本 Windows 包校验清单](https://github.com/electron/electron/releases/download/v44.9.3/SHASUMS256.txt)
- `-ExerciseShippedRenderer` 专门测试同一签名版 MSIX 中附带的本地欢迎页面。签名和包注册通过。启动观察结束时没有匹配的活动进程，受控资料根未观察到 JavaScript 缓存目录。没有进入暂存或重建。引擎样本的成功独立记录，不能视为这个厂商程序的通过结果。
- 托管 Windows 综合验证已覆盖三套自动化任务：`windows-inventory`、`electron-cache-evidence`（`Electron 44.9.3` / `163,392` 字节样本往返恢复与同大小重建通过）及 `claude-rule-evidence`（`plainStartup` 观察到进程并出现 `LocalClaudeData` 1 个空标记目录 `emptyMarker`，无候选缓存块）。Windows 真实厂商清理入口继续保持关闭。

从这两项证据接入产品还需满足三项条件。正式规则只选择经过实际观察的准确目录，在预览及确认时核对同一发行者包和正在使用状态。按块暂存需要证明同一运行时能重建该块。恢复区要记录来源规则与稳定目录身份，单独确认并保留成功、拒绝及冲突状态，遇到已经重新生成的同名数据须继续保存恢复区内容。

## 其他厂商待实测

Antigravity IDE 2.9.0 的官方 Windows x64 安装文件已完整核对 SHA-256 为 `48d8281011643270ee4d19219c7bcbcf8c7bcf37b8f0c637493062a48de1e453`，托管 Windows 使用 SignTool 验证了 Google LLC 签名。Inno Setup 6.4.0.1 的程序目录仅列出 4 项，未出现预期的启动文件及产品清单。探测在解包或运行之前结束，客户端缓存重建仍待验证。[Google Antigravity IDE 发布记录](https://antigravity.google/releases?tab=ide&version=2.9.0)

进一步的只读列表确认，程序目录的四项是更新辅助程序、C++ 运行库、资源管理器扩展 DLL 和小型 APPX 清单包。临时目录列表为空。本轮通过 Windows 客户端回归，厂商客户端未启动，Windows 试用版继续只读。

`Test-AntigravityWindowsRuleEvidence.ps1` 只在一次性 Windows 托管运行器使用。脚本核对 Google 官方安装包和解包器的固定 SHA-256，验证安装包的 Google LLC 签名，再对比解包器列出的原始与标准化程序路径。解包范围限于主程序和必要的版本资料，随后复核文件集合、x64 架构、发布版本、产品名称和主程序签名。该命令不会执行 Google 安装包或启动 Antigravity。正式应用的隔离启动和缓存重建仍待验证。[Inno Setup 解包器固定发行](https://github.com/UserUnknownFactor/innoextract_win/releases/tag/670)

诊断还检查原始安装包中固定的 `{code:GetDestDir}` 与 `{code:GetExeBasename}` 名称。脚本按固定版解包器的规则将已知名称转换成普通的相对路径，逐一比较两个清单的路径和大小，再选择唯一的主程序和产品清单。只读列表保留原始名称，文件提取仅使用已验证的普通路径，不执行安装脚本。[路径转换源码](https://github.com/UserUnknownFactor/innoextract_win/blob/670/src/setup/filename.cpp) · [VS Code 安装路径声明](https://github.com/microsoft/vscode/blob/main/build/win32/code.iss)

托管 Windows 在 `{code:GetDestDir}` 下核对了 40,591 项的原始路径、转换路径和大小，并解包了主程序和选定元数据。主程序为 x64，产品版本和文件版本均为 `2.9.0`，共 `210,848,768` 字节。Windows Authenticode 报告 `NotSigned`，未找到签名者，现有校验因此停止。主程序 SHA-256 为 `a8e181f9cdbbc69445ad3e169cf9a693974880391c55a286c360fd4ad4916a0d`。该摘要由已通过 Google LLC 签名验证的固定官方安装包提取所得，可用于后续一次性环境锁定同一测试二进制。独立主程序签名、实际启动与缓存重建的状态分别记录，Windows 产品未启用清理。

`-VerifyFullExtraction` 在一次性 Windows 托管运行器逐项核对相同官方安装包的完整工作台文件集合、大小和物理路径，再复核同一无独立签名的主程序摘要。`-ProbeRuntime` 另外准备全新的资料、扩展和项目目录，在挂起状态核对主进程的 AppContainer 身份和零能力令牌，预先核对全部发行包内可执行文件的出站封锁。测试不登录，运行期间核对进程和关闭状态。只有隔离启动自然生成符合格式的 JavaScript 或着色器缓存，才在同一临时磁盘上暂存并复测重建。该测试仍需托管实跑，Windows 正式版的清理入口保持关闭。[Microsoft AppContainer 隔离说明](https://learn.microsoft.com/en-us/windows/win32/secauthz/appcontainer-isolation)

短路径托管测试完成了全部 `40,591` 个工作台文件的隔离解包与校验，为 `13` 个可执行文件设置并核对了出站封锁。主程序的零能力令牌在挂起状态通过核对，随后在启动观察期开始时退出。测试未进入缓存检查或暂存。后续启动诊断只记录原生退出码，以及从该次临时资料中已生成的固定日志识别的有限错误类别。

保持同一隔离条件的退出诊断记录 `0x80000003`（`STATUS_BREAKPOINT`），没有可读的已知启动日志。该状态未定位到具体启动组件，测试未进入缓存检查。显式加上 `-ProbeRuntime -StartupFileDiagnostics` 时可在该次临时目录内开启 Electron 文件日志。探测仍只输出固定错误类别和计数，保留原有隔离与网络封锁。[Microsoft 状态码说明](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-erref/596a1078-e883-4972-9bbc-49e60bebca55) · [Electron 文件日志参数](https://github.com/electron/electron/blob/v39.2.3/docs/api/command-line-switches.md#--enable-loggingfile)

开启 Electron 文件日志后，托管测试再次观察到 `0x80000003`，未发现可读的启动日志，也未进入缓存检查。相同诊断模式现在可从 Windows 应用程序事件日志查询此次短时启动。只有唯一的 `Application Error` 事件同时对应主进程编号、主程序完整路径和启动时段，并与原生退出码一致时，才输出预先定义的异常和模块类别。关联的 WER 事件必须使用同一报告编号。缺少主事件、匹配不唯一或无法确认类别时，结果只包含状态。脚本不会输出事件原文、程序路径、进程编号或报告编号。[Microsoft 应用程序故障事件说明](https://learn.microsoft.com/en-us/troubleshoot/windows-server/performance/troubleshoot-application-service-crashing-behavior)

最后一次托管诊断中，Windows 产品回归通过，隔离的工作台仍以 `0x80000003` 退出。启动日志计数为 0，错误事件状态为 `missing`，测试没有移动缓存。下一次厂商重建验收需要独立 Windows 环境，通过访客边界保持断网，在无个人资料的空白环境走厂商正常安装及首次启动流程。 [Microsoft Windows 隔离环境配置](https://learn.microsoft.com/windows/security/application-security/application-isolation/windows-sandbox/windows-sandbox-configure-using-wsb-file)
