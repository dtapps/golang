# CI 流水线

每个镜像在每个平台上都有自己的 workflow / 流水线，互不合并：

| 镜像            | CNB                               | GitHub Actions     |
|-----------------|-----------------------------------|--------------------|
| `golang`        | `.cnb/workflows/build-golang.yml` | `build-golang.yml` |
| `golang/fnpack` | `.cnb/workflows/build-fnpack.yml` | `build-fnpack.yml` |
| `golang/wails3` | `.cnb/workflows/build-wails3.yml` | `build-wails3.yml` |
| `golang/wails2` | `.cnb/workflows/build-wails2.yml` | `build-wails2.yml` |
| `golang/fyne`   | `.cnb/workflows/build-fyne.yml`   | `build-fyne.yml`   |
| `golang/mygo`   | `.cnb/workflows/build-mygo.yml`   | `build-mygo.yml`   |
| `golang/gio`    | `.cnb/workflows/build-gio.yml`    | `build-gio.yml`    |
| `golang/nsgo`   | `.cnb/workflows/build-nsgo.yml`   | `build-nsgo.yml`   |
| `golang/viva`   | `.cnb/workflows/build-viva.yml`   | `build-viva.yml`   |
| `golang/asuka`  | `.cnb/workflows/build-asuka.yml`  | `build-asuka.yml`  |

fnpack / wails3 / wails2 / fyne / mygo / gio / nsgo / viva / asuka 镜像都 `FROM` 同版本的 golang 基础镜像，所以顺序是「先基础镜像、后九个变体」，九个变体彼此独立；定时上除第一个变体 fnpack 与基座间隔 3 小时、fyne 与 wails3 间隔 2 小时外，其余变体按仓库顺序各间隔 1 小时，最后一个 asuka 距基座已过十一小时。CNB 侧部分变体不是每天跑（fnpack 周一/三/五，fyne 周一/四，wails2 / gio / asuka 周一），GitHub 侧仍每天执行，见下表。

## 事件矩阵

### CNB

| 事件                                                                             | 定义位置                                                            | 产物 / 行为                                                   |
|----------------------------------------------------------------------------------|---------------------------------------------------------------------|---------------------------------------------------------------|
| `'crontab: 5 0 * * *'`                                                           | `.cnb/workflows/build-golang.yml` 的 `main`                         | 每天 00:05 构建 golang 基础镜像；不传 version                 |
| `'crontab: 5 3 * * 1,3,5'`                                                       | `.cnb/workflows/build-fnpack.yml` 的 `main`                         | 每周一、三、五 03:05 构建 fnpack；使用 00:05 的基础镜像       |
| `'crontab: 5 4 * * *'`                                                           | `.cnb/workflows/build-wails3.yml` 的 `main`                         | 每天 04:05 构建 wails3                                        |
| `'crontab: 5 5 * * 1'`                                                           | `.cnb/workflows/build-wails2.yml` 的 `main`                         | 每周一 05:05 构建 wails2，见 [maintenance.md](maintenance.md) |
| `'crontab: 5 6 * * 1,4'`                                                         | `.cnb/workflows/build-fyne.yml` 的 `main`                           | 每周一、四 06:05 构建 fyne                                    |
| `'crontab: 5 7 * * *'`                                                           | `.cnb/workflows/build-mygo.yml` 的 `main`                           | 每天 07:05 构建 mygo                                          |
| `'crontab: 5 8 * * 1'`                                                           | `.cnb/workflows/build-gio.yml` 的 `main`                            | 每周一 08:05 构建 gio                                         |
| `'crontab: 5 9 * * *'`                                                           | `.cnb/workflows/build-nsgo.yml` 的 `main`                           | 每天 09:05 构建 nsgo                                          |
| `'crontab: 5 10 * * *'`                                                          | `.cnb/workflows/build-viva.yml` 的 `main`                           | 每天 10:05 构建 viva                                          |
| `'crontab: 5 11 * * 1'`                                                          | `.cnb/workflows/build-asuka.yml` 的 `main`                          | 每周一 11:05 构建 asuka                                       |
| `web_trigger_build_<变体>`                                                       | `.cnb/workflows/build-<变体>.yml`                                   | 手动构建，可传 `version` / `<变体>_version`                   |
| `push`                                                                           | `.cnb/workflows/{sca,knowledge-base}.yml`                           | SCA 报告、知识库索引                                          |
| `pull_request`                                                                   | `.cnb/workflows/{code-review,cnb-sechook,code-security-config}.yml` | PR 评论、敏感信息统计、配置校验                               |
| `tag_push` / `web_trigger_codewiki`                                              | `.cnb/workflows/codewiki.yml`                                       | Code Wiki                                                     |
| `tag_push`                                                                       | `.cnb/workflows/knowledge-base.yml`                                 | 知识库索引                                                    |
| `issue.open` / `issue.close` / `issue.reopen` / `issue.update` / `issue.comment` | `.cnb/workflows/knowledge-base.yml`                                 | 知识库同步 Issue                                              |

