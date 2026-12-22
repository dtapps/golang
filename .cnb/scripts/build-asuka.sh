#!/bin/sh
# ===================================================================
# CNB 专用（build-asuka 流水线）：两阶段构建 asuka 镜像
#
#   STAGE=build  → 在原生 Runner（cnb:arch:amd64 / cnb:arch:arm64:v8）上
#                  构建并推送单架构镜像：<镜像>:<版本>-linux-<arch>
#   STAGE=merge  → 合并 amd64 / arm64 清单为多架构标签，
#                  冒烟、提升可变标签、写元数据
#
#   <registry>/<repo>/asuka  → golang + GTK4/libadwaita + asuka CLI
#
# 本脚本不构建基础镜像：它要求 <registry>/<repo>:<go 版本> 已由 build-golang
# 流水线推好，直接 FROM 那个 manifest list，只追加 GTK4/libadwaita 开发包与
# asuka CLI。定时任务排在 viva（10:05）之后 1 小时，即 11:05。
#
# CNB 侧独立实现，与 .github/scripts/build-asuka.sh 各自维护、不互相引用。
# 标签规则、冒烟断言与 GitHub 侧保持一致。
#
# 与 GitHub 侧的差异：
#   1. 镜像名从 CNB_DOCKER_REGISTRY + CNB_REPO_SLUG_LOWERCASE 派生；
#   2. asuka 版本解析走基座 Dockerfile 里的 GOPROXY（CNB 侧多源回退）；
#   3. 元数据写 .cnb/annotation-asuka.json，并通过 ##[set-output] 输出变量；
#   4. 多一层自检：脚本被 imports 改写时立刻停下。
#
# 环境变量（cron 与按钮都由 CNB 注入 CNB_*）：
#   version        选填，Go 版本：留空 = Dockerfile 的 GO_VERSION
#   asuka_version 选填，asuka 版本：留空 / latest = 解析上游最新版（预发布基座时含预发布）
#                  （官方二进制没发或装不上时自动降一个 patch 版本重试一次，只降一次）；
#                  也可填 v0.1.0 / 0.1.0
#   CACHE          on（默认）/ off（关闭层缓存并强制全量重建）
#
# 版本解析为什么要先做：层缓存按 build-arg 的值算缓存键。每天都传字符串
# latest，缓存键永远不变，asuka 安装那一层会一直命中第一次的产物，asuka
# 再也不升级。所以构建前先在基础镜像里用 go list 把 latest 解析成具体 tag（如 v0.1.0），
# 再以 --build-arg 传入：上游没发新版就全命中，发新版才重建那一层。
#
# 安装方式：官方预编译二进制优先（asuka-linux-{x64,arm64}.tar.gz，install-tool 下载即用），
# 没有二进制或下载失败才回退 go install 现场编译。CNB 在国内，GitHub Release 走
# DaoCloud 镜像，镜像没缓存该资产时再回官方源。
#
# 依赖：docker buildx（CNB services: docker 自带）、jq 可选（体积精确求和）。
# ===================================================================

set -eu

# ---------- 常量 ----------
# 路径写死，不从环境变量读：imports 处理曾把 ${...} 改写成带引号的字面量。
DOCKERFILE_GOLANG=".cnb/docker/Dockerfile.golang"
DOCKERFILE_ASUKA=".cnb/docker/Dockerfile.asuka"
STAGE="${STAGE:-}"
ARCH="${ARCH:-}"
EPOCH_DATE="1970-01-01T00:00:00Z"
MIN_IMAGE_BYTES=1048576
ANNOTATION_FILE=".cnb/annotation-asuka.json"
# 基础镜像由另一条流水线产出，等待它出现在 registry（5 分钟）
BASE_WAIT_ATTEMPTS=20
BASE_WAIT_SECONDS=15
# 层缓存按架构写到 <镜像>:buildcache-<arch>，mode=min 只导出最终镜像里已有的层（单阶段构建够用）
CACHE_REF_SUFFIX="buildcache"
CACHE_MODE="min"
# CNB 在国内，GitHub Release 走 DaoCloud 镜像（与基座 Dockerfile.golang 同一个前缀）；
# 镜像没缓存到某个资产时再回官方源，与 install-tool.sh 的尝试顺序一致。
GITHUB_MIRROR="https://files.m.daocloud.io"
GITHUB_BASES="${GITHUB_MIRROR%/}/github.com https://github.com"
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

