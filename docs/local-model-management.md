# macOS 本地模型管理

「本地模型」在检查模型服务之前也显示 Ollama 和 LM Studio 的入口。点击「打开」时，AI Storage Map 会核对 macOS 找到的应用标识和可执行文件，再用系统接口启动该应用。应用未安装时可以打开官方说明。

- 在 **Ollama** 一栏，点击「检查本地模型」，再点目标模型的「预览移除」。预览显示标签、版本摘要、报告大小，以及能独立核实的预计释放空间。确认后，应用再次检查标签、摘要、加载状态和已显示的估算结果，通过签名核验的本机 Ollama 原生接口移除指定标签并查询结果。直接移除当前只适用于核验过的 Ollama `0.40.19`，使用 `127.0.0.1:11434`。若版本或服务身份无法核验，符合条件的模型仍可复制移除命令，在原工具手动确认。[Ollama 删除接口](https://docs.ollama.com/api/delete) · [本地清单](https://docs.ollama.com/api/tags) · [官方发行](https://github.com/ollama/ollama/releases/tag/v0.40.19)
- **LM Studio**：检查本地模型后，展开「已加载实例」可查看实例 ID 和已报告的上下文长度。使用该 ID 在 LM Studio 里核对并卸载指定实例，释放内存并保留已下载文件。要释放磁盘空间，在 **My Models** 的所选模型菜单中删除下载。服务要求 API Token 时，AI Storage Map 会提示在 LM Studio 管理模型。官方 REST v1 提供实例卸载，磁盘删除由原应用管理。[LM Studio 模型清单](https://lmstudio.ai/docs/developer/rest/list) · [卸载接口](https://lmstudio.ai/docs/developer/rest/unload) · [下载删除发布说明](https://lmstudio.ai/blog/0.4.0) · [认证说明](https://lmstudio.ai/docs/developer/core/authentication)

多个标签可能共用权重文件。模型清单显示厂商报告的大小。移除预览通过签名核验的连接读取本机标签清单与所选模型信息，核实默认模型目录和当前引用关系，再按文件分配块估算所选标签独占的空间。重复引用只计一次，其他标签仍引用的文件会扣除。能核实没有独占文件时显示零。自定义目录、旧格式或无法核实的资料会显示「无法核实」，仍保留满足原生条件的移除入口。APFS 的共享块和快照可能让实际释放量更低。

正在加载、共用已加载版本、云端引用、歧义标签及无法核对摘要的条目不进入应用内移除。厂商接口以标签为操作对象，不提供摘要条件写入。执行前发现估算依据变化或消失时会暂停并要求重新预览。其他客户端在最后一次核验后更改标签或启动模型仍属于原生接口的并发限制。结果不明确时不会重试，会让用户重新检查清单。[Ollama 0.40.19 的引用判断](https://github.com/ollama/ollama/blob/v0.40.19/manifest/manifest.go#L238-L257) · [未引用文件的清理](https://github.com/ollama/ollama/blob/v0.40.19/manifest/manifest.go#L563-L603)

Ollama 验收使用签名核验过的官方 `0.40.19` CLI、独立临时资料目录及专用回环端口。真实服务生成合成模型，验证应用在确认前保留全部标签，确认后仅移除指定合成标签，相邻模型的清单与全部三个引用数据块的 SHA-256 一致。验收范围为这个版本和合成模型。Ollama 的只读清单 API 可能自行生成模型元数据缓存。

LM Studio 验收使用官方 Apple silicon Headless 包 `0.1.2-1`。验收基线对应官方桌面版 `0.4.29`（Build 2）与 Apple Silicon Headless 包 `0.1.2-1`。核对 Headless 发行包 SHA-512 后，实测 macOS 回环监听进程的代码标识为 `llmster`，Developer ID 发布商为 `Element Labs Inc`，团队 ID 为 `D65G88RHWN`。在隔离配置中通过原生 REST API 加载两个合成 GGUF，再卸载其中一个。另一个实例继续保持加载，两份文件的 SHA-256 都保持一致。第二次卸载同一 ID 返回 `404`，重新加载会复用原 ID。因为该接口按可复用 ID 操作，应用在 LM Studio 中交由用户复核和卸载。实机使用默认本机认证设置，API Token 状态提示通过模拟验证。[Headless 官方说明](https://lmstudio.ai/docs/developer/core/headless) · [桌面下载](https://lmstudio.ai/download?os=macos) · [桌面发布日志](https://lmstudio.ai/changelog/lmstudio)
