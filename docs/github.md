# GitHub Actions 与 GHCR

> 和 [CNB 流水线](cnb.md) 对称的一篇：讲 GitHub 侧的目录、触发方式、镜像地址、变量契约与已知差异。

## 设计前提：两份独立实现，各自演进

GitHub 侧不 `source` CNB 的脚本，也不与它共用 Dockerfile：

| 职责       | CNB 侧                                                                                                                                                                                                           | GitHub 侧                                                                                                                                                                                                           |
|------------|------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| Dockerfile | `.cnb/docker/Dockerfile.golang`、`Dockerfile.fnpack`、`Dockerfile.wails3`、`Dockerfile.wails2`、`Dockerfile.fyne`、`Dockerfile.mygo`、`Dockerfile.gio`、`Dockerfile.nsgo`、`Dockerfile.viva`、`Dockerfile.asuka` | `.github/docker/Dockerfile.golang`、`Dockerfile.fnpack`、`Dockerfile.wails3`、`Dockerfile.wails2`、`Dockerfile.fyne`、`Dockerfile.mygo`、`Dockerfile.gio`、`Dockerfile.nsgo`、`Dockerfile.viva`、`Dockerfile.asuka` |
| 构建脚本   | `.cnb/scripts/build-golang.sh`、`build-fnpack.sh`、`build-wails3.sh`、`build-wails2.sh`、`build-fyne.sh`、`build-mygo.sh`、`build-gio.sh`、`build-nsgo.sh`、`build-viva.sh`、`build-asuka.sh`                    | `.github/scripts/build-golang.sh`、`build-fnpack.sh`、`build-wails3.sh`、`build-wails2.sh`、`build-fyne.sh`、`build-mygo.sh`、`build-gio.sh`、`build-nsgo.sh`、`build-viva.sh`、`build-asuka.sh`                    |
| 流水线     | `.cnb.yml` + `.cnb/workflows/`                                                                                                                                                                                   | `.github/workflows/`                                                                                                                                                                                                |
| 元数据     | `.cnb/annotation{,-fnpack,-wails3,-wails2,-fyne,-mygo,-gio,-nsgo,-viva,-asuka}.json`                                                                                                                             | `.github/annotation{,-fnpack,-wails3,-wails2,-fyne,-mygo,-gio,-nsgo,-viva,-asuka}.json`                                                                                                                             |

各自独立而不是共用的原因：两侧的标签规则、冒烟断言是同构的，但平台胶水完全不同——CNB 读 `CNB_*` 变量、用 `##[set-output]`、写 commit annotation；GitHub 读 Actions 上下文、写 Step Summary/artifact、用原生 amd64/arm64 Runner + buildx。共用意味着任何一侧改平台细节都要考虑另一侧。

代价只有一条，且是硬性规则：**改镜像内容、标签规则、冒烟断言时，两份都要改**（见 [CONTRIBUTING](../CONTRIBUTING.md)）。只改平台胶水时各改各的。

## 镜像地址

| 镜像                     | GHCR 地址                      | 对应 CNB 地址                         |
|--------------------------|--------------------------------|---------------------------------------|
| Golang 构建环境          | `ghcr.io/dtapps/golang`        | `docker.cnb.cool/dtapp/golang`        |
| Golang 构建环境 + fnpack | `ghcr.io/dtapps/golang/fnpack` | `docker.cnb.cool/dtapp/golang/fnpack` |
| Golang 构建环境 + wails3 | `ghcr.io/dtapps/golang/wails3` | `docker.cnb.cool/dtapp/golang/wails3` |
| Golang 构建环境 + wails2 | `ghcr.io/dtapps/golang/wails2` | `docker.cnb.cool/dtapp/golang/wails2` |
| Golang 构建环境 + fyne   | `ghcr.io/dtapps/golang/fyne`   | `docker.cnb.cool/dtapp/golang/fyne`   |
| Golang 构建环境 + mygo   | `ghcr.io/dtapps/golang/mygo`   | `docker.cnb.cool/dtapp/golang/mygo`   |
| Golang 构建环境 + gio    | `ghcr.io/dtapps/golang/gio`    | `docker.cnb.cool/dtapp/golang/gio`    |
| Golang 构建环境 + nsgo   | `ghcr.io/dtapps/golang/nsgo`   | `docker.cnb.cool/dtapp/golang/nsgo`   |
| Golang 构建环境 + viva   | `ghcr.io/dtapps/golang/viva`   | `docker.cnb.cool/dtapp/golang/viva`   |
| Golang 构建环境 + asuka  | `ghcr.io/dtapps/golang/asuka`  | `docker.cnb.cool/dtapp/golang/asuka`  |