# 从 Dockerfile 的 ENV 行读变量值：解析 asuka 版本和构建必须走同一个 GOPROXY
# （CNB 侧基座是 Go module 多源回退，解析也要走同一份 GOPROXY，否则 proxy.golang.org 连不上）
read_env() (
  name=$1
  file=$2
  grep -E "^[[:space:]]*${name}=" "${file}" | head -n 1 \
    | sed "s/.*${name}=//" | sed 's/[[:space:]\\]*$//'
)

# 0.1.1 → v0.1.1；v0.1.1 原样返回
normalize_tag() (
  case "$1" in
    v*) printf '%s\n' "$1" ;;
    *) printf 'v%s\n' "$1" ;;
  esac
)

# 上一个 patch 版本：v1.2.3 → v1.2.2。只减 patch、不跨 minor
#（v1.2.0 没有可回退的版本，返回空）。
previous_patch_version() (
  case "$1" in
    v[0-9]*.[0-9]*.[0-9]*) : ;;
    *) return 1 ;;
  esac
  nums="$(printf '%s' "$1" | sed 's/^v//')"
  major="$(printf '%s' "$nums" | cut -d. -f1)"
  minor="$(printf '%s' "$nums" | cut -d. -f2)"
  patch="$(printf '%s' "$nums" | cut -d. -f3 | sed 's/[^0-9].*$//')"
  if [ -z "$patch" ] || [ "$patch" -le 0 ]; then
    return 1
  fi
  printf 'v%s.%s.%s\n' "$major" "$minor" "$((patch - 1))"
)

# 在基础镜像里解析 asuka 的最新版本（预发布基座时含预发布）。
# 放在容器里跑：不依赖 runner 装了 go / curl，模块路径与 tag 对应关系也交给 go
# （模块路径直接写在 go.mod 里，go list 会给出正确的 vX.Y.Z）。
resolve_asuka_latest() {
  set -- --rm -i --platform "${PLATFORM}"
  if [ -n "${DOCKERFILE_GOPROXY}" ]; then
    set -- "$@" -e "GOPROXY=${DOCKERFILE_GOPROXY}"
  fi
  set -- "$@" -e "RESOLVE_PRE=${PRE_RELEASE:-no}"
  script_resolve=$(
    cat <<'RESOLVE_EOF'
set -eu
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

if [ "${RESOLVE_PRE:-no}" = "yes" ]; then
  go list -m -versions 'github.com/egoist/asuka' 2>/dev/null | tr ' ' '\n' | pick_highest || true
else
  go list -m -f '{{.Version}}' 'github.com/egoist/asuka@latest'
fi
RESOLVE_EOF
  )
  # 用 base64 传给 sh -c，避免走 stdin：CNB 上 `docker run -i ... sh -s <<EOF`
  # 可能拿到空 stdin，sh 读到空脚本会静默退出 0，解析结果变成空串。
  # 与 build-golang.sh 里解析工具版本的做法保持一致。
  b64_resolve=$(printf '%s' "${script_resolve}" | base64 | tr -d '\n')
  docker run "$@" "golang:${GO_REF}" sh -c "printf '%s' '${b64_resolve}' | base64 -d | sh"
}

# 探针（首选）：这个版本发没发 Linux 官方二进制？
# 只读 release 的 SHA256SUMS（2.5KB），不装、不编译，所以不会占 Runner 的 CPU / 内存。
# 两个架构的资产（x64 / arm64）都在才算通过：两条 arch 流水线拿到同一个判定，
# 不会出现 amd64 降级、arm64 不降级导致的跨架构版本分裂。
probe_asuka_release() (
  probe_version=$1
  sums="$(mktemp)"
  trap 'rm -f "${sums}"' EXIT
  # 资产存在性直接放在循环里判：有的 curl / 代理对 404 也返回 0，
  # 只看退出码会让「镜像没缓存」误判成通过、不再试官方源。
  for base in ${GITHUB_BASES}; do
    if curl -fsSL --retry 2 --retry-delay 2 --connect-timeout 20 \
      "${base}/egoist/asuka/releases/download/${probe_version}/SHA256SUMS" \
      -o "${sums}" 2>/dev/null \
      && grep -q 'asuka-linux-x64\.tar\.gz' "${sums}" \
      && grep -q 'asuka-linux-arm64\.tar\.gz' "${sums}"; then
      return 0
    fi
  done
  warn "asuka ${probe_version} 的官方 Release 里没有同时具备 x64 / arm64 的 Linux 二进制"
  return 1
)

