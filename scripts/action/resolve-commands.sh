#!/usr/bin/env bash
# Resolve commands: 按 framework 生成 build / install / package 三组命令与缓存键，
# 写入 GITHUB_OUTPUT。全平台（Linux / macOS / Windows Git Bash）共用这一份。
#
# 传入方式：composite action 的 env（见根 action.yml 的 Resolve commands 步骤）。
# CLI pin 可在 workflow 用同名 env 覆盖。
set -euo pipefail

# 便于排查「跑的是哪份代码」：composite action 自己的仓库与 ref
echo "action: ${GITHUB_ACTION_REPOSITORY:-（本地路径）}@${GITHUB_ACTION_REF:-（本地路径）}"

# ---- CLI 版本 pin 点：升级改这里（也可在 workflow 用同名 env 覆盖）----
# 默认全部跟 latest；要可复现就在 workflow 用同名 env 钉具体 tag。
WAILS3_CLI_PIN="${WAILS3_CLI_PIN:-latest}"
# wails3-wake CLI（读写 wails.yaml）：与镜像 WAILS3_WAKE_VERSION 同步；
# cnb.cool 模块在部分 runner 上不可达，装不上只告警、不阻断 wails3 构建。
WAILS3_WAKE_CLI_PIN="${WAILS3_WAKE_CLI_PIN:-latest}"
WAILS2_CLI_PIN="${WAILS2_CLI_PIN:-latest}"
FYNE_CLI_PIN="${FYNE_CLI_PIN:-latest}"
MYGO_CLI_PIN="${MYGO_CLI_PIN:-latest}"
ASUKA_CLI_PIN="${ASUKA_CLI_PIN:-latest}"
NSGO_CLI_PIN="${NSGO_CLI_PIN:-latest}"
VIVA_CLI_PIN="${VIVA_CLI_PIN:-latest}"
# go-task：tools=task 时安装
TASK_CLI_PIN="${TASK_CLI_PIN:-latest}"
# tools 里的其余 Go 工具：默认全部 latest，workflow 用同名 env 覆盖即可钉版本。
# 变量名规则：工具名大写、连字符换下划线，再加 _CLI_PIN（见下方 tool_pin）。
NFPM_CLI_PIN="${NFPM_CLI_PIN:-latest}"
GORELEASER_CLI_PIN="${GORELEASER_CLI_PIN:-latest}"
ENT_CLI_PIN="${ENT_CLI_PIN:-latest}"
ENTC_CLI_PIN="${ENTC_CLI_PIN:-latest}"
SQLC_CLI_PIN="${SQLC_CLI_PIN:-latest}"
GOLANGCI_LINT_CLI_PIN="${GOLANGCI_LINT_CLI_PIN:-latest}"
GOVULNCHECK_CLI_PIN="${GOVULNCHECK_CLI_PIN:-latest}"
SHFMT_CLI_PIN="${SHFMT_CLI_PIN:-latest}"
DOCKERFMT_CLI_PIN="${DOCKERFMT_CLI_PIN:-latest}"
YAMLFMT_CLI_PIN="${YAMLFMT_CLI_PIN:-latest}"
GOJQ_CLI_PIN="${GOJQ_CLI_PIN:-latest}"
SQL_FORMATTER_CLI_PIN="${SQL_FORMATTER_CLI_PIN:-latest}"
GOTESTSUM_CLI_PIN="${GOTESTSUM_CLI_PIN:-latest}"
MARKDOWNFMT_CLI_PIN="${MARKDOWNFMT_CLI_PIN:-latest}"
JSONFMT_CLI_PIN="${JSONFMT_CLI_PIN:-latest}"
GOCOVER_COBERTURA_CLI_PIN="${GOCOVER_COBERTURA_CLI_PIN:-latest}"
GCOV2LCOV_CLI_PIN="${GCOV2LCOV_CLI_PIN:-latest}"
GH_CLI_PIN="${GH_CLI_PIN:-latest}"
HUGO_CLI_PIN="${HUGO_CLI_PIN:-latest}"
# mygo 默认 Web 模板跑 bun run ...；与镜像 BUN_VERSION 同步。
BUN_CLI_PIN="${BUN_CLI_PIN:-latest}"
# gio 的打包 CLI 是 gogio；与镜像 GIO_VERSION 同步。
GIO_CLI_PIN="${GIO_CLI_PIN:-latest}"
# fnpack 例外：官方 URL 里必须带具体版本号，没有 latest 这一档
FNPACK_CLI_PIN="${FNPACK_CLI_PIN:-1.3.4}"

