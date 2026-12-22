# 构建

## 本地构建

### golang 镜像

```bash
# 默认基座 golang:1-trixie（CI 空 version 时还探测 RC 通道；工具默认 latest）
docker build -f .github/docker/Dockerfile.golang -t golang:local .

# 钉住某个 Go 版本
docker build -f .github/docker/Dockerfile.golang \
  --build-arg GO_VERSION=1.27.3 \
  -t golang:local .

# 国内网络：用 CNB 侧，GitHub Release 与 nodejs.org 走 DaoCloud
docker build -f .cnb/docker/Dockerfile.golang \
  --build-arg GITHUB_MIRROR=https://files.m.daocloud.io \
  --build-arg NODE_MIRROR=https://files.m.daocloud.io \
  -t golang:local .
```

### fnpack 镜像

fnpack 镜像要继承上一步的工具链，`GOLANG_IMAGE` 必须指向刚构建的 golang 镜像：

```bash
docker build -f .github/docker/Dockerfile.fnpack \
  --build-arg GOLANG_IMAGE=golang:local \
  -t golang-fnpack:local .
```

不传 `GOLANG_IMAGE` 时默认 `golang:1-trixie`，只会得到「上游基座 + fnpack」，没有本仓库预装的工具链。

### fyne 镜像

fyne 镜像同样继承上一步的工具链，`GOLANG_IMAGE` 必须指向刚构建的 golang 镜像：

```bash
docker build -f .github/docker/Dockerfile.fyne \
  --build-arg GOLANG_IMAGE=golang:local \
  -t golang-fyne:local .
```

不传 `GOLANG_IMAGE` 时默认 `golang:1-trixie`，只会得到「上游基座 + OpenGL/X11/Wayland 开发包 + fyne」，没有本仓库预装的工具链。

### mygo 镜像

mygo 镜像同样继承上一步的工具链，`GOLANG_IMAGE` 必须指向刚构建的 golang 镜像：

```bash
docker build -f .github/docker/Dockerfile.mygo \
  --build-arg GOLANG_IMAGE=golang:local \
  -t golang-mygo:local .
```

不传 `GOLANG_IMAGE` 时默认 `golang:1-trixie`，只会得到「上游基座 + GTK3/WebKitGTK 4.1 开发包 + 无头运行库 + mygo + bun」，没有本仓库预装的工具链。`MYGO_VERSION` / `BUN_VERSION` 同样默认 `latest`，需要钉版本时用 `--build-arg` 传入（如 `MYGO_VERSION=v0.8.1`、`BUN_VERSION=1.4.4`）。

### gio 镜像

gio 镜像同样继承上一步的工具链，`GOLANG_IMAGE` 必须指向刚构建的 golang 镜像：

```bash
docker build -f .github/docker/Dockerfile.gio \
  --build-arg GOLANG_IMAGE=golang:local \
  -t golang-gio:local .
```

不传 `GOLANG_IMAGE` 时默认 `golang:1-trixie`，只会得到「上游基座 + EGL/GLES、X11、Wayland、Vulkan 开发包 + 无头运行库 + gogio」，没有本仓库预装的工具链。`GIO_VERSION` 同样默认 `latest`，需要钉版本时用 `--build-arg` 传入（如 `GIO_VERSION=v0.10.3`）。

> 变体名叫 gio，CLI 却叫 `gogio`（模块 `gioui.org/cmd`），镜像里没有 `gio` 二进制。`gogio` 是打包工具（android / ios / tvos / js / windows / macos），没有 linux 目标，也没有 `version` 子命令；Linux 桌面程序就是普通 `go build` + cgo。这个镜像的重点是把 cgo 需要的 EGL/GLES、X11、Wayland、Vulkan 开发包装齐（Dockerfile 第 1 层用 `pkg-config` 逐个断言 `.pc` 存在）。

### nsgo 镜像

nsgo 镜像同样继承上一步的工具链，`GOLANG_IMAGE` 必须指向刚构建的 golang 镜像：

```bash
docker build -f .github/docker/Dockerfile.nsgo \
  --build-arg GOLANG_IMAGE=golang:local \
  -t golang-nsgo:local .
```

不传 `GOLANG_IMAGE` 时默认 `golang:1-trixie`，只会得到「上游基座 + GTK4/WebKitGTK 6.0/Pango/Cairo/GStreamer 开发包 + 无头运行库 + nsgo」，没有本仓库预装的工具链。`NSGO_VERSION` 同样默认 `latest`；上游没有发 tag，需要钉版本时用 `--build-arg` 传入伪版本（如 `NSGO_VERSION=v0.0.0-20251115000000-abcdef123456`）。

