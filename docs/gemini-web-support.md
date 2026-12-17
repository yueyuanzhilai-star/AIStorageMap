# macOS Gemini 网页存储范围

空间总览可独立显示 Google Chrome 默认资料中的 Gemini 网页 IndexedDB 数据，站点固定为 `https://gemini.google.com`。同一 Chrome 资料下，普通标签页与同来源的已安装网页应用可以共用这部分数据，因此按站点合计一次。[Google Gemini 帮助](https://support.google.com/gemini/answer/13275745) · [Chrome 网页应用存储说明](https://web.dev/learn/pwa/architecture)

| 识别位置 | 含义 |
| --- | --- |
| `~/Library/Application Support/Google/Chrome/Default/IndexedDB/https_gemini.google.com_0.indexeddb.leveldb` | 第一方默认存储区的 LevelDB 文件所在目录 |
| `~/Library/Application Support/Google/Chrome/Default/IndexedDB/https_gemini.google.com_0.indexeddb.blob` | 同一存储区的二进制数据目录 |
| `~/Library/Application Support/Google/Chrome/Default/IndexedDB/https_gemini.google.com_0` | 同一来源的 SQLite 版 IndexedDB 目录 |

Chromium 用应用资料下的 `IndexedDB` 路径保存第一方默认存储区，来源标识包含协议、主机和端口，默认端口写作 `0`。上表三个路径均通过名称独立归属。扫描读取文件类型和分配空间，把数据归入建议保留。[Chromium 资料路径](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/docs/user_data_dir.md) · [IndexedDB 路径规则](https://chromium.googlesource.com/chromium/src/+/3d7558df82a016802b43cdfb284a2ae20bde0b10/content/browser/indexed_db/file_path_util.cc) · [来源标识规则](https://chromium.googlesource.com/chromium/src/+/129.0.6668.58/storage/common/database/database_identifier.cc)

三个位置都无法确认时不显示此站点的占用。其他资料目录、浏览记录、Cookie、共享缓存和需要数据库映射的数字存储区在当前支持范围之外。Safari 浏览器和 Safari 网页应用的本地保存位置仍待逐站点验证。Apple 已说明 Safari 网页应用有独立资料，WebKit 的部分本地存储使用带盐的来源标识，整份容器无法据此归给 Gemini。[Apple Safari 网页应用说明](https://support.apple.com/104996) · [WebKit 网站存储实现](https://github.com/WebKit/WebKit/blob/main/Source/WebKit/UIProcess/WebsiteData/WebsiteDataStore.cpp)

隔离样本核对了三个精确路径、同名备份、其他来源和端口、其他 Chrome 资料、共享数据以及符号链接。还核对了趋势只保存固定网站范围标识和总字节数。真实浏览器资料默认保持只读，不作为自动化测试输入。