# tools 输入允许的 Go 工具清单：与 action.yml 的 tools 描述、scripts/install-tool.sh
# 的工具表三处保持同序。nsis 是 Windows 特殊项，走独立步骤，不在这里。
GO_TOOLS="task nfpm goreleaser ent entc sqlc golangci-lint govulncheck shfmt dockerfmt yamlfmt gojq sql-formatter gotestsum markdownfmt jsonfmt gocover-cobertura gcov2lcov gh hugo"

# 工具名 → 大写下划线 → 对应 *_CLI_PIN（如上均已赋默认值，间接展开在 set -u 下安全）。
tool_pin() {
  _pin_var="$(printf '%s_CLI_PIN' "$1" | tr '[:lower:]-' '[:upper:]_')"
  _pin="${!_pin_var}"
  printf '%s' "${_pin:-latest}"
}

case "${WORKING_DIRECTORY}" in
  /* | [[:alpha:]]:*)
    echo "::error::working-directory 必须是相对仓库根的路径（如 . 或 app），收到：${WORKING_DIRECTORY}"
    exit 1
    ;;
esac

case "${PACKAGE}" in
  true | false) : ;;
  *)
    echo "::error::package 只接受 true / false，收到：${PACKAGE}"
    exit 1
    ;;
esac

case "${SETUP_ONLY}" in
  true | false) : ;;
  *)
    echo "::error::setup-only 只接受 true / false，收到：${SETUP_ONLY}"
    exit 1
    ;;
esac

case "${FRAMEWORK}" in
  wails3)
    default_build="wails3 build"
    # 与镜像 Dockerfile.wails3 一致：同时装 wails3 与 wails3-wake-cli。
    # wake 走 cnb.cool 模块，公网 runner 上可能拉不到，失败只告警不阻断。
    default_install="go install github.com/wailsapp/wails/v3/cmd/wails3@${WAILS3_CLI_PIN} && { go install cnb.cool/dtapp/wails3-wake/cmd/wails3-wake-cli@${WAILS3_WAKE_CLI_PIN} || echo '::warning::wails3-wake-cli 安装失败（cnb.cool 模块不可达？），wails3 构建不受影响'; }"
    default_package="wails3 package"
    ;;
  wails2)
    default_build="wails build"
    default_install="go install github.com/wailsapp/wails/v2/cmd/wails@${WAILS2_CLI_PIN}"
    default_package="wails package"
    ;;
  fyne)
    # fyne CLI 已从 fyne.io/fyne/v2/cmd/fyne 迁出：旧路径只剩弃用提示桩，
    # 装出来执行不了 fyne package。与镜像 Dockerfile.fyne 保持一致。
    default_build="go build ./..."
    default_install="go install fyne.io/tools/cmd/fyne@${FYNE_CLI_PIN}"
    default_package="fyne package"
    ;;
  mygo)
    # 与镜像 Dockerfile.mygo 一致：native 构建要走 mygo CLI，没装就 command not found；
    # mygo init 默认生成的 Web 模板跑 bun run ...，bun 也一起装（镜像走 npm -g）。
    default_build="go build ./..."
    default_install="go install github.com/egoist/mygo/cmd/mygo@${MYGO_CLI_PIN} && npm install -g --no-fund --no-audit --allow-scripts=bun bun@${BUN_CLI_PIN}"
    default_package=""
    ;;
  fnpack)
    # 官方二进制覆盖 linux / darwin / windows（amd64 + arm64），
    # 与 Dockerfile.fnpack 同源；arm64 先按官方命名，失败再试 -arm
    default_build="go build ./..."
    default_install='os=; exe=; case "$(uname -s)" in Linux*) os=linux ;; Darwin*) os=darwin ;; MINGW*|MSYS*|CYGWIN*) os=windows; exe=.exe ;; *) echo "::error::fnpack: 不支持的系统" >&2; exit 1 ;; esac; arch="$(go env GOARCH)"; dest="$(go env GOPATH)/bin/fnpack${exe}"; mkdir -p "$(go env GOPATH)/bin"; curl -fsSL --retry 2 -o "$dest" "https://static2.fnnas.com/fnpack/fnpack-'"${FNPACK_CLI_PIN}"'-${os}-${arch}" || curl -fsSL --retry 2 -o "$dest" "https://static2.fnnas.com/fnpack/fnpack-'"${FNPACK_CLI_PIN}"'-${os}-arm"; chmod +x "$dest"'
    default_package=""
    ;;
  asuka)
    # 统一走 go install，不维护一套预编译资产名映射（与镜像 Dockerfile.asuka
    # 的「官方二进制优先、go install 兜底」不同，这里只认源码安装）。
    # asuka 有 version 子命令，但源码编译只打印 dev，版本从 `go version -m` 读。
    # --platform 按 README 示例显式传；macOS 的平台名是 mac（不是 darwin）。
    case "${RUNNER_OS:-Linux}" in
      Linux*) _asuka_platform=linux ;;
      macOS*) _asuka_platform=mac ;;
      Windows*) _asuka_platform=windows ;;
      *) _asuka_platform=linux ;;
    esac
    default_build="asuka build --platform ${_asuka_platform}"
    default_install="go install github.com/egoist/asuka/cmd/asuka@${ASUKA_CLI_PIN}"
    default_package=""
    ;;
  nsgo)
    # 与镜像 Dockerfile.nsgo 一致：上游无 tag，@latest 解析为伪版本；
    # Linux 后端纯 Go、运行期 dlopen，编译应用不需要 build tag。
    default_build="go build ./..."
    default_install="go install github.com/nsgo-dev/nsgo/cmd/nsgo@${NSGO_CLI_PIN}"
    default_package=""
    ;;
  viva)
    # 与镜像 Dockerfile.viva 一致：purego 后端不需要 cgo；
    # 需要 GTK3 / WebView 壳层时在 build-command 里加 -tags vivagtk。
    default_build="go build ./..."
    default_install="go install github.com/vivaui/viva/cmd/viva@${VIVA_CLI_PIN}"
    default_package=""
    ;;
  gio)
    # 与镜像 Dockerfile.gio 一致：装 gogio CLI（gioui.org/cmd/gogio），
    # 用于打包 android / ios / windows / macos 等目标；Linux 桌面仍是普通 go build。
    default_build="go build ./..."
    default_install="go install gioui.org/cmd/gogio@${GIO_CLI_PIN}"
    default_package=""
    ;;
  golang)
    default_build="go build ./..."
    default_install=""
    default_package=""
    ;;
  *)
    echo "::error::framework 必须是 wails3 | wails2 | fyne | gio | golang | fnpack | mygo | nsgo | viva | asuka 之一，收到：${FRAMEWORK}"
    exit 1
    ;;
esac

# 覆盖规则：三个 *-command 输入非空时覆盖对应默认值
build_cmd="${BUILD_COMMAND:-$default_build}"
install_cmd="${INSTALL_COMMAND:-$default_install}"
package_cmd="${PACKAGE_COMMAND:-$default_package}"

# 额外工具：tools 是枚举，统一走 scripts/install-tool.sh <tool> <pin>
# （脚本内部：官方预编译二进制优先，失败回退 go install）
tools_list=""
if [ -n "${TOOLS}" ]; then
  for tool in $(printf '%s' "${TOOLS}" | tr ',' ' '); do
    case "${tool}" in
      nsis)
        # NSIS 由专用 Windows 步骤安装（见 Install NSIS），不进 install 命令
        if [ "${RUNNER_OS:-}" != "Windows" ]; then
          echo "::warning::tools 里的 nsis 只在 Windows 上安装，当前 runner.os=${RUNNER_OS:-unknown}，已跳过"
        fi
        ;;
      *)
        # Go 工具白名单：与 GO_TOOLS / scripts/install-tool.sh 工具表一致。
        case " ${GO_TOOLS} " in
          *" ${tool} "*) tools_list="${tools_list:+${tools_list} }${tool}:$(tool_pin "${tool}")" ;;
          *)
            echo "::error::tools 只支持 ${GO_TOOLS} / nsis，收到：${tool}"
            exit 1
            ;;
        esac
        ;;
    esac
  done
fi

# 追加规则：tools 的安装串在默认安装之后（不覆盖默认安装）
if [ -n "${tools_list}" ]; then
  for _entry in ${tools_list}; do
    _name="${_entry%%:*}"
    _pin="${_entry#*:}"
    install_cmd="${install_cmd:+${install_cmd} && }bash \"\$GITHUB_ACTION_PATH/scripts/install-tool.sh\" ${_name} ${_pin}"
  done
fi

# package=true 且 package 命令非空时，把 build 与 package 用 && 串成一条命令
if [ "${PACKAGE}" = "true" ]; then
  if [ -n "${package_cmd}" ]; then
    build_cmd="${build_cmd} && ${package_cmd}"
  else
    echo "::notice::package=true，但 ${FRAMEWORK} 没有默认 package 命令且未传 package-command，跳过打包"
  fi
fi

# GITHUB_OUTPUT 多行安全写入（覆盖命令允许含换行）
write_output() {
  _key=$1
  _value=$2
  _delim="__GO_GUI_BUILD_${_key}_$$_${RANDOM}__"
  {
    printf '%s<<%s\n' "${_key}" "${_delim}"
    printf '%s\n' "${_value}"
    printf '%s\n' "${_delim}"
  } >>"${GITHUB_OUTPUT}"
}
write_output build "${build_cmd}"
write_output install "${install_cmd}"
write_output package "${package_cmd}"
# NSIS 缓存键：版本号；latest 时带 ISO 周戳，避免永远用第一次下到的版本
case "${NSIS_VERSION:-latest}" in
  '' | latest) nsis_key="latest-$(date -u +%G-%V)" ;;
  *) nsis_key="${NSIS_VERSION}" ;;
esac
write_output nsis_cache_key "${nsis_key}"
# 缓存键：framework + 全部 pin + tools；有 latest 时按 ISO 周换键，
# 否则缓存的二进制会把 latest 冻在第一次装到的版本上。
tools_key="$(printf '%s' "${TOOLS}" | tr -c '[:alnum:]' '-')"
pin_values="${FRAMEWORK}:${WAILS3_CLI_PIN}:${WAILS3_WAKE_CLI_PIN}:${WAILS2_CLI_PIN}:${FYNE_CLI_PIN}:${MYGO_CLI_PIN}:${BUN_CLI_PIN}:${GIO_CLI_PIN}:${ASUKA_CLI_PIN}:${NSGO_CLI_PIN}:${VIVA_CLI_PIN}:${FNPACK_CLI_PIN}"
for _tool in ${GO_TOOLS}; do
  pin_values="${pin_values}:$(tool_pin "${_tool}")"
done
week=""
case "${pin_values}" in
  *latest*) week="-$(date -u +%G-%V)" ;;
esac
write_output cli_cache_key "${pin_values}-${tools_key}${week}"

echo "build:   ${build_cmd}"
echo "install: ${install_cmd:-<空>}"
echo "package: ${package_cmd:-<空>}"
