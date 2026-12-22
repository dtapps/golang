# CNB 流水线（平台层）

> 和 [GitHub Actions 与 GHCR](github.md) 对称的一篇：讲 CNB 侧怎么触发、镜像地址从哪来、元数据怎么落地、与另一侧差在哪。

## 目录与职责

| 路径                          | 职责                                                                                                                                                                                                                                         |
|-------------------------------|----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `.cnb.yml`                    | 仅 `include` 列表；各镜像的 cron（每天 00:05 golang、04:05 wails3、07:05 mygo、09:05 nsgo、10:05 viva；周一/三/五 03:05 fnpack、周一/四 06:05 fyne、周一 05:05 wails2、周一 08:05 gio、周一 11:05 asuka）与手动按钮都在对应 `build-*.yml` 内 |
| `.cnb/workflows/`             | 构建、扫描、评审、文档生成、知识库                                                                                                                                                                                                           |
| `.cnb/docker/`                | CNB 侧的 Dockerfile（golang / fnpack / wails3 / wails2 / fyne / mygo / gio / nsgo / viva / asuka）                                                                                                                                           |
| `.cnb/scripts/`               | CNB 侧的构建脚本（golang / fnpack / wails3 / wails2 / fyne / mygo / gio / nsgo / viva / asuka 各一份）与构建记录脚本 `announce-build.sh`                                                                                                     |
| `.cnb/web_trigger.yml`        | 手动按钮、权限、输入项                                                                                                                                                                                                                       |
| `.cnb/annotation.json`        | golang 构建元数据（`.gitignore` 已排除），由 annotation 插件读取                                                                                                                                                                             |
| `.cnb/annotation-fnpack.json` | fnpack 构建元数据（`.gitignore` 已排除）                                                                                                                                                                                                     |
| `.cnb/annotation-wails3.json` | wails3 构建元数据（`.gitignore` 已排除）                                                                                                                                                                                                     |
| `.cnb/annotation-wails2.json` | wails2 构建元数据（`.gitignore` 已排除）                                                                                                                                                                                                     |
| `.cnb/annotation-fyne.json`   | fyne 构建元数据（`.gitignore` 已排除）                                                                                                                                                                                                       |
| `.cnb/annotation-mygo.json`   | mygo 构建元数据（`.gitignore` 已排除）                                                                                                                                                                                                       |
| `.cnb/annotation-gio.json`    | gio 构建元数据（`.gitignore` 已排除）                                                                                                                                                                                                        |
| `.cnb/annotation-nsgo.json`   | nsgo 构建元数据（`.gitignore` 已排除）                                                                                                                                                                                                       |
| `.cnb/annotation-viva.json`   | viva 构建元数据（`.gitignore` 已排除）                                                                                                                                                                                                       |
| `.cnb/annotation-asuka.json`  | asuka 构建元数据（`.gitignore` 已排除）                                                                                                                                                                                                      |
| `.cnb/security/`              | 代码扫描配置                                                                                                                                                                                                                                 |

GitHub 侧有一份对应的实现（`.github/`），两边不互相引用，见文末「跨平台同步」。

## 镜像地址不是写死的

