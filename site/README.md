# Website source / 网站源码

This directory retains the website source from upstream **Oil Find** and a local demo of **Oil Spotlight**. The official website at `find.oiloil.org`, along with Oil Find Pro purchases and licenses, belongs to the upstream project. Oil Spotlight is distributed through the fork's GitHub Releases in one free, open-source edition.

这里保留了上游 **Oil Find** 的网站源码及 **Oil Spotlight** 的本地演示。官方站点 `find.oiloil.org`、Oil Find Pro 购买和授权由上游项目维护。Oil Spotlight 只有一个免费开源版本，由本 fork 的 GitHub Releases 提供下载和更新。

[Oil Spotlight Releases](https://github.com/Sigurd-git/oil-Spotlight/releases) · [Oil Find upstream repository / 上游仓库](https://github.com/oil-oil/oil-find) · [Oil Find official website / 上游官网](https://find.oiloil.org)

## Local development / 本地开发

Use Node.js 22 and pnpm 11. 在本目录运行：

```sh
pnpm install --frozen-lockfile
pnpm dev
```

Chinese and English pages are at `/` and `/en`. Search and capture demos use synthetic data. 中文和英文首页分别为 `/` 和 `/en`，搜索和截图演示使用合成数据。

```sh
pnpm test
pnpm typecheck
pnpm build
```

The inherited Pro API routes are available for local testing. Fake payments run only in development. 保留的上游 Pro 接口可在开发环境用模拟支付测试。

```sh
STRIPE_FAKE=1 SITE_URL=http://127.0.0.1:8787 pnpm dev --port 8787
```
