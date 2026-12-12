# 构建元数据与徽章

十条流水线各自把本次产物信息写成当前 commit 的 annotation（都不入库），README 徽章从这批 key 取值。跨镜像的地址与标签契约见 [tags.md](tags.md)，平台侧的写入与读取链路见 [../cnb.md](../cnb.md) 与 [../github.md](../github.md)。

## 写入链路

- CNB：构建结束后由 `cnbcool/annotations` 插件写成 commit annotation。
- GitHub：同样的 JSON 写进 Step Summary，并上传 artifact（`golang-annotation` / `fnpack-annotation` / `wails3-annotation` / `wails2-annotation` / `fyne-annotation` / `mygo-annotation` / `gio-annotation` / `nsgo-annotation` / `viva-annotation` / `asuka-annotation`，保留 30 天）。两侧核对以 artifact 为准。

| 镜像   | CNB                           | GitHub                           |
|--------|-------------------------------|----------------------------------|
| golang | `.cnb/annotation.json`        | `.github/annotation.json`        |
| fnpack | `.cnb/annotation-fnpack.json` | `.github/annotation-fnpack.json` |
| wails3 | `.cnb/annotation-wails3.json` | `.github/annotation-wails3.json` |
| wails2 | `.cnb/annotation-wails2.json` | `.github/annotation-wails2.json` |
| fyne   | `.cnb/annotation-fyne.json`   | `.github/annotation-fyne.json`   |
| mygo   | `.cnb/annotation-mygo.json`   | `.github/annotation-mygo.json`   |
| gio    | `.cnb/annotation-gio.json`    | `.github/annotation-gio.json`    |
| nsgo   | `.cnb/annotation-nsgo.json`   | `.github/annotation-nsgo.json`   |
| viva   | `.cnb/annotation-viva.json`   | `.github/annotation-viva.json`   |
| asuka  | `.cnb/annotation-asuka.json`  | `.github/annotation-asuka.json`  |

## 键

| 键                    | 含义                                                  |
|-----------------------|-------------------------------------------------------|
| `golang_image`        | golang 镜像全名                                       |
| `golang_digest`       | golang manifest list digest                           |
| `golang_size`         | amd64 压缩体积                                        |
| `golang_size_arm64`   | arm64 压缩体积                                        |
| `fnpack_image`        | fnpack 镜像全名                                       |
| `fnpack_digest`       | fnpack manifest list digest                           |
| `fnpack_size`         | amd64 压缩体积                                        |
| `fnpack_size_arm64`   | arm64 压缩体积                                        |
| `fnpack_version`      | 本次安装的 fnpack 版本                                |
| `wails3_image`        | wails3 镜像全名                                       |
| `wails3_digest`       | wails3 manifest list digest                           |
| `wails3_size`         | amd64 压缩体积                                        |
| `wails3_size_arm64`   | arm64 压缩体积                                        |
| `wails3_version`      | 本次安装的 wails3 CLI 版本（如 `v3.1.0`）             |
| `wails3_wake_version` | 本次安装的 wails3-wake-cli 版本（如 `v1.0.0-beta.3`） |
| `fyne_image`          | fyne 镜像全名                                         |
| `fyne_digest`         | fyne manifest list digest                             |
| `fyne_digest_short`   | fyne digest 前 12 位（徽章用）                        |
| `fyne_size`           | amd64 压缩体积                                        |
| `fyne_size_arm64`     | arm64 压缩体积                                        |
| `fyne_version`        | 本次安装的 fyne CLI 版本（如 `v1.7.4`）               |
| `mygo_image`          | mygo 镜像全名                                         |
| `mygo_digest`         | mygo manifest list digest                             |
| `mygo_digest_short`   | mygo digest 前 12 位（徽章用）                        |
| `mygo_size`           | amd64 压缩体积                                        |
| `mygo_size_arm64`     | arm64 压缩体积                                        |
| `mygo_version`        | 本次安装的 mygo CLI 版本（如 `v0.8.1`）               |
| `bun_version`         | 本次安装的 bun 版本（如 `1.4.4`）                     |
| `gio_image`           | gio 镜像全名                                          |
| `gio_digest`          | gio manifest list digest                              |
| `gio_digest_short`    | gio digest 前 12 位（徽章用）                         |
| `gio_size`            | amd64 压缩体积                                        |
| `gio_size_arm64`      | arm64 压缩体积                                        |
| `gio_version`         | 本次安装的 gogio CLI 版本（如 `v0.10.3`）             |
| `nsgo_image`          | nsgo 镜像全名                                         |
| `nsgo_digest`         | nsgo manifest list digest                             |
| `nsgo_digest_short`   | nsgo digest 前 12 位（徽章用）                        |
| `nsgo_size`           | amd64 压缩体积                                        |
| `nsgo_size_arm64`     | arm64 压缩体积                                        |
| `nsgo_version`        | 本次安装的 nsgo CLI 版本（无 tag 时为伪版本）         |
| `viva_image`          | viva 镜像全名                                         |
| `viva_digest`         | viva manifest list digest                             |
| `viva_digest_short`   | viva digest 前 12 位（徽章用）                        |
| `viva_size`           | amd64 压缩体积                                        |
| `viva_size_arm64`     | arm64 压缩体积                                        |
| `viva_version`        | 本次安装的 viva CLI 版本（如 `v0.6.4`）               |
| `image_version`       | 解析出的 Go 版本（与 `<go 版本>` 标签一致）           |
| `golang_version`      | 同上                                                  |
| `base_image`          | golang 元数据：上游 `golang:<版本>-<代号>`            |
| `base_digest`         | golang 元数据：上游基座 digest                        |
| `fnpack_base_image`   | fnpack 元数据：本次使用的基础镜像引用                 |
| `fnpack_base_digest`  | fnpack 元数据：基础镜像 digest                        |
| `wails3_base_image`   | wails3 元数据：本次使用的基础镜像引用                 |
| `wails3_base_digest`  | wails3 元数据：基础镜像 digest                        |
| `fyne_base_image`     | fyne 元数据：本次使用的基础镜像引用                   |
| `fyne_base_digest`    | fyne 元数据：基础镜像 digest                          |
| `mygo_base_image`     | mygo 元数据：本次使用的基础镜像引用                   |
| `mygo_base_digest`    | mygo 元数据：基础镜像 digest                          |
| `gio_base_image`      | gio 元数据：本次使用的基础镜像引用                    |
| `gio_base_digest`     | gio 元数据：基础镜像 digest                           |
| `nsgo_base_image`     | nsgo 元数据：本次使用的基础镜像引用                   |
| `nsgo_base_digest`    | nsgo 元数据：基础镜像 digest                          |
| `viva_base_image`     | viva 元数据：本次使用的基础镜像引用                   |
| `viva_base_digest`    | viva 元数据：基础镜像 digest                          |
| `built_at`            | 本次构建时间                                          |
| `source_date`         | 最后一次提交时间                                      |
| `revision`            | 提交 SHA                                              |

