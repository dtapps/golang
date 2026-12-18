#!/usr/bin/env bash
# Verify CLI binaries：缓存命中 ≠ 二进制真的在。曾出现过「缓存恢复成功但 go/bin 里
# 没有二进制」的坏缓存（Windows runner 上 GOPATH/bin 路径混用 \ 和 /，tar 打包/恢复
# 路径可能对不上），命中即跳过安装会让后续步骤全部 command not found。
# 这里检查 framework CLI 是否真的存在：
#   - 存在 → 一切照旧（Install CLI 继续跳过）
#   - 不存在且来自缓存命中 → 视为坏缓存：调 API 删除该缓存条目（防止之后的运行
#     继续命中同一份坏缓存），并放行 Install CLI 重装。本次运行结束时 actions/cache
#     的 post 步骤会用重装后的好内容重新保存同一 key。
#     删除缓存需要调用方 workflow 的 GITHUB_TOKEN 带 actions: write 权限；没有时
#     只告警不阻断（本次运行仍会重装，但坏缓存还在，请调用方补权限后重跑）。
#
# 传入：FRAMEWORK / GOBIN_DIR / CACHE_KEY / CACHE_HIT / GH_TOKEN（composite action 的 env）。
set -euo pipefail

# 框架对应的 CLI 二进制名；golang 没有 CLI，跳过校验
case "${FRAMEWORK}" in
  wails3) bin_name=wails3 ;;
  wails2) bin_name=wails ;;
  fyne) bin_name=fyne ;;
  mygo) bin_name=mygo ;;
  fnpack) bin_name=fnpack ;;
  asuka) bin_name=asuka ;;
  nsgo) bin_name=nsgo ;;
  viva) bin_name=viva ;;
  gio) bin_name=gogio ;;
  golang) bin_name='' ;;
  *) bin_name='' ;;
esac
if [ -z "${bin_name}" ]; then
  echo "missing=false" >>"${GITHUB_OUTPUT}"
  exit 0
fi
if [ "${RUNNER_OS:-}" = "Windows" ]; then
  target="${GOBIN_DIR}/${bin_name}.exe"
else
  target="${GOBIN_DIR}/${bin_name}"
fi
# mygo 的 bun 走 npm 全局安装，不在 GOPATH/bin 缓存里；缓存命中也要确认还在。
missing_reason=""
delete_cache=false
if [ ! -f "${target}" ]; then
  missing_reason="${target} 不存在（坏缓存）"
  delete_cache=true
elif [ "${FRAMEWORK}" = "mygo" ] && ! command -v bun >/dev/null 2>&1; then
  missing_reason="bun 不存在（npm 全局包不进缓存）"
fi
if [ -z "${missing_reason}" ]; then
  echo "missing=false" >>"${GITHUB_OUTPUT}"
  echo "CLI 校验通过：${target}"
  exit 0
fi
echo "missing=true" >>"${GITHUB_OUTPUT}"
echo "::warning::CLI 缓存命中但 ${missing_reason}，本次将重新安装"
# 仅当确实命中过缓存、且缺的是缓存内的 CLI（bun 是缓存外工具，删缓存没用）时才删。
if [ "${CACHE_HIT:-}" != "true" ] || [ "${delete_cache}" != "true" ]; then
  exit 0
fi
echo "删除坏缓存: ${CACHE_KEY}"
http="$(curl -fsS -o /dev/null -w '%{http_code}' -X DELETE \
  -H "Authorization: Bearer ${GH_TOKEN}" \
  -H "Accept: application/vnd.github+json" \
  -G --data-urlencode "key=${CACHE_KEY}" \
  "https://api.github.com/repos/${GITHUB_REPOSITORY}/actions/caches" || true)"
case "${http}" in
  204)
    echo "✓ 已删除坏缓存（本次重装后 post 步骤会保存新缓存）"
    ;;
  403)
    echo "::warning::删除坏缓存被拒（HTTP=403）：调用方 workflow 的 permissions 需要加 actions: write。" \
      "本次仍会重装 CLI，但坏缓存未删除，之后的运行还会命中它，请补权限后重跑"
    ;;
  *)
    echo "::warning::删除坏缓存失败（HTTP=${http}），本次仍会重装 CLI；坏缓存未删除，之后可能再次命中"
    ;;
esac
