# Dockerfile 解析

两个平台各有一份实现，安装步骤与工具版本一致（GitHub / CNB 两侧各装一层 git 包装脚本，显式打开 `GIT_SHIM_SAFE_DIRECTORY=true` 并处于对应平台 CI 容器时自动放开 `safe.directory`，见第 1 节第 6 条）；镜像源按平台不同（GitHub 用默认/直连，CNB 用腾讯云与 DaoCloud，并额外给 Go module 配了多源回退），这是两份文件的主要差异：

| 镜像 | CNB 侧 | GitHub 侧 |
|------|--------|-----------|

## 1. golang 镜像

### 基座与元数据

```dockerfile
ARG GO_VERSION=1
ARG DEBIAN_VERSION=trixie
FROM golang:${GO_VERSION}-${DEBIAN_VERSION}
```

`GO_VERSION` 默认 `1`，即 `golang:1-trixie` 浮动标签，每次构建自动跟随最新稳定 Go（跨 minor 与大版本）；CI 在 `version` 留空时还会探测官方 RC 浮动通道（如 `golang:1.28-rc-trixie`），存在则切到该通道。需要钉版本时填 `1.27` / `1.27.3` / `1.28rc1` / `1.28beta2`。实际 Go 版本由构建脚本解析后写进镜像标签。

构建阶段重新声明的 ARG：

| ARG              | 来源                  | 用途                                            |
|------------------|-----------------------|-------------------------------------------------|
| `GO_VERSION`     | 构建脚本 / 默认值     | 基座 Go 版本（默认 `1` = 浮动标签自动跟随最新） |
| `DEBIAN_VERSION` | 默认值                | 基座 Debian 代号（`trixie`）                    |
| `IMAGE_VERSION`  | 脚本                  | OCI `version`，等于解析出的 Go 版本             |
| `VCS_REF`        | 脚本                  | OCI `revision`                                  |
| `BUILD_DATE`     | 脚本                  | OCI `created`，取最后一次提交时间               |
| `BASE_DIGEST`    | 脚本                  | 上游 `golang:<版本>-<代号>` 的 digest           |
| `IMAGE_SOURCE`   | 脚本                  | OCI `source` / `url`                            |
| `GITHUB_MIRROR`  | CNB 脚本（仅 CNB 侧） | GitHub Release 下载前缀（含 releases.atom）     |
| `NODE_MIRROR`    | CNB 脚本（仅 CNB 侧） | nodejs.org 下载前缀                             |

### 镜像源开关

只有 CNB 侧声明 `GITHUB_MIRROR` / `NODE_MIRROR`，GitHub 侧都没有这两个参数；为空时直连官方站，非空时按「代理站 + 域名」拼下载地址：

```sh
if [ -n "${GITHUB_MIRROR}" ]; then
  GH="${GITHUB_MIRROR%/}/github.com"
else
  GH="https://github.com"
fi
if [ -n "${NODE_MIRROR}" ]; then NODE_BASE="${NODE_MIRROR%/}/nodejs.org/dist"; else NODE_BASE="https://nodejs.org/dist"; fi
```

- GitHub 侧：没有这两个参数，固定直连 `https://github.com` 与 `https://nodejs.org/dist`。
- CNB 侧：传 `https://files.m.daocloud.io`，实际下载走 `https://files.m.daocloud.io/github.com/...` 与 `https://files.m.daocloud.io/nodejs.org/...`（UPX 取版本用的 `releases.atom` 也在 `github.com` 路径下，同样被镜像）。

### 安装顺序

