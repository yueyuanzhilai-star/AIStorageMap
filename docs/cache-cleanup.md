# macOS 缓存清理

## 已验证的清理范围

清理预览会核对发布者签名（Bundle ID 与 Team ID）、最低已核验基线版本及同主版本兼容范围、随附引擎版本及缓存二进制结构。可勾选多个独立缓存目录，每个目录在恢复区单独管理。

| 应用与基线版本（同主版本向下兼容基线以上） | 缓存 | 规则 |
| --- | --- | --- |
| Claude Desktop `4.23118.0` / Electron `44.9.3` | JavaScript 代码缓存 | `~/Library/Application Support/Claude/Code Cache/js`。核对 Chromium 简单缓存的索引、分块名称和文件头。 |
| Claude Desktop `4.23118.0` / Electron `44.9.3` | WebAssembly 代码缓存 | `~/Library/Application Support/Claude/Code Cache/wasm`。有符合命名的主分块才会出现在可预览范围内。预览再校验格式和实际分配字节。 |
| Claude Desktop `4.23118.0` / Electron `44.9.3` | 图形着色器缓存 | `~/Library/Application Support/Claude/GPUCache`。要求恰好包含 `index` 和 `data_0` 至 `data_3`，并匹配索引版本和数据块编号。 |
| Claude Desktop `4.23118.0` / Electron `44.9.3` | Graphite 渲染缓存 | `~/Library/Application Support/Claude/GraphiteDawnCache`。复核非空索引、块文件容量和全部独立分块，支持手动预览、清理和恢复。 |
| Antigravity IDE `2.9.0` / Electron `39.2.3` | 图形着色器缓存 | `~/Library/Application Support/Antigravity IDE/GPUCache`。应用标识为 `com.google.antigravity-ide`，按上述五文件布局验证。 |
| Antigravity IDE `2.9.0` / Electron `39.2.3` | JavaScript 代码缓存 | `~/Library/Application Support/Antigravity IDE/Code Cache/js`。含符合命名的主分块才会列为候选，预览再验证索引、文件头及当时的完整状态。 |
| ChatGPT / Codex `26.1120.50957`（30866） / 内嵌 Chromium `158.0.8127.89` | 图形着色器缓存 | `~/Library/Application Support/Codex/Default/GPUCache`。校验 OpenAI 应用与框架签名、正常关闭的索引和四块数据文件。每个独立分块必须被当前索引唯一引用且文件长度一致，暂存后逐文件核对身份。 |
| ChatGPT / Codex `26.1120.50957`（30866） / 内嵌 Chromium `158.0.8127.89` | Graphite 渲染缓存 | `~/Library/Application Support/Codex/GraphiteDawnCache`。使用同样的签名、索引与分块校验，可单独预览、清理和恢复。 |
| ChatGPT / Codex `26.1120.50957`（30866） / 内嵌 Chromium `158.0.8127.89` | WebGPU 管线缓存 | `~/Library/Application Support/Codex/Default/DawnWebGPUCache`。初始空目录只计量。手动预览核对非空索引、实际块容量和全部独立分块。 |
| Grok Build `3.32.25` / Electron `43.8.9` | JavaScript 代码缓存 | `~/Library/Application Support/Cursor/Code Cache/js`。核验签名、主分块和缓存结构，只在手动预览中开放。 |
| Grok Build `3.32.25` / Electron `43.8.9` | 图形着色器缓存 | `~/Library/Application Support/Cursor/GPUCache`。核验签名、非空索引、引用及实际分配量，只在手动预览中开放。 |

`Code Cache/electron-preload`、网页响应缓存、会话、设置和应用数据继续受保护。ChatGPT / Codex 的 `Default/DawnGraphiteCache` 和其他浏览配置中的图形缓存仅计量。另一个标识为 `com.google.antigravity` 的 Antigravity 应用单独扫描。

## 重建证据

- 在本机只读核对了安装包版本、发布者签名和 `js` 目录的格式，确认目录包含 Chromium 的缓存索引和分块文件。
- 使用官方发布且通过 SHA-256 校验的同版本 macOS Electron `44.9.3`（Chromium `152.0.7977.167`），在禁止联网、无法读取真实用户目录的临时环境运行离线页面。页面脚本执行成功，生成两个非空缓存分块，共 156,844 字节，另有索引。
- 单独移走临时资料中的 `Code Cache/js` 后重新启动 Electron。页面得到相同结果，生成新的 `js` 目录及两个非空分块，旁边的测试资料保持原样。
- 用程序的清理流程处理这份引擎实际生成的缓存，核对只读预览、移入恢复区、重启清理服务后仍可恢复、逐字节恢复、单独确认释放和保留相邻的 WebAssembly 缓存。再次启动同版本引擎，JavaScript 代码缓存正常重建。真实 Claude 用户资料只用于只读核对。