# 探针（兜底）：老版本 / 上游只打了 tag 没传资产时，退回现场编译一次
# （固定 linux/amd64 交叉编译，纯 Go 不需要 QEMU；与下面镜像里的回退路径一致）。
# 失败时把退出码打出来：137 表示被 OOM / 资源限制杀掉，这类失败在日志里没有 stderr，
# 不打退出码就只剩一句「安装失败」，排查时无从下手。
probe_asuka_compile() (
  probe_version=$1
  set -- --rm
  if [ -n "${DOCKERFILE_GOPROXY}" ]; then
    set -- "$@" -e "GOPROXY=${DOCKERFILE_GOPROXY}"
  fi
  set -- "$@" -e "ASUKA_PROBE_VERSION=${probe_version}" \
    -e "GOOS=linux" -e "GOARCH=amd64"
  script_probe=$(
    cat <<'PROBE_EOF'
set -eu
go install "github.com/egoist/asuka/cmd/asuka@${ASUKA_PROBE_VERSION}"
test -x "${GOPATH}/bin/asuka"
PROBE_EOF
  )
  # 用 base64 传给 sh -c，避免走 stdin：CNB 上 `docker run -i ... sh -s <<EOF`
  # 可能拿到空 stdin，sh 读到空脚本会静默退出 0，解析结果变成空串。
  # 与 build-golang.sh 里解析工具版本的做法保持一致。
  b64_probe=$(printf '%s' "${script_probe}" | base64 | tr -d '\n')
  set +e
  docker run "$@" "golang:${GO_REF}" sh -c "printf '%s' '${b64_probe}' | base64 -d | sh"
  rc=$?
  set -e
  if [ "${rc}" -ne 0 ]; then
    warn "asuka ${probe_version} 的 go install 探针退出码 ${rc}（137 = 被 OOM / 资源限制杀掉）"
    return 1
  fi
)

# 探针：先看有没有官方二进制，没有才现场编译。
probe_asuka_install() {
  if probe_asuka_release "$1"; then
    return 0
  fi
  warn "asuka $1 没有可用的 Linux 官方二进制，退到 go install 编译探针"
  probe_asuka_compile "$1"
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
ASUKA_IMAGE="${IMAGE}/asuka"
IMAGE_SOURCE="${CNB_REPO_URL_HTTPS}"

# cron 不传 version / asuka_version
version="${version:-}"
asuka_version="${asuka_version:-}"
# CACHE=off：关闭层缓存并强制全量重建
CACHE="${CACHE:-on}"
case "${CACHE}" in
  on | off) : ;;
  *) die "CACHE 只接受 on / off，收到：${CACHE}" ;;
esac

echo "=============================="
if [ "${STAGE}" = "build" ]; then
  echo "🔧 原生构建 Golang + asuka 镜像（CNB / linux-${ARCH}）"
else
  echo "🔗 合并多架构清单并发布 Golang + asuka 镜像（CNB）"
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
# asuka_version 留空 / latest：解析上游最新版（预发布基座时含预发布）；
# 也可以钉具体 tag，允许预发布后缀（v0.1.0）。
case "$asuka_version" in
  '' | latest) : ;;
  *)
    printf '%s' "${asuka_version}" | grep -Eq '^v?[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$' \
      || die "asuka_version 只接受版本号（如 v0.1.1 / 0.1.1 / v0.1.0），收到：${asuka_version}"
    ;;
esac

# ---------- 2. 基座引用 ----------
[ -f "$DOCKERFILE_GOLANG" ] \
  || die "找不到 ${DOCKERFILE_GOLANG}（当前目录 $(pwd)）：请在仓库根目录执行本脚本"
[ -f "$DOCKERFILE_ASUKA" ] \
  || die "找不到 ${DOCKERFILE_ASUKA}（当前目录 $(pwd)）：请在仓库根目录执行本脚本"
GO_VERSION="$(read_arg GO_VERSION "$DOCKERFILE_GOLANG")"
DEBIAN_VERSION="$(read_arg DEBIAN_VERSION "$DOCKERFILE_GOLANG")"
[ -n "${GO_VERSION}" ] || die "无法从 ${DOCKERFILE_GOLANG} 解析 ARG GO_VERSION"
[ -n "${DEBIAN_VERSION}" ] || die "无法从 ${DOCKERFILE_GOLANG} 解析 ARG DEBIAN_VERSION"
if [ -n "$version" ]; then
  GO_VERSION="$version"
  info "version 入参 ${version}"
fi
GO_REF="${GO_VERSION}-${DEBIAN_VERSION}"

ASUKA_VERSION_DEFAULT="$(read_arg ASUKA_VERSION "$DOCKERFILE_ASUKA")"
[ -n "${ASUKA_VERSION_DEFAULT}" ] || die "无法从 ${DOCKERFILE_ASUKA} 解析 ARG ASUKA_VERSION"

