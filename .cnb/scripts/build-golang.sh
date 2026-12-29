#!/bin/sh
# ===================================================================
# CNB 专用（build-golang 流水线）：两阶段构建 golang 基础镜像
#
#   STAGE=build  → 在原生 Runner（cnb:arch:amd64 / cnb:arch:arm64:v8）上
#                  构建并推送单架构镜像：
#                    <registry>/<repo>:<go 版本>-linux-<arch>
#   STAGE=merge  → 合并 amd64 / arm64 清单为 <registry>/<repo>:<go 版本>，
#                  冒烟、提升 <major.minor> / latest、写元数据
#
#   <registry>/<repo>  → golang（不含 fnpack）
#
# fnpack 镜像是独立的 <registry>/<repo>/fnpack，由 build-fnpack 流水线负责：
# 它 FROM 本流水线推好的 <go 版本> 标签，只追加一个 fnpack 二进制。
# 两个流水线各自对应一个镜像地址。
#
# CNB 侧独立实现，与 .github/scripts/build-golang.sh 各自维护、不互相引用。
# 两侧的标签规则、冒烟断言必须保持一致；平台胶水（变量来源、镜像源、元数据落地）
# 各自维护。
#
# 与 GitHub 侧的差异：
#   1. 镜像名从 CNB_DOCKER_REGISTRY + CNB_REPO_SLUG_LOWERCASE 派生；
#   2. GitHub Release / nodejs.org 下载走 https://files.m.daocloud.io；
#   3. 元数据写 .cnb/annotation.json，并通过 ##[set-output] 输出变量；
#   4. 多一层自检：脚本被 imports 改写时立刻停下。
#
# 设计约束（与 GitHub 侧一致）：
#   1. 基座跟随上游：Dockerfile 的 GO_VERSION 默认 1（golang:1-trixie 浮动标签，
#      自动跟随最新稳定 Go），手动触发可以钉版本；
#      实际 Go 版本由脚本解析后写进标签与 OCI label。
#   2. 先推 <go 版本>，冒烟通过后才提升 latest / <minor>。
#   3. 必须 source 执行：##[set-output] 与 export 只在当前 shell 生效。
#   4. 层缓存 = 先解析版本、再按版本构建：
#      buildx 的层缓存按 build-arg 的值算缓存键。如果每天都传字符串 latest，
#      缓存键永远不变，层会一直命中第一次构建的产物，工具再也不升级。
#      所以构建前先在基础镜像里把 latest 解析成 v1.31.1 这种具体版本号，
#      再以 --build-arg 传入：上游没发新版就全命中（只拉基座 + 冒烟），
#      发新版才重建对应那一层。缓存按架构写到 <镜像>:buildcache-<arch>
#      （两个原生 Runner 并行构建，不能共用同一份缓存清单）。
#      CACHE=off 可关闭缓存并强制全量重建。
#
# 依赖：docker buildx（CNB services: docker 自带）、jq 可选（体积精确求和）。
# ===================================================================

set -eu

# ---------- 常量 ----------
# 路径写死，不从环境变量读：imports 处理曾把 ${...} 改写成带引号的字面量。
DOCKERFILE_GOLANG=".cnb/docker/Dockerfile.golang"
STAGE="${STAGE:-}"
ARCH="${ARCH:-}"
EPOCH_DATE="1970-01-01T00:00:00Z"
MIN_IMAGE_BYTES=1048576
ANNOTATION_FILE=".cnb/annotation.json"
# CNB 在国内，GitHub Release 与 nodejs.org 走 DaoCloud 镜像。
MIRROR="https://files.m.daocloud.io"
# 层缓存按架构写到 <镜像>:buildcache-<arch>，mode=min 只导出最终镜像里已有的层。
# 本 Dockerfile 是单阶段构建、每一层都在最终镜像里，所以 min 就够用，
# 而且不会产生没人引用的孤儿 blob；将来改成多阶段构建要换成 max。
CACHE_REF_SUFFIX="buildcache"
CACHE_MODE="min"
# ---------- 输出助手 ----------
info() { printf '  %s\n' "$*"; }
# ---------- 心跳助手 ----------
# 长命令（版本解析 / buildx 构建）可能几分钟没有输出，CI 会当成卡死直接掐断。
# 这里在命令运行期间每 5 分钟往 stderr 打一行，让流水线看到进程还活着。
# stdout 完全留给命令本身（版本解析、冒烟输出都靠 stdout 捕获），心跳不混进去。
with_heartbeat() (
  label=$1
  shift
  hb_pid=''
  (
    while :; do
      sleep 300
      printf '  [heartbeat] %s 仍在执行...\n' "${label}" >&2
    done
  ) &
  hb_pid=$!
  trap 'kill "${hb_pid}" 2>/dev/null || true' EXIT
  "$@"
)

warn() { printf '警告: %s\n' "$*" >&2; }
_selfcheck=ok
die() {
  printf '错误: %s\n' "$*" >&2
  exit 1
}

# ---------- 自检：脚本必须原样到达 runner ----------
case "${_selfcheck:-missing}" in
  ok) : ;;
  *) die '脚本被外部改写：${...} 没有正常展开（检查 .cnb.yml 的 imports 是否又引入了本脚本）' ;;
esac

# ---------- 阶段与目标架构 ----------
case "${STAGE}" in
  build | merge) : ;;
  *) die "STAGE 只接受 build / merge，收到：${STAGE:-空}" ;;
esac
if [ "${STAGE}" = "build" ]; then
  case "${ARCH}" in
    amd64 | arm64) : ;;
    *) die "STAGE=build 需要 ARCH=amd64 或 arm64，收到：${ARCH:-空}" ;;
  esac
  PLATFORM="linux/${ARCH}"
else
  [ -z "${ARCH}" ] || die "STAGE=merge 不接受 ARCH（收到：${ARCH}）"
  PLATFORM="linux/amd64"
fi

# ---------- manifest / 体积助手 ----------
manifest_digest_for() (
  ref=$1
  arch=$2
  digest=""
  if command -v jq >/dev/null 2>&1; then
    digest="$(docker buildx imagetools inspect "${ref}" \
      --format '{{json .Manifest.Manifests}}' 2>/dev/null \
      | jq -r --arg a "${arch}" \
        '.[]? | select((.platform.os // "") == "linux" and (.platform.architecture // "") == $a) | .digest' \
      | head -n 1 || true)"
  fi
  if [ -z "${digest}" ]; then
    digest="$(docker buildx imagetools inspect "${ref}" --format \
      "{{range \$m := .Manifest.Manifests}}{{with \$m.Platform}}{{if and (eq .OS \"linux\") (eq .Architecture \"${arch}\")}}{{\$m.Digest}}{{end}}{{end}}{{end}}" \
      2>/dev/null | tr -d '\n' || true)"
  fi
  printf '%s\n' "${digest}"
)

image_size_bytes() (
  ref=$1
  arch=$2
  bytes=""
  digest="$(manifest_digest_for "${ref}" "${arch}")"
  if [ -z "${digest}" ]; then
    printf '警告: 未取到 linux/%s 的清单 digest，体积记为 unknown\n' "${arch}" >&2
    printf '%s\n' "-1"
    return 0
  fi
  raw="$(docker buildx imagetools inspect "${ref%@*}@${digest}" --raw 2>/dev/null || true)"
  case "${raw}" in
    *'"layers"'*) : ;;
    *)
      printf '警告: linux/%s 取到的不是镜像清单（无 layers 字段），体积记为 unknown\n' "${arch}" >&2
      printf '%s\n' "-1"
      return 0
      ;;
  esac
  if command -v jq >/dev/null 2>&1; then
    bytes="$(printf '%s' "${raw}" \
      | jq -r '(([.layers[].size] | add) // 0) + (.config.size // 0)' 2>/dev/null || true)"
  fi
  case "${bytes:-}" in
    '' | *[!0-9]*)
      bytes="$(printf '%s' "${raw}" \
        | grep -o '"size":[[:space:]]*[0-9]\+' | grep -o '[0-9]\+' \
        | awk '{s+=$1} END{print s+0}')"
      ;;
  esac
  if [ "${bytes:-0}" -lt "${MIN_IMAGE_BYTES}" ]; then
    printf '警告: linux/%s 体积解析结果异常（%s 字节），记为 unknown\n' "${arch}" "${bytes:-0}" >&2
    printf '%s\n' "-1"
    return 0
  fi
  printf '%s\n' "${bytes}"
)