1. **环境变量**：Go 侧 CNB 的 `GOPROXY` 为 `https://mirrors.cloud.tencent.com/go/|https://goproxy.cn|https://goproxy.io|direct`（`|` 分隔，5xx / 超时也会回退下一源，完整说明见 [../common/mirrors.md](../common/mirrors.md)）、GitHub 不设置（用默认代理）；`GOPATH=/go`，`PATH` 加入 `/go/bin`。另有 `TZ=Asia/Shanghai`、`LANG=C.UTF-8`、`LC_ALL=C.UTF-8`：容器内统一北京时间与 UTF-8，构建日志、`go build` 产物里的时间戳才对得上。CNB CLI 另设 `CNB_API_ENDPOINT=https://api.cnb.cool`（公有云端点，私有化部署在运行时覆盖；镜像里不放任何凭证）。
2. **基础包**：wget、xz-utils（`tar -Jf` 解压 UPX / Node 的 `.tar.xz`）、zstd（`tar --zstd` 处理 `.tar.zst`，当前无调用，先预留）、ca-certificates、openssl（`openssl` 命令，证书与哈希）、curl、gnupg、git、make、build-essential / libc6-dev（显式钉住 gcc / g++ / make / libc6-dev 这套 cgo 工具链，不依赖上游 golang 镜像的内部实现；libc6-dev 与元包重复，显式声明、apt 幂等）、jq（jq 同时用于版本解析）、tar、coreutils（`sha256sum`）、gzip、zip、unzip、pkg-config（打包/解压/cgo）、dpkg-dev（`dpkg-buildpackage` / `dpkg-architecture` 等从源码构建 `.deb` 的工具，nfpm 不需要，先预留）、fakeroot / desktop-file-utils（`debuild` / `dpkg-buildpackage -rfakeroot` 与 `.desktop` 校验注册，先预留）、file / patchelf / chrpath / lintian / rpm（打包工具：ELF 修正、rpath 调整、`.deb` 规范检查与 RPM 打包）、libdigest-sha-perl（`shasum`），以及 **tzdata**——配合上面的 `TZ`：装完 `ln -snf /usr/share/zoneinfo/$TZ /etc/localtime`、写 `/etc/timezone`，再 `date` 打一行日志确认（构建日志里应看到 `CST`）。同一层还装 **wixl / wixl-data**（msitools）：在 Linux 上直接编译 Windows MSI 安装包，不必依赖 Windows 端的 WiX；装完 `wixl --version` 打一行日志确认。包清单统一放在 `apt_packages` 变量里，装完再 `dpkg-query -W ${apt_packages}` 打印每个 deb 的实际版本（输出「包名<TAB>版本」）——各变体镜像的 apt 安装块同理，日志里就能直接核对版本，不用进容器查。
3. **UPX**：`UPX_VERSION=latest` 时从 `releases.atom` 取第一个稳定 tag（grep 锚定 href 行尾引号，天然跳过 `-beta` / `-rc` 预发布；不走 api.github.com，免认证且无限速），再按 `uname -m` 选 amd64/arm64 下载 tar.xz，装到 `/usr/local/bin/upx`。
4. **Node.js**：`NODE_VERSION=latest` 时从 `dist/index.json` 取第一个非预发布版本（过滤 `-alpha` / `-rc`），下载官方 tar.xz 解压到 `/usr/local`；GitHub 侧不配置 registry（npm / pnpm 用官方默认 `registry.npmjs.org`），CNB 侧才用腾讯云；两侧都设 `pnpm config set ignore-scripts false`。另外单独一层用 npm 全局安装三个网站部署 CLI（`edgeone` / `wrangler` / `esa-cli`，版本变量 `EDGEONE_VERSION` / `WRANGLER_VERSION` / `ESA_CLI_VERSION`）：三者都是 npm 包、没有独立二进制，用这一步配好的 registry 安装；这一层放在 Go 工具链之后，某个 CLI 发版就只重建它自己，不会连带重跑前面的 `go install`。部署 CLI 之后还有一层装 Hugo（`HUGO_VERSION`）：官方 Release 提供 `hugo_extended_<version>_linux-{amd64,arm64}.tar.gz`，优先走 `install-tool` 下载二进制，失败回退 `go install github.com/gohugoio/hugo@<version>`；`go install` 兜底让 `dockerfile_tool_vars` 自动把 `HUGO_VERSION` 纳入解析与层缓存。
5. **Go 工具链（含 nfpm）**：按职责分成 8 层（打包与代码生成 nfpm+sqlc / 实体生成 ent+entc / 质量与安全 golangci-lint+govulncheck / 格式化与数据处理 shfmt+dockerfmt+yamlfmt+gojq+markdownfmt+sql-formatter+jsonfmt / 测试与覆盖率报告 gotestsum+gocover-cobertura+gcov2lcov / 任务编排 task / 平台 CLI gh / 平台 CLI cnb）。**有官方二进制的先下载二进制**（`install-tool`），失败才回退 `go install -v`（见下一节）；`gh` 同样先走 `install-tool`，`cnb` 走 npm 包 `@cnbcool/cnb-cli`，用镜像里的 Node 运行（见下一节）。每层都挂 BuildKit 缓存目录：
   - `--mount=type=cache,target=/go/pkg/mod`：模块缓存
   - `--mount=type=cache,target=/root/.cache/go-build`：编译缓存

   缓存挂载不进镜像层，所以不再需要「同一层内 `rm -rf /go/pkg/mod`」那种清理；拆层是为了让某个工具发版时只重建它自己那一层。`-v` 只是让日志可读，不影响产物；`build-golang.sh` 的 `dockerfile_tool_vars` 用 `grep -o 'go install[^@;]*@${VAR}'` 提取版本变量，所以这里在 `go install` 与包路径之间再加别的 flag 也不会漏检。
