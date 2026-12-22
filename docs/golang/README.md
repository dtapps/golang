# Golang 构建环境镜像

[![定时构建](https://cnb.cool/dtapp/golang/-/badge/git/latest/ci/status/crontab)](https://cnb.cool/dtapp/golang/-/pipeline) [![流水线配置](https://cnb.cool/dtapp/golang/-/badge/git/latest/ci/pipeline-as-code)](https://cnb.cool/dtapp/golang/-/blob/main/.cnb.yml) [![漏洞扫描](https://cnb.cool/dtapp/golang/-/badge/security/vulnerability/full/latest)](https://cnb.cool/dtapp/golang/-/security) ![基础镜像](https://img.shields.io/badge/base-golang-00ADD8?logo=go&logoColor=white) ![架构](https://img.shields.io/badge/arch-amd64%20%7C%20arm64-informational) ![镜像大小](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/golang_size) ![arm64 大小](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/golang_size_arm64) ![镜像摘要](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/golang_digest_short) ![镜像版本](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/image_version)

基座镜像。其余九个变体都 `FROM` 同版本的它，再多装各自的 CLI 与系统库；完整清单与选择建议见 [../common/images.md](../common/images.md)。

## 镜像里有什么

- 基座：`golang:1-trixie`（Debian trixie；CI 在 `version` 留空时还探测官方 RC 浮动通道，自动跟随最新稳定版或 RC）
- 下载与打包工具：UPX、nfpm；另有 `wixl` / `wixl-data`（msitools），在 Linux 上直接编译 Windows MSI
- Node.js 26 + npm + pnpm 12
- 网站部署 CLI（npm 全局）：腾讯 EdgeOne Pages（`edgeone`）、Cloudflare Workers（`wrangler`）、阿里云 ESA（`esa-cli` / `esa`）；另有 Hugo（`hugo`，static site generator，官方 extended 二进制）
- Go 工具：sqlc、ent/entc、golangci-lint、govulncheck、shfmt、dockerfmt、yamlfmt、gojq、sql-formatter、gotestsum、markdownfmt、jsonfmt、gocover-cobertura、gcov2lcov、task（go-task）
- 平台 CLI：GitHub CLI（`gh`，官方二进制）与 CNB CLI（`cnb`，官方 npm 包 `@cnbcool/cnb-cli`，跑在镜像自带的 Node 上）；`CNB_API_ENDPOINT` 默认公有云端点
- 基础命令：git、curl、make、jq、tar/gzip、zip/unzip、pkg-config；哈希校验 `sha256sum`（coreutils）、`shasum`（libdigest-sha-perl）、`openssl`（`openssl dgst`）
- 时区与语言：`TZ=Asia/Shanghai`、`LANG=C.UTF-8`、`LC_ALL=C.UTF-8`，并装了 `tzdata`（容器内 `date` 显示 CST，构建日志与产物时间戳统一北京时间）

逐段解析见 [dockerfile.md](dockerfile.md)。

## 地址、标签与构建

- 地址与标签契约（`<go 版本>` / `<major.minor>` / `latest` / `<go 版本>-linux-{amd64,arm64}`）见 [../common/tags.md](../common/tags.md)。
- 元数据键与徽章见 [../common/metadata.md](../common/metadata.md)。
- 本地构建、多架构构建与缓存见 [build.md](build.md)；CI 事件矩阵见 [../common/ci.md](../common/ci.md)。

```bash
docker run --rm -it ghcr.io/dtapps/golang:latest bash
```

更多用法见 [getting-started.md](getting-started.md)。

## 分册

- [index.md](index.md)：本目录分册索引与事实来源
- [dockerfile.md](dockerfile.md)：逐段解析基座 Dockerfile
- [build.md](build.md)：本地构建、多架构构建、CI 构建流程与冒烟断言
- [getting-started.md](getting-started.md)：常见用法
- 共用机制（标签、元数据、CI、镜像源、维护、排错）在 [../common/README.md](../common/README.md)