image_size_mb() (
  bytes="$(image_size_bytes "$1" "$2")"
  awk -v b="${bytes:--1}" \
    'BEGIN{ if (b < 0) print "unknown"; else printf "%.1fMB", b/1048576 }'
)

read_arg() (
  name=$1
  file=$2
  sed -n "s/^ARG ${name}=//p" "${file}" | head -n 1 \
    | sed 's/[[:space:]]*#.*//' | tr -d '[:space:]'
)

# 从 Dockerfile 的 ENV 行读变量值：解析和构建必须走同一个 GOPROXY
read_env() (
  name=$1
  file=$2
  grep -E "^[[:space:]]*${name}=" "${file}" | head -n 1 \
    | sed "s/.*${name}=//" | sed 's/[[:space:]\\]*$//'
)

# 从 Dockerfile 读 npm registry：解析 pnpm 版本要用同一个源
read_npm_registry() (
  grep -o 'npm config set registry [^;]*' "$1" | head -n 1 \
    | sed 's/^npm config set registry //'
)

# ---------- 工具版本解析 ----------
# go list -m 要的是模块路径，Dockerfile 里 go install 写的是包路径，所以单独登记。
# 新增 Go 工具时这里和 Dockerfile 都要改，下面的自检会拦住漏登记。
GO_TOOL_MODULES="
NFPM_VERSION=github.com/goreleaser/nfpm/v2
GORELEASER_VERSION=github.com/goreleaser/goreleaser/v2
SQLC_VERSION=github.com/sqlc-dev/sqlc
ENT_VERSION=entgo.io/ent
GOLANGCI_LINT_VERSION=github.com/golangci/golangci-lint/v2
GOVULNCHECK_VERSION=golang.org/x/vuln
SHFMT_VERSION=mvdan.cc/sh/v3
DOCKERFMT_VERSION=github.com/reteps/dockerfmt
YAMLFMT_VERSION=github.com/google/yamlfmt
GOJQ_VERSION=github.com/itchyny/gojq
GOSQLFORMATTER_VERSION=github.com/wasilibs/go-sql-formatter/v15
GOTESTSUM_VERSION=gotest.tools/gotestsum
MARKDOWNFMT_VERSION=github.com/Kunde21/markdownfmt/v3
JSONFMT_VERSION=github.com/mitranim/jsonfmt
GOCOVER_COBERTURA_VERSION=github.com/boumenot/gocover-cobertura
GCOV2LCOV_VERSION=github.com/jandelgado/gcov2lcov
TASK_VERSION=github.com/go-task/task/v3
GH_VERSION=github.com/cli/cli/v2
HUGO_VERSION=github.com/gohugoio/hugo
"

# 版本变量 → 二进制名：元数据里的版本以镜像里实际装上的为准（读二进制而不是靠解析）
TOOL_BINS="
NFPM_VERSION=nfpm
GORELEASER_VERSION=goreleaser
SQLC_VERSION=sqlc
ENT_VERSION=ent
GOLANGCI_LINT_VERSION=golangci-lint
GOVULNCHECK_VERSION=govulncheck
SHFMT_VERSION=shfmt
DOCKERFMT_VERSION=dockerfmt
YAMLFMT_VERSION=yamlfmt
GOJQ_VERSION=gojq
GOSQLFORMATTER_VERSION=sql-formatter
GOTESTSUM_VERSION=gotestsum
MARKDOWNFMT_VERSION=markdownfmt
JSONFMT_VERSION=jsonfmt
GOCOVER_COBERTURA_VERSION=gocover-cobertura
GCOV2LCOV_VERSION=gcov2lcov
TASK_VERSION=task
GH_VERSION=gh
HUGO_VERSION=hugo
CNB_CLI_VERSION=cnb
UPX_VERSION=upx
NODE_VERSION=node
PNPM_VERSION=pnpm
CF_VERSION=cf
EDGEONE_VERSION=edgeone
WRANGLER_VERSION=wrangler
ESA_CLI_VERSION=esa-cli
"

# 从 Dockerfile 提取 go install 用到的版本变量（去重、排序）
# 不假设 go install 后面直接跟包路径：中间可能有 -v 之类的 flag，也可能带引号
dockerfile_tool_vars() (
  grep -o 'go install[^@;]*@\${[A-Z_][A-Z0-9_]*}' "$1" \
    | sed -n 's/.*@\${\([A-Z_][A-Z0-9_]*\)}/\1/p' | sort -u
)

# 取解析结果：resolved_versions 是 KEY=VALUE 的换行列表
version_value() (
  printf '%s\n' "${resolved_versions}" | sed -n "s/^${1}=//p" | head -n 1
)

# 在基础镜像里解析最新版本，输出 KEY=VALUE。
# 放在容器里跑：不依赖 runner 装了 go / curl / jq，模块路径转义也交给 go。
# 脚本用 base64 随 `sh -c` 传给容器，不走 stdin：
#   · CNB 上 `docker run -i ... sh -s <<EOF` 可能拿到空 stdin，sh 读到空脚本静默退出 0
#     —— 不报错、没输出，结果是所有工具一起回退 latest（GitHub 正常、CNB 全 latest）；
#   · 先用裸 heredoc 落成临时文件再编码：macOS 自带 bash 3.2 解析「命令替换里嵌套
#     多字节 heredoc」有 bug，裸 heredoc 才稳。
resolve_versions() {
  resolve_tmp="$(mktemp)"
  cat >"${resolve_tmp}" <<'RESOLVE_EOF'
set -u

# 每个来源单独解析，失败只影响自己（告警写到 stderr），不让整段解析崩掉。
# 为什么：以前任何一项失败都 exit 1，导致所有工具一起回退 latest，层缓存键
# 永远是 latest、工具再也升不上去；按项隔离后，坏一个源只丢它自己的版本。

# 取最高版本。RESOLVE_PRE=yes（基座是 Go 预发布）时连 rc / beta 一起算：
#   · @latest 永远不返回预发布，只能拿 -versions 列表自己挑；
#   · 列表里混着 v2.21.0-ed8efe6a-nightly 这类 nightly / 伪版本，必须滤掉，
#     否则挑到的是 nightly 而不是 rc；
#   · semver 顺序：同一 base 下 正式版 > rc > beta > alpha，rc10 > rc2（按数字比）。
pick_highest() (
  awk '{
    v=$0; sub(/^v/, "", v)
    if (v !~ /^[0-9]+\.[0-9]+\.[0-9]+(-(rc|beta|alpha)\.?[0-9]+)?$/) next
    n=split(v, a, "-"); base=a[1]; pre=(n > 1 ? a[2] : "")
    split(base, b, ".")
    kind=pre; num=0
    if (pre != "") { num=pre; gsub(/[^0-9]/, "", num); gsub(/[0-9.]/, "", kind) }
    printf "%05d %05d %05d %d %s %05d %s\n", b[1], b[2], b[3], (pre == "" ? 1 : 0), (kind == "" ? "stable" : kind), num, $0
  }' | sort -k1,1n -k2,2n -k3,3n -k4,4n -k5,5 -k6,6n | tail -n 1 | awk '{print $NF}'
)