wails2 与 asuka 的键与上表同构，前缀分别换成 `wails2_` 与 `asuka_`（`wails2_image` / `wails2_digest` / `wails2_digest_short` / `wails2_size` / `wails2_size_arm64` / `wails2_version` / `wails2_base_image` / `wails2_base_digest`，`asuka_` 同理）。`_digest_short` 只在部分镜像里写，用于徽章。

## 每个工具的版本

golang 基座还会**逐个工具**写一份版本号：key 是 Dockerfile 里 `ARG` 名的小写形式（`GOLANGCI_LINT_VERSION` → `golangci_lint_version`），覆盖全部 18 个 `go install` 版本变量加 `upx_version` / `node_version` / `pnpm_version` / `cnb_cli_version` / `edgeone_version` / `wrangler_version` / `esa_cli_version`，共 25 个；apt 装的 `wixl` 没有 `ARG`，版本由冒烟容器里的 `dpkg-query -W` 带出，写成 `wixl_version`（取不到时为 `unknown`）。原来的单行汇总 `tools`（`upx=4.2.4 node=26.0.0 …`）保留不变，两种读法都能用：

```bash
jq -r '.golangci_lint_version' .github/annotation.json  # 单个工具
jq -r '.tools' .github/annotation.json                  # 全部（一行）
```

CNB 侧也可以直接按工具名出徽章：`https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/golangci_lint_version`。

这些值是**镜像里实际装上的版本**，不是构建前解析出来的目标版本：冒烟容器里用 `go version -m <二进制>` 读模块版本（`node -v` / `pnpm -v` / `upx --version` / `hugo version` 读 CLI，edgeone / wrangler / esa-cli 读 `<npm root -g>/<包>/package.json` 的 `version`），所以即使解析失败回退 `latest`、Dockerfile 装的是「构建当天最新」，元数据里写的仍是真实版本号。只有在镜像里也读不到时才会出现 `latest`。官方二进制的 `go version -m` 常常拿不到版本（报 `(devel)`）或带构建标记（`v1.13.0+dirty`），这类值会被剔除、退回解析出来的版本号，所以元数据里不会出现 `(devel)` / `+dirty`。

## apt_versions

十个镜像里凡是用 apt 装了系统包的（基座 + fyne / gio / mygo / wails2 / wails3 / nsgo / viva / asuka），都会再写一个 `apt_versions`：`包=版本` 用空格串成一行，包清单**从该镜像对应的 Dockerfile 自动提取**（`apt-get install` 那段，改 Dockerfile 后自动跟上），版本取自镜像内的 `dpkg` 数据库，查不到的包标 `absent`；完全没装 apt 包的镜像（fnpack）写成 `none`。基座保留构建期装的 `wget` / `xz-utils`（只清缓存、不卸载），两者都能读到实际版本。传递依赖不记，只记 Dockerfile 里显式列出的那一份。

## 徽章

徽章全部从 CNB commit annotation 取值，地址模板：

```text
https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/{key}
```

各镜像 README 顶部那排徽章对应的 key 是 `<变体>_version` / `<变体>_size` / `<变体>_size_arm64` / `<变体>_digest_short` / `image_version`（golang 基座是 `golang_size` / `golang_size_arm64` / `golang_digest_short` / `image_version`）。直接贴到自己 README 里可用：

```markdown
![变体版本](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/wails3_version)
![镜像大小](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/wails3_size)
![镜像摘要](https://cnb.cool/dtapp/golang/-/badge/annotation/commit/latest/wails3_digest_short)
```

几个使用注意：

- `commit/latest` 是「最新提交」这一维度，与镜像标签 `latest` 同名但无关。
- `type: ADD` 对同一 commit 是覆盖语义：同名 key 只保留最后一次构建。要长期锁定某次产物，记下当时的 `<变体>_digest` 并按 digest 拉取（见 [tags.md](tags.md)）。
- 徽章显示灰色 `unknown` 通常意味着：这次构建失败（`cnbcool/annotations` 那步没跑）、key 从未写入，或体积解析拿到了非镜像清单（日志里会有「体积解析失败」警告）。
- `_digest_short` 只用于核对，不能用于 `docker pull`；固定产物请用完整 `_digest`。