定时任务按 00:05 的 golang、03:05 的 fnpack、04:05 的 wails3、05:05 的 wails2、06:05 的 fyne、07:05 的 mygo、08:05 的 gio、09:05 的 nsgo、10:05 的 viva、11:05 的 asuka 依次执行，第一段留 3 小时给基座；变体都要求当天 00:05 推好的 `<go 版本>` 标签已经存在。其中 fnpack 只在周一/三/五、fyne 只在周一/四、wails2 / gio / asuka 只在周一执行。

### GitHub Actions

| 工作流         | 事件                             | 行为                                                             |
|----------------|----------------------------------|------------------------------------------------------------------|
| `build-golang` | `schedule` 每天 `5 0 * * *` UTC  | 构建并推送 golang 基础镜像                                       |
| `build-golang` | `workflow_dispatch`              | 手动构建，可传 `version`                                         |
| `build-fnpack` | `schedule` 每天 `5 3 * * *` UTC  | 构建并推送 fnpack（要求基础镜像已存在）                          |
| `build-wails3` | `schedule` 每天 `5 4 * * *` UTC  | 构建并推送 wails3（要求基础镜像已存在）                          |
| `build-wails2` | `schedule` 每天 `5 5 * * *` UTC  | 构建并推送 wails2（要求基础镜像已存在）                          |
| `build-fyne`   | `schedule` 每天 `5 6 * * *` UTC  | 构建并推送 fyne（要求基础镜像已存在）                            |
| `build-mygo`   | `schedule` 每天 `5 7 * * *` UTC  | 构建并推送 mygo（要求基础镜像已存在）                            |
| `build-gio`    | `schedule` 每天 `5 8 * * *` UTC  | 构建并推送 gio（要求基础镜像已存在）                             |
| `build-nsgo`   | `schedule` 每天 `5 9 * * *` UTC  | 构建并推送 nsgo（要求基础镜像已存在）                            |
| `build-viva`   | `schedule` 每天 `5 10 * * *` UTC | 构建并推送 viva（要求基础镜像已存在）                            |
| `build-asuka`  | `schedule` 每天 `5 11 * * *` UTC | 构建并推送 asuka（要求基础镜像已存在）                           |
| 以上全部       | `workflow_dispatch`              | 手动构建，可传 `version` 与对应 `<变体>_version` / `bun_version` |

GitHub 也按同样的节奏跑，变体按上面的时间依次执行；各变体 workflow 都会等基础镜像标签出现（最多 5 分钟）。

