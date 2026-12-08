# Oil Spotlight

[下载 Oil Spotlight](https://github.com/Sigurd-git/oil-Spotlight/releases/latest) · [发布记录](https://github.com/Sigurd-git/oil-Spotlight/releases) · [English](./README.md)

Oil Spotlight 是基于 [Oil Find](https://github.com/oil-oil/oil-find) 独立维护的免费开源 macOS 启动器。一个面板就能搜索文件、应用、系统设置、剪贴板历史和受支持的本地 AI 会话。本 fork 会同步上游改动，并独立管理版本和发布。

![Oil Spotlight 搜索面板，显示示例应用、系统设置和文件](./assets/readme/launcher-zh.png)

## 安装与更新

Oil Spotlight 适用于运行 **macOS 14 或更新版本的 Apple 芯片 Mac**。

1. 打开本 fork 在 GitHub Releases 发布的安装包，将应用拖入「应用程序」。已发布的 1.8.3 提供 ZIP，解压后应用名为 `oil-spotlight.app`。 [下载最新版](https://github.com/Sigurd-git/oil-Spotlight/releases/latest)
2. 打开应用。发行包使用本 fork 的自签名证书。若 macOS 拦截首次启动，可到「系统设置 → 隐私与安全性」选择「仍要打开」。
3. 按 **⌘Space** 唤起搜索。如果系统 Spotlight 已占用该快捷键，应用会尝试 **⇧⌘F**。可在设置中自定义快捷键，也可从设置打开 macOS 的 Spotlight 快捷键页面。

自动检查更新默认开启，也可以在菜单栏或设置中选择「检查更新」。应用从本 fork 的 GitHub Releases 获取更新，并在安装前校验安装包。 [版本与发布流程](./docs/RELEASING.md)

## 搜索与截图

- **文件和应用。** 支持按文件名和路径搜索，可用拼音、通配符、正则表达式和筛选条件。可以多选文件进行复制或移到废纸篓，也支持快速查看、在访达中显示及拖拽。外置盘连接时可搜索。
- **本地 AI 会话。** 支持 Claude Code（含桌面 Code 会话）、Codex 和 WorkBuddy 的本地历史，选中结果可跳转到原应用。在「文件」范围选择「AI 话题」可只看会话。 [索引和来源说明](./docs/AI_TOPICS.md)
- **剪贴板历史。** 在设置开启后，可搜索和恢复文本、链接、图片和成组文件。文件记录保存路径。直接粘贴到原应用需要授予 macOS 辅助功能权限。历史可暂停、清空或按来源应用排除。
- **计算和网页搜索。** 可离线计算 `sqrt(81)+2^3` 和换算单位。汇率换算可单独关闭，使用 ECB 公开参考汇率。可打开网址或用 `web:` 发起网页搜索。
- **截图。** 普通截图在选择区域或窗口前冻结画面，保留当时可见的右键菜单和悬浮窗。截图可标注、打码、复制或保存，也支持手动长截图、按需本地识字和钉图。 [截图操作与历史记录](./docs/CAPTURE.md)

## 键盘操作

| 快捷键 | 操作 |
| --- | --- |
| <kbd>⌘Space</kbd> | 唤起搜索（默认） |
| <kbd>⇧⌘F</kbd> | ⌘Space 注册失败时的临时备用键 |
| <kbd>⌘0…4</kbd> | 切换全部、应用、文件、系统设置和剪贴板 |
| <kbd>Tab / ⇧Tab</kbd> | 在当前层级内循环 |
| <kbd>⌥↓ / ⌥↑</kbd> | 在「文件」中进入类型筛选 / 返回搜索范围。Esc 也可返回。 |
| <kbd>⌥⌘1…9</kbd> | 选择文件类型 |
| <kbd>Return</kbd> | 执行所选结果，如打开、复制计算结果或粘贴剪贴板条目 |
| <kbd>⌘Return</kbd> | 在访达中显示所选文件 |
| <kbd>⌘Y</kbd> | 快速查看文件或预览剪贴板条目 |
| <kbd>⌘C</kbd> | 复制选中的搜索词或当前结果 |
| <kbd>⌥⌘C</kbd> | 复制文件路径 |
| <kbd>⇧⌘C</kbd> | 复制文件名 |
| <kbd>⌘⌫</kbd> | 清空搜索框。文件或剪贴板条目可从右键菜单删除。 |
| <kbd>⌘K</kbd> | 清空搜索框并继续输入 |
| <kbd>⌘/</kbd> | 查看搜索语法 |
| <kbd>⌘⇧4 / ⌃⇧⌘4</kbd> | 截图并编辑 / 截图后直接复制 |

可以试试输入 `wd` 找「文档」，用 `ext:pdf` 筛选 PDF，用 `~/Desktop/ png` 在桌面下搜索，或用 `dm:today ext:md` 找今天改过的 Markdown 文件。

## Oil Spotlight 与上游 Oil Find

| | Oil Spotlight | Oil Find |
| --- | --- | --- |
| 项目 | 独立维护的启动器 fork，有自己的版本记录 | 原版项目，提供持续迭代的文件搜索引擎 |
| 搜索方式 | 默认 ⌘Space，提供分范围搜索、剪贴板历史和原生截图 | 上游 GitHub 发行版默认 ⇧⌘F |
| 下载与更新 | 本 fork 的 GitHub Releases | 上游仓库和 Oil Find 官方网站 |
| 版本 | 单一的免费开源版本 | 免费版和付费的 Oil Find Pro 扩展 |

**Oil Find Pro** 由上游 Oil Find 提供。它可在本机搜索图片中的文字与画面、PDF 和 Office 文档等文件的正文，并在拔掉外置盘后继续搜索已经索引的文件。价格、授权及下载由上游维护。 [Oil Find 官方网站](https://find.oiloil.org) · [上游仓库](https://github.com/oil-oil/oil-find) · [Oil Find Pro](https://find.oiloil.org/pro)

## 隐私

- 文件名和文件元数据在本机建立索引。启用的 AI 会话来源保存在本机的标题和正文也只在本机索引。
- 剪贴板历史默认关闭，开启后在本机加密，由钥匙串保护。可编辑截图历史独立加密，并保留打码前的原图。导出的图片只包含处理后的像素。
- 网页搜索在你提交后才打开浏览器。汇率换算向 Frankfurter 请求公开参考汇率，金额和完整搜索词保留在本机。
- 最近搜索可选开启，记录保存在本机偏好设置中。

## 从源码构建

使用包含 macOS 15.4 或更新 SDK 的 Xcode。项目使用 Swift 5 语言模式，部署目标为 macOS 14。

```sh
git clone https://github.com/Sigurd-git/oil-Spotlight.git
cd oil-Spotlight
swift test
scripts/build-app.sh
```

构建产物为 `build/Oil Spotlight.app`。运行 `scripts/install.sh` 可构建并安装到「应用程序」。安装脚本会识别已有的 fork 版本，保留设置和加密历史。签名身份变更后，macOS 可能要求重新授权。

打包和签名细节见 [发布指南](./docs/RELEASING.md)。实现细节和开发约定见 [架构说明](./docs/ARCHITECTURE.md) 和 [AGENTS.md](./AGENTS.md)。

## 贡献与许可

Oil Spotlight 的问题和改动建议请提交到 [本 fork 的仓库](https://github.com/Sigurd-git/oil-Spotlight/issues)。公开代码采用 [MIT 许可证](./LICENSE)。
