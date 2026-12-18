#!/usr/bin/env bash
# Check Go：有 go 就继续，没有直接报错。本 action 不安装、不校验版本。
# 输出 gobin=$(go env GOPATH)/bin 供缓存与 PATH 步骤使用。
set -euo pipefail

if ! command -v go >/dev/null 2>&1; then
  echo "::error::没有找到 go。本 action 不安装 Go：请先自行准备（如 actions/setup-go），或换用自带 Go 的 runner"
  exit 1
fi
# 缓存与 PATH 都用实际的 GOPATH/bin（不写死 ~/go，兼容自定义 GOPATH）
gobin="$(go env GOPATH)/bin"
{
  printf 'gobin=%s\n' "${gobin}"
} >>"${GITHUB_OUTPUT}"
echo "go=$(go env GOVERSION 2>/dev/null | sed 's/^go//')  bin=${gobin}"
