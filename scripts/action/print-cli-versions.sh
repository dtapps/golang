#!/usr/bin/env bash
# Print CLI versions：把实际安装（或缓存命中）的版本打进日志，方便核对 pin / 缓存内容。
# 纯信息脚本：绝不让构建失败——关掉 -e/-u，各探测命令返回非 0 也不阻断，末尾 exit 0。
# 传入：FRAMEWORK / TOOLS（composite action 的 env）。
set +eu
set -o pipefail

show() {
  _bin="$1"
  if ! command -v "${_bin}" >/dev/null 2>&1; then
    printf '  %-10s 未安装\n' "${_bin}"
    return 0
  fi
  # makensis 只认 -VERSION（version / --version 都会报错或进入编译流程）
  if [ "${_bin}" = "makensis" ]; then
    _out="$(makensis -VERSION 2>&1)"
    printf '  %-10s %s\n' "${_bin}" "${_out:-（版本未知）}"
    return 0
  fi
  # 各 CLI 的版本命令不统一（wails3 只认 version，task 只认 --version），
  # 而且有的 CLI 打完版本仍返回非 0（wails3 version 会返回 200）；
  # 所以先看输出里有没有版本号，再看退出码。
  for _form in version --version -v; do
    _out="$("${_bin}" "${_form}" 2>&1)"
    _rc=$?
    if printf '%s' "${_out}" | grep -qiE 'v?[0-9]+\.[0-9]+'; then
      printf '  %-10s %s\n' "${_bin}" "$(printf '%s' "${_out}" | head -n 1)"
      return 0
    fi
    if [ "${_rc}" -eq 0 ] && [ -n "${_out}" ]; then
      printf '  %-10s %s\n' "${_bin}" "$(printf '%s' "${_out}" | head -n 1)"
      return 0
    fi
  done
  printf '  %-10s (版本未知)\n' "${_bin}"
  return 0
}
echo "--- 工具版本 ---"
case "${FRAMEWORK}" in
  wails3)
    show wails3
    show wails3-wake-cli
    ;;
  wails2) show wails ;;
  fyne) show fyne ;;
  mygo)
    show mygo
    show bun
    ;;
  fnpack) show fnpack ;;
  # asuka / gogio 没有 version 子命令，show 的三个探测形式只会拿到 usage
  asuka) echo '  asuka      无 version 子命令，版本用 go version -m 读取' ;;
  nsgo) show nsgo ;;
  viva) show viva ;;
  gio) show gogio ;;
  golang) : ;;
esac
case ",${TOOLS}," in *,task,*) show task ;; esac
case ",${TOOLS}," in *,nsis,*) show makensis ;; esac
show go
exit 0
