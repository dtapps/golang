# Golang 构建环境 + viva 镜像

[![定时构建](https://cnb.cool/dtapp/golang/-/badge/git/latest/ci/status/crontab)](https://cnb.cool/dtapp/golang/-/pipeline) [![流水线配置](https://cnb.cool/dtapp/golang/-/badge/git/latest/ci/pipeline-as-code)](https://cnb.cool/dtapp/golang/-/blob/main/.cnb.yml) [![漏洞扫描](https://cnb.cool/dtapp/golang/-/badge/security/vulnerability/full/latest)](https://cnb.cool/dtapp/golang/-/security) ![基础镜像](https://img.shields.io/badge/base-golang-00ADD8?logo=go&logoColor=white) ![viva](https://img.shields.io/badge/viva-CLI-blue) ![架构](https://img.shields.io/badge/arch-amd64%20%7C%20arm64-informational) ![viva 版本](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/viva_version) ![镜像大小](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/viva_size) ![arm64 大小](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/viva_size_arm64) ![镜像摘要](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/viva_digest_short) ![镜像版本](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/image_version)

在 [Golang 构建环境镜像](../golang/README.md) 之上做两件事：装运行 [viva](https://github.com/vivaui/viva) 桌面程序所需的系统依赖（XCB、Vulkan、Pango / Cairo / fontconfig，以及可选 `vivagtk` 壳层的 GTK3 / WebKit2GTK 4.1，外加无头运行库），再装一份 `viva` CLI——官方预编译二进制优先，没有二进制或下载失败才回退 `go install` 现场编译（与基座里其它 CLI 同一个约定）。

> **viva 用 [purego](https://github.com/ebitengine/purego) 在运行期 `dlopen` 系统库，Linux 默认后端是 XCB + Vulkan，纯 Go 就能编译，不需要 cgo**。带 `vivagtk` build tag 时改走 GTK3 壳层，内嵌 WebView 用 WebKit2GTK 4.1。所以镜像的重点不是编译器，而是 **XCB / Vulkan 与可选 GTK3 壳层这套运行库齐全**：Dockerfile 第 1 层用 `pkg-config --exists`、`ldconfig -p` 与 Vulkan ICD 检查逐个断言，缺一个就构建失败。`-dev` 包同时保留，方便使用者项目自己写 cgo 绑定。

> **本目录的分工**：viva 镜像 = 基座镜像 + XCB/Vulkan/Pango/Cairo 与 GTK3/WebKit2GTK 4.1 运行与开发包 + 无头运行库 + `viva` CLI，所以这里只收 viva 专属的内容（版本策略、构建用法、冒烟断言）。地址与标签见 [../common/tags.md](../common/tags.md)，元数据见 [../common/metadata.md](../common/metadata.md)，CI 与镜像关系见 [../common/ci.md](../common/ci.md) / [../common/images.md](../common/images.md)。文档与实现冲突时，以两份 `Dockerfile.viva` 与两份 `build-viva.sh` 为准。

## 镜像里有什么

- 基座：本仓库构建的 Golang 构建环境镜像（CI 按 `<go 版本>` 钉住当天刚推好的那份；Dockerfile 默认基座是官方 `golang:1-trixie`，只用于不依赖私有仓库的本地构建）
- 继承基座全部内容：Go 工具链、UPX、nfpm、Node.js + npm + pnpm、edgeone / wrangler / esa-cli / hugo（部署 CLI）、sqlc / ent / golangci-lint / govulncheck / shfmt / dockerfmt / yamlfmt / gojq / sql-formatter / gotestsum / markdownfmt / jsonfmt / gocover-cobertura / gcov2lcov / task、gh / cnb、wixl、git / curl / make / jq / tar / gzip / zip / unzip / pkg-config、`TZ=Asia/Shanghai` 与 `C.UTF-8`
- 新增系统包：`pkg-config`、`gcc`、`libx11-dev`、`libx11-xcb-dev`、`libxcb1-dev`、`libxcb-randr0-dev`、`libxcb-sync-dev`、`libxcb-cursor-dev`、`libxkbcommon-dev`、`libxkbcommon-x11-dev`、`libvulkan-dev`、`libfontconfig1-dev`、`libglib2.0-dev`、`libpango1.0-dev`、`libcairo2-dev`、`libgdk-pixbuf-2.0-dev`、`libgtk-3-dev`、`libwebkit2gtk-4.1-dev`，以及无头运行环境 `xvfb`、`xauth`、`dbus-x11`、`libgl1-mesa-dri`、`libglx-mesa0`、`libegl-mesa0`、`mesa-vulkan-drivers`、`shared-mime-info`、`adwaita-icon-theme`、`fonts-dejavu-core`
- 新增 CLI：`viva`。优先用官方 Release 的 `viva_v<ver>_linux_{amd64,arm64}.tar.gz`，由基座里的 `install-tool` 下载装到 `/usr/local/bin/viva`（CNB 侧走 `GITHUB_MIRROR` 镜像）；没有二进制或下载失败时回退 `go install github.com/vivaui/viva/cmd/viva@<VIVA_VERSION>`，落在 `/go/bin/viva`。两个目录都在 `PATH` 里。

为什么是这一组包：

- XCB 后端在运行期 `dlopen` 的是 `libxcb.so.1` / `libxcb-randr.so.0` / `libxcb-sync.so.1` / `libxcb-cursor.so.0`、`libX11.so.6` / `libX11-xcb.so.1`、`libxkbcommon.so.0` / `libxkbcommon-x11.so.0`，这是**运行期硬依赖**，缺一个程序就起不来。`libxcb*-dev` 同时提供头文件与 `.pc`，方便使用者写 cgo 绑定。
- `libvulkan-dev` 提供 `vulkan/vulkan.h` 与加载器 `libvulkan.so.1`；`mesa-vulkan-drivers` 提供真正的 ICD 驱动（CI 里可用 lavapipe 软件 Vulkan）。只有加载器没有 ICD 时 `vulkaninfo` / 程序都会报找不到设备，所以镜像额外断言 `/usr/share/vulkan/icd.d/*.json` 存在。
- 文本渲染与主题：`libfontconfig1-dev`、`libpango1.0-dev`、`libcairo2-dev`、`libgdk-pixbuf-2.0-dev` 带进 fontconfig / Pango / Cairo / GdkPixbuf，GTK3 壳层与 `vivagtk` 内嵌 WebView 还要 `libgtk-3-dev` + `libwebkit2gtk-4.1-dev`（`webkit2gtk-4.1` 是 GTK3 线的新版 ABI；4.0 是旧 ABI，别混）。
- 无头包（Xvfb + mesa + DRI 驱动 + 字体）让 GUI 冒烟在没有显示器的 CI 里也能跑；`shared-mime-info` 与 `adwaita-icon-theme` 是 GTK3 程序启动时的常见运行依赖。
- 这些 `-dev` 包既是编译依赖也是运行依赖（`-dev` 会把运行库一起装上），必须留在镜像里，不能在构建末尾卸载。

装完立刻断言一遍 `.pc`、运行库与 Vulkan ICD：

```sh
pkg-config --exists xcb
pkg-config --exists xcb-randr
pkg-config --exists xcb-sync
pkg-config --exists xcb-cursor
pkg-config --exists x11
pkg-config --exists x11-xcb
pkg-config --exists xkbcommon
pkg-config --exists xkbcommon-x11
pkg-config --exists vulkan
pkg-config --exists fontconfig
pkg-config --exists glib-2.0
pkg-config --exists gobject-2.0
pkg-config --exists gio-2.0
pkg-config --exists pango
pkg-config --exists pangocairo
pkg-config --exists cairo
pkg-config --exists gdk-pixbuf-2.0
pkg-config --exists gtk+-3.0
pkg-config --exists webkit2gtk-4.1
ldconfig -p | grep -q 'libxcb\.so\.1'
ldconfig -p | grep -q 'libxcb-randr\.so\.0'
ldconfig -p | grep -q 'libxcb-sync\.so\.1'
ldconfig -p | grep -q 'libxcb-cursor\.so\.0'
ldconfig -p | grep -q 'libX11\.so\.6'
ldconfig -p | grep -q 'libX11-xcb\.so\.1'
ldconfig -p | grep -q 'libxkbcommon\.so\.0'
ldconfig -p | grep -q 'libxkbcommon-x11\.so\.0'
ldconfig -p | grep -q 'libvulkan\.so\.1'
ldconfig -p | grep -q 'libfontconfig\.so\.1'
ldconfig -p | grep -q 'libpango-1\.0\.so\.0'
ldconfig -p | grep -q 'libpangocairo-1\.0\.so\.0'
ldconfig -p | grep -q 'libcairo\.so\.2'
ldconfig -p | grep -q 'libgtk-3\.so\.0'
ldconfig -p | grep -q 'libgdk-3\.so\.0'
ldconfig -p | grep -q 'libwebkit2gtk-4\.1\.so\.0'
ldconfig -p | grep -q 'libjavascriptcoregtk-4\.1\.so\.0'
find /usr/share/vulkan/icd.d -name '*.json' -print -quit
```

这一步不能省：purego 在运行期找不到库时会直接 panic，比编译失败更难查；放在构建期断言就能把问题挡在镜像里。

## viva 版本策略

镜像里只装一个上游二进制，因此只有**一条版本线**，对应一个 `ARG`：

| 变量           | 模块                     | 装的东西                                                                                      | 默认值   |
|----------------|--------------------------|-----------------------------------------------------------------------------------------------|----------|
| `VIVA_VERSION` | `github.com/vivaui/viva` | `viva` CLI：优先官方 `viva_v<ver>_linux_{amd64,arm64}.tar.gz`，回退 `go install .../cmd/viva` | `latest` |

上游有版本 tag（当前最新稳定版如 `v0.6.12`），每个 release 带 `viva_v<ver>_linux_{amd64,arm64}.tar.gz` 与 `SHA256SUMS`。默认 `latest`，三级兜底：

| 场景                           | 行为                                                                                                                |
|--------------------------------|---------------------------------------------------------------------------------------------------------------------|
| CI 定时任务 / 手动触发留空     | 脚本在构建前用 `go list -m github.com/vivaui/viva@latest` 解析最新稳定 tag（如 `v0.6.12`），再以 `--build-arg` 传入 |
| 手动触发填版本                 | 按填的版本装：`v0.6.12` / `0.6.12`（自动补 `v`）都可以；预发布如 `v0.7.0-rc1` 也接受                                |
| 裸 `docker build`（不经过 CI） | `VIVA_VERSION` 是 `latest` 时 `install-tool` 直接放弃（只认具体 tag），由 `go install` 自己解析                     |

为什么要先在 CI 里解析成具体版本：buildx 的层缓存按 build-arg 的**值**算缓存键。每天都传字符串 `latest`，缓存键永远不变，viva 安装那层会一直命中第一次的产物，viva 再也不升级。解析成 `v0.6.12` 之后，上游没发新版就全命中，发新版才重建那一层。

预发布基座（`RESOLVE_PRE=yes`）时，脚本改用 `-versions` + `pick_highest` 按 semver 取最高：同一 base 下正式版优先于 rc/beta/alpha，只有更高 base 的 rc 才会胜出，旧 rc 不会顶掉已发布的正式版；正式版基座仍走 `@latest`。

解析失败（GOPROXY 网络问题）时脚本会 `警告` 并回退 `latest`，本次构建由 Dockerfile 在构建时解析（镜像仍然可用，只是层缓存不生效、元数据里的 `viva_version` 会记成 `latest`）。

**解析到的版本会写进元数据 `viva_version`，但不占标签**——标签里的版本是 Go 版本，与基座同名标签一一对应。

### 两个容易踩的坑

- **`webkit2gtk-4.1` 不是 `webkit2gtk-4.0`**。GTK3 线从 WebKitGTK 2.40 起把 4.0 ABI 迁到 4.1，pkg-config 名、头文件目录、共享库名（`libwebkit2gtk-4.1.so.0`）全变了。`vivagtk` 壳层要的是 4.1；装 4.0 会链接不上。
- **默认后端是 XCB + Vulkan，不是 GTK**。纯 Go 程序不经过 GTK，容器里没有 X 时用 Xvfb；需要 WebView 或 GTK 原生控件时才加 `-tags vivagtk`，那才会用到 GTK3 / WebKit2GTK 4.1。

## 快速使用

```bash
# 看 CLI 版本（不需要显示环境）
docker run --rm ghcr.io/dtapps/golang/viva:latest viva --version
# 编译一个 viva 桌面程序（purego，不需要 cgo）
docker run --rm -v "$PWD":/src -w /src ghcr.io/dtapps/golang/viva:latest go build -o myapp .
# 带 GTK3 / WebView 壳层时加 build tag
docker run --rm -v "$PWD":/src -w /src ghcr.io/dtapps/golang/viva:latest go build -tags vivagtk -o myapp .
# 没有显示器时用镜像自带的 Xvfb 跑
docker run --rm -v "$PWD":/src -w /src ghcr.io/dtapps/golang/viva:latest xvfb-run -a ./myapp
```

作为 CI 的基础镜像：

```dockerfile
FROM ghcr.io/dtapps/golang/viva:latest
# 已含 XCB / Vulkan、Pango / Cairo / fontconfig、GTK3 / WebKit2GTK 4.1 与无头运行库、viva CLI
```

用 `latest` / `<major.minor>` 时拿到的是当天构建；要固定产物就把元数据里的 `viva_digest` 拿来用：

```bash
docker pull ghcr.io/dtapps/golang/viva@sha256:<viva_digest>
```

GUI 需要显示环境：容器里没有显示器时用镜像自带的 `Xvfb`（`xvfb-run -a <程序>`）或自己挂 X11 socket。XCB 后端要 `DISPLAY` 指到 X 服务；Vulkan 没有 GPU 时 mesa 的 lavapipe 会接管（只支持软件渲染，性能有限）。

## 地址与标签

与基座同一套契约（`<go 版本>` / `<major.minor>` / `latest` / `<minor>-rc` / `<minor>-beta` / `<go 版本>-linux-{amd64,arm64}`），对应通道标签（正式版 `<major.minor>` / `latest`，预发布 `<minor>-rc` / `<minor>-beta`）只在基座对应标签已指向同一 digest 时提升；完整契约见 [../common/tags.md](../common/tags.md)。viva 的 CLI 版本**不占标签**：要复现某一份产物用元数据里的 `viva_digest`，要回到某个版本请手动触发并填 `viva_version`。

## 冒烟断言

构建脚本先等 `golang:<go 版本>` 就绪（最多 20 × 15 秒，即 5 分钟，等不到直接失败），再从它构建单架构；merge pipeline 合并多架构清单、跑冒烟、提升移动标签。冒烟断言：

- `go version` 与基座一致；`go` / `node` / `npm` / `pnpm` / `sqlc` / `golangci-lint` / `tar` / `gzip` / `zip` / `unzip` / `pkg-config` / `gcc` / `Xvfb` / `viva` 都在
- 上面那 19 个 `.pc` 逐个 `pkg-config --exists` 都成立
- `ldconfig -p` 能查到 `libxcb.so.1` / `libxcb-randr.so.0` / `libvulkan.so.1` / `libgtk-3.so.0` / `libwebkit2gtk-4.1.so.0` 等 21 个运行库（purego 运行期 `dlopen` 的库，编译期装了不等于运行期能加载）
- `/usr/share/vulkan/icd.d` 下至少有一个 `*.json`（Vulkan 加载器能找到 ICD 驱动）
- `viva` 可执行，且版本等于本次目标版本（回退 `latest` 时只验证可执行）：官方预编译二进制的 buildinfo 是 `(devel)`（版本由 `-ldflags` 注入），所以先比 `viva version` 输出里的 `vX.Y.Z`，拿不到再比 `go version -m` 的模块版本；`viva version` / `--version` 至少要有一个能打出输出
- 基座里不该出现的 `fnpack` / `wails3` / `wails` / `fyne` / `mygo` / `bun` / `gogio` / `nsgo` 依旧不存在

任何一步失败都会停在原地：`latest` / `<major.minor>` 不动。事件矩阵与调度见 [../common/ci.md](../common/ci.md)。

## 元数据

CNB 侧写 `.cnb/annotation-viva.json`，GitHub 侧写 `.github/annotation-viva.json`（都不入库）。`viva_*` 键的含义、徽章地址与 `unknown` 排查见 [../common/metadata.md](../common/metadata.md)。
