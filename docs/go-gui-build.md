# go-gui-build：在 GitHub Actions 里构建 GUI 应用

> [`action.yml`](../action.yml)（仓库根目录）的使用文档：一个 composite action，在 **Linux / macOS / Windows 原生 runner** 上检查 Go、按 framework 安装 CLI（固定 pin）、执行命令并把产物上传为 artifact。全程不拉镜像、不起容器。本页只讲怎么用：输入契约、命令解析、十个 framework 各自的完整示例，以及一份可直接抄的三平台 workflow。镜像里装了什么见 [golang/dockerfile.md](golang/dockerfile.md)（镜像供「直接 `docker run`」的场景用，本 action 不依赖它），标签与 digest 见 [common/tags.md](common/tags.md)。

## 为什么有它

要解决的问题：CI 工作流里到处手写「装 wails3 / wails2 / fyne / gogio / mygo / fnpack / nsgo / viva / asuka」——每个应用仓库重复一遍，版本各不相同、装法各不相同，漂移了也看不出来。

- **三平台统一**：Linux / macOS / Windows 都在原生 runner 上跑同一套逻辑——检查 Go（缺失即报错）→ 按 framework 装 CLI → 执行命令 → 上传产物。应用仓库的 workflow 不用写安装步骤。
- **原生产物**：不靠交叉编译，各平台各装各的 CLI，产物保持可签名、可打包。
- **可缓存**：开启 `cache=true` 后 CLI 二进制缓存到 runner，第二次起跳过安装。

代价：Linux 上带 cgo 的 framework（wails / fyne / gio / mygo / nsgo / viva / asuka）需要 GTK / WebKit / GL 等系统库，本 action 只装 CLI 不装系统库，这些库要调用方 / runner 自备（纯 Go 的 framework 不受影响）。

## 它做什么、不做什么

| 做                                                           | 不做                                                                                     |
|--------------------------------------------------------------|------------------------------------------------------------------------------------------|
| 按 `framework` 选默认命令与 CLI、拼命令串                    | 不安装任何系统依赖、不动软件源——**也不装 Go**（有就用，缺失/太旧报错）                   |
| 全平台原生执行**同一份**命令串，产物可签名、可打包           | 不做「全 Linux 交叉编译发版」：交叉产出的 macOS 二进制未签名，不适合发布链路             |
| `cache=true` 时缓存 CLI 二进制，命中则跳过安装               | 不做 macOS 公证 / Windows signtool（需要证书 secrets，调用方后续步骤）                   |
| `package=true` 时把打包命令串进 build，产物按 `bin-dir` 上传 | 不做 docker-in-docker 交叉编译（`wails3 task setup:docker` / fyne-cross 是调用方扩展点） |

只做这一个通用 action，不做十个、不造合并镜像；只服务 GitHub 侧，CNB / GitLab 侧自己维护调用胶水（见 [github.md](github.md)）。

## 快速开始：第三方应用仓库怎么用

这是给「别人」用的：action 在本仓库**根目录**（`action.yml`），你的应用仓库 **一行 `uses:` 直接引用**，不需要拷贝任何文件。引用名就是标准短名 `owner/repo@ref`（和 `actions/checkout@v4` 同一种形态）。本仓库是 Public， 任何人可引用。十个 framework 的可直接抄的示例文件在 [`.github/examples/go-gui-build/`](../.github/examples/go-gui-build/)。

在**你的应用仓库**的 workflow 里：

```yaml
name: build
on: push
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: dtapps/golang@main          # 版本 tag 亦可
        with:
          framework: wails3
          bin-dir: build/bin
```

三个容易搞混的点：

| 问题                   | 答案                                                                                                                             |
|------------------------|----------------------------------------------------------------------------------------------------------------------------------|
| 要 checkout 吗？       | 示例里没有：action 只负责构建，检出代码属于你的 workflow；从零写 workflow 时先加一步 `actions/checkout`                          |
| `uses:` 指向谁？       | 指向**本仓库**（`dtapps/golang`）。`uses: ./` 只在本仓库内自测时用；拷到你的仓库后必须换成 `dtapps/golang@main`（版本 tag 亦可） |
| 版本能写 `latest` 吗？ | **action 的 git ref 不能写 `latest`**（仓库没有 `latest` 分支/tag），用 `main` / 版本 tag                                        |

### `@` 后面填什么（ref）

| ref                                 | 适用             | 说明                                       |
|-------------------------------------|------------------|--------------------------------------------|
| `main`                              | 尝鲜 / 内部      | 跟随仓库最新，不用打标签就能用             |
| `go-gui-build-v1`（版本 tag，推荐） | 生产             | 发版式引用，升级时改版本号；打标签后即可用 |
| commit SHA                          | 生产（严格复现） | 钉死唯一提交，升级需手动换 SHA             |