脚本从 Actions 内置变量派生，不写死：

| 变量            | 来源                                      | 作用                  |
|-----------------|-------------------------------------------|-----------------------|
| `IMAGE`         | `ghcr.io` + `GITHUB_REPOSITORY`（转小写） | golang 镜像全名       |
| `FNPACK_IMAGE`  | `IMAGE` + `/fnpack`                       | fnpack 镜像全名       |
| `WAILS3_IMAGE`  | `IMAGE` + `/wails3`                       | wails3 镜像全名       |
| `WAILS2_IMAGE`  | `IMAGE` + `/wails2`                       | wails2 镜像全名       |
| `FYNE_IMAGE`    | `IMAGE` + `/fyne`                         | fyne 镜像全名         |
| `MYGO_IMAGE`    | `IMAGE` + `/mygo`                         | mygo 镜像全名         |
| `GIO_IMAGE`     | `IMAGE` + `/gio`                          | gio 镜像全名          |
| `NSGO_IMAGE`    | `IMAGE` + `/nsgo`                         | nsgo 镜像全名         |
| `VIVA_IMAGE`    | `IMAGE` + `/viva`                         | viva 镜像全名         |
| `ASUKA_IMAGE`   | `IMAGE` + `/asuka`                        | asuka 镜像全名        |
| `REGISTRY_USER` | `GITHUB_ACTOR`                            | `docker login` 用户名 |
| `REVISION`      | `GITHUB_SHA`                              | OCI `revision`        |
| `IMAGE_SOURCE`  | `https://github.com/<GITHUB_REPOSITORY>`  | OCI `source` / `url`  |

fork 后自动推到 `ghcr.io/<你的账号>/golang`，rename 仓库也不需要改代码。

## Workflow 结构

每个镜像一个 workflow，分别对应一个 GHCR 地址。

### `build-golang.yml`

- 触发：`schedule` / `workflow_dispatch`
- `build` 作业：矩阵 `amd64`（ubuntu-26.04）/ `arm64`（ubuntu-26.04-arm）→ 检出 → `prepare.sh` → buildx → `source .github/scripts/build-golang.sh`（`STAGE=build`），推 `<go 版本>-linux-<arch>`
- `merge` 作业（`needs: build`，ubuntu-26.04）：检出 → buildx → `source .github/scripts/build-golang.sh`（`STAGE=merge`）→ Step Summary → artifact
- 超时：build 180 分钟 / merge 120 分钟

### `build-fnpack.yml`

- 触发：
  - `schedule`：每天 03:05 UTC，比 `build-golang` 晚 3 小时
  - `workflow_dispatch`：手动，要求对应版本的基础镜像已存在；可填 `version` / `fnpack_version`
- `build` 作业：矩阵 `amd64`（ubuntu-26.04）/ `arm64`（ubuntu-26.04-arm）→ 检出 → `prepare.sh` → buildx → `source .github/scripts/build-fnpack.sh`（`STAGE=build`），推 `<go 版本>-linux-<arch>`
- `merge` 作业（`needs: build`，ubuntu-26.04）：检出 → buildx → `source .github/scripts/build-fnpack.sh`（`STAGE=merge`）→ Step Summary → artifact
- 超时：build 180 分钟 / merge 120 分钟

### `build-wails3.yml`

- 触发：
  - `schedule`：每天 04:05 UTC，比 `build-fnpack` 再晚 1 小时
  - `workflow_dispatch`：手动，要求对应版本的基础镜像已存在；可填 `version` / `wails3_version`
- `build` 作业：矩阵 `amd64`（ubuntu-26.04）/ `arm64`（ubuntu-26.04-arm）→ 检出 → `prepare.sh` → buildx → `source .github/scripts/build-wails3.sh`（`STAGE=build`），推 `<go 版本>-linux-<arch>`
- `merge` 作业（`needs: build`，ubuntu-26.04）：检出 → buildx → `source .github/scripts/build-wails3.sh`（`STAGE=merge`）→ Step Summary → artifact
- 超时：build 180 分钟 / merge 120 分钟（`go install` 由 amd64、arm64 两个原生 Runner 各编译一遍）

