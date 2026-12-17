# macOS 正式签名和公证

此流程生成可用于直接分发的 AI Storage Map ZIP。脚本在输出目录所在磁盘创建临时副本，签名、提交 Apple 公证，收到 `Accepted` 后将票据附到应用上。它解开最终 ZIP 并重新验证签名和票据，全部通过才发布到指定路径。

## 发布准备

- 使用装有当前 Xcode 的发布 Mac，并在钥匙串中准备带私钥的 `Developer ID Application` 证书。`security find-identity -v -p codesigning` 可以列出已配置的签名身份。
- 由发布负责人按 Apple 指引单独在钥匙串保存 `notarytool` 凭据。脚本接收 `--notary-profile` 保存名称。证书私钥、App 专用密码及 API 密钥应由发布环境管理。 [Apple 公证工作流](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)
- 准备正式要发布的 `.app`。以下调用假设当前目录是项目根目录，且 `dist` 已存在。输入包可以是指定架构的构建，也可以是经过测试的通用构建。脚本保留输入包的架构。

```sh
bash scripts/build-app.sh
bash scripts/package-notarized-macos.sh \
  --app 'dist/AI Storage Map.app' \
  --identity 'Developer ID Application: YOUR LEGAL NAME (TEAMID)' \
  --notary-profile 'ai-storage-map-release' \
  --output 'dist/AI-Storage-Map-macOS-notarized.zip'
```

脚本目前面向 `io.aistoragemap.app` 单可执行文件的布局。如果以后加入框架或辅助应用，发布负责人应更新嵌套代码签名顺序和测试。输出文件名应包含正式版本和适用架构。脚本会保留输入 `.app`，在输出路径已被占用时停止，成功或失败后清理临时副本。 [Apple macOS 签名指南](https://developer.apple.com/documentation/xcode/creating-distribution-signed-code-for-the-mac) · [Apple macOS 分发打包](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution)

## 公证结果和验证

- 发布脚本等待公证最多 30 分钟。若超时但 Apple 已接收提交，服务可能继续处理。根据脚本显示的提交 ID 或 `xcrun notarytool history --keychain-profile 'ai-storage-map-release'` 查找该提交，使用 `xcrun notarytool log SUBMISSION_ID --keychain-profile 'ai-storage-map-release'` 查看日志。处理结果后再执行目标版本的发布。 [Apple 公证工作流](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)
- 正式发送前，从实际下载方式获取 ZIP，在干净的目标 macOS 上解压和首次打开，验证 Gatekeeper 的提示及目标架构兼容性。脚本内的签名和装订验证覆盖打包内容，下载和首次启动由发布验收覆盖。 [Apple Developer ID](https://developer.apple.com/developer-id/)
- 在本机运行 `bash scripts/test-package-notarized-macos.sh` 可以检查发布脚本的成功流程及拒绝、验证失败和输出冲突分支。测试使用模拟签名和公证服务以及临时文件。当前交付仅覆盖这些本地检查，实际 Developer ID 签名和 Apple 服务回执仍待有凭据的发布环境验证。