给本仓库打标签（发布 action 版本）：

```sh
git tag go-gui-build-v1
git push origin go-gui-build-v1
```

（git 命令请自行执行。）CLI 版本由 `*_CLI_PIN` 控制，升级时把本仓库的 pin、action 的 git ref 一起升；与镜像 `Dockerfile` 里的 `*_VERSION` 也要同步（见 AGENTS.md 的 CLI 版本两处同步规则）。

## 输入

必填：

| 输入        | 说明                                                                                                                                                                         |
|-------------|------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `framework` | 框架变体与默认命令 / CLI 选择器：`wails3` \| `wails2` \| `fyne` \| `gio` \| `golang` \| `fnpack` \| `mygo` \| `nsgo` \| `viva` \| `asuka`。不在枚举内打印 `::error::` 并退出 |

选填：

| 输入                | 默认     | 说明                                                                                                                                                                                                                                                                                                                                                                                                                       |
|---------------------|----------|----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `working-directory` | `.`      | `go.mod` / `Taskfile.yml` 所在目录，相对仓库根；绝对路径直接报错                                                                                                                                                                                                                                                                                                                                                           |
| `build-command`     | 空       | 覆盖默认 build 命令（多条命令可 `&&` 串联）                                                                                                                                                                                                                                                                                                                                                                                |
| `install-command`   | 空       | **覆盖**默认 CLI 安装命令；留空用 framework 默认的 `go install`。要固定版本优先用 `*_CLI_PIN` env                                                                                                                                                                                                                                                                                                                          |
| `tools`             | 空       | 额外工具，逗号分隔的**枚举**：20 个 Go 工具（`task` / `nfpm` / `goreleaser` / `ent` / `entc` / `sqlc` / `golangci-lint` / `govulncheck` / `shfmt` / `dockerfmt` / `yamlfmt` / `gojq` / `sql-formatter` / `gotestsum` / `markdownfmt` / `jsonfmt` / `gocover-cobertura` / `gcov2lcov` / `gh` / `hugo`，走通用安装器 `scripts/install-tool.sh`）、`nsis`（仅 Windows，执行 `scripts/install-nsis.ps1`）；十个 framework 通用 |
| `nsis-version`      | `latest` | NSIS 版本（`tools` 含 `nsis` 时使用，仅 Windows）：`latest` 用 SourceForge RSS 解析最新（约 1 秒），解析失败回退 `3.13`                                                                                                                                                                                                                                                                                                    |
| `cache`             | `false`  | 是否缓存已装的二进制：CLI（framework + `tools`）与 Windows 的 NSIS；开启后第二次起跳过安装 / 下载，默认关闭                                                                                                                                                                                                                                                                                                                |
| `package-command`   | 空       | 覆盖默认打包命令                                                                                                                                                                                                                                                                                                                                                                                                           |
| `package`           | `false`  | 是否追加打包命令（`true` / `false`，其他值报错）                                                                                                                                                                                                                                                                                                                                                                           |
| `setup-only`        | `false`  | 只装环境不构建：所有平台 `go install` CLI 并导出 `PATH` 给后续步骤；Linux 需自备 GUI 系统库                                                                                                                                                                                                                                                                                                                                |
| `bin-dir`           | `bin`    | 产物目录（相对 `working-directory`），随 artifact 上传                                                                                                                                                                                                                                                                                                                                                                     |
| `artifact-name`     | 空       | artifact 名称；留空 = `<framework>-<OS>`（如 `wails3-Linux`、`wails3-macOS`）                                                                                                                                                                                                                                                                                                                                              |
| `native-shell`      | `bash`   | run 步骤的 shell；Windows 上命令需要 PowerShell 时设 `pwsh`                                                                                                                                                                                                                                                                                                                                                                |

## 命令解析

action 第一步按 framework 生成三组命令，**全平台共用同一份解析结果**，case 只写一遍：