CNB 在构建环境里注入一组内置变量（[官方文档](https://docs.cnb.cool/zh/build/build-in-env.md)），脚本据此拼出镜像名：

| 变量                      | 用途                                        |
|---------------------------|---------------------------------------------|
| `CNB_DOCKER_REGISTRY`     | registry 主机（本仓库是 `docker.cnb.cool`） |
| `CNB_REPO_SLUG_LOWERCASE` | 仓库路径（本仓库是 `dtapp/golang`，全小写） |
| `CNB_TOKEN_USER_NAME`     | `docker login` 用户名                       |
| `CNB_TOKEN`               | `docker login` 密码                         |
| `CNB_COMMIT`              | 写进 OCI `revision` 标签                    |
| `CNB_REPO_URL_HTTPS`      | 写进 OCI `source` / `url` 标签              |

拼装规则（`.cnb/scripts/build-golang.sh` / `build-fnpack.sh` / `build-wails3.sh` / `build-wails2.sh` / `build-fyne.sh` / `build-mygo.sh` / `build-gio.sh` / `build-nsgo.sh` / `build-viva.sh` / `build-asuka.sh`）：

```sh
IMAGE="${CNB_DOCKER_REGISTRY}/${CNB_REPO_SLUG_LOWERCASE}"          # golang
FNPACK_IMAGE="${IMAGE}/fnpack"                                     # golang/fnpack
WAILS3_IMAGE="${IMAGE}/wails3"                                     # golang/wails3
WAILS2_IMAGE="${IMAGE}/wails2"                                     # golang/wails2
FYNE_IMAGE="${IMAGE}/fyne"                                         # golang/fyne
MYGO_IMAGE="${IMAGE}/mygo"                                         # golang/mygo
GIO_IMAGE="${IMAGE}/gio"                                           # golang/gio
NSGO_IMAGE="${IMAGE}/nsgo"                                         # golang/nsgo
VIVA_IMAGE="${IMAGE}/viva"                                         # golang/viva
ASUKA_IMAGE="${IMAGE}/asuka"                                       # golang/asuka
```

所以文档里出现的 `docker.cnb.cool/dtapp/golang` 只是**本仓库当前的实际值**，不是脚本里写死的常量。fork 或改名后自动跟着变。

## 构建方式：原生双架构 + 合并

每个镜像都拆成三条并行 pipeline（同一事件触发，定义在各自的 `build-*.yml`）：

| pipeline             | Runner              | 做什么                                                                                         |
|----------------------|---------------------|------------------------------------------------------------------------------------------------|
| `build-<变体>-amd64` | `cnb:arch:amd64`    | `STAGE=build ARCH=amd64`：原生构建、推 `<版本>-linux-amd64`，成功后 `cnb:resolve`              |
| `build-<变体>-arm64` | `cnb:arch:arm64:v8` | `STAGE=build ARCH=arm64`：原生构建、推 `<版本>-linux-arm64`，成功后 `cnb:resolve`              |
| `build-<变体>-merge` | `cnb:arch:amd64`    | `cnb:await` 两个架构 → `STAGE=merge`：合并 OCI index、冒烟、提升可变标签、写元数据、发构建评论 |

- 不用 QEMU 跨架构：arm64 在原生 `cnb:arch:arm64:v8` 节点上构建，和 GitHub 侧的原生矩阵一致。
- `cnb:resolve` / `cnb:await` 是 CNB 内置任务，只能在同一事件触发的 pipeline 之间配对；一个 key 只能 resolve 一次，所以两个架构各用一个 key（`build-<变体>-amd64` / `build-<变体>-arm64`）。
- 任一架构构建失败时它不会执行 `cnb:resolve`，merge 侧会被死锁检测终止，不会把不完整的多架构清单当成功发出去。
- 合并沿用 Registry API 直接 PUT index（CNB 制品库不支持 `imagetools create` 的 blob 复制）：把两个单架构 index 的 `manifests` 原样拼起来，层 blob 不动。
- 层缓存按架构分开：`<镜像>:buildcache-amd64` / `<镜像>:buildcache-arm64`，两个原生 Runner 各一份。

## 触发矩阵

| 事件                                                                             | 定义位置                                                            | 产物                                                                                         |
|----------------------------------------------------------------------------------|---------------------------------------------------------------------|----------------------------------------------------------------------------------------------|
| `'crontab: 5 0 * * *'`                                                           | `.cnb/workflows/build-golang.yml` 的 `main`                         | 每天 00:05 构建 golang；不传 version                                                         |
| `'crontab: 5 3 * * 1,3,5'`                                                       | `.cnb/workflows/build-fnpack.yml` 的 `main`                         | 每周一、三、五 03:05 构建 fnpack（用 00:05 的基础镜像）                                      |
| `'crontab: 5 4 * * *'`                                                           | `.cnb/workflows/build-wails3.yml` 的 `main`                         | 每天 04:05 构建 wails3（用 00:05 的基础镜像）                                                |
| `'crontab: 5 5 * * 1'`                                                           | `.cnb/workflows/build-wails2.yml` 的 `main`                         | 每周一 05:05 构建 wails2（用 00:05 的基础镜像），见 [维护 — 日常构建](common/maintenance.md) |
| `'crontab: 5 6 * * 1,4'`                                                         | `.cnb/workflows/build-fyne.yml` 的 `main`                           | 每周一、四 06:05 构建 fyne（用 00:05 的基础镜像）                                            |
| `'crontab: 5 7 * * *'`                                                           | `.cnb/workflows/build-mygo.yml` 的 `main`                           | 每天 07:05 构建 mygo（用 00:05 的基础镜像）                                                  |
| `'crontab: 5 8 * * 1'`                                                           | `.cnb/workflows/build-gio.yml` 的 `main`                            | 每周一 08:05 构建 gio（用 00:05 的基础镜像）                                                 |
| `'crontab: 5 9 * * *'`                                                           | `.cnb/workflows/build-nsgo.yml` 的 `main`                           | 每天 09:05 构建 nsgo（用 00:05 的基础镜像）                                                  |
| `'crontab: 5 10 * * *'`                                                          | `.cnb/workflows/build-viva.yml` 的 `main`                           | 每天 10:05 构建 viva（用 00:05 的基础镜像）                                                  |
| `'crontab: 5 11 * * 1'`                                                          | `.cnb/workflows/build-asuka.yml` 的 `main`                          | 每周一 11:05 构建 asuka（用 00:05 的基础镜像）                                               |
| `web_trigger_build_golang`                                                       | `.cnb/workflows/build-golang.yml`                                   | 手动构建 golang，可传 `version`                                                              |
| `web_trigger_build_fnpack`                                                       | `.cnb/workflows/build-fnpack.yml`                                   | 手动构建 fnpack，可传 `version` / `fnpack_version`                                           |
| `web_trigger_build_wails3`                                                       | `.cnb/workflows/build-wails3.yml`                                   | 手动构建 wails3，可传 `version` / `wails3_version`                                           |
| `web_trigger_build_wails2`                                                       | `.cnb/workflows/build-wails2.yml`                                   | 手动构建 wails2，可传 `version` / `wails2_version`                                           |
| `web_trigger_build_fyne`                                                         | `.cnb/workflows/build-fyne.yml`                                     | 手动构建 fyne，可传 `version` / `fyne_version`                                               |
| `web_trigger_build_mygo`                                                         | `.cnb/workflows/build-mygo.yml`                                     | 手动构建 mygo，可传 `version` / `mygo_version` / `bun_version`                               |
| `web_trigger_build_gio`                                                          | `.cnb/workflows/build-gio.yml`                                      | 手动构建 gio，可传 `version` / `gio_version`                                                 |
| `web_trigger_build_nsgo`                                                         | `.cnb/workflows/build-nsgo.yml`                                     | 手动构建 nsgo，可传 `version` / `nsgo_version`                                               |
| `web_trigger_build_viva`                                                         | `.cnb/workflows/build-viva.yml`                                     | 手动构建 viva，可传 `version` / `viva_version`                                               |
| `web_trigger_build_asuka`                                                        | `.cnb/workflows/build-asuka.yml`                                    | 手动构建 asuka，可传 `version` / `asuka_version`                                             |
| `push`                                                                           | `.cnb/workflows/{sca,knowledge-base}.yml`                           | SCA 报告、知识库索引                                                                         |
| `pull_request`                                                                   | `.cnb/workflows/{code-review,cnb-sechook,code-security-config}.yml` | PR 评论、敏感信息统计、配置校验                                                              |
| `tag_push` / `web_trigger_codewiki`                                              | `.cnb/workflows/codewiki.yml`                                       | Code Wiki                                                                                    |
| `tag_push`                                                                       | `.cnb/workflows/knowledge-base.yml`                                 | 知识库索引（与 `push` 同一份 `cnbcool/knowledge-base` stage）                                |
| `issue.open` / `issue.close` / `issue.reopen` / `issue.update` / `issue.comment` | `.cnb/workflows/knowledge-base.yml`                                 | 知识库同步 Issue（`type: knowledge:update`，`issueSyncEnabled: true`）                       |

定时任务在各 `build-*.yml` 的 `main` 键下声明，所以只对默认分支生效；时间按 `Asia/Shanghai` 解释。每份 workflow 用单文件 YAML 锚点（`.build_<镜像>: &build_<镜像>`）让 cron 与手动按钮共用同一份 job 定义——CNB 的锚点不支持跨文件，所以锚点必须和事件写在同一个文件里。

## 按钮、权限与输入

`.cnb/web_trigger.yml` 定义手动入口，`event` 必须与 workflow 文件里的事件键逐字一致：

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

`version` 留空时脚本会动态跟随最新 Go：解析 `golang:1-trixie` 的最新正式版，再探测官方 RC 浮动通道 `golang:<下一 minor>-rc-trixie`（如 `golang:1.28-rc-trixie` → `go1.28rc1`），存在就切到 RC 构建并只滚 `<minor>-rc` / `<minor>-beta` 通道标签；显式填 `1.27` / `1.27.3` / `1.28rc1` 时跳过探测。预发布基座还会把工具 版本解析切到 `RESOLVE_PRE=yes`（`-versions` + `pick_highest`：同 base 正式版优先，只有更高 base 的 rc 才胜出）。

fnpack / wails3 按钮都要求对应版本的基础镜像已经推送。`fnpack_version` 留空表示使用 Dockerfile 的 `FNPACK_VERSION`（当前 `1.3.4`，上游没有 latest 查询接口，暂作为最新版本）；`wails3_version` 留空表示解析上游最新稳定 tag（`go list -m github.com/wailsapp/wails/v3@latest`，例如 `v3.1.0`），解析失败时回退 `latest` 交给 `go install`。wails3 镜像里的 `wails3-wake-cli` 没有按钮输入，版本固定读 Dockerfile 的 `ARG WAILS3_WAKE_VERSION`（默认 `latest`），构建前用 `go list -m cnb.cool/dtapp/wails3-wake@latest` 解析成具体 tag。

wails2 按钮同样要求对应版本的基础镜像已经推送；`wails2_version` 留空表示解析上游最新稳定 tag（`go list -m github.com/wailsapp/wails/v2@latest`，例如 `v2.17.1`），解析失败时回退 `latest` 交给 `go install`。镜像装 GTK3 / WebKit2GTK 4.1，构建应用时要加 `-tags webkit2_41`。

fyne 按钮同样要求对应版本的基础镜像已经推送；`fyne_version` 留空表示解析上游最新稳定 tag（`go list -m fyne.io/tools@latest`，例如 `v1.7.4`），解析失败时回退 `latest` 交给 `go install`。镜像装 OpenGL / X11 / Wayland 开发包，构建 Fyne 应用不需要额外 build tag；注意 `fyne.io/tools` 把 `v1.26.0` / `v1.26.1` 标了 retract（上游误发），不要把它们当成新版本。

mygo 按钮同样要求对应版本的基础镜像已经推送；`mygo_version` 留空表示解析上游最新稳定 tag（`go list -m github.com/egoist/mygo@latest`，例如 `v0.8.1`），`bun_version` 留空表示解析 npm 上的最新版（正式版基座 `npm view bun version`，预发布基座 `npm view bun dist-tags` + `pick_highest_npm`，例如 `1.4.4`），解析失败时都回退 `latest` 交给 `go install` / `npm install`。镜像装 GTK3 / WebKitGTK 4.1 开发包与无头运行库，mygo 的 Linux 后端纯 Go、运行期 `dlopen`，编译应用不需要额外 build tag。

gio 按钮同样要求对应版本的基础镜像已经推送；`gio_version` 留空表示解析上游最新稳定 tag（`go list -m gioui.org/cmd@latest`，例如 `v0.10.3`），解析失败时回退 `latest` 交给 `go install`。注意变体叫 gio、CLI 叫 `gogio`（模块 `gioui.org/cmd`），`gogio` 是打包工具（android / ios / tvos / js / windows / macos），没有 linux 目标也没有 `version` 子命令；镜像装 EGL/GLES、X11、Wayland、Vulkan 开发包与无头运行库，Dockerfile 第 1 层用 `pkg-config` 逐个断言这些开发包的 `.pc` 存在，缺一个就构建失败。

nsgo 按钮同样要求对应版本的基础镜像已经推送；`nsgo_version` 留空表示解析上游最新版本（`go list -m github.com/nsgo-dev/nsgo@latest`；v0.5.0 起有 tag，早期解析得到的是伪版本），解析失败时回退 `latest`。CLI 优先下载官方预编译二进制（`nsgo_<ver>_linux_{amd64,arm64}.tar.gz`，CNB 侧走 `GITHUB_MIRROR` 镜像），没有二进制才回退 `go install`。模块路径是 `github.com/nsgo-dev/nsgo`（`github.com/oneo-me/nsgo` 会重定向到这里）。镜像装 GTK4 / WebKitGTK 6.0 / GStreamer 开发包与无头运行库，Linux 后端纯 Go、运行期 `dlopen`，编译应用不需要额外 build tag。

viva 按钮同样要求对应版本的基础镜像已经推送；`viva_version` 留空表示解析上游最新稳定 tag（`go list -m github.com/vivaui/viva@latest`，例如 `v0.6.12`），解析失败时回退 `latest`。CLI 优先下载官方预编译二进制（`viva_v<ver>_linux_{amd64,arm64}.tar.gz`，CNB 侧走 `GITHUB_MIRROR` 镜像），没有二进制才回退 `go install`。镜像装 XCB / Vulkan 开发包与无头运行库，另带 GTK3 / WebKit2GTK 4.1（可选的 `vivagtk` 构建标记用）；Linux 默认后端是 XCB + Vulkan，编译应用不需要额外 build tag。它的定时排在 nsgo（09:05）之后 1 小时，即 10:05，距基座已过十小时，脚本按常规最多等基座 5 分钟。

asuka 按钮同样要求对应版本的基础镜像已经推送；`asuka_version` 留空表示解析上游最新稳定 tag（`go list -m github.com/egoist/asuka@latest`，例如 `v0.3.3`），解析失败时回退 `ASUKA_FALLBACK_VERSION`（`v0.1.0`）；装不上时脚本还会自动降一个 patch 版本重试一次（只降一次），细节见 [asuka/README.md](asuka/README.md)。镜像装 GTK4 / libadwaita 开发包与无头运行库，编译 Linux 桌面应用不需要额外 build tag。CLI 优先下载官方预编译二进制（`asuka-linux-{x64,arm64}.tar.gz`，CNB 侧走 `GITHUB_MIRROR` 镜像），没有二进制或下载失败才回退 `go install`；探针只读 release 的 `SHA256SUMS`，不现场编译。asuka 有 `version` 子命令但源码编译只打印 `dev`，冒烟用 `asuka --help`。它的定时任务每周一 11:05（Asia/Shanghai）执行。

## imports 与脚本执行

```yaml
imports:
  - https://cnb.cool/dtapp/envs/-/blob/main/docker.yml
env:
  STAGE: build # build 侧单架构；merge 侧写 merge
  ARCH: amd64 # 只在 STAGE=build 时传
stages:
  - name: 构建并推送 amd64 镜像
    script: |
      source .cnb/scripts/build-golang.sh
  - name: 通知合并流水线（amd64 就绪）
    type: cnb:resolve
    options:
      key: build-golang-amd64
```

- `STAGE` / `ARCH` 由 pipeline 的 `env` 传入；脚本据此决定「原生构建单架构并推 `<版本>-linux-<arch>`」还是「合并清单并发布」。

- 远程 import 是可变引用：`main` 一改 CI 行为就变，PR 里看不到，也无法审计。TODO 收敛到 `.cnb/envs/` 或钉 commit。
- **不要把构建脚本放进 imports**：imports 会对被引入文件做变量处理，脚本里的 `${...}` 会被改写成带引号的字面量。脚本自带自检探针，被改写时立刻报错。
- NPC 开关从私有仓库导入：`https://cnb.cool/dtapp/envs/-/blob/main/npc.yml` 提供 `NPC_ENABLED`；「发布构建评论」步骤用 `if: [ "${NPC_ENABLED:-}" = "true" ]` 控制，只有值为 `true` 才执行（建 Issue、更新正文、常规评论、周 / 月总结），否则整段跳过。`announce-build.sh` 自身不判断开关。

## 元数据

构建脚本分别写 `.cnb/annotation.json`（golang）、`.cnb/annotation-fnpack.json`（fnpack）、`.cnb/annotation-wails3.json`（wails3）、`.cnb/annotation-wails2.json`（wails2）、`.cnb/annotation-fyne.json`（fyne）、`.cnb/annotation-mygo.json`（mygo）、`.cnb/annotation-gio.json`（gio）、`.cnb/annotation-nsgo.json`（nsgo）、`.cnb/annotation-viva.json`（viva）与 `.cnb/annotation-asuka.json`（asuka），再由 `cnbcool/annotations` 写成 commit 元数据。README 徽章从下面这种地址读取：

```text
https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/{key}
```

常用 key：`image_version`、`golang_digest`、`fnpack_digest`、`fnpack_version`、`wails3_digest`、`wails3_version`、`wails3_wake_version`、`wails2_digest`、`wails2_version`、`fyne_digest`、`fyne_version`、`mygo_digest`、`mygo_version`、`bun_version`、`gio_digest`、`gio_version`、`nsgo_digest`、`nsgo_version`、`viva_digest`、`viva_version`、`asuka_digest`、`asuka_version`、`tools`、`built_at`。

`cnbcool/annotations` 目前只发 `:latest`，构建网络内也取不到 digest，所以插件引用暂时无法固定版本。发现插件行为变化时先看流水线日志。

## 构建记录 Issue

每个变体在 CNB 上有一条常驻 Issue（标题 `[镜像] <变体> 构建记录`），由 `.cnb/scripts/announce-build.sh` 维护。所有 `build-*.yml` 在「写入镜像元数据」之后调用同一个脚本，改行为只改脚本：

```yaml
- name: 发布构建评论
  if: |
    [ "${NPC_ENABLED:-}" = "true" ]
  image: cnbcool/cnb-cli
  allowFailure: true
  script: |
    sh .cnb/scripts/announce-build.sh wails3
```

- 第一次构建自动创建 Issue（标签 `构建记录`），之后复用同一条，不按天新建。
- 每次构建刷新正文里的「当前版本」（镜像、Go / 工具版本、digest、体积、构建时间）。
- 评论与正文里的构建时间按北京时间（`+08:00`）显示；annotation JSON 里的 `built_at` 保持 UTC（OCI 元数据惯例），只有面向人看的文字做转换。
- 只有版本号变化才追加评论，没有变化不评论。`golang` 记录 `golang_version` 与内置工具表，`mygo` 额外记录 `bun_version`，其余变体记录 `golang_version` 与自己的 `<变体>_version`。
- NPC 未开启时不发任何构建记录 Issue（也不发评论）：「发布构建评论」步骤用 `if: [ "${NPC_ENABLED:-}" = "true" ]` 拦截。`NPC_ENABLED` 由 `build-*.yml` 的 `imports` 从 `https://cnb.cool/dtapp/envs/-/blob/main/npc.yml` 注入；开启时每次构建建 / 更新 Issue，并在每条评论开头 `@<仓库路径>(构建播报员)`，让本仓库自定义的 NPC 根据版本变化和 annotation 整理面向使用者的更新说明。角色定义在 `.cnb/settings.yml` 的 `npc.roles`，提示词随仓库评审，不依赖外部 NPC 的行为。
- 评论末尾附上本次构建的完整 annotation JSON（可折叠），方便对照工具版本、digest、系统包等细节。
- 上一次版本写在评论开头的隐藏标记里（`<!-- build-announce-state:... -->`），脚本读最近一条带标记的评论做 diff。评论发出后删不掉，所以同一次构建重跑也不会重复评论。
- 周一额外发一条「周总结」（总结上一周），每月 1 号额外发一条「月总结」（总结上一个月），日期按 Asia/Shanghai 判断，都发在同一条变体 Issue 里。基线是上一次同名总结评论顶部的快照标记（`<!-- build-summary-state:weekly|monthly:<日期>:<版本快照> -->`）；首次没有基线时只记录当前版本、建立基线。周一与 1 号重合时合并成一条评论，当天重跑不会重复发。
- stage 用 `cnbcool/cnb-cli`（`cnb issues ...`）并 `allowFailure: true`：公告失败不影响镜像发布。
- 该功能只在 CNB 侧实现；GitHub 侧不维护对应的 Issue。

> 依赖构建阶段写出的 `.cnb/annotation[-<变体>].json`，stage 之间共享工作区。

## 镜像源

CNB 在国内，构建脚本把 GitHub Release 与 nodejs.org 下载指向 `https://files.m.daocloud.io`：

```sh
MIRROR="https://files.m.daocloud.io"
docker buildx build \
  --build-arg GITHUB_MIRROR="${MIRROR}" \
  --build-arg NODE_MIRROR="${MIRROR}" \
  ...
```

CNB 侧 APT / npm 使用腾讯云镜像，Go module 走「腾讯 → goproxy.cn → goproxy.io → direct」多源回退（5xx / 超时自动换源）；GitHub 侧 APT 与 Go module 用默认源。详见 [common/mirrors.md](common/mirrors.md)。

## 缓存

CNB 文档里的**节点文件缓存**（`docker.volumes` + `copy-on-write`）缓存的是流水线容器自己的目录。本仓库的 apt 与 `go install` 都发生在 `services: docker` 的 buildkit 里，挂不进去，所以用的是 **buildx 层缓存**（`--cache-to type=registry`），跨节点共享：

```sh
--cache-from type=registry,ref=<镜像>:buildcache-<arch>
--cache-to   type=registry,ref=<镜像>:buildcache-<arch>,mode=min
```

层缓存要生效，前提是 build-arg 的值跟着版本走，所以脚本会先在基础镜像里把 `latest` 解析成具体版本号再传入——否则缓存键永远是 `latest`，层会一直命中旧产物。细节见 [golang/build.md](golang/build.md#缓存)。

- 缓存按架构分开（`buildcache-amd64` / `buildcache-arm64`）：两个原生 Runner 并行构建，不能共用同一份缓存清单。
- 缓存清单是普通镜像 manifest，仓库页面会多出这两个标签，属正常现象。
- `CACHE=off` 关闭缓存并强制全量重建。
- 缓存导出失败（registry 不支持该 manifest）会自动去掉缓存重试一次。

## 扫描 / 评审与 IM 通知

安全扫描、AI 评审与 SCA 三条流水线的结果会推送到企业微信 / 飞书 / 钉钉。正文渲染统一收口到仓库级脚本 `scripts/ci/render-ci-notice.sh`（POSIX sh），替代早先内嵌在 YAML heredoc 里的实现：

| workflow                         | 子命令                  | 数据来源                                                              |
|----------------------------------|-------------------------|-----------------------------------------------------------------------|
| `.cnb/workflows/cnb-sechook.yml` | `sechook`               | `cnbcool/cnb-sechook` 写出的 `sec_overview.md`（完整扫描报告）        |
| `.cnb/workflows/code-review.yml` | `review`                | `cnbcool/code-review` 写出的 `code_review.json`（status + issues）    |
| `.cnb/workflows/sca.yml`         | `sca full` / `sca diff` | CNB OpenAPI 读 Commit Annotation（`sca.<capability>.<mode>.<field>`） |

每个子命令生成两份正文，分别适配三种 IM 的消息格式：

- `<name>_notice.md`：markdown 版，「查看详情」是 `[查看详情](URL)` 超链接 → 企业微信 `fromFile`、钉钉 `content`。
- `<name>_notice_feishu.json`：飞书 `post` 富文本（`查看详情` 为可点击 `a` 标签）。

三条流水线的共同约定：

- 通知 stage 放在 `endStages` 而非 `stages`：即使扫描门禁失败（stage 返回非零）通知仍会发出，且 `endStages` 失败不影响流水线状态。
- 渲染 stage 用统一预构建镜像 `docker.cnb.cool/dtapp/alpine:latest`（已装 `jq` / `curl` / `coreutils` / `tzdata`），时间按 `CNB_BUILD_START_TIME`（UTC）转北京时间。
- 三种 IM 的推送插件分别是 `tencentcom/wecom-message`（企业微信，单条上限 2048 字节）、`tencentcom/feishu-message`（飞书）、`tencentcom/dingtalk-bot-msg`（钉钉，`c_type: markdown`）。
- 企业微信 / 飞书 / 钉钉的 webhook 与 `DINGTALK_BOT_SECRET` 等密钥不放在本仓库，通过 `imports: https://cnb.cool/dtapp/envs/-/blob/main/webhook.yml` 从私有仓库导入。
- 脚本支持 `--self-test` 自检，改渲染逻辑时先本地跑一遍。
- 该脚本只在 CNB 侧使用；GitHub 侧没有对应的 IM 通知。

## 跨平台同步

`build-golang.sh`、`build-fnpack.sh`、`build-wails3.sh`、`build-wails2.sh`、`build-fyne.sh`、`build-mygo.sh`、`build-gio.sh`、`build-nsgo.sh`、`build-viva.sh`、`build-asuka.sh` 与 Dockerfile 在 CNB、GitHub 各有一份。改以下内容时两边都要改：

- 镜像里装什么、版本 ARG、清理逻辑
- 标签规则、提升顺序、冒烟断言
- 元数据 key（平台落地方式可以不同，内容应一致）

只改平台胶水时各改各的：

- CNB：`CNB_*` 变量、`imports`、`##[set-output]`、annotation 插件、`cnb:resolve` / `cnb:await` 三条 pipeline 的编排
- GitHub：Actions 上下文、原生 amd64/arm64 Runner 矩阵、buildx 初始化、Step Summary、artifact
