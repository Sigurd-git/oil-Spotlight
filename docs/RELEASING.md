# Oil Spotlight 版本与发布

发布分支为本 fork 的 main。Resources/Info.plist 里的 CFBundleShortVersionString 和 CFBundleVersion 分别是对外版本和递增的构建号。首次独立版本为 1.8.3（build 23），基于母仓库 b316db4 的 1.8.2（build 22）。后续合并时保留 fork 的版本历史，按需提高补丁、次版本或主版本，并提高构建号。发布说明保存在 site/content/releases.ts，提供中英文条目。

同步母仓库时，从 oil-oil/oil-find 的 main 合入代码，使用 git fetch --no-tags upstream 避免导入母仓库标签。首次设置 upstream 可使用：

    git remote add --no-tags upstream https://github.com/oil-oil/oil-find.git
    git fetch --no-tags upstream
    git merge upstream/main

## 配置一次自签名证书

在拥有 Sigurd-git/oil-Spotlight 仓库管理权限、已登录 GitHub CLI 的终端运行：

    bash scripts/configure-release-signing.sh "$HOME/oil-spotlight-release-signing.p12"

脚本会提示输入备份密码，生成自签名代码签名证书，将加密备份保存在指定路径，把签名身份存入仓库的 Actions Secret OIL_SPOTLIGHT_SELF_SIGNED_IDENTITY。如果上次没有完成上传，可用同一路径和密码重试。保管好备份和密码，并在后续版本沿用同一张证书。签名身份变更时，已安装的应用需要手动迁移。

自签名发布适用于没有 Apple 开发者账号的维护者。首次打开时，macOS 可能要求在「隐私与安全性」中确认。旧的本地构建使用各自签名；更换签名时 macOS 也可能要求重新授予权限，或重新授权钥匙串中的历史密钥。

## 发布一个版本

1. 为发布分支的提交更新 Info.plist 版本、构建号以及双语发布说明。
2. 从 main 手动运行 Publish Oil Spotlight。工作流将在签名包通过验证后创建 fork 专用标签，例如 spotlight-v1.8.3。也可通过推送与 Info.plist 版本一致的标签启动工作流。
3. 工作流在 Apple 芯片运行 Swift 测试，对应用自签名，并从最终 DMG 挂载并复制应用做隔离启动检查。最终 DMG 用来生成 oil-spotlight-update.json，安装包和清单上传到同一条 GitHub 草稿 Release。
4. GitHub 返回的两项资产的大小和 SHA-256 均通过验证后，工作流才将草稿设为公开的最新正式版。已公开的版本保留为不可替换的发布记录；修正包时递增版本并创建新标签。

应用检查本仓库已公开的正式 Release，选出版本号最高的 fork 标签，再核对该标签的清单和安装包元数据。缺少资产、校验不一致、发布版本落后于本机以及系统版本不兼容分别有明确状态。实际安装前还会校验 DMG 的完整性和包内应用的代码签名，启动失败时恢复旧应用。

从 1.8.4 起公开安装包采用 DMG。1.8.3 的更新器只能处理 ZIP，因此需要下载 DMG、退出 Oil Spotlight、将旧的 `oil-spotlight.app` 移出「应用程序」，再把 DMG 内的 `Oil Spotlight.app` 拖入「应用程序」。1.8.4 起可在应用内继续更新。1.8.3 的历史 Release 保留原来的 ZIP 和更新清单。