# ---------- 3. 解析实际 Go 版本 ----------
info "解析基座 golang:${GO_REF} 的实际版本"
GO_REAL="$(docker run --rm --platform "${PLATFORM}" "golang:${GO_REF}" go version 2>/dev/null \
  | sed -n 's/^go version go\([^[:space:]]*\) .*/\1/p' || true)"
printf '%s' "${GO_REAL}" | grep -Eq '^[0-9]+\.[0-9]+(\.[0-9]+)?((rc|beta)[0-9]+)?$' \
  || die "无法解析 golang:${GO_REF} 的 Go 版本（得到：${GO_REAL:-空}），检查 Docker 服务与网络"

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

MINOR="$(printf '%s' "${GO_REAL}" | cut -d. -f1,2 | sed 's/[^0-9.].*$//')"
# 预发布（1.28rc1 / 1.28beta2）：<major.minor> / latest 是正式版的位置，不能被 RC 顶掉；
# 只额外滚一个同通道标签，以 Go 版本号为准：1.28rc1 → 1.28-rc，1.28beta2 → 1.28-beta。
case "${GO_REAL}" in
  *rc[0-9]*) PRE_TAG="${MINOR}-rc" ;;
  *beta[0-9]*) PRE_TAG="${MINOR}-beta" ;;
  *) PRE_TAG="" ;;
esac
if [ -n "${PRE_TAG}" ]; then PRE_RELEASE=yes; else PRE_RELEASE=no; fi

# ---------- 3.1 解析 asuka 版本（层缓存的前提） ----------
DOCKERFILE_GOPROXY="$(read_env GOPROXY "$DOCKERFILE_GOLANG")"
ASUKA_FALLBACK_VERSION="$(read_arg ASUKA_FALLBACK_VERSION "$DOCKERFILE_ASUKA")"
[ -n "${ASUKA_FALLBACK_VERSION}" ] \
  || die "无法从 ${DOCKERFILE_ASUKA} 解析 ARG ASUKA_FALLBACK_VERSION"
case "$asuka_version" in
  '' | latest)
    # Dockerfile 默认值可能本身就是一个具体 tag（本地改过默认值时尊重它）
    if [ "${ASUKA_VERSION_DEFAULT}" != "latest" ]; then
      ASUKA_VERSION="$(normalize_tag "${ASUKA_VERSION_DEFAULT}")"
      info "asuka_version 留空：使用 Dockerfile 默认 ${ASUKA_VERSION}"
    else
      ASUKA_LATEST="$(resolve_asuka_latest 2>/dev/null \
        | tr -d '[:space:]' || true)"
      if printf '%s' "${ASUKA_LATEST}" | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$'; then
        ASUKA_VERSION="${ASUKA_LATEST}"
        info "asuka_version 留空：解析到上游最新版 ${ASUKA_VERSION}"
      else
        ASUKA_VERSION="$(normalize_tag "${ASUKA_FALLBACK_VERSION}")"
        warn "无法解析 asuka 最新版本（得到：${ASUKA_LATEST:-空}），回退到 ${ASUKA_VERSION}"
      fi
    fi
    ;;
  *)
    ASUKA_VERSION="$(normalize_tag "$asuka_version")"
    info "asuka_version 入参 ${ASUKA_VERSION}"
    ;;
esac

# merge 阶段不再探针：版本只由 build 阶段决定，合并后一律以镜像里实际装上的
# 为准，避免 build 与 merge 两次解析之间上游发版造成误判。
if [ "${STAGE}" = "build" ]; then
  # 探针 + 自动降级：候选版本装不上（官方二进制没发 / 没资产 / 编译失败）就降一个
  # patch 版本重试一次，只降一次。上游发版本发早了流水线不会卡在下载或 go install。
  if probe_asuka_install "${ASUKA_VERSION}"; then
    info "asuka ${ASUKA_VERSION} 探针通过（官方二进制或源码可安装）"
  else
    PREV_VERSION="$(previous_patch_version "${ASUKA_VERSION}" || true)"
    if [ -z "${PREV_VERSION}" ]; then
      die "asuka ${ASUKA_VERSION} 安装失败，且没有可回退的上一个 patch 版本：请手动指定 asuka_version"
    fi
    warn "asuka ${ASUKA_VERSION} 安装失败（官方二进制与编译都不行），回退到 ${PREV_VERSION} 重试一次"
    if ! probe_asuka_install "${PREV_VERSION}"; then
      die "asuka ${ASUKA_VERSION} 与 ${PREV_VERSION} 都装不上（官方二进制与编译都不行）：请手动指定 asuka_version"
    fi
    ASUKA_VERSION="${PREV_VERSION}"
    info "asuka 版本回退到 ${ASUKA_VERSION}"
  fi
fi

