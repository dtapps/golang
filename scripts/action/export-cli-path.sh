#!/usr/bin/env bash
# Export CLI path：把 CLI 所在目录写进 GITHUB_PATH，后续步骤可直接用（setup-go 式体验）。
# 传入：GOBIN_DIR（composite action 的 env）。
set -euo pipefail

echo "${GOBIN_DIR}" >>"${GITHUB_PATH}"
echo "已把 ${GOBIN_DIR} 加入 PATH（后续步骤可用 CLI）"
if [ "${RUNNER_OS}" = "Linux" ]; then
  echo "::warning::Linux runner 上没有 GTK/WebKit 等 GUI 系统库：本 action 只装 CLI，wails / fyne / gio / mygo / nsgo / viva / asuka 等带 cgo 的编译仍需要这些库，请自行 apt 安装（或用纯 Go 的 framework）"
fi
