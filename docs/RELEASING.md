# oil-spotlight 版本与发布

发布分支为 codex/spotlight-launcher。Resources/Info.plist 里的 CFBundleShortVersionString 和 CFBundleVersion 分别是对外版本和递增的构建号。首次独立版本为 1.8.3（build 23），基于母仓库 b316db4 的 1.8.2（build 22）。后续合并时保留 fork 的版本历史，按需提高补丁、次版本或主版本，并提高构建号。发布说明保存在 site/content/releases.ts，提供中英文条目。

同步母仓库时，从 oil-oil/oil-find 的 main 合入代码，使用 git fetch --no-tags upstream 避免导入母仓库标签。首次设置 upstream 可使用：

    git remote add --no-tags upstream https://github.com/oil-oil/oil-find.git
    git fetch --no-tags upstream
    git merge upstream/main

## 配置一次签名和公证

在 Sigurd-git/oil-Spotlight 启用 GitHub Actions。公开发行包使用 fork 维护者的 Apple Developer ID Application 证书和 Apple 公证。在 GitHub 仓库的 Actions 设置中配置：

| 类型 | 名称 | 用途 |
| --- | --- | --- |
| Variable | OIL_SPOTLIGHT_TEAM_ID | Developer ID 证书所属的 Apple Team ID |
| Secret | OIL_SPOTLIGHT_SIGNING_P12_BASE64 | 导出的 Developer ID Application 证书及私钥的 PKCS#12，使用 Base64 编码 |
| Secret | OIL_SPOTLIGHT_SIGNING_PASSWORD | PKCS#12 的导出密码 |
| Secret | OIL_SPOTLIGHT_NOTARY_KEY | App Store Connect 公证 API 的 P8 私钥文本 |
| Secret | OIL_SPOTLIGHT_NOTARY_KEY_ID | 公证 API 密钥 ID |
| Secret | OIL_SPOTLIGHT_NOTARY_ISSUER | 公证 API 团队 issuer ID |

同一发布通道沿用同一 Apple Team，以便已安装的应用校验后续签名。旧的本地构建使用各自签名，首次迁移到发布包时手动替换应用。已有设置和加密数据按原应用身份保存；更换签名时，系统可能要求重新授予权限。若剪贴板或截图历史需要钥匙串授权，请在设置中完成授权后再继续使用。

## 发布一个版本

1. 为发布分支的提交更新 Info.plist 版本、构建号以及双语发布说明。
2. 在该提交创建并推送 fork 专用标签，例如 spotlight-v1.8.3。标签必须与 Info.plist 的版本完全一致。
3. Publish oil-spotlight 工作流在 Apple 芯片运行 Swift 测试、签名、公证和隔离启动检查。它用最终 ZIP 生成 oil-spotlight-update.json，再将 ZIP 和清单上传到同一条 GitHub 草稿 Release。
4. GitHub 返回的两项资产的大小和 SHA-256 均通过验证后，工作流才将草稿设为公开的最新正式版。已公开的版本保留为不可替换的发布记录；修正包时递增版本并创建新标签。

应用检查本仓库已公开的正式 Release，选出版本号最高的 fork 标签，再核对该标签的清单和安装包元数据。缺少资产、校验不一致、发布版本落后于本机以及系统版本不兼容分别有明确状态。实际安装前还会校验 ZIP 的完整性和代码签名，启动失败时恢复旧应用。