6. **容器内 git 可按需放开（两侧各有包装）**：工作区以 bind mount 挂进容器，属主与容器内进程的用户不一致，而容器内进程是 root，git 会以 dubious ownership 拒绝操作。判断只能放在运行时，而且不能挂镜像 ENTRYPOINT：Actions 的 job 容器会被 runner 强制 `--entrypoint tail`，本仓库 action 的 `docker run` 也用 `--entrypoint` 覆盖 shell，CNB 平台与调用方式是否覆盖 ENTRYPOINT 也不可控。所以两侧各装一层 `/usr/local/bin/git` 包装（`.github/docker/git-shim.sh`、`.cnb/docker/git-shim.sh`）：**默认关**，调用 git 时要同时满足 `CI=true`、平台变量（`GITHUB_ACTIONS=true` / `CNB=true`）和显式开关 `GIT_SHIM_SAFE_DIRECTORY=true` 才 `git config --system --replace-all safe.directory '*'`（非 root 回退 `--global`），随后透传给 `/usr/bin/git`；缺任何一项都只透传、git 行为不变。平台变量由对应 CI 容器自动带上；开关需要显式传——本仓库 action 的 `docker run` 已自动带 `-e GIT_SHIM_SAFE_DIRECTORY=true`，直接 `docker run` 镜像的用户要自己加。冒烟两种环境都验：三变量齐全 → 有 `*`，都不给 → 没有，`CI` + 平台变量但没开关 → 没有。登记结果会向 stderr 打一行 `git-shim: 已登记 safe.directory '*'（system|global）…`，每容器只打一次（`/tmp` 标记文件），日志里能直接看出有没有生效；两处都写不进去时每次调用都打失败行。
7. **清理**：保留 `wget` / `xz-utils` 等基础工具，不做 purge；末尾一层统一 `apt-get autoremove` / `apt-get clean`，并清掉 `/var/lib/apt/lists/*`、`/tmp`、`/root/.npm`。
8. **OCI 元数据标签**：放在文件最后。`BUILD_DATE` / `VCS_REF` / `IMAGE_VERSION` 每次都变，放前面会让 apt、Node、`go install` 这些层的缓存键跟着每次提交一起变。

> 所有 `echo` 都带 `[${TARGETPLATFORM:-unknown}]` 前缀（BuildKit 自动提供的目标平台，需要在 stage 里 `ARG TARGETPLATFORM` 声明才能进 `RUN` 的环境）：amd64 / arm64 是两条原生流水线各自构建，同一个 `RUN` 在两个架构的日志里各出现一次，前缀能直接看出当前是哪一架构。用旧版非 BuildKit 的 `docker build` 时显示 `unknown`。