for pair in ${GO_TOOL_MODULES}; do
  var="${pair%%=*}"
  mod="${pair#*=}"
  if [ "${RESOLVE_PRE:-no}" = "yes" ]; then
    ver="$(go list -m -versions "${mod}" 2>/dev/null | tr ' ' '\n' | pick_highest || true)"
  else
    ver="$(go list -m -f '{{.Version}}' "${mod}@latest" 2>/dev/null || true)"
  fi
  case "${ver}" in
  v[0-9]*) printf '%s=%s\n' "${var}" "${ver}" ;;
  *) echo "无法解析 ${var}（${mod} → ${ver:-空}），该工具本次用 latest" >&2 ;;
  esac
done

# UPX：releases.atom 第一个稳定 tag
if [ -n "${GITHUB_MIRROR:-}" ]; then GH="${GITHUB_MIRROR%/}/github.com"; else GH="https://github.com"; fi
upx_tag="$(curl -fsSL "${GH}/upx/upx/releases.atom" 2>/dev/null \
  | grep -oE 'releases/tag/v[0-9]+\.[0-9]+\.[0-9]+"' | head -n 1 \
  | sed 's|.*/tag/||; s|"||' || true)"
case "${upx_tag}" in
v[0-9]*) printf 'UPX_VERSION=%s\n' "${upx_tag#v}" ;;
*) echo "无法解析 UPX 版本（得到：${upx_tag:-空}），本次用 latest" >&2 ;;
esac

# Node.js：dist/index.json 按新→旧排序，第一个就是最新。
# RESOLVE_PRE=yes（基座是 Go 预发布）时不滤 -rc / -alpha：Node 的预发布没有单独的
# 通道接口，只在 index.json 里以 v27.0.0-alpha.0.4.0 这种形式出现。
if [ -n "${NODE_MIRROR:-}" ]; then NODE_BASE="${NODE_MIRROR%/}/nodejs.org/dist"; else NODE_BASE="https://nodejs.org/dist"; fi
node_tag="$(curl -fsSL "${NODE_BASE}/index.json" 2>/dev/null \
  | grep -oE '"version"[[:space:]]*:[[:space:]]*"v[0-9][^"]*"' \
  | sed 's/.*"\(v[0-9][^"]*\)"$/\1/' \
  | { if [ "${RESOLVE_PRE:-no}" = "yes" ]; then cat; else grep -v -- '-'; fi; } \
  | head -n 1 || true)"
case "${node_tag}" in
v[0-9]*) printf 'NODE_VERSION=%s\n' "${node_tag#v}" ;;
*) echo "无法解析 Node.js 版本（得到：${node_tag:-空}），本次用 latest" >&2 ;;
esac

# npm 版本排序：dist-tags 的值都是真实版本号（4.0.0-next.1 这类也在），
# 同一 base 下正式版优先，预发布后缀按字典序（beta < next < rc）。
pick_highest_npm() (
  awk '{
    if ($0 !~ /^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$/) next
    n=split($0, a, "-"); split(a[1], b, ".")
    pre=(n > 1 ? a[2] : "stable")
    printf "%05d %05d %05d %d %s %s\n", b[1], b[2], b[3], (n > 1 ? 0 : 1), pre, $0
  }' | sort -k1,1n -k2,2n -k3,3n -k4,4n -k5,5 | tail -n 1 | awk '{print $NF}'
)

# npm 包的版本。RESOLVE_PRE=yes（基座是 Go 预发布）时连 beta / next / rc 通道一起算：
#   · /<pkg>/latest 只给 latest 通道，预发布在 dist-tags 的 beta / next / rc 里；
#   · dist-tags 里还有 latest-10 这类历史通道，按 semver 取最高自然只会落到最新那条；
#   · scoped 包的 / 要编码成 %2f，dist-tags 接口才认。
npm_version() (
  pkg=$1
  if [ "${RESOLVE_PRE:-no}" = "yes" ]; then
    tags_pkg="$(printf '%s' "${pkg}" | sed 's|/|%2f|g')"
    curl -fsSL "${NPM_REGISTRY%/}/-/package/${tags_pkg}/dist-tags" 2>/dev/null \
      | grep -oE '"[0-9][^"]*"' | tr -d '"' | pick_highest_npm || true
  else
    curl -fsSL "${NPM_REGISTRY%/}/${pkg}/latest" 2>/dev/null \
      | grep -oE '"version"[[:space:]]*:[[:space:]]*"[0-9][^"]*"' | head -n 1 \
      | sed 's/.*"\([0-9][^"]*\)"$/\1/' || true
  fi
)

# npm 全局 CLI：pnpm 与四个部署 CLI
for pair in \
  PNPM_VERSION=pnpm \
  CF_VERSION=cf \
  EDGEONE_VERSION=edgeone \
  WRANGLER_VERSION=wrangler \
  ESA_CLI_VERSION=esa-cli; do
  var="${pair%%=*}"
  pkg="${pair#*=}"
  pkg_ver="$(npm_version "${pkg}")"
  case "${pkg_ver}" in
  [0-9]*) printf '%s=%s\n' "${var}" "${pkg_ver}" ;;
  *) echo "无法解析 ${pkg} 版本（得到：${pkg_ver:-空}），本次用 latest" >&2 ;;
  esac
done

# CNB CLI：@cnbcool/cnb-cli（版本号不带 v，与 cnb.cool Releases 一致）
cnb_ver="$(npm_version '@cnbcool/cnb-cli')"
case "${cnb_ver}" in
[0-9]*) printf 'CNB_CLI_VERSION=%s\n' "${cnb_ver}" ;;
*) echo "无法解析 CNB CLI 版本（得到：${cnb_ver:-空}），本次用 latest" >&2 ;;
esac
RESOLVE_EOF
  resolve_b64="$(base64 <"${resolve_tmp}" | tr -d '\n')"
  rm -f "${resolve_tmp}"
  set -- --rm --platform "${PLATFORM}" \
    -e "GO_TOOL_MODULES=${GO_TOOL_MODULES}" \
    -e "RESOLVE_PRE=${PRE_RELEASE:-no}" \
    -e "GITHUB_MIRROR=${MIRROR}" \
    -e "NODE_MIRROR=${MIRROR}" \
    -e "NPM_REGISTRY=${NPM_REGISTRY}"
  if [ -n "${DOCKERFILE_GOPROXY}" ]; then
    set -- "$@" -e "GOPROXY=${DOCKERFILE_GOPROXY}"
  fi
  docker run "$@" "golang:${GO_REF}" \
    sh -c "printf '%s' '${resolve_b64}' | base64 -d | sh"
}

# ---------- 0. 环境检查 ----------
: "${CNB_DOCKER_REGISTRY:?缺少环境变量 CNB_DOCKER_REGISTRY}"
: "${CNB_REPO_SLUG_LOWERCASE:?缺少环境变量 CNB_REPO_SLUG_LOWERCASE}"
: "${CNB_TOKEN_USER_NAME:?缺少环境变量 CNB_TOKEN_USER_NAME}"
: "${CNB_TOKEN:?缺少环境变量 CNB_TOKEN}"
: "${CNB_REPO_URL_HTTPS:?缺少环境变量 CNB_REPO_URL_HTTPS}"