# ---------- 4. 时间戳与标签 ----------
BUILD_DATE="$(git log -1 --format=%cI 2>/dev/null || true)"
[ -n "${BUILD_DATE}" ] || BUILD_DATE="${EPOCH_DATE}"
# 标签就是 Go 版本号，不加日期：同名标签每天重建会覆盖。
# asuka 自身的版本不占标签，只记录在元数据 asuka_version 里。
STAMP="${GO_REAL}"
VCS_REF="${CNB_COMMIT:-unknown}"
BUILT_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

info "IMAGE          ${IMAGE}"
info "ASUKA_IMAGE   ${ASUKA_IMAGE}"
info "GO_REF         golang:${GO_REF}"
info "GO_REAL        ${GO_REAL}"
info "MINOR          ${MINOR}"
info "PRE_RELEASE    ${PRE_RELEASE}"
info "PRE_TAG        ${PRE_TAG:-<无>}"
info "STAMP          ${STAMP}"
info "ASUKA         ${ASUKA_VERSION}"
info "SOURCE         ${IMAGE_SOURCE}"
info "BUILD_DATE     ${BUILD_DATE}"
info "VCS_REF        ${VCS_REF}"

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

# ---------- 7. 等基础镜像就绪 ----------
# 定时任务里 build-golang 先跑（00:05），asuka 后跑（11:05）；
# 手动触发时要求基础镜像已经存在。
attempt=0
while [ "${attempt}" -lt "${BASE_WAIT_ATTEMPTS}" ]; do
  if docker buildx imagetools inspect "${IMAGE}:${STAMP}" >/dev/null 2>&1; then
    break
  fi
  attempt=$((attempt + 1))
  info "等待基础镜像 ${IMAGE}:${STAMP}（${attempt}/${BASE_WAIT_ATTEMPTS}）"
  sleep "${BASE_WAIT_SECONDS}"
done
docker buildx imagetools inspect "${IMAGE}:${STAMP}" >/dev/null 2>&1 \
  || die "基础镜像 ${IMAGE}:${STAMP} 不存在：先运行 build-golang 流水线，asuka 镜像必须基于它构建"

BASE_INDEX_DIGEST="$(docker buildx imagetools inspect "${IMAGE}:${STAMP}" \
  --format '{{.Manifest.Digest}}' 2>/dev/null || true)"
[ -n "${BASE_INDEX_DIGEST}" ] || die "无法读取 ${IMAGE}:${STAMP} 的 index digest"

# ---------- 8. 原生单架构构建（STAGE=build） ----------
# 层缓存按架构写到 <镜像>:buildcache-<arch>，两个原生 Runner 各一份。
if [ "${STAGE}" = "build" ]; then
  # 基础镜像 digest 没变、asuka 版本没变时，Go 编译那一层也全命中。
  CACHE_REF="${ASUKA_IMAGE}:${CACHE_REF_SUFFIX}-${ARCH}"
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
      -t "${ASUKA_IMAGE}:${STAMP}-linux-${ARCH}" \
      --platform "${PLATFORM}" \
      --build-arg "GOLANG_IMAGE=${IMAGE}:${STAMP}" \
      --build-arg "ASUKA_VERSION=${ASUKA_VERSION}" \
      --build-arg "GITHUB_MIRROR=${GITHUB_MIRROR}" \
      --build-arg "IMAGE_VERSION=${STAMP}" \
      --build-arg "IMAGE_SOURCE=${IMAGE_SOURCE}" \
      --build-arg "VCS_REF=${VCS_REF}" \
      --build-arg "BUILD_DATE=${BUILD_DATE}" \
      --build-arg "BASE_DIGEST=${BASE_INDEX_DIGEST}"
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
    set -- "$@" --provenance=mode=min --sbom=false -f "${DOCKERFILE_ASUKA}" --push .
    with_heartbeat '构建镜像' docker buildx build "$@"
  )

  info "构建 ${ASUKA_IMAGE}:${STAMP}-linux-${ARCH}（${PLATFORM}）"
  if [ "${CACHE}" = "off" ]; then
    build_image off || die "asuka 镜像 docker buildx build 失败（CACHE=off）"
  elif ! build_image on; then
    # 有的 registry 不接受 buildx 的缓存清单，缓存导出在镜像推完之后才报错。
    warn "带缓存的构建失败：可能是 registry 不支持 buildx 缓存清单，去掉缓存重试一次"
    build_image plain || die "asuka 镜像 docker buildx build 失败"
  fi

  ARCH_DIGEST="$(docker buildx imagetools inspect "${ASUKA_IMAGE}:${STAMP}-linux-${ARCH}" \
    --format '{{.Manifest.Digest}}' 2>/dev/null || true)"
  [ -n "${ARCH_DIGEST}" ] || die "无法读取 ${ASUKA_IMAGE}:${STAMP}-linux-${ARCH} 的 manifest digest"
  info "linux/${ARCH} digest ${ARCH_DIGEST}"

  echo "=============================="
  echo "✅ 单架构构建完成 ${ASUKA_IMAGE}:${STAMP}-linux-${ARCH}"
  echo "=============================="
  exit 0