`version` 留空时脚本会动态跟随最新 Go：解析 `golang:1-trixie` 的最新正式版，再探测官方 RC 浮动通道 `golang:<下一 minor>-rc-trixie`（如 `golang:1.28-rc-trixie` → `go1.28rc1`），存在就切到 RC 构建并只滚 `<minor>-rc` / `<minor>-beta` 通道标签；显式填 `1.27` / `1.27.3` / `1.28rc1` 时跳过探测。预发布基座还会把工具 版本解析切到 `RESOLVE_PRE=yes`（`-versions` + `pick_highest`：同 base 正式版优先，只有更高 base 的 rc 才胜出）。

`wails3_version` 留空时脚本先 `go list -m github.com/wailsapp/wails/v3@latest` 解析最新稳定 tag（预发布基座走 `-versions` + `pick_highest`，如 `v3.1.0`）再传进 `--build-arg`；解析失败回退 `latest`，由 Dockerfile 在构建时解析（层缓存随之失效）。`wails3-wake-cli` 没有输入，脚本读 Dockerfile 的 `ARG WAILS3_WAKE_VERSION`（默认 `latest`）后用 `go list -m cnb.cool/dtapp/wails3-wake@latest` 解析成具体 tag。策略细节见 [wails3/README.md](wails3/README.md#wails3-版本策略)。

`build-fnpack` / `build-wails3` / `build-wails2` / `build-fyne` / `build-mygo` / `build-gio` / `build-nsgo` / `build-viva` 启动后都会最多等 5 分钟，让 `<go 版本>` 标签在 registry 里可读；仍然不存在就报错退出，不会自己重复安装一遍工具链。

### `build-wails2.yml`

- 触发：
  - `schedule`：每天 05:05 UTC，比 `build-wails3` 晚 1 小时
  - `workflow_dispatch`：手动，要求对应版本的基础镜像已存在；可填 `version` / `wails2_version`
- `build` 作业：矩阵 `amd64`（ubuntu-26.04）/ `arm64`（ubuntu-26.04-arm）→ 检出 → `prepare.sh` → buildx → `source .github/scripts/build-wails2.sh`（`STAGE=build`），推 `<go 版本>-linux-<arch>`
- `merge` 作业（`needs: build`，ubuntu-26.04）：检出 → buildx → `source .github/scripts/build-wails2.sh`（`STAGE=merge`）→ Step Summary → artifact
- 超时：build 180 分钟 / merge 120 分钟（`go install` 由 amd64、arm64 两个原生 Runner 各编译一遍）

`wails2_version` 留空时脚本先 `go list -m github.com/wailsapp/wails/v2@latest` 解析最新稳定 tag（如 `v2.17.1`）再传进 `--build-arg`；解析失败回退 `latest`，由 Dockerfile 在构建时解析。镜像装 GTK3 / WebKit2GTK 4.1，构建应用时要加 `-tags webkit2_41`。

### `build-fyne.yml`

- 触发：
  - `schedule`：每天 06:05 UTC，比 `build-wails3` 晚 2 小时
  - `workflow_dispatch`：手动，要求对应版本的基础镜像已存在；可填 `version` / `fyne_version`
- `build` 作业：矩阵 `amd64`（ubuntu-26.04）/ `arm64`（ubuntu-26.04-arm）→ 检出 → `prepare.sh` → buildx → `source .github/scripts/build-fyne.sh`（`STAGE=build`），推 `<go 版本>-linux-<arch>`
- `merge` 作业（`needs: build`，ubuntu-26.04）：检出 → buildx → `source .github/scripts/build-fyne.sh`（`STAGE=merge`）→ Step Summary → artifact
- 超时：build 180 分钟 / merge 120 分钟（`go install` 由 amd64、arm64 两个原生 Runner 各编译一遍）

`fyne_version` 留空时脚本先 `go list -m fyne.io/tools@latest` 解析最新稳定 tag（如 `v1.7.4`）再传进 `--build-arg`；解析失败回退 `latest`，由 Dockerfile 在构建时解析。镜像装 OpenGL / X11 / Wayland 开发包，构建 Fyne 应用不需要额外 build tag。注意 `fyne.io/tools` 把 `v1.26.0` / `v1.26.1` 标了 retract（上游误发），不要把它们当成新版本。

### `build-mygo.yml`

- 触发：
  - `schedule`：每天 07:05 UTC，比 `build-fyne` 再晚 1 小时
  - `workflow_dispatch`：手动，要求对应版本的基础镜像已存在；可填 `version` / `mygo_version` / `bun_version`
- `build` 作业：矩阵 `amd64`（ubuntu-26.04）/ `arm64`（ubuntu-26.04-arm）→ 检出 → `prepare.sh` → buildx → `source .github/scripts/build-mygo.sh`（`STAGE=build`），推 `<go 版本>-linux-<arch>`
- `merge` 作业（`needs: build`，ubuntu-26.04）：检出 → buildx → `source .github/scripts/build-mygo.sh`（`STAGE=merge`）→ Step Summary → artifact
- 超时：build 180 分钟 / merge 120 分钟（`go install` 由 amd64、arm64 两个原生 Runner 各编译一遍；还要装 bun）

`mygo_version` 留空时脚本先 `go list -m github.com/egoist/mygo@latest` 解析最新稳定 tag（如 `v0.8.1`）再传进 `--build-arg`，`bun_version` 留空时用 `npm view bun version` 解析（预发布基座用 `npm view bun dist-tags` + `pick_highest_npm`，如 `1.4.4`）；解析失败都回退 `latest`，由 Dockerfile 在构建时解析。镜像装 GTK3 / WebKitGTK 4.1 开发包与无头运行库，mygo 的 Linux 后端纯 Go、运行期 `dlopen`，编译应用不需要额外 build tag。

### `build-gio.yml`

- 触发：
  - `schedule`：每天 08:05 UTC，比 `build-mygo` 再晚 1 小时
  - `workflow_dispatch`：手动，要求对应版本的基础镜像已存在；可填 `version` / `gio_version`
- `build` 作业：矩阵 `amd64`（ubuntu-26.04）/ `arm64`（ubuntu-26.04-arm）→ 检出 → `prepare.sh` → buildx → `source .github/scripts/build-gio.sh`（`STAGE=build`），推 `<go 版本>-linux-<arch>`
- `merge` 作业（`needs: build`，ubuntu-26.04）：检出 → buildx → `source .github/scripts/build-gio.sh`（`STAGE=merge`）→ Step Summary → artifact
- 超时：build 180 分钟 / merge 120 分钟（`go install` 由 amd64、arm64 两个原生 Runner 各编译一遍；还要在构建期真实编译一个最小 Gio 程序校验 cgo 依赖）

`gio_version` 留空时脚本先 `go list -m gioui.org/cmd@latest` 解析最新稳定 tag（如 `v0.10.3`）再传进 `--build-arg`；解析失败回退 `latest`，由 Dockerfile 在构建时解析。变体叫 gio，CLI 叫 `gogio`（模块 `gioui.org/cmd`），不是 `gio`；`gogio` 是打包工具（android / ios / tvos / js / windows / macos），没有 linux 目标也没有 `version` 子命令，所以冒烟测试不跑 `gogio version`，而是用 `go version -m "$(command -v gogio)"` 取 `gioui.org/cmd` 的模块版本比对。镜像装 EGL/GLES、X11、Wayland、Vulkan 开发包与无头运行库，Linux 桌面程序就是普通 `go build` + cgo，构建时不需要额外 build tag。

### `build-nsgo.yml`

- 触发：
  - `schedule`：每天 09:05 UTC，比 `build-gio` 再晚 1 小时
  - `workflow_dispatch`：手动，要求对应版本的基础镜像已存在；可填 `version` / `nsgo_version`
- `build` 作业：矩阵 `amd64`（ubuntu-26.04）/ `arm64`（ubuntu-26.04-arm）→ 检出 → `prepare.sh` → buildx → `source .github/scripts/build-nsgo.sh`（`STAGE=build`），推 `<go 版本>-linux-<arch>`
- `merge` 作业（`needs: build`，ubuntu-26.04）：检出 → buildx → `source .github/scripts/build-nsgo.sh`（`STAGE=merge`）→ Step Summary → artifact
- 超时：build 180 分钟 / merge 120 分钟（`go install` 由 amd64、arm64 两个原生 Runner 各编译一遍）

`nsgo_version` 留空时脚本先 `go list -m github.com/nsgo-dev/nsgo@latest` 解析最新版本（v0.5.0 起有 tag，早期是伪版本）再传进 `--build-arg`；解析失败回退 `latest`。CLI 优先下载官方预编译二进制（`nsgo_<ver>_linux_{amd64,arm64}.tar.gz`），没有二进制才回退 `go install`。模块路径是 `github.com/nsgo-dev/nsgo`（`github.com/oneo-me/nsgo` 会重定向到这里）。镜像装 GTK4 / WebKitGTK 6.0 / GStreamer 开发包与无头运行库，Linux 后端纯 Go、运行期 `dlopen`，编译应用不需要额外 build tag。

### `build-viva.yml`

- 触发：
  - `schedule`：每天 10:05 UTC，比 `build-nsgo` 再晚 1 小时
  - `workflow_dispatch`：手动，要求对应版本的基础镜像已存在；可填 `version` / `viva_version`
- `build` 作业：矩阵 `amd64`（ubuntu-26.04）/ `arm64`（ubuntu-26.04-arm）→ 检出 → `prepare.sh` → buildx → `source .github/scripts/build-viva.sh`（`STAGE=build`），推 `<go 版本>-linux-<arch>`
- `merge` 作业（`needs: build`，ubuntu-26.04）：检出 → buildx → `source .github/scripts/build-viva.sh`（`STAGE=merge`）→ Step Summary → artifact
- 超时：build 180 分钟 / merge 120 分钟（`go install` 由 amd64、arm64 两个原生 Runner 各编译一遍）

`viva_version` 留空时脚本先 `go list -m github.com/vivaui/viva@latest` 解析最新稳定 tag（如 `v0.6.12`）再传进 `--build-arg`；解析失败回退 `latest`。CLI 优先下载官方预编译二进制（`viva_v<ver>_linux_{amd64,arm64}.tar.gz`），没有二进制才回退 `go install`。镜像装 XCB / Vulkan 开发包与无头运行库，另带 GTK3 / WebKit2GTK 4.1（可选的 `vivagtk` 构建标记用）；Linux 默认后端是 XCB + Vulkan，编译应用不需要额外 build tag。它距基座（00:05 UTC）已过十小时，脚本按常规等待基座标签最多 5 分钟。

### `build-asuka.yml`

- 触发：
  - `schedule`：每天 11:05 UTC，比 `build-viva` 再晚 1 小时
  - `workflow_dispatch`：手动，要求对应版本的基础镜像已存在；可填 `version` / `asuka_version`
- `build` 作业：矩阵 `amd64`（ubuntu-26.04）/ `arm64`（ubuntu-26.04-arm）→ 检出 → `prepare.sh` → buildx → `source .github/scripts/build-asuka.sh`（`STAGE=build`），推 `<go 版本>-linux-<arch>`
- `merge` 作业（`needs: build`，ubuntu-26.04）：检出 → buildx → `source .github/scripts/build-asuka.sh`（`STAGE=merge`）→ Step Summary → artifact
- 超时：build 180 分钟 / merge 120 分钟（`go install` 由 amd64、arm64 两个原生 Runner 各编译一遍）

`asuka_version` 留空时脚本先 `go list -m github.com/egoist/asuka@latest` 解析最新稳定 tag（如 `v0.3.3`），解析失败回退 `ASUKA_FALLBACK_VERSION`（`v0.1.0`）；装不上时脚本还会自动降一个 patch 版本重试一次（只降一次），细节见 [asuka/README.md](asuka/README.md)。镜像装 GTK4 / libadwaita 开发包与无头运行库，编译 Linux 桌面应用不需要额外 build tag。CLI 优先下载官方预编译二进制（`asuka-linux-{x64,arm64}.tar.gz`），没有二进制或下载失败才回退 `go install`；探针只读 release 的 `SHA256SUMS`，不现场编译。asuka 有 `version` 子命令但源码编译只打印 `dev`，冒烟用 `asuka --help`。它距基座（00:05 UTC）已过十一小时，是最后一个变体，脚本按常规等待基座标签最多 5 分钟。

## 并发与排队

各 workflow 的 `concurrency` 同构（以 `build-golang` 为例）：

```yaml
concurrency:
  group: build-golang-${{ github.ref }}
  cancel-in-progress: false
  queue: max
```

- `group`：`build-<镜像>-${{ github.ref }}`，按分支隔离；各 workflow 的 group 各不相同，**彼此不互斥**。
- `cancel-in-progress: false`：新触发的 run 进入 `pending` 等待，不取消正在运行的旧 run。
- `queue: max`：同一 group 最多 100 个 `pending`，按进入等待的先后 FIFO 依次执行；只有队列满时溢出的新 run 才会被取消。

`queue` 默认是 `single`（只留 1 个 pending，后来的 run 顶掉早先的 pending），这正是「连续触发时旧运行被取消」的来源；`max` 是 GitHub 2026-05 起支持的值。两条约束：

- `queue: max` 不能与 `cancel-in-progress: true` 组合，否则 workflow 校验失败。
- 排队只发生在「同一个 workflow、同一个分支」的多次触发之间。各变体镜像的先后顺序仍只靠定时任务保证（基座到 fnpack 3 小时，之后各变体按 04:05 起依次错开）；手动同时触发各 workflow 时会并行，各变体依旧靠脚本里那 5 分钟等基础镜像标签。

参考：[GitHub Docs — Control the concurrency of workflows and jobs](https://docs.github.com/en/actions/writing-workflows/choosing-what-your-workflow-does/control-the-concurrency-of-workflows-and-jobs)。

## 变量契约

workflow 只显式传各自需要的变量：

```yaml
# build-fnpack.yml
env:
  REGISTRY_TOKEN: ${{ secrets.GITHUB_TOKEN }}
  version: ${{ inputs.version }}
  fnpack_version: ${{ inputs.fnpack_version }}

# build-wails3.yml
env:
  REGISTRY_TOKEN: ${{ secrets.GITHUB_TOKEN }}
  version: ${{ inputs.version }}
  wails3_version: ${{ inputs.wails3_version }}

# build-wails2.yml
env:
  REGISTRY_TOKEN: ${{ secrets.GITHUB_TOKEN }}
  version: ${{ inputs.version }}
  wails2_version: ${{ inputs.wails2_version }}

# build-fyne.yml
env:
  REGISTRY_TOKEN: ${{ secrets.GITHUB_TOKEN }}
  version: ${{ inputs.version }}
  fyne_version: ${{ inputs.fyne_version }}

# build-mygo.yml
env:
  REGISTRY_TOKEN: ${{ secrets.GITHUB_TOKEN }}
  version: ${{ inputs.version }}
  mygo_version: ${{ inputs.mygo_version }}
  bun_version: ${{ inputs.bun_version }}

# build-gio.yml
env:
  REGISTRY_TOKEN: ${{ secrets.GITHUB_TOKEN }}
  version: ${{ inputs.version }}
  gio_version: ${{ inputs.gio_version }}

# build-nsgo.yml
env:
  REGISTRY_TOKEN: ${{ secrets.GITHUB_TOKEN }}
  version: ${{ inputs.version }}
  nsgo_version: ${{ inputs.nsgo_version }}

# build-viva.yml
env:
  REGISTRY_TOKEN: ${{ secrets.GITHUB_TOKEN }}
  version: ${{ inputs.version }}
  viva_version: ${{ inputs.viva_version }}

# build-asuka.yml
env:
  REGISTRY_TOKEN: ${{ secrets.GITHUB_TOKEN }}
  version: ${{ inputs.version }}
  asuka_version: ${{ inputs.asuka_version }}
```

其余由脚本从 Actions 内置变量派生。`GITHUB_TOKEN` 不会自动进环境变量，所以必须显式从 secrets 传。`fnpack_version` 留空时，脚本回退到 Dockerfile 的 `FNPACK_VERSION`（当前 `1.3.4`，上游没有 latest 查询接口，暂作为最新版本）；`wails3_version` 留空时脚本解析上游最新稳定 tag，解析不到才回退 Dockerfile 的 `WAILS3_VERSION`（默认 `latest`）。`wails2_version` 同理，解析的是 `github.com/wailsapp/wails/v2@latest`，回退 Dockerfile 的 `WAILS2_VERSION`；`fyne_version` 解析的是 `fyne.io/tools@latest`，回退 Dockerfile 的 `FYNE_VERSION`（默认 `latest`）；`mygo_version` 解析的是 `github.com/egoist/mygo@latest`，`bun_version` 解析的是 npm 上的 `bun@latest`，回退 Dockerfile 的 `MYGO_VERSION` / `BUN_VERSION`（默认都是 `latest`）；`gio_version` 解析的是 `gioui.org/cmd@latest`（`gogio`），回退 Dockerfile 的 `GIO_VERSION`（默认 `latest`）；`nsgo_version` 解析的是 `github.com/nsgo-dev/nsgo@latest`（上游无 tag，得到伪版本），回退 Dockerfile 的 `NSGO_VERSION`（默认 `latest`）；`viva_version` 解析的是 `github.com/vivaui/viva@latest`，回退 Dockerfile 的 `VIVA_VERSION`（默认 `latest`）；`asuka_version` 解析的是 `github.com/egoist/asuka@latest`，解析不到回退 `ASUKA_FALLBACK_VERSION`（`v0.1.0`），装不上还会自动降一个 patch 版本重试一次。

权限：

各 workflow 的 `permissions` 相同：

```yaml
permissions:
  contents: read
  packages: write
```

显式声明 `permissions:` 后，未列出的权限一律不授予。`secrets.GITHUB_TOKEN` 经 `REGISTRY_TOKEN` 传给构建脚本，用于 `docker login` 和 GHCR 读写。

- `contents: read`：`actions/checkout` 检出源码。
- `packages: write`：脚本对 GHCR 的三类写操作：
  1. `docker buildx build --push` 在 `build` 作业里推单架构 `<版本>-linux-<arch>`；
  2. `--cache-to type=registry` 写 `<镜像>:buildcache-<arch>` 缓存清单；
  3. `merge` 作业用 `docker buildx imagetools create` 合并 `<版本>` 多架构清单、派生 `<版本>-linux-{amd64,arm64}`，冒烟通过后提升 `<major.minor>` / `latest`。

  `write` 隐含 `read`：fnpack / wails3 / wails2 / fyne / mygo / gio / nsgo / viva / asuka 还要 `imagetools inspect` 读基座 manifest digest。

不需要 `id-token: write` / `attestations: write`（`--provenance=mode=min` 由 buildx 本地生成），也不需要 `actions: read`（`queue: max` 是平台层能力，`upload-artifact` 走 `ACTIONS_RUNTIME_TOKEN`）。

> 降成 `packages: read` 会在首次 `--push` 时被拒，排查见 [构建失败排查](common/troubleshooting.md#推送-ghcr-报-denied)。

## 与 CNB 的差异

| 维度          | CNB                                                                                                                                                                                   | GitHub                                                                                                                                        |
|---------------|---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|-----------------------------------------------------------------------------------------------------------------------------------------------|
| 镜像名来源    | `CNB_DOCKER_REGISTRY` + `CNB_REPO_SLUG_LOWERCASE`                                                                                                                                     | `ghcr.io` + `GITHUB_REPOSITORY`                                                                                                               |
| 登录          | `CNB_TOKEN_USER_NAME` / `CNB_TOKEN`                                                                                                                                                   | `GITHUB_ACTOR` / `GITHUB_TOKEN`                                                                                                               |
| 定时任务      | golang 00:05、wails3 04:05、mygo 07:05、nsgo 09:05、viva 10:05 Asia/Shanghai（每天）；fnpack 03:05（周一/三/五）、wails2 05:05、fyne 06:05（周一/四）、gio 08:05、asuka 11:05（周一） | golang 00:05、fnpack 03:05、wails3 04:05、wails2 05:05、fyne 06:05、mygo 07:05、gio 08:05、nsgo 09:05、viva 10:05、asuka 11:05 UTC            |
| 多架构        | 原生 amd64 / arm64 两条 pipeline 各建一半（`cnb:arch:amd64` / `cnb:arch:arm64:v8`），merge pipeline 用 Registry API PUT 合并 index                                                    | 原生 amd64 / arm64 Runner 各建一半，`merge` 作业用 `imagetools create` 合并                                                                   |
| GitHub 下载源 | `https://files.m.daocloud.io`                                                                                                                                                         | 直连 `github.com` / `nodejs.org`                                                                                                              |
| 容器内 git    | 运行时：`CI=true`、`CNB=true`、`GIT_SHIM_SAFE_DIRECTORY=true`（需显式传）时调用 git 写系统级 `safe.directory '*'`（git 包装）                                                         | 运行时：`CI=true`、`GITHUB_ACTIONS=true`、`GIT_SHIM_SAFE_DIRECTORY=true`（action 自动带）时调用 git 写系统级 `safe.directory '*'`（git 包装） |
| 元数据        | commit annotation                                                                                                                                                                     | Step Summary + artifact                                                                                                                       |
| 磁盘准备      | 无                                                                                                                                                                                    | `.github/scripts/prepare.sh` 删除预装 SDK，释放空间                                                                                           |

## 标签契约

与 CNB 完全一致：

```text
<go 版本>                 1.27.3
<major.minor>             1.27
latest                    latest
<go 版本>-linux-amd64     1.27.3-linux-amd64
<go 版本>-linux-arm64     1.27.3-linux-arm64
```

各变体镜像使用同一组标签。golang 的 `latest` / `<major.minor>` 在自身冒烟通过后提升；fnpack / wails3 / wails2 / fyne / mygo / gio / nsgo / viva / asuka 只在基础镜像对应标签也指向本次版本时才提升。

## 缓存

与 CNB 侧同一套做法：buildx 层缓存写到 GHCR 的 `<镜像>:buildcache-<arch>`（amd64 / arm64 各一份），`mode=min`。

- 没有用 `type=gha`：它需要 `ACTIONS_CACHE_URL` / `ACTIONS_RUNTIME_TOKEN`（脚本裸调 `docker buildx build` 时得自己暴露），且有 10GB 上限，这个镜像的缓存很容易顶到；registry 缓存和 CNB 侧对称，脚本结构不用改。
- `mode=min` 只导出最终镜像里已有的层，缓存清单引用的 blob 与镜像层是同一批 digest，所以存储增量很小。GHCR 不会自动回收无人引用的 blob：工具升级后旧层会留在包里，长期需要偶尔清理。
- `CACHE=off` 关闭缓存并强制全量重建；缓存导出失败会自动去掉缓存重试一次。

```yaml
env:
  CACHE: off   # 可选：需要一次干净的全量构建时加
```

细节见 [golang/build.md](golang/build.md#缓存)。

## 固定产物

```bash
docker pull ghcr.io/dtapps/golang@sha256:<golang_digest>
docker pull ghcr.io/dtapps/golang/fnpack@sha256:<fnpack_digest>
docker pull ghcr.io/dtapps/golang/wails3@sha256:<wails3_digest>
docker pull ghcr.io/dtapps/golang/wails2@sha256:<wails2_digest>
docker pull ghcr.io/dtapps/golang/fyne@sha256:<fyne_digest>
docker pull ghcr.io/dtapps/golang/mygo@sha256:<mygo_digest>
docker pull ghcr.io/dtapps/golang/gio@sha256:<gio_digest>
docker pull ghcr.io/dtapps/golang/nsgo@sha256:<nsgo_digest>
docker pull ghcr.io/dtapps/golang/viva@sha256:<viva_digest>
docker pull ghcr.io/dtapps/golang/asuka@sha256:<asuka_digest>
```

golang 的 digest 在 `golang-annotation` artifact / Step Summary 里；fnpack / wails3 / wails2 / fyne / mygo / gio / nsgo / viva / asuka 分别在 `fnpack-annotation` / `wails3-annotation` / `wails2-annotation` / `fyne-annotation` / `mygo-annotation` / `gio-annotation` / `nsgo-annotation` / `viva-annotation` / `asuka-annotation` 里。

## 标签自动同步

`.github/workflows/sync-labels.yml` 把 `.github/dependabot.yml` 里声明的标签同步成仓库真实的 Issue / PR 标签，避免 dependabot 引用一个不存在的标签而静默失效。

- 触发：`push` 到任意分支且改动 `.github/dependabot.yml`，或 `workflow_dispatch` 手动执行。
- 逻辑：用 `yq` 提取 `.updates[].labels[]` 并去重，对每个标签用标签名的 md5 前 6 位生成颜色（前两位过浅如 `ff` / `fe` / `fd` 时压暗），再 `gh label create --force` 幂等地创建或更新。
- 权限：`contents: read` + `issues: write`（创建标签走 Issues 权限），token 用 `secrets.GITHUB_TOKEN`。
- 描述固定为 `Auto-synced from dependabot.yml`；标签是幂等同步的，改 dependabot.yml 里的标签清单重跑即可对齐。

## 常见问题

- **GHCR 推送 403**：检查 `packages: write` 与仓库 Settings → Actions 权限。
- **大写仓库名**：GHCR 要求包名小写，脚本会提前拦截。
- **arm64 构建报 exec format error**：确认矩阵走的是 `ubuntu-26.04-arm` 原生 Runner，而不是在 amd64 上跨架构构建。
- **磁盘不足**：确认「准备 Runner」步骤（调用 `.github/scripts/prepare.sh`）存在；不要在同一 runner 上并行跑其他重构建。