# 凭证只在本次构建内有效
HOMEDIR="${HOME:-/root}"
MERGE_TMP=""
cleanup() {
  rm -f "$HOMEDIR/.docker/config.json"
  [ -z "${MERGE_TMP}" ] || rm -rf "${MERGE_TMP}"
}
trap cleanup EXIT

IMAGE="${CNB_DOCKER_REGISTRY}/${CNB_REPO_SLUG_LOWERCASE}"
IMAGE_SOURCE="${CNB_REPO_URL_HTTPS}"

# cron 不传 version
version="${version:-}"
# CACHE=off：关闭层缓存并强制全量重建（怀疑缓存脏了、或 registry 不接受缓存清单时用）
CACHE="${CACHE:-on}"
case "${CACHE}" in
  on | off) : ;;
  *) die "CACHE 只接受 on / off，收到：${CACHE}" ;;
esac

echo "=============================="
if [ "${STAGE}" = "build" ]; then
  echo "🔧 原生构建 Golang 镜像（CNB / linux-${ARCH}）"
else
  echo "🔗 合并多架构清单并发布 Golang 镜像（CNB）"
fi
echo "=============================="

# ---------- 1. version 校验 ----------
case "$version" in
  '' | latest) : ;;
  *)
    printf '%s' "${version}" | grep -Eq '^[0-9]+\.[0-9]+(\.[0-9]+)?((rc|beta)[0-9]+)?$' \
      || die "version 只接受 1.27 / 1.27.3 / 1.28rc1 / 1.28beta2，收到：${version}"
    ;;
esac

# ---------- 2. 基座引用 ----------
[ -f "$DOCKERFILE_GOLANG" ] \
  || die "找不到 ${DOCKERFILE_GOLANG}（当前目录 $(pwd)）：请在仓库根目录执行本脚本"
GO_VERSION="$(read_arg GO_VERSION "$DOCKERFILE_GOLANG")"
DEBIAN_VERSION="$(read_arg DEBIAN_VERSION "$DOCKERFILE_GOLANG")"
[ -n "${GO_VERSION}" ] || die "无法从 ${DOCKERFILE_GOLANG} 解析 ARG GO_VERSION"
[ -n "${DEBIAN_VERSION}" ] || die "无法从 ${DOCKERFILE_GOLANG} 解析 ARG DEBIAN_VERSION"
if [ -n "$version" ]; then
  GO_VERSION="$version"
  info "version 入参 ${version}"
fi
GO_REF="${GO_VERSION}-${DEBIAN_VERSION}"

# ---------- 3. 解析基座的实际 Go 版本与 digest ----------
info "解析基座 golang:${GO_REF} 的实际版本"
GO_REAL="$(docker run --rm --platform "${PLATFORM}" "golang:${GO_REF}" go version 2>/dev/null \
  | sed -n 's/^go version go\([^[:space:]]*\) .*/\1/p' || true)"
# 预发布同样走这条解析：golang:1.28rc1-trixie 的 go version 输出是 go1.28rc1
printf '%s' "${GO_REAL}" | grep -Eq '^[0-9]+\.[0-9]+(\.[0-9]+)?((rc|beta)[0-9]+)?$' \
  || die "无法解析 golang:${GO_REF} 的 Go 版本（得到：${GO_REAL:-空}）：确认该 tag 存在，且 Docker 服务与网络正常"

# ---------- 3.0 动态探测 Go RC 通道 ----------
# golang:1-trixie 只跟最新正式版，不会自动包含 RC；官方另发
# <次版本>-rc-<debian> 浮动 tag（如 golang:1.28-rc-trixie → go1.28rc1）。
# version 留空时探测它：存在就切到 RC 通道构建预发布版本，
# 由后面的 PRE_TAG 逻辑只滚 1.28-rc，不顶替 1.27 / latest。
if [ -z "${version}" ]; then
  NEXT_MINOR="$(printf '%s' "${GO_REAL}" | cut -d. -f1,2 | awk -F. '{printf "%d.%d", $1, $2 + 1}')"
  RC_REF="golang:${NEXT_MINOR}-rc-${DEBIAN_VERSION}"
  if docker buildx imagetools inspect "${RC_REF}" >/dev/null 2>&1; then
    RC_REAL="$(docker run --rm --platform "${PLATFORM}" "${RC_REF}" go version 2>/dev/null \
      | sed -n 's/^go version go\([^[:space:]]*\) .*/\1/p' || true)"
    if printf '%s' "${RC_REAL}" | grep -Eq '^[0-9]+\.[0-9]+(\.[0-9]+)?((rc|beta)[0-9]+)?$'; then
      GO_VERSION="${NEXT_MINOR}-rc"
      GO_REF="${NEXT_MINOR}-rc-${DEBIAN_VERSION}"
      GO_REAL="${RC_REAL}"
      info "检测到 RC 通道 ${RC_REF}（go${GO_REAL}），本次构建预发布版本"
    fi
  fi
fi

BASE_DIGEST="$(docker buildx imagetools inspect "golang:${GO_REF}" \
  --format '{{.Manifest.Digest}}' 2>/dev/null || true)"
[ -n "${BASE_DIGEST}" ] || BASE_DIGEST="unknown"
MINOR="$(printf '%s' "${GO_REAL}" | cut -d. -f1,2 | sed 's/[^0-9.].*$//')"
# 预发布（1.28rc1 / 1.28beta2）：<major.minor> / latest 是正式版的位置，不能被 RC 顶掉；
# 只额外滚一个同通道标签，以 Go 版本号为准：1.28rc1 → 1.28-rc，1.28beta2 → 1.28-beta。
case "${GO_REAL}" in
  *rc[0-9]*) PRE_TAG="${MINOR}-rc" ;;
  *beta[0-9]*) PRE_TAG="${MINOR}-beta" ;;
  *) PRE_TAG="" ;;
esac
if [ -n "${PRE_TAG}" ]; then PRE_RELEASE=yes; else PRE_RELEASE=no; fi

# ---------- 3.1 解析工具版本（层缓存的前提） ----------
# 把 latest 变成具体版本号再传给 Dockerfile，缓存键才会跟着版本走。
# 解析失败不阻断构建：回退 latest，由 Dockerfile 在构建时自行解析（缓存不生效）。
DOCKERFILE_GOPROXY="$(read_env GOPROXY "$DOCKERFILE_GOLANG")"
NPM_REGISTRY="$(read_npm_registry "$DOCKERFILE_GOLANG")"
TOOL_VARS="$(dockerfile_tool_vars "$DOCKERFILE_GOLANG") UPX_VERSION NODE_VERSION PNPM_VERSION CNB_CLI_VERSION EDGEONE_VERSION WRANGLER_VERSION ESA_CLI_VERSION CF_VERSION"

# 自检：Dockerfile 里出现的 go install 版本变量都要在 GO_TOOL_MODULES 里登记
missing_modules=""
for var in $(dockerfile_tool_vars "$DOCKERFILE_GOLANG"); do
  printf '%s\n' "${GO_TOOL_MODULES}" | grep -q "^${var}=" \
    || missing_modules="${missing_modules} ${var}"
done
[ -z "${missing_modules}" ] \
  || die "这些 go install 版本变量没在 GO_TOOL_MODULES 里登记模块路径：${missing_modules}"

resolved_versions=""
if resolved_versions="$(with_heartbeat '解析工具版本' resolve_versions)"; then
  info "工具版本解析结果："
  printf '%s\n' "${resolved_versions}" | sed 's/^/    /'