### viva 镜像

viva 镜像同样继承上一步的工具链，`GOLANG_IMAGE` 必须指向刚构建的 golang 镜像：

```bash
docker build -f .github/docker/Dockerfile.viva \
  --build-arg GOLANG_IMAGE=golang:local \
  -t golang-viva:local .
```

不传 `GOLANG_IMAGE` 时默认 `golang:1-trixie`，只会得到「上游基座 + XCB/Vulkan、GTK3/WebKit2GTK 4.1 开发包 + 无头运行库 + viva」，没有本仓库预装的工具链。`VIVA_VERSION` 同样默认 `latest`，需要钉版本时用 `--build-arg` 传入（如 `VIVA_VERSION=v0.6.4`）。

### 快速验证

```bash
docker run --rm golang:local sh -c '
  go version
  node -v
  pnpm -v
  edgeone --version
  wrangler --version
  esa-cli --version
  hugo version
  sqlc version
  golangci-lint version
  upx --version
  nfpm --version
'

docker run --rm golang-fnpack:local sh -c '
  go version
  fnpack --help
'

docker run --rm golang-fyne:local sh -c '
  go version
  pkg-config --exists gl && pkg-config --exists x11 && pkg-config --exists wayland-client
  fyne version
'

docker run --rm golang-mygo:local sh -c '
  go version
  pkg-config --exists gtk+-3.0 && pkg-config --exists webkit2gtk-4.1
  mygo version
  mygo doctor
  bun --version
'

docker run --rm golang-gio:local sh -c '
  go version
  pkg-config --exists egl && pkg-config --exists x11 && pkg-config --exists vulkan
  gcc --version | head -1
  gogio 2>&1 | head -5   # 没有 version 子命令，无参数会打 usage 到 stderr
'

docker run --rm golang-nsgo:local sh -c '
  go version
  pkg-config --exists gtk4 && pkg-config --exists webkitgtk-6.0 && pkg-config --exists gstreamer-video-1.0
  gst-inspect-1.0 avdec_h264 >/dev/null
  nsgo --help 2>&1 | head -5
'

docker run --rm golang-viva:local sh -c '
  go version
  pkg-config --exists xcb && pkg-config --exists vulkan && pkg-config --exists webkit2gtk-4.1
  find /usr/share/vulkan/icd.d -name "*.json" -print -quit
  viva --version
'
```

## 多架构构建

```bash
docker buildx build \
  --platform linux/amd64,linux/arm64 \
  -f .github/docker/Dockerfile.golang \
  -t golang:local-multi \
  --push .   # 多架构只能推 registry 或 --load 单平台
```

arm64 在 amd64 机器上依赖 QEMU/binfmt。本仓库两边都不用 QEMU，各自用原生 Runner 各构建一个架构：

- GitHub：`build` 作业在 `ubuntu-26.04`（amd64）与 `ubuntu-26.04-arm`（arm64）两个原生 Runner 上各构建一个架构（`STAGE=build`，推 `<版本>-linux-<arch>`），`merge` 作业再用 `docker buildx imagetools create` 合并成多架构清单。
- CNB：三条并行 pipeline —— `cnb:arch:amd64` 与 `cnb:arch:arm64:v8` 各自 `STAGE=build` 构建单架构并推 `<版本>-linux-<arch>`，`cnb:arch:amd64` 上的 `STAGE=merge` 用 `cnb:await` 等两个架构完成后，把两个单架构 index 的 `manifests` 拼成多架构 index（Registry API 直接 PUT，CNB 制品库不支持 `imagetools create`）。

## CI 构建流程

十个镜像各由自己的脚本发布：golang 先跑，fnpack / wails3 / wails2 / fyne / mygo / gio / nsgo / viva / asuka 再各自 `FROM` 它。事件矩阵、手动按钮、构建阶段与标签提升的通用规则见 [../common/ci.md](../common/ci.md)；九个变体的冒烟断言写在各自 README。

基础镜像（`.cnb/scripts/build-golang.sh` / `.github/scripts/build-golang.sh`）：