> CNB 侧会在安装基础包之前把 APT 源换成 `mirrors.cloud.tencent.com`；GitHub 侧不换源。

> 清理必须与安装同层：跨层 `rm` 只会产生 whiteout，旧层数据仍会随镜像分发；末尾那一层只是对各安装层已清过的缓存再兜一次底，不承担卸载。

### 按类别补齐的系统包

各镜像在核心开发包之外，还按下表统一补齐了打包、无头测试、运行期与桌面集成相关系统包（两侧 `Dockerfile.*` 的 `apt_packages` 清单一致；`gio` 的无头测试包原本已具备，不重复添加）：

| 类别            | 包名                                                                 | 适用镜像                            |
|-----------------|----------------------------------------------------------------------|-------------------------------------|
| 打包工具        | `file` `patchelf` `chrpath` `lintian` `rpm`                          | Golang 基础                         |
| 哈希校验        | `openssl` `coreutils`（`sha256sum`）`libdigest-sha-perl`（`shasum`） | Golang 基础                         |
| Windows 安装包  | `nsis`（`makensis`）                                                 | Wails3                              |
| 桌面设置 Schema | `gsettings-desktop-schemas`                                          | Wails3                              |
| CI 无头测试     | `xvfb` `xauth` `dbus-x11`                                            | Fyne / Gio / Mygo / Wails2 / Wails3 |
| GL 运行时       | `libgl1` `libgl1-mesa-dri` `libglx-mesa0` `libegl-mesa0`             | Fyne / Mygo / Wails2 / Wails3       |
| WebKit TLS      | `libnss3` `libnspr4` `glib-networking`                               | Mygo / Wails2 / Wails3              |
| 图标 / 图片     | `librsvg2-common` `libgdk-pixbuf-2.0-dev` `adwaita-icon-theme`       | Mygo / Wails2 / Wails3              |
| 字体            | `fonts-dejavu-core`                                                  | Fyne / Mygo / Wails2 / Wails3       |
| 系统功能        | `libsecret-1-dev` `libnotify-dev` `libdbus-1-dev`                    | Mygo / Wails2 / Wails3              |
| 文字渲染        | `libharfbuzz-dev` `libpango1.0-dev`                                  | Mygo / Wails2 / Wails3              |

### 二进制优先，go install 兜底

`go install` 每次都要编译，慢且吃 CPU。有官方 Release 二进制的工具改成**先下载**，拿不到再回退编译：

```dockerfile
COPY --chmod=0755 .cnb/docker/install-tool.sh /usr/local/bin/install-tool
...
    install-tool nfpm "${NFPM_VERSION}" \
    || go install -v github.com/goreleaser/nfpm/v2/cmd/nfpm@${NFPM_VERSION};
```

`install-tool` 的行为：

- 只认具体版本号：传 `latest`（解析失败时的兜底）直接返回非 0，交给 `go install @latest` 自己解析；
- 按 `uname -m` 选 amd64 / arm64；个别仓库把 amd64 写成 `x64`（asuka），表里另用 `cpu` 变量；
- 下载顺序 **DaoCloud 镜像（`GITHUB_MIRROR`）→ `https://github.com`**，任一次成功即停；两次都失败才返回非 0。GitHub 侧没有 `GITHUB_MIRROR`，直接走官方源；
- 解包支持两种形态：`tar.gz`（含嵌套目录，如 golangci-lint 的 `golangci-lint-2.x-linux-amd64/`）和裸二进制（shfmt）；解压后按工具名在目录树里找可执行文件；
- 装到 `/usr/local/bin`，`go install` 装到 `/go/bin`，两者都在 `PATH` 里，冒烟断言不用改。

各仓库资产命名互不相同，`install-tool.sh` 里按工具列了一张表（升级版本不用改它，新增工具要加一行）：

