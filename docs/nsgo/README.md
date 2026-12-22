# Golang 构建环境 + nsgo 镜像

[![定时构建](https://cnb.cool/dtapp/golang/-/badge/git/latest/ci/status/crontab)](https://cnb.cool/dtapp/golang/-/pipeline) [![流水线配置](https://cnb.cool/dtapp/golang/-/badge/git/latest/ci/pipeline-as-code)](https://cnb.cool/dtapp/golang/-/blob/main/.cnb.yml) [![漏洞扫描](https://cnb.cool/dtapp/golang/-/badge/security/vulnerability/full/latest)](https://cnb.cool/dtapp/golang/-/security) ![基础镜像](https://img.shields.io/badge/base-golang-00ADD8?logo=go&logoColor=white) ![nsgo](https://img.shields.io/badge/nsgo-CLI-blue) ![架构](https://img.shields.io/badge/arch-amd64%20%7C%20arm64-informational) ![nsgo 版本](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/nsgo_version) ![镜像大小](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/nsgo_size) ![arm64 大小](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/nsgo_size_arm64) ![镜像摘要](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/nsgo_digest_short) ![镜像版本](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/image_version)

在 [Golang 构建环境镜像](../golang/README.md) 之上做两件事：装运行 [nsgo](https://github.com/nsgo-dev/nsgo) 桌面程序所需的系统依赖（GTK 4、WebKitGTK 6.0、Pango / Cairo、GStreamer 与无头运行库），再装一份 `nsgo` CLI——官方预编译二进制优先，没有二进制（伪版本 / 上游没发资产 / 下载失败）才回退 `go install` 现场编译（与基座里其它 CLI 同一个约定）。

> **上游地址是 `github.com/nsgo-dev/nsgo`，不是 `github.com/oneo-me/nsgo`**：旧地址会 301 重定向，但 Go 模块路径以重定向后的仓库为准，写成 `oneo-me` 会解析不到。镜像里装的是 `/go/bin/nsgo`（模块 `github.com/nsgo-dev/nsgo`，命令在 `cmd/nsgo`）。

> **nsgo 在 Linux 上走 GTK4 后端，用 [purego](https://github.com/ebitengine/purego) 在运行期 `dlopen` 系统库，不需要 cgo**。所以镜像的重点不是编译器，而是 **GTK4 / WebKitGTK 6.0 / GStreamer 这套运行库齐全**：Dockerfile 第 1 层用 `pkg-config --exists`、`ldconfig -p` 与 `gst-inspect-1.0` 逐个断言，缺一个就构建失败。`-dev` 包同时保留，方便使用者项目自己写 cgo 绑定。

> **本目录的分工**：nsgo 镜像 = 基座镜像 + GTK4/WebKitGTK 6.0/Pango/Cairo/GStreamer 运行与开发包 + 无头运行库 + `nsgo` CLI，所以这里只收 nsgo 专属的内容（版本策略、构建用法、冒烟断言）。地址与标签见 [../common/tags.md](../common/tags.md)，元数据见 [../common/metadata.md](../common/metadata.md)，CI 与镜像关系见 [../common/ci.md](../common/ci.md) / [../common/images.md](../common/images.md)。文档与实现冲突时，以两份 `Dockerfile.nsgo` 与两份 `build-nsgo.sh` 为准。

## 镜像里有什么

- 基座：本仓库构建的 Golang 构建环境镜像（CI 按 `<go 版本>` 钉住当天刚推好的那份；Dockerfile 默认基座是官方 `golang:1-trixie`，只用于不依赖私有仓库的本地构建）
- 继承基座全部内容：Go 工具链、UPX、nfpm、Node.js + npm + pnpm、edgeone / wrangler / esa-cli / hugo（部署 CLI）、sqlc / ent / golangci-lint / govulncheck / shfmt / dockerfmt / yamlfmt / gojq / sql-formatter / gotestsum / markdownfmt / jsonfmt / gocover-cobertura / gcov2lcov / task、gh / cnb、wixl、git / curl / make / jq / tar / gzip / zip / unzip / pkg-config、`TZ=Asia/Shanghai` 与 `C.UTF-8`
- 新增系统包：`pkg-config`、`gcc`、`libgtk-4-dev`、`libwebkitgtk-6.0-dev`、`libglib2.0-dev`、`libpango1.0-dev`、`libcairo2-dev`、`libfontconfig1-dev`、`libgdk-pixbuf-2.0-dev`、`libgstreamer1.0-dev`、`libgstreamer-plugins-base1.0-dev`、`gstreamer1.0-tools`、`gstreamer1.0-plugins-base`、`gstreamer1.0-plugins-good`、`gstreamer1.0-plugins-bad`、`gstreamer1.0-plugins-ugly`、`gstreamer1.0-libav`，以及无头运行环境 `xvfb`、`xauth`、`dbus-x11`、`libgl1-mesa-dri`、`libglx-mesa0`、`libegl-mesa0`、`shared-mime-info`、`adwaita-icon-theme`、`fonts-dejavu-core`
- 新增 CLI：`nsgo`。优先用官方 Release 的 `nsgo_<ver>_linux_{amd64,arm64}.tar.gz`，由基座里的 `install-tool` 下载装到 `/usr/local/bin/nsgo`（CNB 侧走 `GITHUB_MIRROR` 镜像）；没有二进制或下载失败时回退 `go install github.com/nsgo-dev/nsgo/cmd/nsgo@<NSGO_VERSION>`，落在 `/go/bin/nsgo`。两个目录都在 `PATH` 里。

为什么是这一组包：

- `libgtk-4-dev` 是 GTK4 后端的**运行期硬依赖**（purego 直接 `dlopen` `libgtk-4.so.1`），并带进 GLib / GObject / GIO / Pango / Cairo / GdkPixbuf / fontconfig。`libwebkitgtk-6.0-dev` 提供 GTK4 版的 WebView（`libwebkitgtk-6.0.so.4`），nsgo 内嵌网页时要用；两者都是上游 CI 在 Linux runner 上装的同一组包。
- `libgstreamer1.0-dev` 与 `libgstreamer-plugins-base1.0-dev` 提供 GStreamer 的 `pkg-config` 与头文件；运行时还要 `plugins-base` / `plugins-good` / `plugins-bad` / `plugins-ugly` 与 `gstreamer1.0-libav`，否则 H.264 / AAC 这类常见编码没有解码器。镜像用 `gst-inspect-1.0 avdec_h264` / `avdec_aac` 断言 `libav` 插件真的可用——只装 `libgstreamer` 是不够的。
- `gstreamer1.0-tools` 提供 `gst-inspect-1.0`，既是构建期断言工具，也方便使用者排查插件。
- 无头包（Xvfb + mesa + DRI 驱动 + 字体）让 GUI 冒烟在没有显示器的 CI 里也能跑；`shared-mime-info` 与 `adwaita-icon-theme` 是 GTK4 程序启动时的常见运行依赖（缺了会报图标 / MIME 主题警告）。
- 这些 `-dev` 包既是编译依赖也是运行依赖（`-dev` 会把运行库一起装上），必须留在镜像里，不能在构建末尾卸载。

装完立刻断言一遍 `.pc`、运行库与 GStreamer 插件：

```sh
pkg-config --exists gtk4
pkg-config --exists webkitgtk-6.0
pkg-config --exists glib-2.0
pkg-config --exists gobject-2.0
pkg-config --exists gio-2.0
pkg-config --exists pango
pkg-config --exists pangocairo
pkg-config --exists cairo
pkg-config --exists cairo-gobject
pkg-config --exists fontconfig
pkg-config --exists gdk-pixbuf-2.0
pkg-config --exists gstreamer-1.0
pkg-config --exists gstreamer-app-1.0
pkg-config --exists gstreamer-video-1.0
ldconfig -p | grep -q 'libgtk-4\.so\.1'
ldconfig -p | grep -q 'libwebkitgtk-6\.0\.so\.4'
ldconfig -p | grep -q 'libglib-2\.0\.so\.0'
ldconfig -p | grep -q 'libgobject-2\.0\.so\.0'
ldconfig -p | grep -q 'libgio-2\.0\.so\.0'
ldconfig -p | grep -q 'libpango-1\.0\.so\.0'
ldconfig -p | grep -q 'libpangocairo-1\.0\.so\.0'
ldconfig -p | grep -q 'libcairo\.so\.2'
ldconfig -p | grep -q 'libfontconfig\.so\.1'
ldconfig -p | grep -q 'libgdk_pixbuf-2\.0\.so\.0'
ldconfig -p | grep -q 'libgstreamer-1\.0\.so\.0'
ldconfig -p | grep -q 'libgstapp-1\.0\.so\.0'
ldconfig -p | grep -q 'libgstvideo-1\.0\.so\.0'
gst-inspect-1.0 avdec_h264 >/dev/null
gst-inspect-1.0 avdec_aac >/dev/null
```

这一步不能省：purego 在运行期找不到库时会直接 panic，比编译失败更难查；放在构建期断言就能把问题挡在镜像里。

## nsgo 版本策略

镜像里只装一个上游二进制，因此只有**一条版本线**，对应一个 `ARG`：

| 变量           | 模块                       | 装的东西                                                                                     | 默认值   |
|----------------|----------------------------|----------------------------------------------------------------------------------------------|----------|
| `NSGO_VERSION` | `github.com/nsgo-dev/nsgo` | `nsgo` CLI：优先官方 `nsgo_<ver>_linux_{amd64,arm64}.tar.gz`，回退 `go install .../cmd/nsgo` | `latest` |

上游从 `v0.5.0` 起发 tag（当前最新如 `v0.5.0`），每个 release 带 `nsgo_<ver>_linux_{amd64,arm64}.tar.gz`；解析到伪版本（如 `v0.0.0-20251115000000-abcdef123456`）时没有对应资产，只能走 `go install`。默认 `latest`，三级兜底：

| 场景                           | 行为                                                                                                                            |
|--------------------------------|---------------------------------------------------------------------------------------------------------------------------------|
| CI 定时任务 / 手动触发留空     | 脚本在构建前用 `go list -m github.com/nsgo-dev/nsgo@latest` 解析出具体版本（现在是有 tag 的 `vX.Y.Z`），再以 `--build-arg` 传入 |
| 手动触发填版本                 | 按填的版本装：`v0.1.0` / `0.1.0`（自动补 `v`）或伪版本都可以                                                                    |
| 裸 `docker build`（不经过 CI） | `NSGO_VERSION` 是 `latest` 时 `install-tool` 直接放弃（只认具体 tag），由 `go install` 自己解析                                 |

为什么要先在 CI 里解析成具体版本：buildx 的层缓存按 build-arg 的**值**算缓存键。每天都传字符串 `latest`，缓存键永远不变，nsgo 安装那层会一直命中第一次的产物，nsgo 再也不升级。解析成具体版本之后，上游没发新版就全命中，发新版才重建那一层。

预发布基座（`RESOLVE_PRE=yes`）时，脚本改用 `-versions` + `pick_highest` 按 semver 取最高：同一 base 下正式版优先于 rc/beta/alpha，只有更高 base 的 rc 才会胜出，旧 rc 不会顶掉已发布的正式版；正式版基座仍走 `@latest`。

解析失败（GOPROXY 网络问题）时脚本会 `警告` 并回退 `latest`，本次构建由 Dockerfile 在构建时解析（镜像仍然可用，只是层缓存不生效、元数据里的 `nsgo_version` 会记成 `latest`）。

**解析到的版本会写进元数据 `nsgo_version`，但不占标签**——标签里的版本是 Go 版本，与基座同名标签一一对应。

### 两个容易踩的坑

- **模块路径是 `github.com/nsgo-dev/nsgo`**。`github.com/oneo-me/nsgo` 只是网页重定向，`go install` / `go list` 的模块路径不跟着变；CI、Dockerfile、冒烟里的 `go version -m` 比对都用新地址。
- **旧伪版本与 `latest` 不是可复现版本**。想复现某次产物：用元数据里的 `nsgo_digest` 拉镜像，或者手动触发并填当时记录下来的具体版本。

## 快速使用

```bash
# 看 CLI 用法（不需要显示环境）
docker run --rm ghcr.io/dtapps/golang/nsgo:latest nsgo --help
# 编译一个 nsgo 桌面程序（purego，不需要 cgo）
docker run --rm -v "$PWD":/src -w /src ghcr.io/dtapps/golang/nsgo:latest go build -o myapp .
# 没有显示器时用镜像自带的 Xvfb 跑；GTK4 走 X11 后端、需要时用 cairo 软件渲染
docker run --rm -v "$PWD":/src -w /src \
  -e GDK_BACKEND=x11 -e GSK_RENDERER=cairo \
  ghcr.io/dtapps/golang/nsgo:latest xvfb-run -a ./myapp
```

作为 CI 的基础镜像：

```dockerfile
FROM ghcr.io/dtapps/golang/nsgo:latest
# 已含 GTK4 / WebKitGTK 6.0 / Pango / Cairo / GStreamer 运行与开发包、无头运行库与 nsgo CLI
```

用 `latest` / `<major.minor>` 时拿到的是当天构建；要固定产物就把元数据里的 `nsgo_digest` 拿来用：

```bash
docker pull ghcr.io/dtapps/golang/nsgo@sha256:<nsgo_digest>
```

GUI 需要显示环境：容器里没有显示器时用镜像自带的 `Xvfb`（`xvfb-run -a <程序>`）或自己挂 X11 / Wayland socket。nsgo 的 Linux 后端是 GTK4，Wayland 运行还需要宿主机 compositor；CI 里最简单的组合是 Xvfb + `GDK_BACKEND=x11`，没有 GL 时再加 `GSK_RENDERER=cairo`。

## 地址与标签

与基座同一套契约（`<go 版本>` / `<major.minor>` / `latest` / `<minor>-rc` / `<minor>-beta` / `<go 版本>-linux-{amd64,arm64}`），对应通道标签（正式版 `<major.minor>` / `latest`，预发布 `<minor>-rc` / `<minor>-beta`）只在基座对应标签已指向同一 digest 时提升；完整契约见 [../common/tags.md](../common/tags.md)。nsgo 的 CLI 版本**不占标签**：要复现某一份产物用元数据里的 `nsgo_digest`，要回到某个版本请手动触发并填 `nsgo_version`。

## 冒烟断言

构建脚本先等 `golang:<go 版本>` 就绪（最多 20 × 15 秒，等不到直接失败），再从它构建单架构；merge pipeline 合并多架构清单、跑冒烟、提升移动标签。冒烟断言：

- `go version` 与基座一致；`go` / `node` / `npm` / `pnpm` / `sqlc` / `golangci-lint` / `tar` / `gzip` / `zip` / `unzip` / `pkg-config` / `gcc` / `Xvfb` / `gst-inspect-1.0` / `nsgo` 都在
- 上面那 14 个 `.pc` 逐个 `pkg-config --exists` 都成立
- `ldconfig -p` 能查到 `libgtk-4.so.1` / `libwebkitgtk-6.0.so.4` / `libgstreamer-1.0.so.0` / `libgstapp-1.0.so.0` / `libgstvideo-1.0.so.0` 等 13 个运行库（purego 运行期 `dlopen` 的库，编译期装了不等于运行期能加载）
- `gst-inspect-1.0` 能列出 `avdec_h264` 与 `avdec_aac`（H.264 / AAC 解码真的可用）
- `nsgo` 可执行，且 `go version -m <nsgo 二进制>` 里的 `github.com/nsgo-dev/nsgo` 模块版本（去掉 `+dirty` 之类的后缀）等于本次目标版本（回退 `latest` 时只验证可执行）；`nsgo --help` 能打出输出
- 基座里不该出现的 `fnpack` / `wails3` / `wails` / `fyne` / `mygo` / `bun` / `gogio` / `viva` 依旧不存在

任何一步失败都会停在原地：`latest` / `<major.minor>` 不动。事件矩阵与调度见 [../common/ci.md](../common/ci.md)。

## 元数据

CNB 侧写 `.cnb/annotation-nsgo.json`，GitHub 侧写 `.github/annotation-nsgo.json`（都不入库）。`nsgo_*` 键的含义、徽章地址与 `unknown` 排查见 [../common/metadata.md](../common/metadata.md)。
