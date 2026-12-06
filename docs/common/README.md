# 共用文档

十个镜像共享同一套构建机制：地址与标签、CI 流水线、元数据与徽章、镜像源、维护与排错。这些内容与具体变体无关，统一放在本目录；各镜像目录只写自己独有的内容（镜像里装了什么、版本策略、专属用法、专属冒烟断言）。

| 你要做的事                                       | 看这里                                   |
|--------------------------------------------------|------------------------------------------|
| 十个镜像分别装了什么、彼此关系、怎么选           | [images.md](images.md)                   |
| 镜像地址、标签契约、发布顺序、用 digest 固定产物 | [tags.md](tags.md)                       |
| 构建元数据键、徽章地址、`unknown` 排查           | [metadata.md](metadata.md)               |
| CI 事件矩阵、手动按钮、构建阶段、标签提升、冒烟  | [ci.md](ci.md)                           |
| 国内 / 海外下载源、`curl` 验证地址               | [mirrors.md](mirrors.md)                 |
| 升级 Go / 工具 / 各变体 CLI、日常构建、同步清单  | [maintenance.md](maintenance.md)         |
| 构建失败排查、本地复现 CI                        | [troubleshooting.md](troubleshooting.md) |

## 各镜像自己的文档

| 镜像            | 文档入口                                   |
|-----------------|--------------------------------------------|
| `golang`        | [../golang/README.md](../golang/README.md) |
| `golang/fnpack` | [../fnpack/index.md](../fnpack/index.md)   |
| `golang/wails3` | [../wails3/README.md](../wails3/README.md) |
| `golang/wails2` | [../wails2/README.md](../wails2/README.md) |
| `golang/fyne`   | [../fyne/README.md](../fyne/README.md)     |
| `golang/mygo`   | [../mygo/README.md](../mygo/README.md)     |
| `golang/gio`    | [../gio/README.md](../gio/README.md)       |
| `golang/nsgo`   | [../nsgo/README.md](../nsgo/README.md)     |
| `golang/viva`   | [../viva/README.md](../viva/README.md)     |
| `golang/asuka`  | [../asuka/README.md](../asuka/README.md)   |

基座镜像的 Dockerfile 逐段解析、本地构建与快速上手分别在 [../golang/dockerfile.md](../golang/dockerfile.md)、[../golang/build.md](../golang/build.md)、[../golang/getting-started.md](../golang/getting-started.md)。

## 事实来源

| 事实                     | 来源                                                                                                                          |
|--------------------------|-------------------------------------------------------------------------------------------------------------------------------|
| 镜像里装什么             | `.cnb/docker/Dockerfile.{golang,fnpack,wails3,wails2,fyne,mygo,gio,nsgo,viva,asuka}`（GitHub 侧同名文件在 `.github/docker/`） |
| 版本号                   | Dockerfile 里的 `ARG`（两个平台各一份）                                                                                       |
| 标签怎么打、什么时候提升 | `.cnb/scripts/`、`.github/scripts/` 下各自的 `build-{golang,fnpack,wails3,wails2,fyne,mygo,gio,nsgo,viva,asuka}.sh`           |
| 谁触发                   | `.cnb.yml`、`.cnb/workflows/`、`.github/workflows/`、`.cnb/web_trigger.yml`                                                   |
| 构建元数据               | `.cnb/annotation*.json`、`.github/annotation*.json`（CI 生成，不入库）                                                        |

## 维护约定

- 改镜像内容时，`.cnb/docker/` 与 `.github/docker/` 两份 Dockerfile 都要改。
- 改标签规则或冒烟断言时，两侧对应的 `build-golang.sh` / `build-fnpack.sh` / `build-wails3.sh` / `build-wails2.sh` / `build-fyne.sh` / `build-mygo.sh` / `build-gio.sh` / `build-nsgo.sh` / `build-viva.sh` / `build-asuka.sh` 都要改。
- 只改平台胶水（变量来源、镜像源、元数据落地）时，各改各的。
- 文档与实现冲突时，以 Dockerfile 和脚本为准，并回头修文档。