fi

# ---------- 直接挂 manifest（绕开 imagetools create 的 blob 复制） ----------
# CNB 制品库不支持把镜像清单当 blob 读，copy ... unexpected EOF 稳定复现、重试无效。
# 源与目标同仓库时把清单原文 PUT 到新 tag：层 blob 已在制品库里，不触发复制。
REG_HOST="${IMAGE%%/*}"
REPO_PATH="${ASUKA_IMAGE#*/}"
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

# ---------- 9. 合并多架构清单（STAGE=merge） ----------
# 单架构标签由两条 build 流水线各自推好（cnb:await 保证已就绪），
# 这里只把两个 index 的条目拼成多架构 index 再 PUT，不复制任何层 blob。
DIGEST_AMD64="$(docker buildx imagetools inspect "${ASUKA_IMAGE}:${STAMP}-linux-amd64" \
  --format '{{.Manifest.Digest}}' 2>/dev/null || true)"
DIGEST_ARM64="$(docker buildx imagetools inspect "${ASUKA_IMAGE}:${STAMP}-linux-arm64" \
  --format '{{.Manifest.Digest}}' 2>/dev/null || true)"
[ -n "${DIGEST_AMD64}" ] || die "找不到 ${ASUKA_IMAGE}:${STAMP}-linux-amd64（amd64 构建可能未完成）"
[ -n "${DIGEST_ARM64}" ] || die "找不到 ${ASUKA_IMAGE}:${STAMP}-linux-arm64（arm64 构建可能未完成）"

info "合并 ${ASUKA_IMAGE}:${STAMP}"
info "  amd64 ${DIGEST_AMD64}"
info "  arm64 ${DIGEST_ARM64}"

MERGE_TMP="$(mktemp -d)"
ENTRIES_AMD64="$(fetch_index_entries "${STAMP}-linux-amd64" \
  "${MERGE_TMP}/amd64.json" "${MERGE_TMP}/amd64.hdr")" \
  || die "读取 ${ASUKA_IMAGE}:${STAMP}-linux-amd64 清单失败"
ENTRIES_ARM64="$(fetch_index_entries "${STAMP}-linux-arm64" \
  "${MERGE_TMP}/arm64.json" "${MERGE_TMP}/arm64.hdr")" \
  || die "读取 ${ASUKA_IMAGE}:${STAMP}-linux-arm64 清单失败"
[ -n "${ENTRIES_AMD64}" ] || die "${ASUKA_IMAGE}:${STAMP}-linux-amd64 的 manifests 为空"
[ -n "${ENTRIES_ARM64}" ] || die "${ASUKA_IMAGE}:${STAMP}-linux-arm64 的 manifests 为空"

INDEX_MEDIA="$(tr -d '\r' <"${MERGE_TMP}/amd64.hdr" \
  | sed -n 's/^[Cc]ontent-[Tt]ype:[[:space:]]*\([^;[:space:]]*\).*/\1/p' | tail -n 1)"
[ -n "${INDEX_MEDIA}" ] || INDEX_MEDIA="application/vnd.oci.image.index.v1+json"

{
  printf '{"schemaVersion":2,"mediaType":"%s","manifests":[' "${INDEX_MEDIA}"
  printf '%s,' "${ENTRIES_AMD64}"
  printf '%s' "${ENTRIES_ARM64}"
  printf ']}\n'
} >"${MERGE_TMP}/index.json"

MERGE_DIGEST="$(put_manifest_body "${STAMP}" "${MERGE_TMP}/index.json" "${INDEX_MEDIA}")" \
  || die "合并 ${ASUKA_IMAGE}:${STAMP} 失败（Registry API PUT）"
[ -n "${MERGE_DIGEST}" ] || die "合并 ${ASUKA_IMAGE}:${STAMP} 后没有返回 digest"
for arch in amd64 arm64; do
  [ -n "$(manifest_digest_for "${ASUKA_IMAGE}:${STAMP}" "${arch}")" ] \
    || die "合并后的 ${ASUKA_IMAGE}:${STAMP} 缺少 linux/${arch} 条目"
done
info "合并完成 ${ASUKA_IMAGE}:${STAMP} ← ${MERGE_DIGEST}"