| framework | build                         | install                                                                          | package          |
|-----------|-------------------------------|----------------------------------------------------------------------------------|------------------|
| `wails3`  | `wails3 build`                | `go install …/v3/cmd/wails3@<pin>`                                               | `wails3 package` |
| `wails2`  | `wails build`                 | `go install github.com/wailsapp/wails/v2/cmd/wails@<pin>`                        | `wails package`  |
| `fyne`    | `go build ./...`              | `go install fyne.io/tools/cmd/fyne@<pin>`                                        | `fyne package`   |
| `mygo`    | `go build ./...`              | `go install github.com/egoist/mygo/cmd/mygo@<pin>` 且 `npm install -g bun@<pin>` | 空               |
| `fnpack`  | `go build ./...`              | 下载官方二进制（linux / darwin / windows）                                       | 空               |
| `nsgo`    | `go build ./...`              | `go install github.com/nsgo-dev/nsgo/cmd/nsgo@<pin>`                             | 空               |
| `viva`    | `go build ./...`              | `go install github.com/vivaui/viva/cmd/viva@<pin>`                               | 空               |
| `gio`     | `go build ./...`              | `go install gioui.org/cmd/gogio@<pin>`                                           | 空               |
| `golang`  | `go build ./...`              | 空                                                                               | 空               |
| `asuka`   | `asuka build --platform <os>` | `go install …/cmd/asuka@<pin>`                                                   | 空               |

覆盖与追加规则：

1. 三个 `*-command` 输入**非空时**覆盖对应默认值；
2. `tools` 是**枚举**（逗号分隔，支持 20 个 Go 工具 + `nsis`）：Go 工具走通用安装器 `scripts/install-tool.sh <tool> <pin>`（`task` 先下载官方预编译二进制、失败才 `go install`，其余工具直接 `go install`；追加在默认安装之后，版本用同名 `<TOOL>_CLI_PIN` env 钉）；`nsis` 走 `scripts/install-nsis.ps1`（专用 Windows 步骤 `Install NSIS`，非 Windows 只打 warning）；非法值报 `::error::`；新增工具要同时改 `action.yml` 的 `tools` 描述、`scripts/install-tool.sh` 的工具表与 `resolve-commands.sh` 的 `GO_TOOLS`；
3. `package=true` 且 package 命令非空时，把 build 与 package 用 `&&` 串成一条命令执行；
4. `package=true` 但无 package 命令（如 `golang`）：跳过打包并打 `::notice::`。

默认由 action 按 framework 装对应 CLI（就是上表的 install 命令）；要换装法或版本用 `install-command` 覆盖，或用 `*_CLI_PIN` env 钉版本。镜像 `Dockerfile` 里预装的 CLI 与本 action 的 pin 是两套来源，改动要同步（见 AGENTS.md）。

### CLI 版本 pin 点

默认全部跟 `latest`；要可复现就在 workflow 用同名 env 钉具体 tag（如 job 级 `env: WAILS3_CLI_PIN: v3.1.0`）。

framework CLI：

| 变量                  | 默认     | 说明                                                                                                  |
|-----------------------|----------|-------------------------------------------------------------------------------------------------------|
| `WAILS3_CLI_PIN`      | `latest` | wails3 CLI                                                                                            |
| `WAILS3_WAKE_CLI_PIN` | `latest` | wails3-wake-cli（读写 wails.yaml；对应镜像 `WAILS3_WAKE_VERSION`，cnb.cool 模块拉不到时只告警不阻断） |
| `WAILS2_CLI_PIN`      | `latest` | wails2 CLI                                                                                            |
| `FYNE_CLI_PIN`        | `latest` | fyne CLI（`fyne.io/tools/cmd/fyne`）                                                                  |
| `MYGO_CLI_PIN`        | `latest` | mygo CLI（`github.com/egoist/mygo/cmd/mygo`）                                                         |
| `BUN_CLI_PIN`         | `latest` | mygo 默认 Web 模板用的 bun（随 `framework: mygo` 一起装，对应镜像 `BUN_VERSION`）                     |
| `GIO_CLI_PIN`         | `latest` | gio 的打包 CLI gogio（`gioui.org/cmd/gogio`，随 `framework: gio` 一起装，对应镜像 `GIO_VERSION`）     |
| `NSGO_CLI_PIN`        | `latest` | nsgo CLI（上游无 tag，解析为伪版本）                                                                  |
| `VIVA_CLI_PIN`        | `latest` | viva CLI（`github.com/vivaui/viva`）                                                                  |
| `ASUKA_CLI_PIN`       | `latest` | asuka CLI（`github.com/egoist/asuka`）                                                                |
| `FNPACK_CLI_PIN`      | `1.3.4`  | **例外**：官方下载 URL 必须带具体版本号                                                               |

`tools` 里的 Go 工具（仅在 `tools` 含对应工具时安装；变量名 = 工具名大写、连字符换下划线 + `_CLI_PIN`）：