同一 workflow、同一分支的多次触发会串行排队：不取消正在运行的旧 run，最多 100 个 `pending` 按 FIFO 等待；十个 workflow 之间不互斥，它们的先后仍只靠上面的定时错开保证。配置与约束见 [GitHub Actions 与 GHCR — 并发与排队](../github.md#并发与排队)。

## 按钮、权限与输入（CNB）

`.cnb/web_trigger.yml` 定义手动入口：

| 按钮                                | event                      | 权限                       | 输入                                                                                |
|-------------------------------------|----------------------------|----------------------------|-------------------------------------------------------------------------------------|
| 打包 Golang 镜像（多架构）          | `web_trigger_build_golang` | owner / master / developer | `version`：留空（动态跟最新稳定或 RC）/ 1.27 / 1.27.3 / 1.28rc1 / 1.28beta2         |
| 打包 Golang + fnpack 镜像（多架构） | `web_trigger_build_fnpack` | owner / master / developer | `version`：同上；`fnpack_version`：留空 / 1.3.4                                     |
| 打包 Golang + wails3 镜像（多架构） | `web_trigger_build_wails3` | owner / master / developer | `version`：同上；`wails3_version`：留空 / v3.1.0 / v3.0.0-beta.34                   |
| 打包 Golang + wails2 镜像（多架构） | `web_trigger_build_wails2` | owner / master / developer | `version`：同上；`wails2_version`：留空 / v2.17.1 / 2.17.1                          |
| 打包 Golang + fyne 镜像（多架构）   | `web_trigger_build_fyne`   | owner / master / developer | `version`：同上；`fyne_version`：留空 / v1.7.4 / 1.7.4（CLI 版本）                  |
| 打包 Golang + mygo 镜像（多架构）   | `web_trigger_build_mygo`   | owner / master / developer | `version`：同上；`mygo_version`：留空 / v0.8.1 / 0.8.1；`bun_version`：留空 / 1.4.4 |
| 打包 Golang + gio 镜像（多架构）    | `web_trigger_build_gio`    | owner / master / developer | `version`：同上；`gio_version`：留空 / v0.10.3 / 0.10.3                             |
| 打包 Golang + nsgo 镜像（多架构）   | `web_trigger_build_nsgo`   | owner / master / developer | `version`：同上；`nsgo_version`：留空 / v0.0.0-20251115000000-abcdef123456          |
| 打包 Golang + viva 镜像（多架构）   | `web_trigger_build_viva`   | owner / master / developer | `version`：同上；`viva_version`：留空 / v0.6.4 / 0.6.4                              |
| 打包 Golang + asuka 镜像（多架构）  | `web_trigger_build_asuka`  | owner / master / developer | `version`：同上；`asuka_version`：留空 / v0.1.1 / 0.1.1                             |
| 生成 Code Wiki                      | `web_trigger_codewiki`     | owner / master / developer | 无                                                                                  |

`event` 必须与 workflow 文件里的事件键逐字一致，否则按钮点下去不会产生流水线。`<变体>_version` 留空表示先解析上游最新版本，再以 `--build-arg` 传入。正式版基座走 `@latest` / `<pkg>/latest`；预发布基座（`RESOLVE_PRE=yes`）则把候选版本按 semver 取最高（同 base 下正式版优先于 rc/beta/alpha，只有更高 base 的 rc 才胜出），因此不会用旧 rc 覆盖已发布的正式版：

- `fnpack_version` 用 Dockerfile 的 `FNPACK_VERSION`（当前 `1.3.4`，上游没有 latest 查询接口，暂作为最新版本）。
- `wails3_version` 解析 `go list -m github.com/wailsapp/wails/v3@latest`（如 `v3.1.0`）；`wails2_version` 解析 `github.com/wailsapp/wails/v2@latest`（如 `v2.17.1`）。
- `wails3-wake-cli` 没有按钮输入：脚本读两份 `Dockerfile.wails3` 的 `ARG WAILS3_WAKE_VERSION`（默认 `latest`），再解析 `go list -m cnb.cool/dtapp/wails3-wake@latest`（如 `v1.0.0-beta.3`），结果写进 `wails3_wake_version`。
- `fyne_version` 解析 `fyne.io/tools@latest`（如 `v1.7.4`；上游把 `v1.26.0` / `v1.26.1` 标了 retract，不要当成新版本）。
- `mygo_version` 解析 `github.com/egoist/mygo@latest`（如 `v0.8.1`），`bun_version` 解析 npm 上的 `bun` 最新版（如 `1.4.4`；预发布基座走 `dist-tags` + `pick_highest_npm`）。
- `gio_version` 解析 `gioui.org/cmd@latest`（gogio CLI，如 `v0.10.3`）。
- `nsgo_version` 解析 `github.com/nsgo-dev/nsgo@latest`（上游无 tag，得到伪版本，如 `v0.0.0-20251115000000-abcdef123456`）。
- `viva_version` 解析 `github.com/vivaui/viva@latest`（如 `v0.6.4`）。
- `asuka_version` 解析 `github.com/egoist/asuka@latest`，并先探针一次（只读 release 的 `SHA256SUMS`，确认官方预编译二进制已发布）；装不上就降一个 patch 版本重试一次（见 [../asuka/README.md](../asuka/README.md#asuka-版本策略)）。

解析失败都回退对应 Dockerfile 的 `<变体>_VERSION` 默认值（默认都是 `latest`），解析逻辑与网络源见 [mirrors.md](mirrors.md)。

## imports 的坑

CNB workflow 用远程 import 引入组织仓库的环境变量：

```yaml
imports:
  - https://cnb.cool/dtapp/envs/-/blob/main/docker.yml
```

**不要把构建脚本放进 imports**：imports 会对被引入的文件做变量处理，脚本里的 `${...}` 会被改写成带引号的字面量。脚本由 `source .cnb/scripts/build-*.sh` 直接执行即可。脚本里还保留了一段自检探针，被改写时会立刻停下并报错。

## 构建阶段

CNB 的每个变体都是三条并行 pipeline（`build-<变体>-amd64` / `build-<变体>-arm64` / `build-<变体>-merge`），由同一事件触发。结构见 [../cnb.md](../cnb.md#构建方式原生双架构--合并)。

CNB 的 `build-golang` 流水线：

1. 两条 build pipeline 分别跑在 `cnb:arch:amd64` / `cnb:arch:arm64:v8` 原生 Runner 上，`STAGE=build ARCH=<arch>`：`source .cnb/scripts/build-golang.sh` 只构建并推送 `<go 版本>-linux-<arch>`，成功后 `cnb:resolve`。
2. merge pipeline 先 `cnb:await` 两个架构，再 `STAGE=merge`：合并多架构清单、冒烟、提升标签、写 `.cnb/annotation.json`。
3. `cnbcool/annotations` 插件把元数据写成 commit annotation。

CNB 的 `build-fnpack` 流水线：

1. 两条 build pipeline 先登录并等待 `<registry>/<repo>:<go 版本>` 存在，再 `FROM` 基础镜像构建单架构、推 `<版本>-linux-<arch>`。
2. merge pipeline 合并清单、冒烟、提升 fnpack 标签、写 `.cnb/annotation-fnpack.json`。
3. 同样由 `cnbcool/annotations` 写入 commit annotation。

其余变体的流水线结构同 fnpack，只是脚本、元数据文件与解析的版本变量不同。

GitHub 的十个 workflow 都是两段：`build` 作业跑在原生矩阵 `amd64`（ubuntu-26.04）/ `arm64`（ubuntu-26.04-arm）上，`prepare.sh` → buildx → `source .github/scripts/build-*.sh`（`STAGE=build`），只推 `<go 版本>-linux-<arch>`；`merge` 作业（`needs: build`，ubuntu-26.04）再跑 `STAGE=merge` 合并清单、冒烟、提升标签，写 Step Summary + artifact。

## 标签提升顺序

golang 流水线：

```text
amd64 / arm64 两条原生流水线各构建 golang:<版本>-linux-<arch>
merge 等两者就绪：合并成 golang:<版本>（多架构 index）
冒烟 golang（amd64）
校验 OCI version 标签
提升 golang:<major.minor> 与 golang:latest
写元数据
```

变体流水线（fnpack 为例，其余同构）：

```text
amd64 / arm64 两条原生流水线各构建 golang/fnpack:<版本>-linux-<arch>（FROM golang:<版本>）
merge 等两者就绪：合并成 golang/fnpack:<版本>
冒烟 fnpack（amd64）
校验 OCI version 标签
只有 golang:<tag> 也指向本次 <版本> 时，才提升 fnpack:<tag>
写元数据
```

任何一步失败都会停在原地：该镜像的 `latest` / `<major.minor>` 不会动。变体的移动标签额外受基础镜像约束，不会跑到基础镜像前面（详见 [tags.md](tags.md#发布顺序)）。

## 冒烟约定

- 冒烟统一在 merge 阶段跑 amd64，用 `docker run` 起新容器，不受层缓存影响。
- 每个变体先断言「继承成功」：`go version` 与基座一致，`go` / `node` / `pnpm` / `sqlc` / `golangci-lint` / `tar` / `gzip` / `zip` / `unzip` / `pkg-config` 等仍在。
- 再断言「自己装上的东西」：`pkg-config --exists` / `ldconfig -p` / `gst-inspect-1.0` 等系统库检查，以及 `go version -m <二进制>` 读到的模块版本等于本次目标版本（回退 `latest` 时只验证可执行）。
- 最后断言「不该出现的 CLI 不存在」：变体之间互不混装。
- 基座额外断言 `date +%z` 为 `+0800`、运行时 git 放开逻辑、以及工具版本命令可执行。

各变体具体的 `.pc` 列表、运行库清单与版本断言写在各自 README 的「冒烟断言」一节：

| 镜像   | 冒烟断言                                                                  |
|--------|---------------------------------------------------------------------------|
| golang | [../golang/build.md](../golang/build.md#冒烟断言)                         |
| fnpack | 见 [../fnpack/README.md](../fnpack/README.md)（fnpack 可执行 + 继承成功） |
| wails3 | [../wails3/README.md](../wails3/README.md#冒烟断言)                       |
| wails2 | [../wails2/README.md](../wails2/README.md#冒烟断言)                       |
| fyne   | [../fyne/README.md](../fyne/README.md#冒烟断言)                           |
| mygo   | [../mygo/README.md](../mygo/README.md#冒烟断言)                           |
| gio    | [../gio/README.md](../gio/README.md#冒烟断言)                             |
| nsgo   | [../nsgo/README.md](../nsgo/README.md#冒烟断言)                           |
| viva   | [../viva/README.md](../viva/README.md#冒烟断言)                           |
| asuka  | [../asuka/README.md](../asuka/README.md)                                  |

镜像源差异（CNB 走 DaoCloud / 腾讯云，GitHub 直连官方）见 [mirrors.md](mirrors.md)。
