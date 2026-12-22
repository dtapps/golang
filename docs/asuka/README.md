# Golang 构建环境 + asuka 镜像

[![定时构建](https://cnb.cool/dtapp/golang/-/badge/git/latest/ci/status/crontab)](https://cnb.cool/dtapp/golang/-/pipeline) [![流水线配置](https://cnb.cool/dtapp/golang/-/badge/git/latest/ci/pipeline-as-code)](https://cnb.cool/dtapp/golang/-/blob/main/.cnb.yml) ![基础镜像](https://img.shields.io/badge/base-golang-00ADD8?logo=go&logoColor=white) ![asuka](https://img.shields.io/badge/asuka-CLI-blue) ![架构](https://img.shields.io/badge/arch-amd64%20%7C%20arm64-informational) ![asuka 版本](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/asuka_version) ![镜像大小](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/asuka_size) ![arm64 大小](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/asuka_size_arm64) ![镜像摘要](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/asuka_digest_short) ![镜像版本](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/image_version)

在 [Golang 构建环境镜像](../golang/README.md) 之上做两件事：装编译 [asuka](https://github.com/egoist/asuka) Linux 桌面应用所需的系统依赖（GTK 4、libadwaita，外加无头运行库），再装一份 `asuka` CLI——官方预编译二进制优先，没有二进制或下载失败才回退 `go install` 现场编译（与基座里其它 CLI 同一个约定）。

> **asuka 是实验性的 Go 跨平台应用框架**：一次写 Go，分别用 UIKit / Android Views / AppKit / Win32 / GTK 4 + libadwaita / WebAssembly 渲染各平台原生控件。Linux 桌面目标用 GTK 4 + libadwaita，所以镜像的重点是 **GTK 4 / libadwaita 的开发与运行库齐全**：Dockerfile 第 1 层用 `pkg-config --exists` 逐个断言，缺一个就构建失败；`-dev` 包同时保留，使用者项目自己写 cgo 绑定时也能用。

> **本目录的分工**：asuka 镜像 = 基座镜像 + GTK4/libadwaita 开发包 + 无头运行库 + `asuka` CLI，所以这里只收 asuka 专属的内容（版本策略、构建用法、冒烟断言）。地址与标签见 [../common/tags.md](../common/tags.md)，元数据见 [../common/metadata.md](../common/metadata.md)，CI 与镜像关系见 [../common/ci.md](../common/ci.md) / [../common/images.md](../common/images.md)。文档与实现冲突时，以两份 `Dockerfile.asuka` 与两份 `build-asuka.sh` 为准。

## 镜像里有什么

- 基座：本仓库构建的 Golang 构建环境镜像（CI 按 `<go 版本>` 钉住当天刚推好的那份；Dockerfile 默认基座是官方 `golang:1-trixie`，只用于不依赖私有仓库的本地构建）
- 继承基座全部内容：Go 工具链、UPX、nfpm、Node.js + npm + pnpm、edgeone / wrangler / esa-cli / hugo（部署 CLI）、sqlc / ent / golangci-lint / govulncheck / shfmt / dockerfmt / yamlfmt / gojq / sql-formatter / gotestsum / markdownfmt / jsonfmt / gocover-cobertura / gcov2lcov / task、gh / cnb、wixl、git / curl / make / jq / tar / gzip / zip / unzip / pkg-config、`TZ=Asia/Shanghai` 与 `C.UTF-8`
- 新增系统包：`libgtk-4-dev`、`libadwaita-1-dev`、`libglib2.0-dev`、`libpango1.0-dev`、`libcairo2-dev`、`libfontconfig1-dev`、`libgdk-pixbuf-2.0-dev`、`libgraphene-1.0-dev`、`libepoxy-dev`，以及无头运行环境 `xvfb`、`xauth`、`dbus-x11`、`libgl1-mesa-dri`、`libglx-mesa0`、`libegl-mesa0`、`shared-mime-info`、`adwaita-icon-theme`、`fonts-dejavu-core`
- 新增 CLI：`asuka`。优先用官方 Release 的 `asuka-linux-{x64,arm64}.tar.gz`，由基座里的 `install-tool` 下载装到 `/usr/local/bin/asuka`（CNB 侧走 `GITHUB_MIRROR` 镜像）；没有二进制或下载失败时回退 `go install github.com/egoist/asuka/cmd/asuka@${ASUKA_VERSION}`，落在 `/go/bin/asuka`。两个目录都在 `PATH` 里。

为什么是这一组包：

- 上游要求 Linux 桌面构建环境有 **GTK >= 4.14 与 libadwaita >= 1.5**，Debian trixie 的 `libgtk-4-dev` / `libadwaita-1-dev` 满足；`pkg-config --exists gtk4`、`pkg-config --exists libadwaita-1` 在构建期就直接断言，避免 cgo 报错推迟到使用者。
- `libglib2.0-dev` / `libpango1.0-dev` / `libcairo2-dev` / `libgraphene-1.0-dev` / `libepoxy-dev` 是 GTK4 / libadwaita 的底层编译依赖，显式声明以保证 `.pc` 可解析。
- 无头包（Xvfb + mesa + 字体）让 GUI 在没有显示器的 CI 里也能跑；`shared-mime-info` 与 `adwaita-icon-theme` 是 GTK4 程序启动时的常见运行依赖。
- 这些 `-dev` 包既是编译依赖也是运行依赖（`-dev` 会把运行库一起装上），必须留在镜像里，不能在构建末尾卸载。

## asuka 版本策略

镜像里只装一个上游二进制，因此只有**一条版本线**，对应一个 `ARG`：

| 变量                     | 模块                      | 装的东西                                                                                | 默认值   |
|--------------------------|---------------------------|-----------------------------------------------------------------------------------------|----------|
| `ASUKA_VERSION`          | `github.com/egoist/asuka` | `asuka` CLI：优先官方 `asuka-linux-{x64,arm64}.tar.gz`，回退 `go install .../cmd/asuka` | `latest` |
| `ASUKA_FALLBACK_VERSION` | `github.com/egoist/asuka` | 解析最新 tag 失败时的兜底版本（见下面）                                                 | `v0.1.0` |

上游有版本 tag（当前最新稳定版如 `v0.3.3`），每个 release 除 tag 外还上传了 Linux 的 `asuka-linux-x64` / `asuka-linux-arm64`（含 `.tar.gz` 与 `SHA256SUMS`）。默认 `latest`，三级兜底：

| 场景                           | 行为                                                                                                                                                                                                 |
|--------------------------------|------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| CI 定时任务 / 手动触发留空     | 脚本在构建前用 `go list -m github.com/egoist/asuka@latest` 解析最新稳定 tag，再探针一次（读 release 的 `SHA256SUMS`，确认两个架构的官方二进制都已发布）；没有就降一个 patch 版本重试一次（只降一次） |
| 手动触发填版本                 | 按填的版本装：`v0.1.0` / `0.1.0`（自动补 `v`）都可以；装不上同样会降一个 patch 版本重试一次                                                                                                          |
| 裸 `docker build`（不经过 CI） | `ASUKA_VERSION` 是 `latest` 时 `install-tool` 直接放弃（只认具体 tag），由 `go install` 自己解析                                                                                                     |

为什么要先在 CI 里解析成具体版本：buildx 的层缓存按 build-arg 的**值**算缓存键。每天都传字符串 `latest`，缓存键永远不变，asuka 安装那层会一直命中第一次的产物，asuka 再也不升级。解析成具体 tag（如 `v0.1.0`）之后，上游没发新版就全命中，发新版才重建那一层。

预发布基座（`RESOLVE_PRE=yes`）时，脚本改用 `-versions` + `pick_highest` 按 semver 取最高：同一 base 下正式版优先于 rc/beta/alpha，只有更高 base 的 rc 才会胜出，旧 rc 不会顶掉已发布的正式版；正式版基座仍走 `@latest`。

解析失败（GOPROXY 网络问题、拿不到 `latest`）时脚本会 `警告` 并回退到 `ASUKA_FALLBACK_VERSION`（`v0.1.0`），保证本次构建仍然能产出可用镜像。

**装不上就自动降一个 patch 版本**：脚本在构建前会先「探针」一次，只读候选版本 release 的 `SHA256SUMS`（2.5KB），确认 `asuka-linux-x64.tar.gz` 与 `asuka-linux-arm64.tar.gz` 都在——不下载、不编译，不占 Runner 的 CPU / 内存。两个架构一起判定，所以 amd64 与 arm64 两条流水线拿到的是**同一个**结论，不会出现「amd64 降级、arm64 不降级」导致同一个多架构 tag 里两个架构 CLI 版本不同。老版本（如 `v0.1.x`）没发资产时探针退回旧路径：在 `golang` 容器里按 `linux/amd64` 真的 `go install` 一次（纯 Go 交叉编译，不需要 QEMU），失败会打印 `docker run` 退出码（`137` = 被 OOM / 资源限制杀掉）。探针失败时脚本自动把版本降一格重试一次（`v1.2.3` → `v1.2.2`），**只降一次**：`v1.2.2` 再装不上就直接报错退出，不会继续往下降。merge 阶段不再重复探针，合并后以镜像里实际装上的版本写元数据、做冒烟断言。

降级只减 patch、不跨 minor：`v1.2.0` 没有可回退的 `v1.1.x`，此时直接报错，请手动指定版本。

> 历史案例：上游 `v0.1.1`（2026-11-14 发布）起新增 `internal/devtunnel`，其 `listen_unix.go` 引用了 `syscall.SO_REUSEPORT`——这个常量在 Go 的 `syscall` 包里**没有为 linux/amd64 定义**（arm64 有），所以 `go install` 在 linux/amd64 上直接编译失败（`undefined: syscall.SO_REUSEPORT`），arm64 却能通过。探针把它降回 `v0.1.0`，且因为探针固定按 amd64 编译，arm64 也会一起钉在 `v0.1.0`，两个架构不会各装一个版本；上游 main 分支已改用 `golang.org/x/sys/unix`。从 `0.3.x` 起上游为每个 release 上传预编译二进制，日常路径不再现场编译，这类编译问题不会再阻塞流水线。

**解析到的版本会写进元数据 `asuka_version`，但不占标签**——标签里的版本是 Go 版本，与基座同名标签一一对应。

> asuka 是 pre-1.0 的实验项目，上游 API 可能频繁变化。它有 `asuka version` 子命令，但**源码编译出来只会打印 `dev`**（没有 `-ldflags -X main.version`），只有官方预编译二进制才带真实版本；所以冒烟统一用 `asuka --help`（打印 usage、退出码 0）验证可运行，版本读 `go version -m` 的 buildinfo（官方二进制可能是 `v0.3.3+dirty`，比较前去掉 `+` 后缀）。

## 快速使用

```bash
# 验证 CLI 能跑（源码编译出来 asuka version 只会打印 dev，所以用 --help）
docker run --rm ghcr.io/dtapps/golang/asuka:latest asuka --help

# 从模块信息读实际装上的 asuka 版本（官方二进制可能是 v0.3.3+dirty）
docker run --rm ghcr.io/dtapps/golang/asuka:latest sh -c 'go version -m "$(command -v asuka)" | grep "^[[:space:]]*mod"'

# 在容器里编译一个 asuka Linux 桌面应用
docker run --rm -v "$PWD":/src -w /src ghcr.io/dtapps/golang/asuka:latest asuka build -p linux

# 没有显示器时用镜像自带的 Xvfb 跑开发模式
docker run --rm -v "$PWD":/src -w /src ghcr.io/dtapps/golang/asuka:latest xvfb-run -a asuka dev -p linux
```

作为 CI 的基础镜像：

```dockerfile
FROM ghcr.io/dtapps/golang/asuka:latest
# 已含 GTK4 / libadwaita 开发包、无头运行库与 asuka CLI
```

用 `latest` / `<major.minor>` 时拿到的是当天构建；要固定产物就把元数据里的 `asuka_digest` 拿来用：

```bash
docker pull ghcr.io/dtapps/golang/asuka@sha256:<asuka_digest>
```

## 地址与标签

与基座同一套契约（`<go 版本>` / `<major.minor>` / `latest` / `<minor>-rc` / `<minor>-beta` / `<go 版本>-linux-{amd64,arm64}`），对应通道标签（正式版 `<major.minor>` / `latest`，预发布 `<minor>-rc` / `<minor>-beta`）只在基座对应标签已指向同一 digest 时提升；完整契约见 [../common/tags.md](../common/tags.md)。asuka 的 CLI 版本**不占标签**：要复现某一份产物用元数据里的 `asuka_digest`，要回到某个版本请手动触发并填 `asuka_version`。

## 冒烟断言

- `go version` 与基座一致；`go` / `node` / `pnpm` / `tar` / `gzip` / `pkg-config` 等继承项都在
- `pkg-config --exists gtk4` 与 `pkg-config --exists libadwaita-1` 都成立
- `asuka` 可执行（`/usr/local/bin/asuka` 或回退的 `/go/bin/asuka`），`asuka --help` 能打出 usage（退出码 0）
- `go version -m "$(command -v asuka)"` 里的 `github.com/egoist/asuka` 模块版本（去掉 `+dirty` 之类的后缀）等于本次目标版本（回退 `latest` 时只验证可执行）
- 基座里不该出现的其它变体 CLI 依旧不存在

任何一步失败都会停在原地：`latest` / `<major.minor>` 不动。事件矩阵与调度见 [../common/ci.md](../common/ci.md)。

## 元数据

CNB 侧写 `.cnb/annotation-asuka.json`，GitHub 侧写 `.github/annotation-asuka.json`（都不入库）。`asuka_*` 键的含义、徽章地址与 `unknown` 排查见 [../common/metadata.md](../common/metadata.md)。