| 变量                        | 默认     | 对应 `tools` 值     |
|-----------------------------|----------|---------------------|
| `TASK_CLI_PIN`              | `latest` | `task`              |
| `NFPM_CLI_PIN`              | `latest` | `nfpm`              |
| `GORELEASER_CLI_PIN`        | `latest` | `goreleaser`        |
| `ENT_CLI_PIN`               | `latest` | `ent`               |
| `ENTC_CLI_PIN`              | `latest` | `entc`              |
| `SQLC_CLI_PIN`              | `latest` | `sqlc`              |
| `GOLANGCI_LINT_CLI_PIN`     | `latest` | `golangci-lint`     |
| `GOVULNCHECK_CLI_PIN`       | `latest` | `govulncheck`       |
| `SHFMT_CLI_PIN`             | `latest` | `shfmt`             |
| `DOCKERFMT_CLI_PIN`         | `latest` | `dockerfmt`         |
| `YAMLFMT_CLI_PIN`           | `latest` | `yamlfmt`           |
| `GOJQ_CLI_PIN`              | `latest` | `gojq`              |
| `SQL_FORMATTER_CLI_PIN`     | `latest` | `sql-formatter`     |
| `GOTESTSUM_CLI_PIN`         | `latest` | `gotestsum`         |
| `MARKDOWNFMT_CLI_PIN`       | `latest` | `markdownfmt`       |
| `JSONFMT_CLI_PIN`           | `latest` | `jsonfmt`           |
| `GOCOVER_COBERTURA_CLI_PIN` | `latest` | `gocover-cobertura` |
| `GCOV2LCOV_CLI_PIN`         | `latest` | `gcov2lcov`         |
| `GH_CLI_PIN`                | `latest` | `gh`                |
| `HUGO_CLI_PIN`              | `latest` | `hugo`              |

有 `latest` 时缓存键按 ISO 周换，所以不会被缓存永远冻在第一次装到的版本上。所有 pin（framework CLI + tools）都进缓存键，改任一 pin 都会触发重装。

> fyne 的 install 走 `fyne.io/tools/cmd/fyne`：旧路径 `fyne.io/fyne/v2/cmd/fyne` 已迁出，只剩弃用提示桩，装出来执行不了 `fyne package`。与镜像 `Dockerfile.fyne` 保持一致。

## 十个 framework 怎么用

十个变体 = `golang` 基座 + `fnpack` / `wails3` / `wails2` / `fyne` / `mygo` / `gio` / `nsgo` / `viva` / `asuka` 九个变体。`uses:` 和参数结构完全一样，只换 `framework`（和构建模式的命令覆盖 / `bin-dir`）； `uses` 里的 `@main` 是 git ref（版本 tag 亦可）。

两种用法：

- **setup-only（示例默认）**：只装 CLI，后续步骤自己跑命令；
- **构建模式（不传 setup-only）**：action 内构建 / 打包 / 上传，命令默认值见下表。

| framework | 安装的 CLI       | 构建模式默认命令                                                    | `bin-dir`   |
|-----------|------------------|---------------------------------------------------------------------|-------------|
| `golang`  | 无               | `go build ./...` 不落盘 → `go build -o bin/app ./cmd/app`           | `bin`       |
| `fnpack`  | fnpack（二进制） | 同上落盘到 `dist`；打 `.fpk` 用 `fnpack build` 覆盖 package         | `dist`      |
| `wails3`  | wails3           | `wails3 build` / `wails3 package` 直接用                            | `build/bin` |
| `wails2`  | wails            | `wails build` / `wails package` 直接用（可选 `-tags`）              | `build/bin` |
| `fyne`    | fyne             | `go build ./...` 不落盘 → `go build -o bin/app ...`；`fyne package` | `bin`       |
| `gio`     | gogio            | `go build ./...` 不落盘 → `go build -o bin/app .`                   | `bin`       |
| `mygo`    | mygo + bun       | `go build ./...` 只做编译检查 → `mygo build`                        | 按项目      |
| `nsgo`    | nsgo             | `go build ./...` 只做编译检查 → `go build -o bin/app .`             | 按项目      |
| `viva`    | viva             | `go build ./...` 只做编译检查 → `go build -o bin/app .`             | 按项目      |
| `asuka`   | asuka            | `asuka build --platform linux/mac/windows`（按 runner 自动选）      | 按项目      |

> 构建模式下有个共通的坑：默认 `go build ./...` 只做编译检查、不产出文件，而上传步骤是 `if-no-files-found: error`——这类 framework 必须用 `build-command` 带 `-o` 落盘， 或把 `bin-dir` 指向项目已有的产物目录。

### golang（纯 Go，不装 CLI）

- setup-only：不装额外 CLI（Go 由调用方准备），后续自己 `go build`
- 构建模式：默认 `go build ./...` 不落盘，要用 `-o` 指定产物再配 `bin-dir` 上传
- 完整示例：[golang.yml](../.github/examples/go-gui-build/golang.yml)

