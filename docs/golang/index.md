# 分册索引

| 文档                                     | 内容                                              |
|------------------------------------------|---------------------------------------------------|
| [README.md](README.md)                   | 一页速查：基座镜像里有什么、地址、怎么拉          |
| [dockerfile.md](dockerfile.md)           | 基座 Dockerfile 逐段解析、版本变量、镜像源开关    |
| [build.md](build.md)                     | 本地构建、多架构构建、CI 构建流程、冒烟断言、缓存 |
| [getting-started.md](getting-started.md) | 在 Go 项目、前端项目、FnOS 打包里的用法           |

## 共用机制

基座与九个变体共享的部分统一放在 [../common/](../common/README.md)，本目录不重复：

| 文档                                                         | 内容                                                |
|--------------------------------------------------------------|-----------------------------------------------------|
| [../common/images.md](../common/images.md)                   | 十个镜像分别装了什么、彼此关系、怎么选              |
| [../common/tags.md](../common/tags.md)                       | 镜像地址、标签契约、发布顺序、用 digest 固定产物    |
| [../common/metadata.md](../common/metadata.md)               | 构建元数据键、`apt_versions`、徽章、GitHub artifact |
| [../common/ci.md](../common/ci.md)                           | CNB / GitHub 事件矩阵、手动按钮、构建阶段、标签提升 |
| [../common/mirrors.md](../common/mirrors.md)                 | GitHub 与 CNB 的下载源差异、各依赖的镜像顺序        |
| [../common/maintenance.md](../common/maintenance.md)         | 各组件版本升级与日常构建的含义                      |
| [../common/troubleshooting.md](../common/troubleshooting.md) | 常见失败与排查步骤                                  |

变体专属内容（版本策略、容器内编译、专属元数据键与冒烟断言）在各自的镜像目录：[fnpack](../fnpack/index.md)、[wails3](../wails3/README.md)、[wails2](../wails2/README.md)、[fyne](../fyne/README.md)、[mygo](../mygo/README.md)、[gio](../gio/README.md)、[nsgo](../nsgo/README.md)、[viva](../viva/README.md)、[asuka](../asuka/README.md)。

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
- 改标签规则或冒烟断言时，两侧对应的 `build-*.sh` 都要改。
- 只改平台胶水（变量来源、镜像源、元数据落地）时，各改各的。
- 文档与实现冲突时，以 Dockerfile 和脚本为准，并回头修文档。
- 提交前跑 `make format && make lint-shell`。

完整同步清单见 [../common/maintenance.md](../common/maintenance.md#同步检查清单)。