else
  resolved_versions=""
  warn "工具版本解析失败，回退 latest：本次由 Dockerfile 在构建时解析，层缓存不生效"
fi
# 空结果是「静默失败」的典型表现（比如容器没拿到脚本），单独告警，别让它悄悄过去
[ -n "${resolved_versions}" ] \
  || warn "工具版本解析没有任何结果：本次全部走 Dockerfile 里的 @latest，元数据里的版本以镜像内实际安装为准"

# ---------- 4. 时间戳与标签 ----------
BUILD_DATE="$(git log -1 --format=%cI 2>/dev/null || true)"
[ -n "${BUILD_DATE}" ] || BUILD_DATE="${EPOCH_DATE}"
STAMP="${GO_REAL}"
VCS_REF="${CNB_COMMIT:-unknown}"
BUILT_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

info "IMAGE        ${IMAGE}"
info "GO_REF       golang:${GO_REF}"
info "GO_REAL      ${GO_REAL}"
info "BASE_DIGEST  ${BASE_DIGEST}"
info "MINOR        ${MINOR}"
info "PRE_RELEASE  ${PRE_RELEASE}"
info "PRE_TAG      ${PRE_TAG:-<无>}"
info "STAMP        ${STAMP}"
info "SOURCE       ${IMAGE_SOURCE}"
info "BUILD_DATE   ${BUILD_DATE}"
info "VCS_REF      ${VCS_REF}"

# ---------- 5. 登录 ----------
info "登录 ${CNB_DOCKER_REGISTRY}"
printf '%s' "${CNB_TOKEN}" \
  | docker login -u "${CNB_TOKEN_USER_NAME}" --password-stdin "${CNB_DOCKER_REGISTRY}" \
  || die "docker login 失败"

# ---------- 6. buildx 自检 ----------
# CNB 的 services: docker 已内置可做多架构的 builder，不要再 create
# --driver docker-container：受限容器里拉不起嵌套 buildkitd，会 bootstrap 失败。
docker buildx version || die "docker buildx 不可用"
docker buildx inspect >/dev/null || die "buildx builder 不可用"

# ---------- 7. 原生单架构构建（STAGE=build） ----------
# 层缓存按架构写到 <镜像>:buildcache-<arch>，跨节点共享：
#   命中   → apt / Node / go install 整段跳过，只剩拉基座、推单架构清单；
#   未命中 → 只重建版本变了的那一层。
if [ "${STAGE}" = "build" ]; then
  CACHE_REF="${IMAGE}:${CACHE_REF_SUFFIX}-${ARCH}"
  CACHE_FROM_READY=""
  if [ "${CACHE}" = "on" ]; then
    if docker buildx imagetools inspect "${CACHE_REF}" >/dev/null 2>&1; then
      CACHE_FROM_READY=yes
      info "缓存源 ${CACHE_REF} 可读，本次尝试命中"
    else
      info "缓存源 ${CACHE_REF} 还不存在，本次只写不读"
    fi
  fi

  build_image() (
    mode=$1
    set -- \
      -t "${IMAGE}:${STAMP}-linux-${ARCH}" \
      --platform "${PLATFORM}" \
      --build-arg "GO_VERSION=${GO_VERSION}" \
      --build-arg "DEBIAN_VERSION=${DEBIAN_VERSION}" \
      --build-arg "GITHUB_MIRROR=${MIRROR}" \
      --build-arg "NODE_MIRROR=${MIRROR}" \
      --build-arg "IMAGE_VERSION=${STAMP}" \
      --build-arg "IMAGE_SOURCE=${IMAGE_SOURCE}" \
      --build-arg "VCS_REF=${VCS_REF}" \
      --build-arg "BUILD_DATE=${BUILD_DATE}" \
      --build-arg "BASE_DIGEST=${BASE_DIGEST}"
    for var in ${TOOL_VARS}; do
      val="$(version_value "${var}")"
      [ -n "${val}" ] || val="latest"
      set -- "$@" --build-arg "${var}=${val}"
    done
    case "${mode}" in
      on)
        if [ -n "${CACHE_FROM_READY}" ]; then
          set -- "$@" --cache-from "type=registry,ref=${CACHE_REF}"
        fi
        set -- "$@" --cache-to "type=registry,ref=${CACHE_REF},mode=${CACHE_MODE}"
        ;;
      off) set -- "$@" --no-cache ;;
      *) : ;;
    esac
    set -- "$@" --provenance=mode=min --sbom=false -f "${DOCKERFILE_GOLANG}" --push .
    with_heartbeat '构建镜像' docker buildx build "$@"
  )

  info "构建 ${IMAGE}:${STAMP}-linux-${ARCH}（${PLATFORM}）"
  if [ "${CACHE}" = "off" ]; then
    build_image off || die "golang 镜像 docker buildx build 失败（CACHE=off）"
  elif ! build_image on; then
    # 有的 registry 不接受 buildx 的缓存清单（media type / 权限），而且缓存导出是在
    # 镜像推完之后才报错。去掉缓存重试一次，别让当天的构建白跑。
    warn "带缓存的构建失败：可能是 registry 不支持 buildx 缓存清单，去掉缓存重试一次"
    build_image plain || die "golang 镜像 docker buildx build 失败"
  fi

  ARCH_DIGEST="$(docker buildx imagetools inspect "${IMAGE}:${STAMP}-linux-${ARCH}" \
    --format '{{.Manifest.Digest}}' 2>/dev/null || true)"
  [ -n "${ARCH_DIGEST}" ] || die "无法读取 ${IMAGE}:${STAMP}-linux-${ARCH} 的 manifest digest"
  info "linux/${ARCH} digest ${ARCH_DIGEST}"

  echo "=============================="
  echo "✅ 单架构构建完成 ${IMAGE}:${STAMP}-linux-${ARCH}"
  echo "=============================="
  exit 0
fi

# ---------- 直接挂 manifest（绕开 imagetools create 的 blob 复制） ----------
# CNB 制品库不支持把镜像清单当 blob 读，copy ... unexpected EOF 稳定复现、重试无效。
# 源与目标同仓库时把清单原文 PUT 到新 tag：层 blob 已在制品库里，不触发复制。
REG_HOST="${IMAGE%%/*}"
REPO_PATH="${IMAGE#*/}"
OCI_ACCEPT="application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.docker.distribution.manifest.v2+json"

