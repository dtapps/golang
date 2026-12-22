# 镜像地址与标签

## 地址

脚本不写死地址，全部从平台内置变量派生：

| 平台   | golang                                              | 变体镜像           |
|--------|-----------------------------------------------------|--------------------|
| CNB    | `${CNB_DOCKER_REGISTRY}/${CNB_REPO_SLUG_LOWERCASE}` | 上一列 + `/<变体>` |
| GitHub | `ghcr.io/${GITHUB_REPOSITORY}`（小写）              | 上一列 + `/<变体>` |

`<变体>` 为 `fnpack` / `wails3` / `wails2` / `fyne` / `mygo` / `gio` / `nsgo` / `viva` / `asuka`。

本仓库当前的实际值：

```text
docker.cnb.cool/dtapp/golang
docker.cnb.cool/dtapp/golang/fnpack
docker.cnb.cool/dtapp/golang/wails3
docker.cnb.cool/dtapp/golang/wails2
docker.cnb.cool/dtapp/golang/fyne
docker.cnb.cool/dtapp/golang/mygo
docker.cnb.cool/dtapp/golang/gio
docker.cnb.cool/dtapp/golang/nsgo
docker.cnb.cool/dtapp/golang/viva
docker.cnb.cool/dtapp/golang/asuka
ghcr.io/dtapps/golang
ghcr.io/dtapps/golang/fnpack
ghcr.io/dtapps/golang/wails3
ghcr.io/dtapps/golang/wails2
ghcr.io/dtapps/golang/fyne
ghcr.io/dtapps/golang/mygo
ghcr.io/dtapps/golang/gio
ghcr.io/dtapps/golang/nsgo
ghcr.io/dtapps/golang/viva
ghcr.io/dtapps/golang/asuka
```

fork 或改名后自动跟着变，不需要改脚本。

## 标签契约

十个镜像使用同一组标签，标签里的版本是**解析出来的实际 Go 版本**（不是 Dockerfile 里写的引用）。各变体自身的 CLI 版本不占标签，只记录在元数据里（见 [metadata.md](metadata.md)）。

| 标签                                        | 含义                                                               | 是否移动 |
|---------------------------------------------|--------------------------------------------------------------------|----------|
| `<go 版本>`，如 `1.27.3`                    | 本次构建的 Go 版本，构建阶段直接推送                               | 同名覆盖 |
| `<major.minor>`，如 `1.27`                  | 该 minor 的最新一次正式版成功构建                                  | 移动     |
| `<minor>-rc` / `<minor>-beta`，如 `1.28-rc` | 预发布构建对应的同通道最新一次成功构建（`<go 版本>` 如 `1.28rc1`） | 移动     |
| `latest`                                    | 最近一次正式版成功构建                                             | 移动     |
| `<go 版本>-linux-amd64`                     | amd64 build 流水线原生构建后直接推送的单架构标签                   | 同名覆盖 |
| `<go 版本>-linux-arm64`                     | arm64 build 流水线原生构建后直接推送的单架构标签                   | 同名覆盖 |

预发布（如 `1.28rc1`）只额外推 `<go 版本>` 与 `<go 版本>-linux-{amd64,arm64}`、并滚 `<minor>-rc` 通道标签，**不提升** `<major.minor>` / `latest`，避免 RC 顶掉正式版的位置。

示例：

```text
ghcr.io/dtapps/golang:1.27.3
ghcr.io/dtapps/golang:1.27
ghcr.io/dtapps/golang:latest
ghcr.io/dtapps/golang:1.27.3-linux-amd64
ghcr.io/dtapps/golang/fnpack:1.27.3
ghcr.io/dtapps/golang/fnpack:1.27
ghcr.io/dtapps/golang/fnpack:latest
ghcr.io/dtapps/golang/fnpack:1.27.3-linux-arm64
ghcr.io/dtapps/golang/wails3:1.27.3
ghcr.io/dtapps/golang/wails3:1.27
ghcr.io/dtapps/golang/wails3:latest
ghcr.io/dtapps/golang/wails3:1.27.3-linux-arm64
ghcr.io/dtapps/golang/fyne:1.27.3
ghcr.io/dtapps/golang/fyne:1.27
ghcr.io/dtapps/golang/fyne:latest
ghcr.io/dtapps/golang/fyne:1.27.3-linux-arm64
ghcr.io/dtapps/golang/mygo:1.27.3
ghcr.io/dtapps/golang/mygo:1.27
ghcr.io/dtapps/golang/mygo:latest
ghcr.io/dtapps/golang/mygo:1.27.3-linux-arm64
ghcr.io/dtapps/golang/gio:1.27.3
ghcr.io/dtapps/golang/gio:1.27
ghcr.io/dtapps/golang/gio:latest
ghcr.io/dtapps/golang/gio:1.27.3-linux-arm64
ghcr.io/dtapps/golang/nsgo:1.27.3
ghcr.io/dtapps/golang/nsgo:1.27
ghcr.io/dtapps/golang/nsgo:latest
ghcr.io/dtapps/golang/nsgo:1.27.3-linux-arm64
ghcr.io/dtapps/golang/viva:1.27.3
ghcr.io/dtapps/golang/viva:1.27
ghcr.io/dtapps/golang/viva:latest
ghcr.io/dtapps/golang/viva:1.27.3-linux-arm64
```

## 发布顺序

十个镜像各由一组（amd64 build / arm64 build / merge）流水线分别发布：

1. golang：amd64 / arm64 两条原生流水线各推 `golang:<go 版本>-linux-<arch>` → merge 合并成 `golang:<go 版本>` → 冒烟 → 正式版提升 `golang:<major.minor>` / `golang:latest`，预发布只滚 `golang:<minor>-rc` / `golang:<minor>-beta`。
2. fnpack：等 `golang:<go 版本>` 存在 → 从它原生构建并推 `golang/fnpack:<go 版本>-linux-<arch>` → merge 合并成 `golang/fnpack:<go 版本>` → 冒烟 → 提升 fnpack 的移动标签。
3. wails3 / wails2 / fyne / mygo / gio / nsgo / viva / asuka：同 fnpack，产物分别是 `golang/<变体>:<go 版本>`，只在基座对应标签也已指向本次版本时才提升移动标签。

九个变体的 `<major.minor>` / `latest`（预发布时为 `<minor>-rc` / `<minor>-beta`）只在基础镜像的对应标签也已指向本次版本时才提升。所以它们的移动标签不会跑到基础镜像前面，也不会出现「只有变体成功」的错位。失败时 `<go 版本>` 标签可能已经指向坏产物，但它不是移动标签，下游按 `latest` / `<major.minor>` 拉取不受影响。

调度上，CNB 侧 golang 每天 00:05、wails3 每天 04:05、mygo 每天 07:05、nsgo 每天 09:05、viva 每天 10:05，其余变体按周排：fnpack 周一/三/五 03:05、wails2 周一 05:05、fyne 周一/四 06:05、gio 周一 08:05、asuka 周一 11:05；GitHub 依次跑 00:05 UTC 的 golang、03:05 UTC 的 fnpack、04:05 UTC 的 wails3、05:05 UTC 的 wails2、06:05 UTC 的 fyne、07:05 UTC 的 mygo、08:05 UTC 的 gio、09:05 UTC 的 nsgo、10:05 UTC 的 viva、11:05 UTC 的 asuka。完整事件矩阵见 [ci.md](ci.md)。

## 固定某一份产物

标签每天可能被同名覆盖，不能当固定点。要固定产物，用元数据里的 digest：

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

digest 写在哪、怎么读，见 [metadata.md](metadata.md)。