| 工具          | 仓库                      | 资产名（`<ver>` 不含前缀 v）                        |
|---------------|---------------------------|-----------------------------------------------------|
| nfpm          | goreleaser/nfpm           | `nfpm_<ver>_Linux_{arm64,x86_64}.tar.gz`            |
| sqlc          | sqlc-dev/sqlc             | `sqlc_<ver>_linux_{arm64,amd64}.tar.gz`             |
| golangci-lint | golangci/golangci-lint    | `golangci-lint-<ver>-linux-{arm64,amd64}.tar.gz`    |
| shfmt         | mvdan/sh                  | `shfmt_v<ver>_linux_{arm64,amd64}`（裸二进制）      |
| dockerfmt     | reteps/dockerfmt          | `dockerfmt-v<ver>-linux-{arm64,amd64}.tar.gz`       |
| yamlfmt       | google/yamlfmt            | `yamlfmt_<ver>_Linux_{arm64,x86_64}.tar.gz`         |
| gojq          | itchyny/gojq              | `gojq_v<ver>_linux_{arm64,amd64}.tar.gz`            |
| sql-formatter | wasilibs/go-sql-formatter | `sql-formatter_<ver>_linux_{arm64,amd64}.tar.gz`    |
| gotestsum     | gotestyourself/gotestsum  | `gotestsum_<ver>_linux_{arm64,amd64}.tar.gz`        |
| gcov2lcov     | jandelgado/gcov2lcov      | `gcov2lcov_<ver>_linux_{arm64,amd64}.tar.gz`        |
| task          | go-task/task              | `task_linux_{arm64,amd64}.tar.gz`（文件名不带版本） |
| gh            | cli/cli                   | `gh_<ver>_linux_{arm64,amd64}.tar.gz`               |
| asuka         | egoist/asuka              | `asuka-linux-{x64,arm64}.tar.gz`（amd64 叫 `x64`）  |
| nsgo          | nsgo-dev/nsgo             | `nsgo_<ver>_linux_{arm64,amd64}.tar.gz`             |
| viva          | vivaui/viva               | `viva_v<ver>_linux_{arm64,amd64}.tar.gz`            |

`cnb` 不走 `install-tool`，也不用 cnb.cool Releases 的独立二进制：那个二进制是 Bun 单文件可执行（约 100MB），在受限 seccomp / 无 io_uring 的构建沙箱里会启动即 `SIGABRT`（exit 134）。改为安装官方 npm 包 `@cnbcool/cnb-cli`——它的 `dist` 是 `bun --target node` 的产物，跑在镜像已有的 Node 上，不依赖 Bun 运行时。Dockerfile 里单独一层，`latest` 直接用 npm 的 `@latest`；钉版本时用 `@<x.y.z>`（与 Releases 版本号一致、不带 `v`），该版本在 npm 上不存在时回退 `@latest`。

没有官方二进制、只能 `go install` 的（2026-12-06 复核：`wailsapp/wails` 的 v2.17.1 / v3.1.0、`fyne-io/tools` 的 v1.7.5、`egoist/mygo` 的 v0.11.1 资产列表都是空的，`gioui/gio` 没有 release）：`ent` / `entc`、`govulncheck`、`markdownfmt`、`jsonfmt`、`gocover-cobertura`，以及变体镜像里的 `wails`（wailsapp/wails v2）、`wails3`（v3）、`fyne`（fyne-io/tools）、`gogio`（gioui/gio）、`mygo`（egoist/mygo）。

两份 `install-tool.sh`（`.cnb/`、`.github/` 各一份）内容必须一致，由 `make format-shell` / `make lint-shell` 一并检查。

### 版本变量

所有工具 `ARG` 默认 `latest`，但 **CI 不会把 `latest` 传进来**：两份 `build-golang.sh` 会先在基础镜像里把 `latest` 解析成具体版本号（如 `v1.31.1`），再以 `--build-arg` 传入。

原因是层缓存按 build-arg 的「值」算缓存键：每天都传字符串 `latest`，缓存键永远不变，层会一直命中第一次构建的产物，工具就再也不会升级。解析后传具体版本号，才能做到「没发新版全命中、发新版只重建那一层」。