# /v2/ 的 Www-Authenticate 给出 Bearer realm/service，用 docker login 的同一组凭证换 token。
registry_auth() (
  basic="$(printf '%s:%s' "${CNB_TOKEN_USER_NAME}" "${CNB_TOKEN}" | base64 | tr -d '\n')"
  challenge="$(curl -sS -D - -o /dev/null "https://${REG_HOST}/v2/" 2>/dev/null \
    | tr -d '\r' | grep -i '^www-authenticate:' | tail -n 1 || true)"
  realm="$(printf '%s' "${challenge}" | sed -n 's/.*realm="\([^"]*\)".*/\1/p')"
  service="$(printf '%s' "${challenge}" | sed -n 's/.*service="\([^"]*\)".*/\1/p')"
  if [ -z "${realm}" ]; then
    printf 'Authorization: Basic %s\n' "${basic}"
    return 0
  fi
  token="$(curl -sS -H "Authorization: Basic ${basic}" \
    "${realm}?service=${service}&scope=repository:${REPO_PATH}:pull,push" \
    | sed -n 's/.*"token":"\([^"]*\)".*/\1/p' | tr -d '\n' || true)"
  [ -n "${token}" ] || return 1
  printf 'Authorization: Bearer %s\n' "${token}"
)

# $1=目标 tag，$2=源清单引用（tag 或 sha256:digest）；成功时打印写入的 digest。
put_manifest() (
  tag=$1
  src=$2
  body="$(mktemp)"
  hdr="$(mktemp)"
  put_hdr="$(mktemp)"
  auth="$(registry_auth)" || {
    rm -f "${body}" "${hdr}" "${put_hdr}"
    return 1
  }
  if ! curl -fsS -D "${hdr}" -o "${body}" -H "${auth}" -H "Accept: ${OCI_ACCEPT}" \
    "https://${REG_HOST}/v2/${REPO_PATH}/manifests/${src}"; then
    warn "读取源清单 ${src} 失败"
    rm -f "${body}" "${hdr}" "${put_hdr}"
    return 1
  fi
  media="$(tr -d '\r' <"${hdr}" \
    | sed -n 's/^[Cc]ontent-[Tt]ype:[[:space:]]*\([^;[:space:]]*\).*/\1/p' | tail -n 1)"
  want="$(tr -d '\r' <"${hdr}" \
    | sed -n 's/^[Dd]ocker-[Cc]ontent-[Dd]igest:[[:space:]]*\([^[:space:]]*\).*/\1/p' | tail -n 1)"
  [ -n "${media}" ] || media="application/vnd.oci.image.manifest.v1+json"
  if ! curl -fsS -X PUT -D "${put_hdr}" -o /dev/null \
    -H "${auth}" -H "Content-Type: ${media}" --data-binary "@${body}" \
    "https://${REG_HOST}/v2/${REPO_PATH}/manifests/${tag}"; then
    warn "PUT ${tag} 失败（源 ${src}，Content-Type ${media}）"
    rm -f "${body}" "${hdr}" "${put_hdr}"
    return 1
  fi
  got="$(tr -d '\r' <"${put_hdr}" \
    | sed -n 's/^[Dd]ocker-[Cc]ontent-[Dd]igest:[[:space:]]*\([^[:space:]]*\).*/\1/p' | tail -n 1)"
  if [ -n "${want}" ] && [ -n "${got}" ] && [ "${want}" != "${got}" ]; then
    warn "PUT ${tag} 后 digest 不一致：${want} → ${got}"
    rm -f "${body}" "${hdr}" "${put_hdr}"
    return 1
  fi
  printf '%s\n' "${want:-unknown}"
  rm -f "${body}" "${hdr}" "${put_hdr}"
)

# 把本地文件当清单原文 PUT 到 $1，成功时打印写入的 digest。
put_manifest_body() (
  tag=$1
  body=$2
  media=$3
  hdr="$(mktemp)"
  auth="$(registry_auth)" || {
    rm -f "${hdr}"
    return 1
  }
  if ! curl -fsS -X PUT -D "${hdr}" -o /dev/null \
    -H "${auth}" -H "Content-Type: ${media}" --data-binary "@${body}" \
    "https://${REG_HOST}/v2/${REPO_PATH}/manifests/${tag}"; then
    warn "PUT ${tag} 失败（Content-Type ${media}）"
    rm -f "${hdr}"
    return 1
  fi
  got="$(tr -d '\r' <"${hdr}" \
    | sed -n 's/^[Dd]ocker-[Cc]ontent-[Dd]igest:[[:space:]]*\([^[:space:]]*\).*/\1/p' | tail -n 1)"
  rm -f "${hdr}"
  printf '%s\n' "${got:-unknown}"
)

# 读取单架构 index，输出其中 manifests 数组的原文（不含方括号）。
# 单架构构建带 provenance，推上去的是 index：一个镜像清单 + 一个证明清单，
# 合并时把两个 index 的条目原样拼起来，保留平台信息与证明清单。
fetch_index_entries() (
  ref=$1
  body=$2
  hdr=$3
  auth="$(registry_auth)" || return 1
  if ! curl -fsS -D "${hdr}" -o "${body}" -H "${auth}" -H "Accept: ${OCI_ACCEPT}" \
    "https://${REG_HOST}/v2/${REPO_PATH}/manifests/${ref}"; then
    warn "读取 ${ref} 失败"
    return 1
  fi
  if ! grep -q '"manifests"' "${body}"; then
    warn "${ref} 不是 index（缺少 manifests 字段），无法合并"
    return 1
  fi
  tr -d '\n' <"${body}" \
    | sed 's/.*"manifests"[[:space:]]*:[[:space:]]*\[//; s/\].*$//'
)

# ---------- 8. 合并多架构清单（STAGE=merge） ----------
# 单架构标签由两条 build 流水线各自推好（cnb:await 保证已就绪），
# 这里只把两个 index 的条目拼成多架构 index 再 PUT，不复制任何层 blob。
DIGEST_AMD64="$(docker buildx imagetools inspect "${IMAGE}:${STAMP}-linux-amd64" \
  --format '{{.Manifest.Digest}}' 2>/dev/null || true)"
DIGEST_ARM64="$(docker buildx imagetools inspect "${IMAGE}:${STAMP}-linux-arm64" \
  --format '{{.Manifest.Digest}}' 2>/dev/null || true)"
[ -n "${DIGEST_AMD64}" ] || die "找不到 ${IMAGE}:${STAMP}-linux-amd64（amd64 构建可能未完成）"
[ -n "${DIGEST_ARM64}" ] || die "找不到 ${IMAGE}:${STAMP}-linux-arm64（arm64 构建可能未完成）"

info "合并 ${IMAGE}:${STAMP}"
info "  amd64 ${DIGEST_AMD64}"
info "  arm64 ${DIGEST_ARM64}"

MERGE_TMP="$(mktemp -d)"
ENTRIES_AMD64="$(fetch_index_entries "${STAMP}-linux-amd64" \
  "${MERGE_TMP}/amd64.json" "${MERGE_TMP}/amd64.hdr")" \
  || die "读取 ${IMAGE}:${STAMP}-linux-amd64 清单失败"
ENTRIES_ARM64="$(fetch_index_entries "${STAMP}-linux-arm64" \
  "${MERGE_TMP}/arm64.json" "${MERGE_TMP}/arm64.hdr")" \
  || die "读取 ${IMAGE}:${STAMP}-linux-arm64 清单失败"
[ -n "${ENTRIES_AMD64}" ] || die "${IMAGE}:${STAMP}-linux-amd64 的 manifests 为空"
[ -n "${ENTRIES_ARM64}" ] || die "${IMAGE}:${STAMP}-linux-arm64 的 manifests 为空"

INDEX_MEDIA="$(tr -d '\r' <"${MERGE_TMP}/amd64.hdr" \
  | sed -n 's/^[Cc]ontent-[Tt]ype:[[:space:]]*\([^;[:space:]]*\).*/\1/p' | tail -n 1)"
[ -n "${INDEX_MEDIA}" ] || INDEX_MEDIA="application/vnd.oci.image.index.v1+json"

{
  printf '{"schemaVersion":2,"mediaType":"%s","manifests":[' "${INDEX_MEDIA}"
  printf '%s,' "${ENTRIES_AMD64}"
  printf '%s' "${ENTRIES_ARM64}"
  printf ']}\n'
} >"${MERGE_TMP}/index.json"

GOLANG_INDEX_DIGEST="$(put_manifest_body "${STAMP}" "${MERGE_TMP}/index.json" "${INDEX_MEDIA}")" \
  || die "合并 ${IMAGE}:${STAMP} 失败（Registry API PUT）"
[ -n "${GOLANG_INDEX_DIGEST}" ] || die "合并 ${IMAGE}:${STAMP} 后没有返回 digest"
for arch in amd64 arm64; do
  [ -n "$(manifest_digest_for "${IMAGE}:${STAMP}" "${arch}")" ] \
    || die "合并后的 ${IMAGE}:${STAMP} 缺少 linux/${arch} 条目"
done
info "合并完成 ${IMAGE}:${STAMP} ← ${GOLANG_INDEX_DIGEST}"

# ---------- 9. 冒烟测试（amd64） ----------
docker pull --platform linux/amd64 "${IMAGE}:${STAMP}" \
  || die "拉取 ${IMAGE}:${STAMP} 失败，latest 未提升"
info "冒烟测试 ${IMAGE}:${STAMP}（linux/amd64）"
if ! smoke_output="$(docker run --rm --platform linux/amd64 \
  -e EXPECT_GO="${GO_REAL}" "${IMAGE}:${STAMP}" sh -eu -c '
    fail=""
    got="$(go version | cut -d" " -f3 | sed "s/^go//")"
    [ "$got" = "$EXPECT_GO" ] || fail="$fail go-version($got)"
    for b in go node npm pnpm git curl make jq tar gzip zip unzip pkg-config openssl sha256sum shasum upx nfpm \
      goreleaser sqlc ent entc golangci-lint govulncheck shfmt dockerfmt yamlfmt gojq \
      sql-formatter gotestsum markdownfmt jsonfmt gocover-cobertura gcov2lcov task gh cnb wixl \
      edgeone wrangler esa-cli cf hugo; do
      command -v "$b" >/dev/null 2>&1 || fail="$fail bin:$b"
    done
    # 时区生效：TZ=Asia/Shanghai 下偏移必须是 +0800（tzdata 已装且 zoneinfo 可用）
    [ "$(date +%z)" = "+0800" ] || fail="$fail tz($(date +%z))"
    # git 必须是镜像里的包装脚本（运行时按 CI 环境放开 safe.directory）
    git_path="$(command -v git 2>/dev/null || true)"
    [ "$git_path" = "/usr/local/bin/git" ] || fail="$fail git-shim($git_path)"
    # 版本命令实际跑一遍：工具默认 @latest 自动追新后，只查 presence
    # 挡不住装坏的二进制。--version / version / -v 逐个兜底，
    # 输出丢弃，仅以退出码计 fail。（openssl 用 version，--version 会失败后兜底）
    for b in node npm pnpm openssl sha256sum shasum upx nfpm goreleaser sqlc golangci-lint gojq shfmt gotestsum task gh cnb wixl \
      edgeone wrangler esa-cli cf hugo; do
      command -v "$b" >/dev/null 2>&1 || continue
      "$b" --version >/dev/null 2>&1 \
        || "$b" version >/dev/null 2>&1 \
        || "$b" -v >/dev/null 2>&1 \
        || fail="$fail run:$b"
    done
    if command -v fnpack >/dev/null 2>&1; then fail="$fail fnpack-present"; fi
    if [ -n "$fail" ]; then printf "FAIL%s" "$fail"; exit 1; fi
    # 真实版本：从二进制里的模块信息读（go version -m），比解析 --version 输出可靠。
    # 供元数据使用：CI 解析失败回退 latest 时，这里仍能给出实际装上的版本号。
    for b in nfpm goreleaser sqlc ent entc golangci-lint govulncheck shfmt dockerfmt yamlfmt gojq \
      sql-formatter gotestsum markdownfmt jsonfmt gocover-cobertura gcov2lcov task gh; do
      v="$(go version -m "$(command -v "$b")" 2>/dev/null \
        | sed -n "s/^[[:space:]]*mod[[:space:]][^[:space:]]*[[:space:]]\([^[:space:]]*\).*/\1/p" \
        | head -n 1 || true)"
      printf "TOOLVER %s=%s\n" "$b" "${v:-unknown}"
    done
    printf "TOOLVER node=%s\n" "$(node -v 2>/dev/null | sed "s/^v//" || true)"
    printf "TOOLVER pnpm=%s\n" "$(pnpm -v 2>/dev/null || true)"
    # npm 全局 CLI 不是 Go 编译的，--version 输出格式各异（edgeone 是整幅横幅），
    # 统一从全局 node_modules 的 package.json 取版本。
    npm_root="$(npm root -g 2>/dev/null || true)"
    for p in edgeone wrangler esa-cli cf; do
      printf "TOOLVER %s=%s\n" "$p" \
        "$(node -p "require(process.argv[1]).version" "$npm_root/$p/package.json" 2>/dev/null || true)"
    done
    printf "TOOLVER upx=%s\n" "$(upx --version 2>/dev/null \
      | sed -n "s/^upx \([0-9][0-9.]*\).*/\1/p" | head -n 1 || true)"
    # hugo version 输出形如 "hugo v0.171.0+extended linux/amd64 ..."，取带 v 的版本号
    printf "TOOLVER hugo=%s\n" "$(hugo version 2>/dev/null \
      | sed -n "s/^hugo \(v[0-9][0-9.]*\).*/\1/p" | head -n 1 || true)"
    # cnb 不是 Go 编译的二进制，go version -m 读不到，直接取 --version 输出
    printf "TOOLVER cnb=%s\n" "$(cnb --version 2>/dev/null | head -n 1 || true)"
    # wixl 是 apt 装的、没有 ARG 版本变量，版本只能从包信息里取，随冒烟一起带出来
    printf "SMOKE_OK wixl=%s" "$(dpkg-query -W -f="\${Version}" wixl 2>/dev/null || echo unknown)"
  ' 2>&1)"; then
  die "golang 镜像冒烟测试失败，latest 未提升：${smoke_output:-docker run 无输出}"
fi
case "${smoke_output}" in
  *SMOKE_OK*) : ;;
  *) die "golang 镜像冒烟测试输出异常，latest 未提升：${smoke_output}" ;;
esac

# git 包装脚本的运行时判断：调用一次 git，看系统级 safe.directory 有没有被写上。
# 开关默认关：只有 CI=true + CNB=true + GIT_SHIM_SAFE_DIRECTORY=true 才写；
# 三种环境都过一遍；这里是运行时验证，和镜像构建环境无关。
git_safe_probe() (
  docker run --rm --platform linux/amd64 "$@" "${IMAGE}:${STAMP}" \
    sh -eu -c 'git --version >/dev/null; git config --system --get-all safe.directory 2>/dev/null || true'
)

git_safe_cnb="$(git_safe_probe -e CI=true -e CNB=true -e GIT_SHIM_SAFE_DIRECTORY=true)"
case "${git_safe_cnb}" in
  *'*'*) : ;;
  *) die "CNB 流水线容器 + 显式开关下 git 未自动放开 safe.directory（得到：${git_safe_cnb:-空}），latest 未提升" ;;
esac

git_safe_plain="$(git_safe_probe)"
[ -z "${git_safe_plain}" ] \
  || die "非 CI 环境不应写 safe.directory（得到：${git_safe_plain}），latest 未提升"

git_safe_ci_only="$(git_safe_probe -e CI=true -e CNB=true)"
[ -z "${git_safe_ci_only}" ] \
  || die "没给 GIT_SHIM_SAFE_DIRECTORY=true 时不应写 safe.directory（得到：${git_safe_ci_only}），latest 未提升"
WIXL_VERSION="$(printf '%s' "${smoke_output}" \
  | sed -n 's/.*SMOKE_OK wixl=\([^[:space:]]*\).*/\1/p' | head -n 1)"
[ -n "${WIXL_VERSION}" ] || WIXL_VERSION="unknown"

# 冒烟容器里顺手打印了每个二进制的真实版本（go version -m / 工具自身 --version），
# 这里解析成 KEY=VALUE：元数据以镜像里实际装上的版本为准。
TOOL_VERSIONS_ACTUAL="$(printf '%s\n' "${smoke_output}" \
  | sed -n 's/^TOOLVER \([^=]*\)=\(..*\)$/\1=\2/p')"
actual_bin_version() (printf '%s\n' "${TOOL_VERSIONS_ACTUAL}" | sed -n "s/^$1=//p" | head -n 1)

# 系统包版本：包清单从本镜像对应的 Dockerfile 自动提取（改 Dockerfile 自动跟上），
# 版本取自镜像内的 dpkg 数据库；构建期装过、最后被 purge 的包显示 absent。
apt_pkgs_from_dockerfile() (
  # Dockerfile 现在把包清单收在 apt_packages 变量里（含续行）；旧写法（包名直接
  # 跟在 apt-get install 后面）作为兜底，两种布局都能取到。
  pkgs="$(sed -n '/apt_packages="/,/";/p' "$1" \
    | sed 's/apt_packages="//; s/[";]//g; s/\\//g' \
    | tr '[:space:]' '\n' \
    | grep -E '^[a-z][a-z0-9+.-]*$' \
    | grep -vxE 'export|apt-get|install|update|rm|rf|yes|no|sh|set' | sort -u)"
  if [ -z "${pkgs}" ]; then
    pkgs="$(sed -n '/apt-get install/,/;/p' "$1" \
      | sed 's/#.*//; s/\\//g; s/;//g' | tr '[:space:]' '\n' \
      | grep -E '^[a-z][a-z0-9+.-]*$' \
      | grep -vxE 'export|apt-get|install|update|rm|rf|yes|no|sh|set' | sort -u)"
  fi
  if [ -n "${pkgs}" ]; then printf '%s\n' "${pkgs}"; fi
)
apt_versions_from_image() (
  img=$1
  pkgs=$2
  [ -n "${pkgs}" ] || {
    printf 'none'
    return 0
  }
  # shellcheck disable=SC2086  # 包名按空白拆成多个位置参数
  docker run --rm --platform linux/amd64 "${img}" \
    sh -c 'for p in "$@"; do v="$(dpkg-query -W -f="\${Version}" "$p" 2>/dev/null || true)"; printf "%s=%s " "$p" "${v:-absent}"; done' \
    sh ${pkgs} 2>/dev/null | sed 's/[[:space:]]*$//' || true
)
APT_VERSIONS="$(apt_versions_from_image "${IMAGE}:${STAMP}" \
  "$(apt_pkgs_from_dockerfile "${DOCKERFILE_GOLANG}")")"
