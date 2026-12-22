# Golang 构建环境 + wails3 镜像

[![定时构建](https://cnb.cool/dtapp/golang/-/badge/git/latest/ci/status/crontab)](https://cnb.cool/dtapp/golang/-/pipeline) [![流水线配置](https://cnb.cool/dtapp/golang/-/badge/git/latest/ci/pipeline-as-code)](https://cnb.cool/dtapp/golang/-/blob/main/.cnb.yml) [![漏洞扫描](https://cnb.cool/dtapp/golang/-/badge/security/vulnerability/full/latest)](https://cnb.cool/dtapp/golang/-/security) ![基础镜像](https://img.shields.io/badge/base-golang-00ADD8?logo=go&logoColor=white) ![wails3](https://img.shields.io/badge/wails3-v3-blue) ![架构](https://img.shields.io/badge/arch-amd64%20%7C%20arm64-informational) ![wails3 版本](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/wails3_version) ![wails3-wake 版本](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/wails3_wake_version) ![镜像大小](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/wails3_size) ![arm64 大小](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/wails3_size_arm64) ![镜像摘要](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/wails3_digest_short) ![镜像版本](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/image_version)

在 [Golang 构建环境镜像](../golang/README.md) 之上做三件事：装 GTK4 / WebKitGTK 6.0 开发包与桌面 / 打包系统包（`nsis`、`gsettings-desktop-schemas`），再 `go install` 一份 `wails3` CLI 与一份 `wails3-wake-cli`（读写 `wails.yaml` 的小工具，模块在 `cnb.cool/dtapp/wails3-wake`）。用于在 CI / 容器里编译 [Wails v3](https://github.com/wailsapp/wails) 桌面应用（Linux 侧 webview 走 GTK4 + WebKitGTK 6.0）。

> **本目录的分工**：wails3 镜像 = 基座镜像 + GTK4/WebKitGTK + 桌面 / 打包系统包 + `wails3` / `wails3-wake-cli` 二进制，所以这里只收 wails3 专属的内容（版本策略、构建用法、冒烟断言）。地址与标签见 [../common/tags.md](../common/tags.md)，元数据见 [../common/metadata.md](../common/metadata.md)，CI 与镜像关系见 [../common/ci.md](../common/ci.md) / [../common/images.md](../common/images.md)。文档与实现冲突时，以两份 `Dockerfile.wails3` 与两份 `build-wails3.sh` 为准。

## 镜像里有什么

- 基座：本仓库构建的 Golang 构建环境镜像（CI 按 `<go 版本>` 钉住当天刚推好的那份；Dockerfile 默认基座是官方 `golang:1-trixie`，只用于不依赖私有仓库的本地构建）
- 继承基座全部内容：Go 工具链、UPX、nfpm、Node.js + npm + pnpm、edgeone / wrangler / esa-cli / hugo（部署 CLI）、sqlc / ent / golangci-lint / govulncheck / shfmt / dockerfmt / yamlfmt / gojq / sql-formatter / gotestsum / markdownfmt / jsonfmt / gocover-cobertura / gcov2lcov / task、gh / cnb、wixl、git / curl / make / jq / tar / gzip / zip / unzip / pkg-config、`TZ=Asia/Shanghai` 与 `C.UTF-8`
- 新增：`libgtk-4-dev`、`libwebkitgtk-6.0-dev`、`libglib2.0-dev`、`libsoup-3.0-dev`、`libepoxy-dev`、`libgraphene-1.0-dev`、`libayatana-appindicator3-dev`，以及无头 / GL / WebKit TLS / 图标 / 字体 / 系统功能 / 文字渲染包 `xvfb`、`xauth`、`dbus-x11`、`libgl1`、`libgl1-mesa-dri`、`libglx-mesa0`、`libegl-mesa0`、`libnss3`、`libnspr4`、`glib-networking`、`librsvg2-common`、`libgdk-pixbuf-2.0-dev`、`adwaita-icon-theme`、`gsettings-desktop-schemas`、`fonts-dejavu-core`、`libsecret-1-dev`、`libnotify-dev`、`libdbus-1-dev`、`libharfbuzz-dev`、`libpango1.0-dev`、`nsis`，以及 `/go/bin/wails3`、`/go/bin/wails3-wake-cli`（`GOPATH=/go`，已在 `PATH` 里）。`pkg-config` 在基座里已装，这里再声明一次只是为了 `FROM` 上游 `golang` 单独构建本文件时也自洽（apt 幂等）

`wails3` 的 `go install` 以及后续 `wails3 build` / `go build` / `go test` 都要 pkg-config 找到 `gtk4.pc` 与 `webkitgtk-6.0.pc`；`libglib2.0-dev` / `libsoup-3.0-dev` / `libepoxy-dev` / `libgraphene-1.0-dev` 补齐 GTK4 / WebKitGTK 6.0 的底层编译依赖（含传递依赖的显式声明），`libayatana-appindicator3-dev` 提供系统托盘支持。`nsis` 提供 `makensis`，可在 Linux 上编译 Windows 安装包；`gsettings-desktop-schemas` 提供 GTK 启动要读的桌面设置 Schema。所以这些开发包必须留在镜像里、不做卸载——它们是这个镜像的用途本身。Dockerfile 装完立刻断言一次：

```dockerfile
pkg-config --exists gtk4
pkg-config --exists webkitgtk-6.0
pkg-config --exists glib-2.0
pkg-config --exists libsoup-3.0
pkg-config --exists epoxy
pkg-config --exists graphene-1.0
pkg-config --exists ayatana-appindicator3-0.1
```

## wails3 版本策略

`WAILS3_VERSION` 的默认值是 `latest`，不钉死某个 tag（历史上写过 `v3.0.0`，需要手动改才能升级）。三级兜底：

| 场景                           | 行为                                                                                                                     |
|--------------------------------|--------------------------------------------------------------------------------------------------------------------------|
| CI 定时任务 / 手动触发留空     | 脚本在构建前用 `go list -m github.com/wailsapp/wails/v3@latest` 解析最新稳定 tag（如 `v3.1.0`），再以 `--build-arg` 传入 |
| 手动触发填 `wails3_version`    | 按填的版本装：`v3.1.0` / `3.1.0`（自动补 `v`）/ `v3.0.0-beta.34` 都可以                                                  |
| 裸 `docker build`（不经过 CI） | `@latest` 交给 `go install` 自己解析                                                                                     |

为什么要先在 CI 里解析成具体版本：buildx 的层缓存按 build-arg 的**值**算缓存键。每天都传字符串 `latest`，缓存键永远不变，编译 `wails3` 的那一层会一直命中第一次的产物，wails3 再也不升级。解析成 `v3.1.0` 之后，上游没发新版就全命中，发新版才重建那一层。

预发布基座（`RESOLVE_PRE=yes`）时，脚本改用 `-versions` + `pick_highest` 按 semver 取最高：同一 base 下正式版优先于 rc/beta/alpha，只有更高 base 的 rc 才会胜出，旧 rc 不会顶掉已发布的正式版；正式版基座仍走 `@latest`。

解析失败（GOPROXY 网络问题）时脚本会 `警告` 并回退 `latest`，本次构建由 Dockerfile 在构建时解析（镜像仍然可用，只是层缓存不生效、元数据里的 `wails3_version` 会记成 `latest`）。

**解析到的版本会写进元数据 `wails3_version`，但不占标签**——标签里的版本是 Go 版本，与基座同名标签一一对应。

### wails3-wake 的版本

`WAILS3_WAKE_VERSION` 同样默认 `latest`：脚本构建前解析（当前是 `v1.0.0-beta.3` 这类预发布 tag）再 `--build-arg` 传入：正式版基座用 `go list -m ...@latest`，预发布基座用 `go list -m -versions` + `pick_highest`，解析失败回退 `latest` 交给 Dockerfile 在构建时解析。它没有手动触发输入，要钉版本就改两份 `Dockerfile.wails3` 的 `ARG WAILS3_WAKE_VERSION`。解析结果写进元数据 `wails3_wake_version`，同样不占标签。

## 快速使用

```bash
docker run --rm ghcr.io/dtapps/golang/wails3:latest wails3 version
docker run --rm ghcr.io/dtapps/golang/wails3:latest wails3-wake-cli --version
docker run --rm -v "$PWD":/src -w /src ghcr.io/dtapps/golang/wails3:latest wails3 build
```

作为 CI 的基础镜像：

```dockerfile
FROM ghcr.io/dtapps/golang/wails3:latest
# 已含 GTK4 / WebKitGTK 6.0 开发包与 wails3 / wails3-wake-cli
```

用 `latest` / `<major.minor>` 时拿到的是当天构建；要固定产物就把元数据里的 `wails3_digest` 拿来用：

```bash
docker pull ghcr.io/dtapps/golang/wails3@sha256:<wails3_digest>
```

`wails3 dev` 需要真实显示环境（容器里要自己准备 X11/Wayland），这个镜像只保证**构建**可用。

## 地址与标签

与基座同一套契约（`<go 版本>` / `<major.minor>` / `latest` / `<minor>-rc` / `<minor>-beta` / `<go 版本>-linux-{amd64,arm64}`），对应通道标签（正式版 `<major.minor>` / `latest`，预发布 `<minor>-rc` / `<minor>-beta`）只在基座对应标签已指向同一 digest 时提升；完整契约见 [../common/tags.md](../common/tags.md)。wails3 自身的版本**不占标签**（上游按周发版，标签数量会失控）：要复现某一份产物用元数据里的 `wails3_digest`，要回到某个 wails3 版本请手动触发并填 `wails3_version`。

## 冒烟断言

构建脚本先等 `golang:<go 版本>` 就绪（等不到直接失败），再从它构建单架构；merge pipeline 合并多架构清单、跑冒烟、提升移动标签。冒烟断言：

- `go version` 与基座一致；`go` / `node` / `pnpm` / `sqlc` / `golangci-lint` / `makensis` / `wails3-wake-cli` / `tar` / `gzip` / `zip` / `unzip` / `pkg-config` 都在
- `pkg-config --exists gtk4` 与 `pkg-config --exists webkitgtk-6.0` 都成立
- `gsettings-desktop-schemas` 已安装（`dpkg-query -W gsettings-desktop-schemas` 成功）
- `wails3` 可执行，且 `go version -m <wails3 二进制>` 里的 `mod github.com/wailsapp/wails/v3` 版本等于本次目标版本（回退 `latest` 时只验证可执行；读模块信息比解析 `wails3 version` 的输出格式可靠）
- `wails3-wake-cli` 在 `PATH` 里（冒烟断言 `command -v`），构建日志里会打印一次它的 `--version` 输出（二进制由 `go install cnb.cool/dtapp/wails3-wake/cmd/wails3-wake-cli` 装到 `/go/bin`）
- 基座里不该出现的 `fnpack` 依旧不存在

任何一步失败都会停在原地：`latest` / `<major.minor>` 不动。事件矩阵与调度见 [../common/ci.md](../common/ci.md)。

## 元数据

CNB 侧写 `.cnb/annotation-wails3.json`，GitHub 侧写 `.github/annotation-wails3.json`（都不入库）。`wails3_*` 键的含义、徽章地址与 `unknown` 排查见 [../common/metadata.md](../common/metadata.md)。
