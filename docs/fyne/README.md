# Golang 构建环境 + fyne 镜像

[![定时构建](https://cnb.cool/dtapp/golang/-/badge/git/latest/ci/status/crontab)](https://cnb.cool/dtapp/golang/-/pipeline) [![流水线配置](https://cnb.cool/dtapp/golang/-/badge/git/latest/ci/pipeline-as-code)](https://cnb.cool/dtapp/golang/-/blob/main/.cnb.yml) [![漏洞扫描](https://cnb.cool/dtapp/golang/-/badge/security/vulnerability/full/latest)](https://cnb.cool/dtapp/golang/-/security) ![基础镜像](https://img.shields.io/badge/base-golang-00ADD8?logo=go&logoColor=white) ![fyne](https://img.shields.io/badge/fyne-v1.7.4-blue) ![架构](https://img.shields.io/badge/arch-amd64%20%7C%20arm64-informational) ![fyne 版本](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/fyne_version) ![镜像大小](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/fyne_size) ![arm64 大小](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/fyne_size_arm64) ![镜像摘要](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/fyne_digest_short) ![镜像版本](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/image_version)

在 [Golang 构建环境镜像](../golang/README.md) 之上做两件事：装编译 [Fyne](https://fyne.io) 应用所需的系统依赖（`gcc` + GL / X11 / Wayland 开发包），再 `go install` 一份 `fyne` CLI。用于在 CI / 容器里编译 Fyne 桌面应用。

> **本目录的分工**：fyne 镜像 = 基座镜像 + GL/X11/Wayland 开发包 + `fyne` 二进制，所以这里只收 fyne 专属的内容（版本策略、构建用法、冒烟断言）。地址与标签见 [../common/tags.md](../common/tags.md)，元数据见 [../common/metadata.md](../common/metadata.md)，CI 与镜像关系见 [../common/ci.md](../common/ci.md) / [../common/images.md](../common/images.md)。文档与实现冲突时，以两份 `Dockerfile.fyne` 与两份 `build-fyne.sh` 为准。

## 镜像里有什么

- 基座：本仓库构建的 Golang 构建环境镜像（CI 按 `<go 版本>` 钉住当天刚推好的那份；Dockerfile 默认基座是官方 `golang:1-trixie`，只用于不依赖私有仓库的本地构建）
- 继承基座全部内容：Go 工具链、UPX、nfpm、Node.js + npm + pnpm、edgeone / wrangler / esa-cli / hugo（部署 CLI）、sqlc / ent / golangci-lint / govulncheck / shfmt / dockerfmt / yamlfmt / gojq / sql-formatter / gotestsum / markdownfmt / jsonfmt / gocover-cobertura / gcov2lcov / task、gh / cnb、wixl、git / curl / make / jq / tar / gzip / zip / unzip / pkg-config、`TZ=Asia/Shanghai` 与 `C.UTF-8`
- 新增：`gcc`、`libgl1-mesa-dev`、`xorg-dev`、`libwayland-dev`、`libxkbcommon-dev`，以及无头 / GL 运行 / 字体包 `xvfb`、`xauth`、`dbus-x11`、`libgl1`、`libgl1-mesa-dri`、`libglx-mesa0`、`libegl-mesa0`、`fonts-dejavu-core`，以及 `/go/bin/fyne`（`GOPATH=/go`，已在 `PATH` 里）。`pkg-config` 在基座里已装，这里再声明一次只是为了 `FROM` 上游 `golang` 单独构建本文件时也自洽（apt 幂等）

这五个包来自 Fyne 官方文档给 Debian / Ubuntu / Raspberry Pi OS 的那一条，只去掉 `golang`（基座已是 Go 镜像）：

```sh
# 官方原文
sudo apt-get install golang gcc libgl1-mesa-dev xorg-dev libwayland-dev libxkbcommon-dev
# 本镜像实际安装
apt-get install gcc libgl1-mesa-dev xorg-dev libwayland-dev libxkbcommon-dev
```

它们是**编译 Fyne 应用**用的：应用要开 cgo 并链接 GL / X11 / Wayland，必须留在镜像里，不能在构建末尾卸载。装完立刻断言一遍 `pkg-config` 能解析全部 `.pc`：

```dockerfile
pkg-config --exists gl
pkg-config --exists x11
pkg-config --exists xrandr
pkg-config --exists xcursor
pkg-config --exists xinerama
pkg-config --exists xi
pkg-config --exists xxf86vm
pkg-config --exists wayland-client
pkg-config --exists xkbcommon
```

这一步不能省：头文件缺失会让镜像构建直接失败，而不是推迟到使用者手里才以 cgo 报错的形式暴露。

## fyne 版本策略

镜像里的 fyne 就一条命令装出来的：

```dockerfile
go install fyne.io/tools/cmd/fyne@${FYNE_VERSION}
```

`FYNE_VERSION` 指的是这条命令的版本，当前最新稳定 tag 是 `v1.7.4`。默认值 `latest`，不钉死某个 tag。三级兜底：

| 场景                           | 行为                                                                                                      |
|--------------------------------|-----------------------------------------------------------------------------------------------------------|
| CI 定时任务 / 手动触发留空     | 脚本在构建前用 `go list -m fyne.io/tools@latest` 解析最新稳定 tag（如 `v1.7.4`），再以 `--build-arg` 传入 |
| 手动触发填 `fyne_version`      | 按填的版本装：`v1.7.4` / `1.7.4`（自动补 `v`）都可以                                                      |
| 裸 `docker build`（不经过 CI） | `@latest` 交给 `go install` 自己解析                                                                      |

为什么要先在 CI 里解析成具体版本：buildx 的层缓存按 build-arg 的**值**算缓存键。每天都传字符串 `latest`，缓存键永远不变，编译 `fyne` 的那一层会一直命中第一次的产物，fyne 再也不升级。解析成 `v1.7.4` 之后，上游没发新版就全命中，发新版才重建那一层。

预发布基座（`RESOLVE_PRE=yes`）时，脚本改用 `-versions` + `pick_highest` 按 semver 取最高：同一 base 下正式版优先于 rc/beta/alpha，只有更高 base 的 rc 才会胜出，旧 rc 不会顶掉已发布的正式版；正式版基座仍走 `@latest`。

解析失败（GOPROXY 网络问题）时脚本会 `警告` 并回退 `latest`，本次构建由 Dockerfile 在构建时解析（镜像仍然可用，只是层缓存不生效、元数据里的 `fyne_version` 会记成 `latest`）。

**解析到的版本会写进元数据 `fyne_version`，但不占标签**——标签里的版本是 Go 版本，与基座同名标签一一对应。

### 两个容易踩的坑

- **`fyne.io/tools` 有 retract**。上游把 `v1.26.0` / `v1.26.1` 标成了 `retract`（误发，不是新版本，也不是「1.26 比 1.7 新」）。`go list` 会跳过它们，所以不要照着这两个数字「升级」Dockerfile 默认值。
- **别填 `v2.x`**。`fyne.io/tools` 只有 1.x，没有 v2 系列；`v2.8.2` 是另一个模块（`fyne.io/fyne/v2`，应用自己 `go.mod` 里引的那个），填进 `FYNE_VERSION` 会直接拉不到。老路径 `fyne.io/fyne/v2/cmd/fyne` 也已废弃，运行时打印「migrated to fyne.io/tools/cmd/fyne」。

## 快速使用

```bash
docker run --rm ghcr.io/dtapps/golang/fyne:latest fyne version
docker run --rm -v "$PWD":/src -w /src ghcr.io/dtapps/golang/fyne:latest fyne build
```

作为 CI 的基础镜像：

```dockerfile
FROM ghcr.io/dtapps/golang/fyne:latest
# 已含 OpenGL / X11 / Wayland 开发包与 fyne CLI
```

用 `latest` / `<major.minor>` 时拿到的是当天构建；要固定产物就把元数据里的 `fyne_digest` 拿来用：

```bash
docker pull ghcr.io/dtapps/golang/fyne@sha256:<fyne_digest>
```

`fyne serve` / 运行打包出来的应用需要真实显示环境（容器里要自己准备 X11/Wayland），这个镜像只保证**构建**可用。跨平台交叉编译（Windows / macOS / 移动端）不在本镜像范围内，那是上游 [fyne-cross](https://github.com/fyne-io/fyne-cross) 的事。

## 地址与标签

与基座同一套契约（`<go 版本>` / `<major.minor>` / `latest` / `<minor>-rc` / `<minor>-beta` / `<go 版本>-linux-{amd64,arm64}`），对应通道标签（正式版 `<major.minor>` / `latest`，预发布 `<minor>-rc` / `<minor>-beta`）只在基座对应标签已指向同一 digest 时提升；完整契约见 [../common/tags.md](../common/tags.md)。fyne 自身的版本**不占标签**：要复现某一份产物用元数据里的 `fyne_digest`，要回到某个 fyne 版本请手动触发并填 `fyne_version`。

## 冒烟断言

构建脚本先等 `golang:<go 版本>` 就绪（等不到直接失败），再从它构建单架构；merge pipeline 合并多架构清单、跑冒烟、提升移动标签。冒烟断言：

- `go version` 与基座一致；`go` / `node` / `pnpm` / `sqlc` / `golangci-lint` / `tar` / `gzip` / `zip` / `unzip` / `pkg-config` 都在
- 上面那 9 个 `.pc` 文件逐个 `pkg-config --exists` 都成立
- `fyne` 可执行，且 `go version -m <fyne 二进制>` 里的 `mod fyne.io/tools` 版本等于本次目标版本（回退 `latest` 时只验证可执行；读模块信息比解析 `fyne version` 的输出格式可靠）
- 基座里不该出现的 `fnpack` / `wails3` / `wails` 依旧不存在

任何一步失败都会停在原地：`latest` / `<major.minor>` 不动。事件矩阵与调度见 [../common/ci.md](../common/ci.md)。

## 元数据

CNB 侧写 `.cnb/annotation-fyne.json`，GitHub 侧写 `.github/annotation-fyne.json`（都不入库）。`fyne_*` 键的含义、徽章地址与 `unknown` 排查见 [../common/metadata.md](../common/metadata.md)。