1. 解析 Dockerfile 的 `GO_VERSION` / `DEBIAN_VERSION`，可选被 `version` 输入覆盖。
2. 起一次性容器执行 `go version`，得到最新正式版的实际版本（如 `1.27.5`）。
3. `version` 留空时动态探测 Go RC 通道：`golang:1-trixie` 只跟最新正式版，官方另发 `<下一 minor>-rc-<debian>` 浮动 tag（如 `golang:1.28-rc-trixie` → `go1.28rc1`）。该 tag 存在就从中读取 `go version`（如 `1.28rc1`），把 `GO_VERSION` 切为 `1.28-rc`、`GO_REF` 切为 `golang:1.28-rc-trixie`，随后按预发布规则构建；显式传 `version` 时跳过探测。
4. 读取最终 `golang:<版本>-<代号>` 的 index digest。
5. 再起一次性容器解析工具版本：Go 工具（含 Hugo）走 `go list -m`（模块路径见脚本里的 `GO_TOOL_MODULES`），UPX / Node.js 走各自的上游索引，pnpm 与 edgeone / wrangler / esa-cli 走 npm registry，得到 `v1.31.1` 这种具体版本号。**按来源逐个解析**：某一项失败只跳过它自己（回退 `latest` 并打警告），不会让整段解析崩掉——否则所有工具会一起退化成 `latest`，层缓存键永远不变、工具再也升不上去。解析脚本以 base64 随 `sh -c` 传给容器（不走 `sh -s` 的 stdin）：CNB 上 `docker run -i ... sh -s <<EOF` 可能拿到空 stdin，`sh` 读到空脚本静默退出 0，同样表现为「全部 latest」。解析结果为空时脚本会单独告警。预发布基座（`RESOLVE_PRE=yes`）时，Go 工具走 `go list -m -versions` + `pick_highest`、Node 走 `index.json` 第一条（含预发布）、npm 走 `dist-tags` + `pick_highest_npm`：同一 base 下正式版优先于 rc/beta/alpha，只有更高 base 的 rc 才会胜出，旧 rc 不会顶掉已发布的正式版。
6. `STAGE=build` 构建并推送单架构 `<go 版本>-linux-<arch>`，工具版本以 `--build-arg` 传入（CNB 与 GitHub 都是原生 amd64 / arm64 各构建一个架构）。
7. `STAGE=merge` 合并成多架构 `<go 版本>`（CNB 走 Registry API PUT index，GitHub 走 `imagetools create`）。
8. amd64 冒烟（工具链齐全、版本命令可执行、fnpack 不存在；顺带用 `dpkg-query` 取 `wixl` 版本带回来）。
9. 校验 OCI `version` 标签。
10. 正式版提升 `<major.minor>` 与 `latest`；预发布（如 `1.28rc1`）只滚 `<minor>-rc` / `<minor>-beta` 通道标签（如 `1.28-rc`），不提升 `<major.minor>` / `latest`。
11. 写 golang 元数据：`tools` 一行汇总各工具版本，另外每个工具再落一个扁平 key（`golangci_lint_version` 等），apt 装的系统包版本汇总成 `apt_versions`（清单取自 Dockerfile、版本取自镜像内 `dpkg`）。工具版本取**镜像里实际装上的**（冒烟容器里 `go version -m` / `node -v` 等），不是解析出的目标版本，见 [../common/metadata.md](../common/metadata.md#每个工具的版本)。

> `<版本>-linux-{amd64,arm64}` 由两条 build 流水线各自直接推送，merge 阶段不再派生。

变体镜像（`.cnb/scripts/build-<变体>.sh` / `.github/scripts/build-<变体>.sh`，以 fnpack 为例，其余九个同构）：

1. 从同一份 Dockerfile.golang 解析 `GO_VERSION` / `DEBIAN_VERSION`，并用与基础镜像相同的 RC 通道探测逻辑得到同一个 `<go 版本>` 标签（两侧解析的是同一个上游浮动引用 `golang:1-trixie` 或 `golang:<下一 minor>-rc-trixie`；若上游恰好在两条流水线之间发了新版，变体会因找不到对应标签而安全失败，次日自动对齐）。
2. 确定 `<变体>_VERSION`：输入优先；留空时逐个解析上游最新版本（来源见 [../common/ci.md](../common/ci.md) 的按钮表与各 README 的「版本策略」，预发布基座启用 `RESOLVE_PRE=yes` 的 semver 取最高），解析不到才回退 `latest`。
3. 等 `golang:<go 版本>` 在 registry 出现，并读取它的 index digest。
4. 两条原生 build pipeline 各构建并推送 `golang/<变体>:<go 版本>-linux-<arch>`（`GOLANG_IMAGE` 指向基础镜像标签，`<变体>_VERSION` 以 `--build-arg` 传入）。
5. merge 把两个单架构 index 合并成多架构 `golang/<变体>:<go 版本>`。
6. amd64 冒烟（断言见该变体 README 的「冒烟断言」）。
7. 校验 OCI `version` 标签。
8. 只有基础镜像的对应通道标签（正式版为 `<major.minor>` / `latest`，预发布为 `<minor>-rc` / `<minor>-beta`）也指向本次版本时，才提升该变体的对应标签。
9. 写该变体元数据（含 `<变体>_version`）。

单个变体怎么解析版本、冒烟断言哪些库，见对应 README：fnpack 见 [../fnpack/README.md](../fnpack/README.md)，其余见 [../wails3/README.md](../wails3/README.md) / [../wails2/README.md](../wails2/README.md) / [../fyne/README.md](../fyne/README.md) / [../mygo/README.md](../mygo/README.md) / [../gio/README.md](../gio/README.md) / [../nsgo/README.md](../nsgo/README.md) / [../viva/README.md](../viva/README.md) / [../asuka/README.md](../asuka/README.md)。

### 冒烟断言

golang 镜像：

- `go version` 与解析出的版本一致
- 以下命令都存在：`go node npm pnpm git curl make jq tar gzip zip unzip pkg-config openssl sha256sum shasum upx nfpm goreleaser sqlc ent entc golangci-lint govulncheck shfmt dockerfmt yamlfmt gojq sql-formatter gotestsum markdownfmt jsonfmt gocover-cobertura gcov2lcov task gh cnb wixl edgeone wrangler esa-cli hugo`
- `date +%z` 为 `+0800`（`TZ=Asia/Shanghai` 生效、`tzdata` 到位）
- 运行时 git 放开（GitHub / CNB 两侧镜像，默认关）：容器带 `CI=true` + 平台变量（`GITHUB_ACTIONS=true` / `CNB=true`）+ 显式开关 `GIT_SHIM_SAFE_DIRECTORY=true` 时调用一次 `git` 后系统级 `safe.directory` 含 `*`；缺开关或都不带时不含（`git` 是指向包装脚本的 `/usr/local/bin/git`；第一次放开还会在 stderr 打一行 `git-shim: 已登记 safe.directory …`，可直接在日志里确认）
- 以下工具的版本命令能实际执行（`--version` / `version` / `-v` 任一成功，防 latest 升级装进坏二进制；`openssl` 走 `version` 兜底）：`node npm pnpm openssl sha256sum shasum upx nfpm goreleaser sqlc golangci-lint gojq shfmt gotestsum task gh cnb wixl edgeone wrangler esa-cli hugo`
- `fnpack` **不存在**

### 缓存

两侧都启用 **buildx 层缓存**，`mode=min`，且都按架构分开写：CNB 写到 `<镜像>:buildcache-amd64` / `buildcache-arm64`，GitHub 的 `build` 作业同样写到 `<镜像>:buildcache-<arch>`。单阶段构建，每一层都在最终镜像里，min 已覆盖整条链，而且不会产生没人引用的孤儿 blob。

工作方式：

1. 构建前先把 `latest` 解析成具体版本号（见上面第 4 步）。
2. 版本没变 → 所有层命中：apt、Node、`go install` 整段跳过，只剩拉基座、冒烟、推 manifest。
3. 某个工具发版 → 只有它所在的那一层重建（Go 工具按 5 组分层）。
4. 基座（`golang:1-trixie` 或探测到的 RC 通道）的 digest 变了 → apt 之后的层全部重建，和改造前一样。

`CACHE=off` 可关闭缓存并加 `--no-cache` 强制全量重建：

```bash
CACHE=off source .cnb/scripts/build-golang.sh
```

如果 registry 不接受 buildx 的缓存清单（未知 media type / 权限），缓存导出会在镜像推完之后报错；脚本会自动去掉缓存重试一次，所以最坏情况只是慢，不会失败。

> 冒烟测试跑在 `docker run` 的新容器里，不受缓存影响：缓存命中不会跳过冒烟，装坏的二进制仍然会被拦下。

## 手动触发

按钮、事件名、权限与输入见 [../common/ci.md](../common/ci.md)（CNB 侧是 `.cnb/web_trigger.yml`，GitHub 侧是各 workflow 的 `workflow_dispatch`）。`version` 留空表示动态跟随最新 Go：先解析 `golang:1-trixie` 的最新正式版，再探测官方 RC 通道 `golang:<下一 minor>-rc-trixie`，存在就切到 RC 构建并只滚 `<minor>-rc` 通道标签；填 `1.27` 跟随该 minor 的最新补丁，填 `1.27.3` 精确到补丁版本，填 `1.28rc1` / `1.28beta2` 钉住预发布版本（跳过 RC 探测）。标签里的版本始终是解析后的实际版本。
