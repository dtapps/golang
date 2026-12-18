#!/bin/sh
# 通用工具安装器：**优先下载官方预编译二进制**（快），下载/解压失败才回退 go install。
# 与镜像里的 install-tool 同一思路，只是目标平台和安装目录不同（$GOPATH/bin）。
#
# 用法：install-tool.sh <tool> [pin]
#   tool  见下方「工具表」，新增工具只在表里加一段
#   pin   版本号（vX.Y.Z）；latest 或空 → 解析最新 release tag
#
# 由 action.yml 调用（tools 输入）：
#   原生 / setup-only：bash "$GITHUB_ACTION_PATH/scripts/install-tool.sh" task v3.54.0
#   Linux 容器构建   ：sh /opt/go-gui-tools/install-tool.sh task v3.54.0
#   （scripts 目录以只读方式挂载到 /opt/go-gui-tools）
# https://github.com/go-task/task
set -eu

tool="${1:?用法: install-tool.sh <tool> [pin]}"
pin="${2:-latest}"

# ---------- 工具表：新增工具只改这里 ----------
# repo / asset 留空 = 跳过二进制下载，直接 go install（跨平台最稳，不猜资产名）。
# 与镜像 Dockerfile.golang 的 Go 工具链对齐；非 Go 工具（upx / node / npm 包）不在这里。
repo=""
asset=""
case "${tool}" in
  task)
    repo="go-task/task"                          # GitHub 仓库（下载二进制）
    module="github.com/go-task/task/v3/cmd/task" # go install 兜底用的包路径
    bin="task"                                   # 二进制名（Windows 自动加 .exe）
    asset='task_${os}_${arch}.${ext}'            # 资产名模板
    ;;
  nfpm)
    module="github.com/goreleaser/nfpm/v2/cmd/nfpm"
    bin="nfpm"
    ;;
  goreleaser)
    module="github.com/goreleaser/goreleaser/v2/cmd/goreleaser"
    bin="goreleaser"
    ;;
  ent | entc)
    module="entgo.io/ent/cmd/${tool}"
    bin="${tool}"
    ;;
  sqlc)
    module="github.com/sqlc-dev/sqlc/cmd/sqlc"
    bin="sqlc"
    ;;
  golangci-lint)
    module="github.com/golangci/golangci-lint/v2/cmd/golangci-lint"
    bin="golangci-lint"
    ;;
  govulncheck)
    module="golang.org/x/vuln/cmd/govulncheck"
    bin="govulncheck"
    ;;
  shfmt)
    module="mvdan.cc/sh/v3/cmd/shfmt"
    bin="shfmt"
    ;;
  dockerfmt)
    module="github.com/reteps/dockerfmt"
    bin="dockerfmt"
    ;;
  yamlfmt)
    module="github.com/google/yamlfmt/cmd/yamlfmt"
    bin="yamlfmt"
    ;;
  gojq)
    module="github.com/itchyny/gojq/cmd/gojq"
    bin="gojq"
    ;;
  sql-formatter)
    module="github.com/wasilibs/go-sql-formatter/v15/cmd/sql-formatter"
    bin="sql-formatter"
    ;;
  gotestsum)
    module="gotest.tools/gotestsum"
    bin="gotestsum"
    ;;
  markdownfmt)
    module="github.com/Kunde21/markdownfmt/v3/cmd/markdownfmt"
    bin="markdownfmt"
    ;;
  jsonfmt)
    module="github.com/mitranim/jsonfmt/jsonfmt"
    bin="jsonfmt"
    ;;
  gocover-cobertura)
    module="github.com/boumenot/gocover-cobertura"
    bin="gocover-cobertura"
    ;;
  gcov2lcov)
    module="github.com/jandelgado/gcov2lcov"
    bin="gcov2lcov"
    ;;
  gh)
    module="github.com/cli/cli/v2/cmd/gh"
    bin="gh"
    ;;
  hugo)
    module="github.com/gohugoio/hugo"
    bin="hugo"
    ;;
  *)
    echo "::error::install-tool.sh 不支持的工具：${tool}" >&2
    exit 1
    ;;
esac

gobin="$(go env GOPATH)/bin"
mkdir -p "${gobin}"

tmp=""
cleanup() { if [ -n "${tmp}" ]; then rm -rf "${tmp}"; fi; }
trap cleanup EXIT INT TERM

# ---------- latest → 最新 release tag（releases/latest 的 302，免 API 限速）----------
# 只有配了 repo / asset 的工具才需要解析具体 tag（二进制下载 URL 要带版本号）；
# 纯 go install 工具直接把 latest 交给 go 解析，跳过这一步。
if [ -n "${repo}" ]; then
  case "${pin}" in
    '' | latest)
      resolved="$(curl -fsSL -o /dev/null -w '%{url_effective}' \
        "https://github.com/${repo}/releases/latest" 2>/dev/null | sed 's|.*/tag/||')"
      case "${resolved}" in
        v[0-9]*) pin="${resolved}" ;;
        *) echo "::warning::无法解析 ${repo} 最新版本，直接走 go install" ;;
      esac
      ;;
  esac
fi

# ---------- 平台 / 架构 / 包格式 ----------
os="$(uname -s 2>/dev/null | tr '[:upper:]' '[:lower:]')"
case "${os}" in
  linux*) os=linux ;;
  darwin*) os=darwin ;;
  mingw* | msys* | cygwin*) os=windows ;;
  *) os="" ;;
esac
arch="$(go env GOARCH 2>/dev/null || echo amd64)"
if [ "${os}" = "windows" ]; then
  ext=zip
  target="${bin}.exe"
else
  ext=tar.gz
  target="${bin}"
fi

# ---------- 1. 二进制优先（仅配置了 asset 的工具）----------
if [ -n "${asset}" ] && [ -n "${os}" ] && [ -n "${pin}" ]; then
  eval "asset_name=\"${asset}\""
  url="https://github.com/${repo}/releases/download/${pin}/${asset_name}"
  tmp="$(mktemp -d)"
  echo "下载 ${repo} ${pin}（${os}/${arch}）：${url}"
  if curl -fsSL --retry 2 -o "${tmp}/pkg.${ext}" "${url}"; then
    case "${ext}" in
      zip)
        unzip -q -o "${tmp}/pkg.${ext}" -d "${tmp}" 2>/dev/null \
          || tar -xf "${tmp}/pkg.${ext}" -C "${tmp}" 2>/dev/null || true
        ;;
      *) tar -xzf "${tmp}/pkg.${ext}" -C "${tmp}" 2>/dev/null || true ;;
    esac
    for cand in "${tmp}/${bin}" "${tmp}/${bin}.exe" \
      "${tmp}"/*/"${bin}" "${tmp}"/*/"${bin}.exe"; do
      if [ -f "${cand}" ]; then
        mv "${cand}" "${gobin}/${target}"
        chmod +x "${gobin}/${target}"
        echo "${tool} ${pin} 安装完成（二进制）：${gobin}/${target}"
        exit 0
      fi
    done
    echo "::warning::二进制包已下载但没找到 ${bin}，回退 go install"
  else
    echo "::warning::二进制下载失败（${url}），回退 go install"
  fi
fi

# ---------- 2. go install 兜底 ----------
echo "go install ${module}@${pin:-latest} ..."
go install "${module}@${pin:-latest}"
echo "${tool} 安装完成（go install）：$(command -v "${bin}" || echo "未找到 ${bin}")"