`latest` 默认值只用于不经过 CI 的裸 `docker build`，此时由 Dockerfile 在构建时自行解析（行为和以前一致，只是没有缓存收益）。出现问题时用 `--build-arg`（或改默认值）钉回具体版本：

CI 解析时还受 `RESOLVE_PRE` 影响：正式版基座（`RESOLVE_PRE=no`）只用下表渠道取稳定版；预发布基座（`RESOLVE_PRE=yes`）时 Go 工具走 `go list -m -versions` + `pick_highest`、Node 走 `dist/index.json` 第一条（含预发布）、npm 走 `dist-tags` + `pick_highest_npm`，同一 base 下正式版优先于 rc/beta，只有更高 base 的 rc 才胜出。

| ARG                         | 默认值   | 对应工具                  | latest 的解析渠道                                                                        |
|-----------------------------|----------|---------------------------|------------------------------------------------------------------------------------------|
| `UPX_VERSION`               | `latest` | UPX                       | `releases.atom` 第一个稳定 tag                                                           |
| `NODE_VERSION`              | `latest` | Node.js                   | `dist/index.json` 第一个非预发布版本（`RESOLVE_PRE=yes` 时不滤预发布）                   |
| `NFPM_VERSION`              | `latest` | nfpm                      | `go install @latest`（钉版本格式 `vX.Y.Z`）                                              |
| `PNPM_VERSION`              | `latest` | pnpm                      | npm registry 的 `pnpm@latest`（`RESOLVE_PRE=yes` 时走 `dist-tags` + `pick_highest_npm`） |
| `EDGEONE_VERSION`           | `latest` | edgeone（EdgeOne Pages）  | npm registry 的 `edgeone@latest`（同上）                                                 |
| `WRANGLER_VERSION`          | `latest` | wrangler（Cloudflare）    | npm registry 的 `wrangler@latest`（同上）                                                |
| `ESA_CLI_VERSION`           | `latest` | esa-cli（阿里云 ESA）     | npm registry 的 `esa-cli@latest`（同上）                                                 |
| `HUGO_VERSION`              | `latest` | hugo（Hugo，extended）    | `go list -m github.com/gohugoio/hugo@latest`                                             |
| `SQLC_VERSION`              | `latest` | sqlc                      | `go install @latest`                                                                     |
| `ENT_VERSION`               | `latest` | ent / entc                | 同上                                                                                     |
| `GOLANGCI_LINT_VERSION`     | `latest` | golangci-lint             | 同上                                                                                     |
| `GOVULNCHECK_VERSION`       | `latest` | govulncheck               | 同上                                                                                     |
| `SHFMT_VERSION`             | `latest` | shfmt                     | 同上                                                                                     |
| `DOCKERFMT_VERSION`         | `latest` | dockerfmt                 | 同上                                                                                     |
| `YAMLFMT_VERSION`           | `latest` | yamlfmt                   | 同上                                                                                     |
| `GOJQ_VERSION`              | `latest` | gojq                      | 同上                                                                                     |
| `GOSQLFORMATTER_VERSION`    | `latest` | wasilibs/go-sql-formatter | 同上                                                                                     |
| `GOTESTSUM_VERSION`         | `latest` | gotestsum                 | 同上                                                                                     |
| `MARKDOWNFMT_VERSION`       | `latest` | markdownfmt               | 同上                                                                                     |
| `JSONFMT_VERSION`           | `latest` | mitranim/jsonfmt          | 同上                                                                                     |
| `GOCOVER_COBERTURA_VERSION` | `latest` | gocover-cobertura         | `go install @latest`                                                                     |
| `GCOV2LCOV_VERSION`         | `latest` | gcov2lcov                 | `go install @latest`                                                                     |
| `TASK_VERSION`              | `latest` | task（go-task）           | `go install @latest`                                                                     |
| `GH_VERSION`                | `latest` | GitHub CLI（gh）          | `go list -m github.com/cli/cli/v2@latest`                                                |
| `CNB_CLI_VERSION`           | `latest` | CNB CLI（cnb）            | npm registry 的 `@cnbcool/cnb-cli@latest`（版本号不带 `v`）                              |

