# 十个镜像

十个镜像共用一套 Go 工具链，区别只在于各自多装的 CLI 与系统库。

| 镜像            | 额外内容                                                                                  | 典型用途                                       |
|-----------------|-------------------------------------------------------------------------------------------|------------------------------------------------|
| `golang`        | 无                                                                                        | Go 编译、golangci-lint、前端依赖、deb/rpm 打包 |
| `golang/fnpack` | `fnpack`                                                                                  | 在上一行的基础上给 FnOS 打 `.fpk` 包           |
| `golang/wails3` | GTK4/WebKitGTK 开发包 + 桌面 Schema + `nsis`（`makensis`） + `wails3` / `wails3-wake-cli` | 在容器里编译 Wails v3 桌面应用                 |
| `golang/wails2` | GTK3/WebKit2GTK 4.1 开发包 + `wails` CLI                                                  | 在容器里编译 Wails v2 桌面应用                 |
| `golang/fyne`   | OpenGL/X11/Wayland 开发包 + `fyne` CLI                                                    | 在容器里编译 Fyne 桌面应用                     |
| `golang/mygo`   | GTK3/WebKitGTK 4.1 开发包 + 无头运行库 + `mygo` CLI + `bun`                               | 在容器里编译 MyGo 桌面应用                     |
| `golang/gio`    | EGL/GLES、X11、Wayland、Vulkan 开发包 + 无头运行库 + `gogio` CLI                          | 在容器里用 cgo 编译 Gio 桌面应用               |
| `golang/nsgo`   | GTK4/WebKitGTK 6.0/GStreamer 开发包 + 无头运行库 + `nsgo` CLI                             | 在容器里编译 nsgo 桌面应用                     |
| `golang/viva`   | XCB/Vulkan、GTK3/WebKit2GTK 4.1 开发包 + 无头运行库 + `viva` CLI                          | 在容器里编译 viva 桌面应用                     |
| `golang/asuka`  | GTK4/libadwaita 开发包 + 无头运行库 + `asuka` CLI                                         | 在容器里编译 asuka 桌面应用                    |

同一 `<go 版本>` 下：

```text
golang:1.27.3        = 基座 + 全部工具链
golang/fnpack:1.27.3 = golang:1.27.3 + fnpack
golang/wails3:1.27.3 = golang:1.27.3 + GTK4/WebKitGTK + 桌面 Schema + nsis + wails3 + wails3-wake
golang/wails2:1.27.3 = golang:1.27.3 + GTK3/WebKit2GTK 4.1 + wails
golang/fyne:1.27.3   = golang:1.27.3 + OpenGL/X11/Wayland + fyne
golang/mygo:1.27.3   = golang:1.27.3 + GTK3/WebKitGTK 4.1 + 无头运行库 + mygo + bun
golang/gio:1.27.3    = golang:1.27.3 + EGL/GLES + X11 + Wayland + Vulkan + 无头运行库 + gogio
golang/nsgo:1.27.3   = golang:1.27.3 + GTK4/WebKitGTK 6.0/GStreamer + 无头运行库 + nsgo
golang/viva:1.27.3   = golang:1.27.3 + XCB/Vulkan + GTK3/WebKit2GTK 4.1 + 无头运行库 + viva
golang/asuka:1.27.3  = golang:1.27.3 + GTK4/libadwaita + 无头运行库 + asuka
```

九个变体镜像的 `image_version` 与基础镜像相同；各自 CLI 的版本只记录在 `fnpack_version` / `wails3_version` / `wails3_wake_version` / `wails2_version` / `fyne_version` / `mygo_version` / `bun_version` / `gio_version` / `nsgo_version` / `viva_version` / `asuka_version`，不单独占标签（见 [metadata.md](metadata.md)）。

## 怎么选

fnpack、wails3、wails2、fyne、mygo、gio、nsgo、viva 与 asuka 是九个**平级**变体，互不包含：需要打包 `.fpk` 用 `fnpack`，编译 Wails v3 应用用 `wails3`，编译 Wails v2 应用用 `wails2`，编译 Fyne 应用用 `fyne`，编译 MyGo 应用用 `mygo`，用 cgo 编译 Gio 应用用 `gio`，编译 nsgo 应用用 `nsgo`，编译 viva 应用用 `viva`，编译 asuka 应用用 `asuka`；都要就在自己的 Dockerfile 里 `FROM golang:latest` 再各装一个。

几个容易混的组合：

- **wails3 vs wails2**：同一套 webview 路线，但 GTK 大版本不同（GTK4 / WebKitGTK 6.0 对 GTK3 / WebKit2GTK 4.1），`wails3` 与 `wails` 是两个 CLI，编译参数也不同（wails2 还要 `-tags webkit2_41`），不能互相替代。
- **mygo vs wails2**：共用 GTK3 / WebKitGTK 4.1 运行库，但 wails2 要 cgo 并加 `-tags webkit2_41`，mygo 是纯 Go、运行期 `dlopen`，CLI 也不同。
- **fyne vs gio**：都是「自绘 + OpenGL/EGL」路线，依赖集合不同。fyne 用 `libgl1-mesa-dev` + `xorg-dev` 元包 + `libwayland-dev` + `libxkbcommon-dev`；gio 按 gioui.org 源码的 cgo 指令列精确清单，多 EGL/GLES、`libxkbcommon-x11-dev`、`libffi-dev`、`libvulkan-dev`、整套无头运行库与 `gogio`。
- **nsgo vs wails3**：都用 GTK4 / WebKitGTK 6.0，但 nsgo 还要求整套 GStreamer（含 `plugins-bad` / `plugins-ugly` / `libav`）并断言 H.264 / AAC 解码。
- **viva vs wails2 / mygo**：viva 默认后端是 XCB + Vulkan，GTK3 / WebKit2GTK 4.1 只在 `vivagtk` build tag 下用到；wails2 / mygo 的 GTK3 是应用本身的窗口后端。
- **gio 的 CLI 叫 `gogio`**：镜像里没有 `gio` 二进制。`gogio` 是打包工具（android / ios / tvos / js / windows / macos），没有 linux 目标，也没有 `version` 子命令；Linux 桌面程序就是普通 `go build` + cgo，镜像的价值在 cgo 依赖齐全。

各变体里到底装了哪些包、哪些 `.pc` 会被断言，见各自 README 的「镜像里有什么」。