```yaml
- name: 准备环境
  uses: dtapps/golang@main
  with:
    framework: golang
    setup-only: true
- name: 构建
  run: go build -o bin/app ./cmd/app
```

### fnpack（打 .fpk）

- setup-only：下载官方二进制（linux / darwin / windows，amd64 + arm64）并导出 PATH；地址规则见 [fnpack 官方文档](https://developer.fnnas.com/docs/cli/fnpack/)
- 构建模式：原生编译 + `fnpack build` 打包，产物在 `dist/`
- `.fpk` 由 `fnpack build` 读项目里的打包清单产出（清单格式以 fnpack 官方文档为准）， 惯例和二进制一起放 `dist/`（见 [fnpack/getting-started.md](fnpack/getting-started.md)）
- Windows 上二进制保存为 `fnpack.exe`（官方 URL 没有 `.exe` 后缀）
- 完整示例：[fnpack.yml](../.github/examples/go-gui-build/fnpack.yml)

```yaml
- name: 准备环境
  uses: dtapps/golang@main
  with:
    framework: fnpack
    setup-only: true
- name: 构建并打包
  run: |
    go build -trimpath -ldflags="-s -w" -o dist/app .
    fnpack build
```

### wails3

- setup-only：装 `wails3`（pin `WAILS3_CLI_PIN`）与 `wails3-wake-cli`（pin `WAILS3_WAKE_CLI_PIN`，与镜像侧 `WAILS3_WAKE_VERSION` 同步；cnb.cool 模块在公网 runner 上拉不到时只告警，不影响 wails3 构建）
- 构建走 Taskfile，官方两个入口：`wails3 task <name>`（CLI 内嵌 runner）或裸 `task <name>`。想用裸入口就传 `tools: task`（任何 framework 都适用，版本由 `TASK_CLI_PIN` 控制）
- 后续自己 `wails3 build` / `wails3 package`，或 `task build` / `task dev` 等 Taskfile 任务
- 构建模式：默认命令同上，产物在 `build/bin`，tag 时 `package=true`
- 完整示例：[wails3.yml](../.github/examples/go-gui-build/wails3.yml)

```yaml
- name: 准备环境
  uses: dtapps/golang@main
  with:
    framework: wails3
    setup-only: true
- name: 构建并打包
  run: |
    wails3 build
    wails3 package
```

### wails2

- setup-only：装 `wails`（pin `WAILS2_CLI_PIN`），后续自己 `wails build` / `wails package`
- 走 GTK3 旧路径时 `-tags webkit2_41` 必须显式写进命令（wails 会转成 EXTRA_TAGS 传给底层 Taskfile；action 不猜 tag）
- 完整示例：[wails2.yml](../.github/examples/go-gui-build/wails2.yml)

```yaml
- name: 准备环境
  uses: dtapps/golang@main
  with:
    framework: wails2
    setup-only: true
- name: 构建并打包
  run: |
    wails build
    wails package
```

### fyne

- setup-only：装 `fyne`（pin `FYNE_CLI_PIN`），后续自己 `go build` / `fyne package`
- 构建模式：默认 `go build ./...`（不落盘）+ `fyne package`；`fyne package` 的产物 （`.tar.xz` / `.app` / `.exe`）落在 working-directory 根，要进 artifact 就在 `package-command` 里指定输出
- 完整示例：[fyne.yml](../.github/examples/go-gui-build/fyne.yml)

```yaml
- name: 准备环境
  uses: dtapps/golang@main
  with:
    framework: fyne
    setup-only: true
- name: 构建并打包
  run: |
    go build -o bin/app ./cmd/app
    fyne package
```

### gio

- setup-only：装 `gogio`（pin `GIO_CLI_PIN`，模块 `gioui.org/cmd/gogio`），后续自己 `go build`
- Linux 桌面程序就是普通 `go build` + cgo；`gogio` 是打包工具，**没有 linux 目标**，跨平台打包要额外 SDK
- 构建模式：默认 `go build ./...` 不落盘 → 用 `-o`
- 完整示例：[gio.yml](../.github/examples/go-gui-build/gio.yml)

```yaml
- name: 准备环境
  uses: dtapps/golang@main
  with:
    framework: gio
    setup-only: true
- name: 构建
  run: go build -o bin/app .
```

### mygo

- setup-only：装 `mygo`（pin `MYGO_CLI_PIN`）与 `bun`（pin `BUN_CLI_PIN`，mygo 默认 Web 模板跑 `bun run ...`），后续自己 `mygo build`
- 构建模式：默认 `go build ./...` 只做编译检查，真正构建用 `build-command: mygo build`； 产物目录以 mygo 项目约定为准，用 `bin-dir` 对准
- 完整示例：[mygo.yml](../.github/examples/go-gui-build/mygo.yml)

```yaml
- name: 准备环境
  uses: dtapps/golang@main
  with:
    framework: mygo
    setup-only: true
- name: 构建
  run: mygo build
```

### nsgo

- 三平台原生构建，action 装 `nsgo` CLI；Linux 上 GTK4 / WebKitGTK 6.0 / GStreamer 等系统库要 runner 自备；
- Linux 后端纯 Go、运行期 `dlopen`，编译应用不需要 build tag；上游无 tag，`@latest` 解析为伪版本，要复现请钉伪版本；
- 完整示例：[nsgo.yml](../.github/examples/go-gui-build/nsgo.yml)

```yaml
- name: 准备环境
  uses: dtapps/golang@main
  with:
    framework: nsgo
    setup-only: true
- name: 构建
  run: go build -o bin/app .
```

### viva

- 三平台原生构建，action 装 `viva` CLI；Linux 上 XCB / Vulkan 与可选 GTK3 / WebKit2GTK 4.1 壳层要 runner 自备；
- 默认 purego 后端不需要 cgo；需要 WebView / GTK3 原生控件时在 `build-command` 里加 `-tags vivagtk`；
- `viva --version` 可打印版本；完整示例：[viva.yml](../.github/examples/go-gui-build/viva.yml)

```yaml
- name: 准备环境
  uses: dtapps/golang@main
  with:
    framework: viva
    setup-only: true
- name: 构建
  run: go build -o bin/app .
```

### asuka

- 三平台原生构建，action 装 `asuka` CLI；Linux 上 GTK4 / libadwaita 开发包与无头运行库要 runner 自备；
- 默认 `build` 按 runner 自动选 `--platform linux|mac|windows`（注意 macOS 写 `mac` 不是 `darwin`），要交叉编译其它目标请用 `build-command` 覆盖；
- asuka 没有 `version` 子命令，`Print CLI versions` 步骤会提示用 `go version -m` 读取版本；
- 完整示例：[asuka.yml](../.github/examples/go-gui-build/asuka.yml)

```yaml
- name: 准备环境
  uses: dtapps/golang@main
  with:
    framework: asuka
    setup-only: true
- name: 构建
  run: asuka build --platform linux
```

## 执行流程

全平台（Linux / macOS / Windows）走同一套步骤，没有平台分支：

| 步骤                    | 做什么                                                                                                                                             |
|-------------------------|----------------------------------------------------------------------------------------------------------------------------------------------------|
| 1. Resolve commands     | 解析 framework → build / install / package 三组命令 + 缓存键                                                                                       |
| 2. Check Go             | 有 Go 就继续，没有直接报错；**不安装、不校验版本**                                                                                                 |
| 3. Cache CLI            | `cache=true` 才跑：恢复 `$(go env GOPATH)/bin`                                                                                                     |
| 4. Verify CLI           | `cache=true` 才跑：缓存命中但二进制缺失则删坏缓存、放行重装                                                                                        |
| 5. Install CLI          | install 命令非空且（缓存未命中或校验发现坏缓存）才跑；shell = native-shell                                                                         |
| 6. Export CLI path      | 把 `$(go env GOPATH)/bin` 写进 `GITHUB_PATH`，后续步骤可用 CLI                                                                                     |
| 7. Cache / Install NSIS | 仅 Windows、`tools` 含 `nsis`：`Cache NSIS`（`cache=true` 才跑）+ `Install NSIS`（脚本 `scripts/install-nsis.ps1`，命中缓存跳过下载）              |
| 8. Print CLI versions   | 把实际版本打进日志（信息步骤，失败不阻断）                                                                                                         |
| 9. Build                | 构建模式（`setup-only != true`）才跑：在 working-directory 下执行 build 命令串，shell = native-shell，`CGO_ENABLED=1`                              |
| 10. artifact / 上传     | 构建模式才跑：名称 = `artifact-name` 或 `<framework>-<OS>`；`actions/upload-artifact` path = working-directory/bin-dir，`if-no-files-found: error` |

实现细节：

- 全平台同一份命令串、同一套步骤；不再有 `uses:` 镜像引用或 `docker run`（composite action 的 `uses:` 也不支持表达式拼动态 tag）。
- 工作目录就是 checkout 后的 runner 工作区 + `working-directory`（相对路径），不硬编码容器内路径。
- `setup-only=true` 时只跑到 Export CLI path（含 NSIS 步骤），不跑 Build / artifact / 上传。

### CLI 的作用域

- **三平台一致**：CLI 都装在 runner 上，并把 `$(go env GOPATH)/bin` 写进 `GITHUB_PATH`，所以 action 之后的步骤可以直接用这些命令（构建模式与 setup-only 都一样）。

想复用 CLI 跑自己的构建，直接用 `setup-only: true`（见下一节）即可，不需要别的处理方式。

### 像 setup-go 一样用（`setup-only`）

`setup-only: true` 只做「装 CLI + 导出 PATH」，不构建、不上传：

```yaml
steps:
  - name: 准备环境
    uses: dtapps/golang@main
    with:
      framework: wails3
      setup-only: true
  - name: 使用
    run: |
      wails3 build
      wails3 package
```

三个平台行为一致。**Linux 要注意系统库**：runner 上没有 GTK/WebKit/GL 等开发包，本 action 只装 CLI，wails / fyne / gio / mygo / nsgo / viva / asuka 的**编译**仍然需要这些库——要么 runner 自带，要么自己 `apt install`。纯 Go 的 framework（`golang` / `fnpack`）不受影响。

示例文件：见下方「示例 workflow 文件」。

### 速度：哪些能省、哪些省不了

| 场景                 | 耗时大头                    | action 的处理                                                    |
|----------------------|-----------------------------|------------------------------------------------------------------|
| setup-only（三平台） | 编译 CLI（几十秒 ~ 2 分钟） | 缓存 `~/go/bin`，键 = `framework + 全部 CLI pin`；命中就跳过安装 |
| 构建模式（三平台）   | 同上 + 编译应用             | 同上；编译速度取决于 runner 是否已备好 GUI 系统库                |

- 缓存默认**关闭**（`cache: false`），需要加速重复构建时显式开 `cache: true`；
- 开启后缓存两类东西：`$(go env GOPATH)/bin`（framework CLI + `tools` 二进制，键 = 各 pin + tools + 周戳）与 Windows 的 NSIS 解压目录（键 = `nsis-version`，`latest` 时带周戳）；
- 开启后：改任一 CLI pin 或 `tools` 都会换缓存键，自动重新安装；
- 开启后：默认 `latest` 时缓存键带 ISO 周戳（如 `-2026-46`），每周自动刷新一次，不会永远用第一次装到的版本；全部 pin 成具体 tag 后周戳消失；
- 装完会打一段 `--- 工具版本 ---`（framework CLI + `tools` + `go` 的实际版本），用来核对 pin 与缓存内容；
- `FYNE_CLI_PIN=latest` 这类键不变，会一直复用首次装好的二进制，要升级就改 pin；
- 缓存按 `runner.os` + `runner.arch` 隔离；
- `Check Go` 只检查有没有 Go：有就继续，没有直接报错（Go 由调用方负责，比如先跑 `actions/setup-go`），不校验版本。

## 与本仓库镜像的关系

本 action 不引用、不拉取镜像：CLI 都是原生安装的。本仓库的十个 GHCR 镜像供「直接 `docker run` 一个装好 GUI 依赖的环境」的场景使用，与本 action 是两条独立的路径：

| 场景                            | 用哪个                                                                         |
|---------------------------------|--------------------------------------------------------------------------------|
| CI 里编排构建、三平台产物       | 本 action（`uses: dtapps/golang@<ref>`），原生 runner + CLI pin                |
| 本地 / CI 里要一个现成 GUI 环境 | `ghcr.io/dtapps/golang[/<framework>]:<tag>`，直接 `docker run`（系统库已装齐） |

两条路径的 CLI 版本来自不同变量（`action.yml` 的 `*_CLI_PIN` vs 镜像构建脚本的 `*_VERSION`），改动要同步，见 AGENTS.md 的 CLI 版本两处同步规则。镜像标签与 digest 见 [common/tags.md](common/tags.md)。

## 示例 workflow 文件

十个 framework 各有一份完整、可直接抄的 workflow，放在 [`.github/examples/go-gui-build/`](../.github/examples/go-gui-build/)（文件名 = framework）：

| 示例文件                                                  | framework | 模式       | 后续步骤                          |
|-----------------------------------------------------------|-----------|------------|-----------------------------------|
| [golang.yml](../.github/examples/go-gui-build/golang.yml) | `golang`  | setup-only | `go build -o bin/app ./cmd/app`   |
| [fnpack.yml](../.github/examples/go-gui-build/fnpack.yml) | `fnpack`  | setup-only | `go build …` + `fnpack build`     |
| [wails3.yml](../.github/examples/go-gui-build/wails3.yml) | `wails3`  | setup-only | `wails3 build` / `wails3 package` |
| [wails2.yml](../.github/examples/go-gui-build/wails2.yml) | `wails2`  | setup-only | `wails build` / `wails package`   |
| [fyne.yml](../.github/examples/go-gui-build/fyne.yml)     | `fyne`    | setup-only | `go build …` / `fyne package`     |
| [gio.yml](../.github/examples/go-gui-build/gio.yml)       | `gio`     | setup-only | `go build -o bin/app .`           |
| [mygo.yml](../.github/examples/go-gui-build/mygo.yml)     | `mygo`    | setup-only | `mygo build`                      |
| [nsgo.yml](../.github/examples/go-gui-build/nsgo.yml)     | `nsgo`    | setup-only | `go build -o bin/app .`           |
| [viva.yml](../.github/examples/go-gui-build/viva.yml)     | `viva`    | setup-only | `go build -o bin/app .`           |
| [asuka.yml](../.github/examples/go-gui-build/asuka.yml)   | `asuka`   | setup-only | `asuka build --platform …`        |

每个文件的公共结构：

- 十个示例统一是两个 step：**准备环境**（`setup-only: true`，装 CLI）→ **使用**（`run:` 自己跑构建 / 打包）；
- `fnpack` 从官方地址下载二进制（linux / darwin / windows 都有），不走 `go install`；
- Linux 需要自备 GUI 系统库（GTK / WebKit / GL），action 会在 Linux 上打 warning；
- 在本仓库自测时把 `uses: dtapps/golang@main` 换成 `uses: ./`。

## 边界与注意

- **不需要登录**：本 action 不拉镜像，不涉及 GHCR 登录。若你另外用 `docker run` 拉私有 GHCR 镜像，那是调用方自己的事（先 `docker login`、job 加 `permissions: packages: read`）。
- **产物目录**：上传用 `if-no-files-found: error`。默认命令不产出文件时（`go build ./...` 只做编译检查），用 `build-command` 写进 bin-dir（如 `go build -o bin/ ./cmd/...`），或调整 `bin-dir`。
- **wails 系产物**：wails2 / wails3 的产物在 `build/bin`（Taskfile 约定，以应用仓库为准），调用时把 `bin-dir` 设为 `build/bin`。`fyne package` 的产物在工作目录根，需要时用 `package-command` 指定输出或打包后自行移动。
- **build tag**：wails2 的 `-tags webkit2_41`（GTK3/WebKit2GTK 4.1 旧路径）之类必须显式写进 `build-command`（wails 会转成 EXTRA_TAGS 传给底层 Taskfile）；action 不隐式猜 tag。
- **working-directory**：必须相对仓库根（`.`、`app`、`./app` 均可），绝对路径报错。
- **签名与公证**：macOS 公证 / Windows signtool 需要证书 secrets，作为调用方在本 action 之后的步骤。
- **交叉编译**：`wails3 task setup:docker` / fyne-cross 需要 docker-in-docker，action 不启用，需要时在调用方 job 自行编排。
- **Go 由调用方负责**：action 不装 Go、不校验版本；有 Go 就用，没有直接报错。托管 runner 自带 Go，自托管 runner 记得先 `actions/setup-go`。
- **额外工具**：`tools` 支持 20 个 Go 工具 + `nsis`（清单见上方输入契约与 pin 表），全平台通用；例如想用裸 `task` 入口就传 `tools: task`（版本由 `TASK_CLI_PIN` 控制）。非 Go 工具（node / pnpm / upx / wrangler / edgeone / esa-cli / cnb-cli）请用各自的官方 action 或 `actions/setup-node`，本 action 不负责安装。

## 事实来源

- action 实现：`action.yml`（仓库根目录）
- 示例 workflow：`.github/examples/go-gui-build/{golang,fnpack,wails3,wails2,fyne,gio,mygo,nsgo,viva,asuka}.yml`
- 通用工具安装器：`scripts/install-tool.sh`（`tools` 的 20 个 Go 工具；内置工具表，二进制优先 + `go install` 兜底，新增工具要三处同步：`action.yml` 的 `tools` 描述、本脚本工具表、`resolve-commands.sh` 的 `GO_TOOLS`）
- NSIS 安装脚本：`scripts/install-nsis.ps1`（`tools: nsis`，仅 Windows）
- 镜像内容与标签：`.github/docker/Dockerfile.*`、`.github/scripts/build-*.sh`（见 [common/tags.md](common/tags.md)）
- 文档与脚本冲突时，以脚本和 Dockerfile 为准，并回头修文档（见 [文档索引](README.md)）。