[ -n "${APT_VERSIONS}" ] || APT_VERSIONS="unknown"

label_version="$(docker image inspect \
  --format '{{index .Config.Labels "org.opencontainers.image.version"}}' \
  "${IMAGE}:${STAMP}" 2>/dev/null || true)"
[ "${label_version}" = "${STAMP}" ] \
  || die "golang OCI label 校验失败：org.opencontainers.image.version=${label_version:-<空>}，期望 ${STAMP}"

# ---------- 10. 提升可变标签（冒烟通过后才动） ----------
if [ "${PRE_RELEASE}" = "yes" ]; then
  put_manifest "${PRE_TAG}" "${STAMP}" \
    || die "提升 ${IMAGE}:${PRE_TAG} 失败（Registry API PUT）"
  info "预发布 ${STAMP}：滚通道标签 ${IMAGE}:${PRE_TAG}，不提升 ${MINOR} / latest"
else
  for tag in "${MINOR}" latest; do
    put_manifest "${tag}" "${STAMP}" \
      || die "提升 ${IMAGE}:${tag} 失败（Registry API PUT）"
    info "提升 ${IMAGE}:${tag} → ${STAMP}"
  done
fi

# ---------- 11. 汇总元数据 ----------
GOLANG_DIGEST_SHORT="$(printf '%s' "${GOLANG_INDEX_DIGEST#sha256:}" | cut -c1-12)"
GOLANG_SIZE_AMD64="$(image_size_mb "${IMAGE}:${STAMP}" amd64)"
GOLANG_SIZE_ARM64="$(image_size_mb "${IMAGE}:${STAMP}" arm64)"

# 工具版本汇总：
#   · tools       一行可读字符串（保留，兼容已有读法）
#   · <arg 名小写> 每个工具一个扁平 key（如 golangci_lint_version），jq / badge 可直接取
#   · wixl_version apt 装的 wixl 没有 ARG，版本从冒烟容器里带出来
TOOLS_SUMMARY=""
TOOLS_JSON=""
for var in ${TOOL_VARS}; do
  val="$(version_value "${var}")"
  # 优先用镜像里实际装上的版本：解析失败回退 latest 时，构建期装的是「当时最新」，
  # 只有从二进制里读才知道真版本号。
  bin="$(printf '%s\n' "${TOOL_BINS}" | sed -n "s/^${var}=//p" | head -n 1)"
  if [ -n "${bin}" ]; then
    actual="$(actual_bin_version "${bin}")"
    # 官方二进制的 go version -m 常常没有版本信息（(devel)）或带构建标记（+dirty），
    # 这类值不能当版本号，继续用解析出来的值。
    actual="${actual%+dirty}"
    case "${actual}" in
      '' | unknown | '(devel)' | devel) : ;;
      *) val="${actual}" ;;
    esac
  fi
  [ -n "${val}" ] || val="latest"
  TOOLS_SUMMARY="${TOOLS_SUMMARY}$(printf '%s' "${var%%_VERSION}" | tr '[:upper:]' '[:lower:]')=${val} "
  TOOLS_JSON="${TOOLS_JSON}  \"$(printf '%s' "${var}" | tr '[:upper:]' '[:lower:]')\": \"${val}\",