# 版本以镜像里实际装上的为准：build / merge 是两次独立的上游解析，
# 上游在本窗口内发新版时两边可能不一致；元数据与冒烟断言都读镜像里的真实版本。
# 手工钉了版本（入参非空）时仍按入参校验，能挡住装错版本。
case "${asuka_version}" in
  "" | latest)
    ASUKA_VERSION="$(docker run --rm --platform "${PLATFORM}" "${ASUKA_IMAGE}:${STAMP}" \
      sh -c 'go version -m "$(command -v asuka)" 2>/dev/null \
        | sed -n "s/^[[:space:]]*mod[[:space:]][^[:space:]]*[[:space:]]\([^[:space:]]*\).*/\1/p" \
        | head -n 1' | sed 's/+.*$//')"
    [ -n "${ASUKA_VERSION}" ] || ASUKA_VERSION="latest"
    ;;
  *) : ;;
esac

# ---------- 10. 冒烟测试（amd64） ----------
docker pull --platform "${PLATFORM}" "${ASUKA_IMAGE}:${STAMP}" \
  || die "拉取 ${ASUKA_IMAGE}:${STAMP} 失败，latest 未提升"
info "冒烟测试 ${ASUKA_IMAGE}:${STAMP}（linux/amd64）"
if ! smoke_output="$(docker run --rm --platform "${PLATFORM}" \
  -e EXPECT_GO="${GO_REAL}" -e EXPECT_ASUKA="${ASUKA_VERSION}" \
  "${ASUKA_IMAGE}:${STAMP}" sh -eu -c '
    fail=""
    got="$(go version | cut -d" " -f3 | sed "s/^go//")"
    [ "$got" = "$EXPECT_GO" ] || fail="$fail go-version($got)"
    for b in go node pnpm sqlc golangci-lint tar gzip zip unzip pkg-config; do
      command -v "$b" >/dev/null 2>&1 || fail="$fail bin:$b"
    done
    # asuka build 依赖这两个 .pc 文件，装包时断言过，这里再确认一次没被清理掉
    pkg-config --exists gtk4 || fail="$fail pkg:gtk4"
    pkg-config --exists libadwaita-1 || fail="$fail pkg:libadwaita-1"
    command -v asuka >/dev/null 2>&1 || fail="$fail bin:asuka"
    # 版本读二进制里嵌入的模块信息：官方预编译二进制与 go install 都有 buildinfo，
    # 但官方那份的版本带 +dirty 后缀（v0.3.3+dirty），比较前去掉。
    # 缺了这一行说明装成了别的模块/版本。
    asuka_mod="$(go version -m "$(command -v asuka)" 2>/dev/null \
      | sed -n "s/^[[:space:]]*mod[[:space:]]\{1,\}github\.com\/egoist\/asuka[[:space:]]\{1,\}\([^[:space:]]*\).*/\1/p" \
      | head -n 1)"
    asuka_mod="${asuka_mod%%+*}"
    if [ "$EXPECT_ASUKA" != "latest" ]; then
      [ "$asuka_mod" = "$EXPECT_ASUKA" ] || fail="$fail asuka-version(${asuka_mod:-空})"
    fi
    # asuka 有 version 子命令，但源码编译出来只会打印 dev（没有 -ldflags -X main.version），
    # 所以用 --help（打印 usage、退出码 0）验证 CLI 可运行，版本以上面的 buildinfo 为准。
    asuka --help >/dev/null 2>&1 || fail="$fail run:asuka"
    # 基座里不该出现 fnpack：这个镜像是 golang + asuka，不是 fnpack 变体
    if command -v fnpack >/dev/null 2>&1; then fail="$fail fnpack-present"; fi
    if [ -n "$fail" ]; then printf "FAIL%s" "$fail"; exit 1; fi
    printf "SMOKE_OK"
  ' 2>&1)"; then
  die "asuka 镜像冒烟测试失败，latest 未提升：${smoke_output:-docker run 无输出}"
fi
case "${smoke_output}" in
  *SMOKE_OK*) : ;;
  *) die "asuka 镜像冒烟测试输出异常，latest 未提升：${smoke_output}" ;;
esac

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
  docker run --rm --platform "${PLATFORM}" "${img}" \
    sh -c 'for p in "$@"; do v="$(dpkg-query -W -f="\${Version}" "$p" 2>/dev/null || true)"; printf "%s=%s " "$p" "${v:-absent}"; done' \
    sh ${pkgs} 2>/dev/null | sed 's/[[:space:]]*$//' || true
)
APT_VERSIONS="$(apt_versions_from_image "${ASUKA_IMAGE}:${STAMP}" \
  "$(apt_pkgs_from_dockerfile "${DOCKERFILE_ASUKA}")")"
