#!/usr/bin/env bash
set -euo pipefail

if [[ $# -eq 1 && ( "$1" == -h || "$1" == --help ) ]]; then
  echo '用法：bash check-codex-env-linux.sh  只读检查 Codex 认证、代理和 app-server 状态。'
  exit 0
fi
if [[ $# -ne 0 ]]; then
  echo '[ERROR] 不支持该参数，请使用 --help 查看用法。' >&2
  exit 2
fi
if [[ "$(uname -s)" != Linux ]]; then
  echo '[ERROR] 此脚本仅适用于 Linux。' >&2
  exit 2
fi

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
core="$script_dir/../script-modules/diagnostics/check-codex-env.cjs"
if [[ ! -f "$core" ]]; then
  core="$script_dir/check-codex-env.cjs"
fi
if [[ ! -f "$core" ]]; then
  echo '[ERROR] 缺少诊断程序，请把 script-modules/diagnostics/check-codex-env.cjs 复制到脚本目录。' >&2
  exit 2
fi

if ! node_bin="$(type -P node)" || ! version="$("$node_bin" --version 2>/dev/null)" ||
   [[ ! "$version" =~ ^v([0-9]+)\. ]] || (( BASH_REMATCH[1] < 18 )); then
  echo '[ERROR] 请确保 PATH 中有可用的 Node.js 18 或更高版本。' >&2
  exit 2
fi
exec "$node_bin" "$core"