`go install @latest` 走模块路径解析：各工具的模块路径带 `/v2`、`/v3` 等后缀，latest 不会自动跨 major；major 升级需要改 Dockerfile 里的模块路径。

## 2. fnpack 镜像

fnpack 只有一层安装逻辑（下载二进制 + OCI 标签），不在本文件重复，逐段解析见 [../fnpack/dockerfile.md](../fnpack/dockerfile.md)。要点：`FROM` 由 CI 指向刚推好的 `<registry>/<repo>:<go 版本>`，`FNPACK_VERSION` 控制下载地址里的版本，ARM 产物文件名用 `arm` 而不是 `arm64`。

## 3. 变体镜像

fnpack / wails3 / wails2 / fyne / mygo / gio / nsgo / viva / asuka 九个文件结构相同，只换开发包与 CLI：

```dockerfile
ARG GOLANG_IMAGE=golang:1-trixie
FROM ${GOLANG_IMAGE}
```

- `GOLANG_IMAGE` 由 CI 指向上一步刚推好的 `<registry>/<repo>:<go 版本>`；默认值 `golang:1-trixie` 只用于脱离本仓库的裸构建。
- apt 与 `GOPROXY` 都继承基座：CNB 侧 `Dockerfile.golang` 已配 Go module 多源回退（腾讯 → goproxy.cn → goproxy.io → direct），所以变体文件里都没有 `GITHUB_MIRROR` / `NODE_MIRROR` 开关。
- 系统包装完即断言（`pkg-config --exists` / `ldconfig -p` / `gst-inspect-1.0`），缺包在镜像构建阶段就失败；`-dev` 包既是编译依赖也是运行依赖，必须留在镜像里。
- CLI 用 `go install ...@${<变体>_VERSION}` 装到 `${GOPATH}/bin`（`/go/bin`，已在 `PATH`），`test -x` 做安装验证；`--mount=type=cache` 挂 Go 模块与编译缓存（mygo 另有 npm 缓存）。
- OCI 元数据标签（`BUILD_DATE` / `VCS_REF` / `IMAGE_VERSION`）放在最后：它们每次构建都变，放前面会让 apt 与 `go install` 的缓存键跟着每次提交失效。

各变体的包清单、断言与取舍理由写在各自 README，这里只列版本变量与入口：

| 变体   | 版本变量                                 | 专属文档                                           |
|--------|------------------------------------------|----------------------------------------------------|
| fnpack | `FNPACK_VERSION`                         | [../fnpack/dockerfile.md](../fnpack/dockerfile.md) |
| wails3 | `WAILS3_VERSION` / `WAILS3_WAKE_VERSION` | [../wails3/README.md](../wails3/README.md)         |
| wails2 | `WAILS2_VERSION`                         | [../wails2/README.md](../wails2/README.md)         |
| fyne   | `FYNE_VERSION`                           | [../fyne/README.md](../fyne/README.md)             |
| mygo   | `MYGO_VERSION` / `BUN_VERSION`           | [../mygo/README.md](../mygo/README.md)             |
| gio    | `GIO_VERSION`                            | [../gio/README.md](../gio/README.md)               |
| nsgo   | `NSGO_VERSION`                           | [../nsgo/README.md](../nsgo/README.md)             |
| viva   | `VIVA_VERSION`                           | [../viva/README.md](../viva/README.md)             |
| asuka  | `ASUKA_VERSION`                          | [../asuka/README.md](../asuka/README.md)           |

只在这几个文件里才有的特殊处理：