[Electron 44.9.3 发布记录](https://releases.electronjs.org/release/v44.9.3) · [该版本的生成和清除缓存接口](https://github.com/electron/electron/blob/v44.9.3/docs/api/session.md#sessetcodecachepathpath)

图形缓存使用同一版本引擎在 Apple Silicon Mac 的离线隔离资料中渲染 32 个着色器。移出缓存前后渲染结果一致，引擎重新生成 32 条缓存记录。用程序实际暂存、跨进程恢复并逐文件核对，再释放缓存后启动引擎，同样完成重建，旁边的测试文件保持原样。真实 Claude 目录只用于只读核对。着色器重编译后会再次占用空间。[Chromium 索引格式](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/net/disk_cache/blockfile/disk_format.h) · [Chromium 图形缓存实现](https://chromium.googlesource.com/chromium/src/+/309bb102c2d41cedfcc25f9c6fce92afe31b6c51/gpu/ipc/host/gpu_disk_cache.cc)

WebAssembly 验证使用同一版本 Electron 和临时本地模块。只移走编译目录并停用源模块服务后，引擎使用保留的 HTTP 响应重建了两个真实缓存分块，合计 304,061 逻辑字节，计算结果相同，相邻的 JavaScript 和预载样本保持原样。当该目录仅含索引而无有效主分块时，界面不会将其列为可清理缓存。[V8 WebAssembly 缓存说明](https://v8.dev/blog/wasm-code-caching)

Claude Graphite 样本用 Electron `44.9.3` 渲染 72 个离线画布、共 936 次绘制。只移走测试资料中的 `GraphiteDawnCache` 后，画布结果和截图摘要一致，393 个索引条目及 36 个独立分块重新生成，独立分块摘要逐项一致。样本占用 6,615,040 分配字节。本机只读核对了对应 Claude 目录的文件属性。 [Electron 44.9.3 发布记录](https://releases.electronjs.org/release/v44.9.3) · [Chromium 缓存类型定义](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/gpu/ipc/common/gpu_disk_cache_type.cc#L48)

Grok Build `3.32.25` 的官方安装包与随附引擎均通过签名核验，仍使用 Cursor 的资料目录。相同版本的 Electron `43.8.9` 在隔离资料中独立重建了 GPU 的 32 个索引条目和 JavaScript 的两个主要编译分块，画面与脚本结果一致。已核验范围限于这两个具体目录。品牌版的真实工作资料未用于清理实验。 [Cursor 更名公告](https://forum.cursor.com/t/cursor-is-now-grok-build/179623) · [Electron 43.8.9 发布记录](https://releases.electronjs.org/release/v43.8.9)

Antigravity IDE 验证使用校验过 SHA-256 的官方 Electron `39.2.3`。离线执行同一组 WebGL 着色器前后，渲染结果一致，生成 32 条记录，布局与本机只读核对的目录和文件头匹配。厂商安装包经签名验证，真实配置和工作记录未参与清理测试。[Electron 39.2.3 发布记录](https://releases.electronjs.org/release/v39.2.3)

同版本引擎的离线 JavaScript 样本生成 24 个主分块，共 1,867,658 逻辑字节。把测试时间推进到授权时段后，清理服务仅暂存指定规则，核对 1,925,120 分配字节可以逐文件恢复。同日重复检查没有再次暂存。再次暂存后，原引擎重建同数量和大小的主分块，计算结果保持一致，恢复区与相邻文件保持完整。当目标目录仅有索引而无主分块时，详情页不会将该目录列为可清理。

ChatGPT / Codex 的两项规则使用与随附引擎同版本、经签名核验的 Chrome `158.0.8127.89` 验证。离线样本在隔离配置中渲染 24 个较大的 WebGL 着色器。只移出 `GPUCache` 后，渲染摘要保持一致，24 个独立分块全部重新生成，索引引用和逻辑长度逐一匹配。客户端目录只做只读格式与签名核对，不改动真实用户文件。 [Chromium 索引与条目格式](https://github.com/chromium/chromium/blob/main/net/disk_cache/blockfile/disk_format.h) · [块文件格式](https://github.com/chromium/chromium/blob/main/net/disk_cache/blockfile/disk_format_base.h)

Graphite 的离线样本通过 Canvas2D 和 CSS 合成生成图形。只移出隔离配置根目录的 `GraphiteDawnCache` 后，画面和截图校验值一致，重建的 30 个分块逐个匹配原分块的校验值。生产解析器核对了每个分块的索引归属和逻辑长度。隔离测试随后通过生产清理流程跨进程恢复全部 35 个文件，再经单独确认释放约 6.75 MB 的文件分配量。相邻 GPU 缓存、会话和应用资料样本保持一致。真实客户端目录仅做只读结构元数据核对，不修改任何真实 ChatGPT / Codex 文件。 [Chromium Graphite 缓存句柄](https://chromium.googlesource.com/chromium/src/gpu/+/HEAD/ipc/common/gpu_disk_cache_type.h) · [Dawn Metal 着色器实现](https://dawn.googlesource.com/dawn/+/refs/heads/main/src/dawn/native/metal/ShaderModuleMTL.mm)

当目标应用仍在运行，或索引与数据块带有使用/未正常关闭标志时，预览会拒绝执行并跳过该目录。隔离测试还验证了暂存文件被添加或改动后会拒绝恢复和释放。

## 用户操作

1. 首页点「检查可清理缓存」，可直接核对已安装应用对应的规则。完整扫描后，点首屏「预览清理」即可核对全部候选项，也可先勾选范围或从应用详情预览单项。预览显示通过核验的路径、预计释放量及跳过原因。扫描和预览都只读。
2. 对应应用运行中时，界面将其缓存单独列出。有可用的扫描计量时会显示缓存当前占用，预计释放量只计通过预览的项目。完全退出对应应用后可点「重新检查」。确认「立即释放空间」会永久移除本次预览中通过核验的项目。「移入恢复区」可保留可恢复的副本，暂存期间仍占磁盘。
3. 恢复区可逐项恢复或另行确认释放。已有暂存的规则会暂停该项的再次清理，其他规则可继续手动预览和清理。一次立即释放只处理本次确认的缓存。恢复会避开应用已重新创建的目录。显示值按磁盘分配量估算，系统快照和共享磁盘块可能影响最终增加的可用空间。

执行前会重新检查整批所选项的应用进程、文件身份和可检测的系统文件锁。已发生的暂存仍可逐项恢复。后续项变化或遇到异常时停止继续处理，应用显示可用恢复项和已完成结果。

同版本引擎的隔离测试还核对了 Claude 网页资源缓存。来源无法访问时，这份缓存能继续提供已保存的资源。测试移走缓存后资源读取失败，恢复来源后才能重新下载。因此客户端将该目录标为「待核实」。[Electron HTTP 缓存说明](https://github.com/electron/electron/blob/v44.9.3/docs/api/session.md#sesclearcache)

「设置」中的自动清理默认关闭。可在设置列出的规则中选择一条，明确授权每日检查时间和缓存大小下限。AI Storage Map 保持打开、Mac 空闲、所选应用已退出且恢复区为空时，调度才可移入缓存。旧有授权持续限定为原先选择的规则。切换规则或适配版本变更需要重新确认。恢复区中的空间由用户手动释放，暂存项可单独恢复。Claude Graphite、ChatGPT / Codex WebGPU 和 Grok Build 的两项缓存当前仅支持手动确认。

0.15.0 在模拟主目录内复核了定时暂存。以真实系统时间设置下一整分钟，使用应用的 30 秒轮询和系统空闲时长，授权状态保存在试验进程内存。到点前两份样本原地保留，到点且空闲后仅暂存指定的 Antigravity IDE 编译缓存，恢复后全部字节一致。下一次真实轮询没有再次暂存，同场 Claude 缓存内容保持一致。 [Apple 系统空闲时长接口](https://developer.apple.com/documentation/coregraphics/cgeventsource/secondssincelasteventtype(_:eventtype:))

## 缓存恢复核验

0.24.0 在暂存前记录缓存目录、文件与内部索引目录的磁盘身份和文件属性。应用重启后，恢复和永久移除前都会复核。即使替换文件的名字、大小和内容相同，磁盘身份变化也会阻止操作。核验记录只保存在本机恢复区。

恢复区会列出缺少记录、内容变化或同项存在多份副本的情况，并显示位置。问题只暂停对应的清理项。旧版保存的 ChatGPT / Codex 图形缓存有有效核验记录时仍可恢复或释放。旧版缺少核验记录的暂存文件原地保留。

如果释放中断，重新打开后仍可处理原批次中通过核验的剩余文件。恢复区允许已经成功移除的原文件缺失。新增或替换的文件会阻止继续释放。

## WebGPU 缓存验证

签名核验的 Chromium `158.0.8127.89` 在隔离配置中运行两组离线 WebGPU 计算。一组只使用五个固定文件，另一组另外生成了 8 个独立分块。分别移去 `Default/DawnWebGPUCache` 后，两组的计算结果一致。独立分块逐一重建、摘要一致，索引引用也通过生产校验。 [Chromium 版本标签](https://chromium.googlesource.com/codesearch/chromium/src/+/refs/tags/158.0.8127.89) · [WebGPU 缓存目录定义](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/gpu/ipc/common/gpu_disk_cache_type.cc#48)

已核对签名的 ChatGPT / Codex 构建含相同的缓存类型。初始化后尚无有效条目的空缓存目录仍计入磁盘占用，但不会显示为可清理项。扫描仅使用文件属性筛选候选，手动预览才检查真实条目。应用须退出才能处理。WebGPU 当前仅支持手动清理。
