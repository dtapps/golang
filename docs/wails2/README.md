# Golang 构建环境 + wails2 镜像

[![定时构建](https://cnb.cool/dtapp/golang/-/badge/git/latest/ci/status/crontab)](https://cnb.cool/dtapp/golang/-/pipeline) [![流水线配置](https://cnb.cool/dtapp/golang/-/badge/git/latest/ci/pipeline-as-code)](https://cnb.cool/dtapp/golang/-/blob/main/.cnb.yml) [![漏洞扫描](https://cnb.cool/dtapp/golang/-/badge/security/vulnerability/full/latest)](https://cnb.cool/dtapp/golang/-/security) ![基础镜像](https://img.shields.io/badge/base-golang-00ADD8?logo=go&logoColor=white) ![wails2](https://img.shields.io/badge/wails2-v2-blue) ![架构](https://img.shields.io/badge/arch-amd64%20%7C%20arm64-informational) ![wails2 版本](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/wails2_version) ![镜像大小](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/wails2_size) ![arm64 大小](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/wails2_size_arm64) ![镜像摘要](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/wails2_digest_short) ![镜像版本](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/image_version)

在 [Golang 构建环境镜像](../golang/README.md) 之上做两件事：装 GTK3 / WebKit2GTK 4.1 开发包，再 `go install` 一份 `wails` CLI。用于在 CI / 容器里编译 [Wails v2](https://github.com/wailsapp/wails) 桌面应用（Linux 侧 webview 走 GTK3 + WebKit2GTK 4.1）。

> **定时构建**：CNB 侧每周一 05:05（Asia/Shanghai）构建一次；GitHub 侧每天 05:05（北京）构建。两侧均保留手动触发方式，见 [维护 — 日常构建](../common/maintenance.md#日常构建)。

> **本目录的分工**：wails2 镜像 = 基座镜像 + GTK3/WebKit2GTK 4.1 + `wails` 二进制，所以这里只收 wails2 专属的内容（版本策略、build tag、构建用法、冒烟断言）。地址与标签见 [../common/tags.md](../common/tags.md)，元数据见 [../common/metadata.md](../common/metadata.md)，CI 与镜像关系见 [../common/ci.md](../common/ci.md) / [../common/images.md](../common/images.md)。文档与实现冲突时，以两份 `Dockerfile.wails2` 与两份 `build-wails2.sh` 为准。

## 镜像里有什么

- 基座：本仓库构建的 Golang 构建环境镜像（CI 按 `<go 版本>` 钉住当天刚推好的那份；Dockerfile 默认基座是官方 `golang:1-trixie`，只用于不依赖私有仓库的本地构建）
- 继承基座全部内容：Go 工具链、UPX、nfpm、Node.js + npm + pnpm、edgeone / wrangler / esa-cli / hugo（部署 CLI）、sqlc / ent / golangci-lint / govulncheck / shfmt / dockerfmt / yamlfmt / gojq / sql-formatter / gotestsum / markdownfmt / jsonfmt / gocover-cobertura / gcov2lcov / task、gh / cnb、wixl、git / curl / make / jq / tar / gzip / zip / unzip / pkg-config、`TZ=Asia/Shanghai` 与 `C.UTF-8`
- 新增：`libgtk-3-dev`、`libwebkit2gtk-4.1-dev`，以及无头 / GL / WebKit TLS / 图标 / 字体 / 系统功能 / 文字渲染包 `xvfb`、`xauth`、`dbus-x11`、`libgl1`、`libgl1-mesa-dri`、`libglx-mesa0`、`libegl-mesa0`、`libnss3`、`libnspr4`、`glib-networking`、`librsvg2-common`、`libgdk-pixbuf-2.0-dev`、`adwaita-icon-theme`、`fonts-dejavu-core`、`libsecret-1-dev`、`libnotify-dev`、`libdbus-1-dev`、`libharfbuzz-dev`、`libpango1.0-dev`，以及 `/go/bin/wails`（`GOPATH=/go`，已在 `PATH` 里）。`pkg-config` 在基座里已装，这里再声明一次只是为了 `FROM` 上游 `golang` 单独构建本文件时也自洽（apt 幂等）

后续的 `wails build` / `go build` / `go test` 都要 pkg-config 找到 `gtk+-3.0.pc` 与 `webkit2gtk-4.1.pc`，所以这些开发包必须留在镜像里、不做卸载——它们是这个镜像的用途本身。Dockerfile 装完立刻断言一次：

```dockerfile
pkg-config --exists gtk+-3.0
pkg-config --exists webkit2gtk-4.1
```

## 构建 Wails v2 应用时的 build tag

基础镜像是 Debian trixie，发行版已移除 `libwebkit2gtk-4.0-dev`，本镜像装的是 **`libwebkit2gtk-4.1-dev`**。Wails v2 默认按 4.0 的 pkg-config 名查找，所以编译应用时必须带 `webkit2_41` build tag：

```bash
# 用 CLI 构建
wails build -tags webkit2_41

# 直接 go build / go test
go build -tags webkit2_41 ./...
go test  -tags webkit2_41 ./...
```

在容器里跑就是：

```bash
docker run --rm -v "$PWD":/src -w /src \
  ghcr.io/dtapps/golang/wails2:latest \
  wails build -tags webkit2_41
```

不带这个 tag 会在 cgo 阶段报 `Package webkit2gtk-4.0 was not found in the pkg-config search path`（或同类的 `.pc` 找不到错误）。镜像里 `pkg-config --exists webkit2gtk-4.1` 已经断言过，缺的只是这个 tag。

作为自己 Dockerfile 的 `FROM` 时同样要在**你的**构建命令里带上 tag，镜像不会替你设置 `GOFLAGS`：

```dockerfile
FROM ghcr.io/dtapps/golang/wails2:latest
RUN wails build -tags webkit2_41
```

## wails2 版本策略

`WAILS2_VERSION` 的默认值是 `latest`，不钉死某个 tag。三级兜底：

| 场景                           | 行为                                                                                                                      |
|--------------------------------|---------------------------------------------------------------------------------------------------------------------------|
| CI 定时任务 / 手动触发留空     | 脚本在构建前用 `go list -m github.com/wailsapp/wails/v2@latest` 解析最新稳定 tag（如 `v2.17.1`），再以 `--build-arg` 传入 |
| 手动触发填 `wails2_version`    | 按填的版本装：`v2.17.1` / `2.17.1`（自动补 `v`）/ 带预发布后缀的 tag 都可以                                               |
| 裸 `docker build`（不经过 CI） | `@latest` 交给 `go install` 自己解析                                                                                      |

为什么要先在 CI 里解析成具体版本：buildx 的层缓存按 build-arg 的**值**算缓存键。每天都传字符串 `latest`，缓存键永远不变，编译 `wails` 的那一层会一直命中第一次的产物，CLI 再也不升级。解析成 `v2.17.1` 之后，上游没发新版就全命中，发新版才重建那一层。

预发布基座（`RESOLVE_PRE=yes`）时，脚本改用 `-versions` + `pick_highest` 按 semver 取最高：同一 base 下正式版优先于 rc/beta/alpha，只有更高 base 的 rc 才会胜出，旧 rc 不会顶掉已发布的正式版；正式版基座仍走 `@latest`。

解析失败（GOPROXY 网络问题）时脚本会 `警告` 并回退 `latest`，本次构建由 Dockerfile 在构建时解析（镜像仍然可用，只是层缓存不生效、元数据里的 `wails2_version` 会记成 `latest`）。

**解析到的版本会写进元数据 `wails2_version`，但不占标签**——标签里的版本是 Go 版本，与基座同名标签一一对应。

## 快速使用

```bash
docker run --rm ghcr.io/dtapps/golang/wails2:latest wails version
docker run --rm -v "$PWD":/src -w /src ghcr.io/dtapps/golang/wails2:latest wails build -tags webkit2_41
```

作为 CI 的基础镜像：

```dockerfile
FROM ghcr.io/dtapps/golang/wails2:latest
# 已含 GTK3 / WebKit2GTK 4.1 开发包与 wails CLI；构建时记得 -tags webkit2_41
```

用 `latest` / `<major.minor>` 时拿到的是当天构建；要固定产物就把元数据里的 `wails2_digest` 拿来用：

```bash
docker pull ghcr.io/dtapps/golang/wails2@sha256:<wails2_digest>
```

`wails dev` 需要真实显示环境（容器里要自己准备 X11/Wayland），这个镜像只保证**构建**可用。

## 地址与标签

与基座同一套契约（`<go 版本>` / `<major.minor>` / `latest` / `<minor>-rc` / `<minor>-beta` / `<go 版本>-linux-{amd64,arm64}`），对应通道标签（正式版 `<major.minor>` / `latest`，预发布 `<minor>-rc` / `<minor>-beta`）只在基座对应标签已指向同一 digest 时提升；完整契约见 [../common/tags.md](../common/tags.md)。CLI 自身的版本**不占标签**：要复现某一份产物用元数据里的 `wails2_digest`，要回到某个 CLI 版本请手动触发并填 `wails2_version`。

## 冒烟断言

构建脚本先等 `golang:<go 版本>` 就绪（等不到直接失败），再从它构建单架构；merge pipeline 合并多架构清单、跑冒烟、提升移动标签。冒烟断言：

- `go version` 与基座一致；`go` / `node` / `pnpm` / `sqlc` / `golangci-lint` / `tar` / `gzip` / `zip` / `unzip` / `pkg-config` 都在
- `pkg-config --exists gtk+-3.0` 与 `pkg-config --exists webkit2gtk-4.1` 都成立
- `wails` 可执行，且 `go version -m <wails 二进制>` 里的 `mod github.com/wailsapp/wails/v2` 版本等于本次目标版本（回退 `latest` 时只验证可执行）
- 基座里不该出现的 `fnpack` 依旧不存在

任何一步失败都会停在原地：`latest` / `<major.minor>` 不动。事件矩阵与调度见 [../common/ci.md](../common/ci.md)。

## 元数据

CNB 侧写 `.cnb/annotation-wails2.json`，GitHub 侧写 `.github/annotation-wails2.json`（都不入库）。`wails2_*` 键的含义、徽章地址与 `unknown` 排查见 [../common/metadata.md](../common/metadata.md)。