[ -n "${APT_VERSIONS}" ] || APT_VERSIONS="unknown"

label_version="$(docker image inspect \
  --format '{{index .Config.Labels "org.opencontainers.image.version"}}' \
  "${ASUKA_IMAGE}:${STAMP}" 2>/dev/null || true)"
[ "${label_version}" = "${STAMP}" ] \
  || die "asuka OCI label 校验失败：org.opencontainers.image.version=${label_version:-<空>}，期望 ${STAMP}"

# ---------- 11. 提升可变标签（冒烟通过、且基础镜像的移动标签已就位） ----------
if [ "${PRE_RELEASE}" = "yes" ]; then
  PROMOTE_TAGS="${PRE_TAG}"
else
  PROMOTE_TAGS="${MINOR} latest"
fi
for tag in ${PROMOTE_TAGS}; do
  # inspect 读失败不能当成「基座未对齐」静默跳过：重试 3 次仍读不到时打明确告警。
  base_tag_digest=""
  inspect_n=1
  while [ "${inspect_n}" -le 3 ]; do
    if base_tag_digest="$(docker buildx imagetools inspect "${IMAGE}:${tag}" \
      --format '{{.Manifest.Digest}}' 2>/dev/null)"; then
      break
    fi
    if [ "${inspect_n}" -eq 3 ]; then
      warn "读取 ${IMAGE}:${tag} 失败（已重试 3 次）：无法确认基座是否对齐，跳过提升"
      break
    fi
    warn "读取 ${IMAGE}:${tag} 第 ${inspect_n} 次失败，$((inspect_n * 5)) 秒后重试"
    sleep $((inspect_n * 5))
    inspect_n=$((inspect_n + 1))
  done
  if [ "${base_tag_digest}" != "${BASE_INDEX_DIGEST}" ]; then
    info "跳过 ${ASUKA_IMAGE}:${tag}：${IMAGE}:${tag} 尚未指向 ${STAMP}"
    continue
  fi
  put_manifest "${tag}" "${STAMP}" \
    || die "提升 ${ASUKA_IMAGE}:${tag} 失败（Registry API PUT）"
  info "提升 ${ASUKA_IMAGE}:${tag} → ${STAMP}"
done

# ---------- 12. 汇总元数据 ----------
ASUKA_INDEX_DIGEST="${MERGE_DIGEST}"
ASUKA_DIGEST_SHORT="$(printf '%s' "${ASUKA_INDEX_DIGEST#sha256:}" | cut -c1-12)"
ASUKA_SIZE_AMD64="$(image_size_mb "${ASUKA_IMAGE}:${STAMP}" amd64)"
ASUKA_SIZE_ARM64="$(image_size_mb "${ASUKA_IMAGE}:${STAMP}" arm64)"

# 向 CNB Stage Result 输出变量（必须 source 才生效）
printf '##[set-output image_version=%s]\n' "${STAMP}"
printf '##[set-output asuka_version=%s]\n' "${ASUKA_VERSION}"
printf '##[set-output golang_version=%s]\n' "${GO_REAL}"
export IMAGE_VERSION="${STAMP}"

mkdir -p .cnb
cat >"${ANNOTATION_FILE}" <<EOF
{
  "asuka_image": "${ASUKA_IMAGE}",
  "asuka_digest": "${ASUKA_INDEX_DIGEST:-unknown}",
  "asuka_digest_short": "${ASUKA_DIGEST_SHORT:-unknown}",
  "asuka_size": "${ASUKA_SIZE_AMD64}",
  "asuka_size_arm64": "${ASUKA_SIZE_ARM64}",
  "asuka_version": "${ASUKA_VERSION}",
  "image_version": "${STAMP}",
  "golang_version": "${GO_REAL}",
  "asuka_base_image": "${IMAGE}:${STAMP}",
  "asuka_base_digest": "${BASE_INDEX_DIGEST}",
  "apt_versions": "${APT_VERSIONS}",
  "built_at": "${BUILT_AT}",
  "source_date": "${BUILD_DATE}"
}
EOF

info "asuka  digest ${ASUKA_INDEX_DIGEST:-unknown}"
info "asuka  size   amd64 ${ASUKA_SIZE_AMD64} / arm64 ${ASUKA_SIZE_ARM64}"
info "base    digest ${BASE_INDEX_DIGEST}"
info "元数据         ${ANNOTATION_FILE}"

echo "=============================="
echo "🎉 构建完成 ${ASUKA_IMAGE}:${STAMP}（asuka ${ASUKA_VERSION}）"
echo "=============================="