- **fnpack**：上游 ARM 产物文件名是 `arm` 而不是 `arm64`，`uname -m` 的 `aarch64` 必须映射过去（详见 [../fnpack/dockerfile.md](../fnpack/dockerfile.md)）。
- **wails2**：trixie 已移除 `libwebkit2gtk-4.0-dev`，镜像装 4.1，编译应用时要带 `-tags webkit2_41`。
- **gio**：变体叫 gio，CLI 却叫 `gogio`（模块 `gioui.org/cmd`），没有 `version` 子命令，也没有 linux 目标。
- **nsgo**：上游没有 tag，`NSGO_VERSION` 解析出来是伪版本（`v0.0.0-<时间>-<哈希>`）。
- **asuka**：`go install` 前先探针一次，装不上就降一个 patch 版本重试一次（只降一次），解析失败回退 `ASUKA_FALLBACK_VERSION`。

## 4. 改哪个文件

| 要改的东西         | 改哪里                                                                                                                                                                                                                                      |
|--------------------|---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| Go 基座版本        | 两份 `Dockerfile.golang` 的 `GO_VERSION`（默认 `1` = 自动跟随最新）                                                                                                                                                                         |
| 某个工具版本       | 两份 `Dockerfile.golang` 的对应 `ARG`（默认 `latest` = 自动追新）                                                                                                                                                                           |
| fnpack 版本        | 两份 `Dockerfile.fnpack` 的 `FNPACK_VERSION`（默认值，可被手动触发的 `fnpack_version` 覆盖）                                                                                                                                                |
| wails3 版本        | 两份 `Dockerfile.wails3` 的 `WAILS3_VERSION`（默认 `latest`，可被 `wails3_version` 覆盖）                                                                                                                                                   |
| wails3-wake 版本   | 两份 `Dockerfile.wails3` 的 `WAILS3_WAKE_VERSION`（默认 `latest`，没有按钮输入，脚本按 `go list -m cnb.cool/dtapp/wails3-wake@latest` 解析）                                                                                                |
| wails2 版本        | 两份 `Dockerfile.wails2` 的 `WAILS2_VERSION`（默认 `latest`，可被 `wails2_version` 覆盖）                                                                                                                                                   |
| fyne 版本          | 两份 `Dockerfile.fyne` 的 `FYNE_VERSION`（默认 `latest`，可被 `fyne_version` 覆盖）                                                                                                                                                         |
| mygo 版本          | 两份 `Dockerfile.mygo` 的 `MYGO_VERSION`（默认 `latest`，可被 `mygo_version` 覆盖）                                                                                                                                                         |
| bun 版本           | 两份 `Dockerfile.mygo` 的 `BUN_VERSION`（默认 `latest`，可被 `bun_version` 覆盖）                                                                                                                                                           |
| gogio 版本         | 两份 `Dockerfile.gio` 的 `GIO_VERSION`（默认 `latest`，可被 `gio_version` 覆盖）                                                                                                                                                            |
| nsgo 版本          | 两份 `Dockerfile.nsgo` 的 `NSGO_VERSION`（默认 `latest`，上游无 tag，解析为伪版本，可被 `nsgo_version` 覆盖）                                                                                                                               |
| viva 版本          | 两份 `Dockerfile.viva` 的 `VIVA_VERSION`（默认 `latest`，可被 `viva_version` 覆盖）                                                                                                                                                         |
| asuka 版本         | 两份 `Dockerfile.asuka` 的 `ASUKA_VERSION`（默认 `latest`，可被 `asuka_version` 覆盖；解析失败回退 `ASUKA_FALLBACK_VERSION`）                                                                                                               |
| 下载源             | 构建脚本的 `MIRROR` / 构建参数                                                                                                                                                                                                              |
| 标签规则、冒烟断言 | 两份 `build-golang.sh` + 两份 `build-fnpack.sh` + 两份 `build-wails3.sh` + 两份 `build-wails2.sh` + 两份 `build-fyne.sh` + 两份 `build-mygo.sh` + 两份 `build-gio.sh` + 两份 `build-nsgo.sh` + 两份 `build-viva.sh` + 两份 `build-asuka.sh` |