"
done
TOOLS_SUMMARY="${TOOLS_SUMMARY}wixl=${WIXL_VERSION} "
TOOLS_JSON="${TOOLS_JSON}  \"wixl_version\": \"${WIXL_VERSION}\",
"

# 向 CNB Stage Result 输出变量（必须 source 才生效）
printf '##[set-output image_version=%s]\n' "${STAMP}"
printf '##[set-output golang_version=%s]\n' "${GO_REAL}"
export IMAGE_VERSION="${STAMP}"

mkdir -p .cnb
cat >"${ANNOTATION_FILE}" <<EOF
{
  "golang_image": "${IMAGE}",
  "golang_digest": "${GOLANG_INDEX_DIGEST}",
  "golang_digest_short": "${GOLANG_DIGEST_SHORT}",
  "golang_size": "${GOLANG_SIZE_AMD64}",
  "golang_size_arm64": "${GOLANG_SIZE_ARM64}",
  "image_version": "${STAMP}",
  "golang_version": "${GO_REAL}",
  "base_image": "golang:${GO_REF}",
  "base_digest": "${BASE_DIGEST}",
  "apt_versions": "${APT_VERSIONS}",
  "tools": "${TOOLS_SUMMARY% }",
${TOOLS_JSON}  "built_at": "${BUILT_AT}",
  "source_date": "${BUILD_DATE}"
}
EOF

info "golang  digest ${GOLANG_INDEX_DIGEST}"
info "golang  size   amd64 ${GOLANG_SIZE_AMD64} / arm64 ${GOLANG_SIZE_ARM64}"
info "工具版本       ${TOOLS_SUMMARY% }"
info "元数据         ${ANNOTATION_FILE}"

echo "=============================="
echo "🎉 构建完成 ${IMAGE}:${STAMP}"
echo "=============================="
