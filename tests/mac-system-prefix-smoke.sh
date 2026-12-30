#!/usr/bin/env bash
set -euo pipefail

# 用 macOS 自带的 /bin/bash 运行即可覆盖 3.2 的空数组行为。只加载路径判断函数。
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
installer="$root/Codex-Mac-一键安装包/install-codex-cli-mac.sh"
{
  sed -n '/^trim_trailing_slash() {/,/^find_system_codex_prefixes() {/{
    /^find_system_codex_prefixes() {/d
    p
  }' "$installer"
  cat <<'TEST'

HOME=/Users/test
NPM_PREFIX="$HOME/.local"
SYSTEM_CODEX_PREFIXES=()
add_unique_system_prefix "$NPM_PREFIX"
[[ ${#SYSTEM_CODEX_PREFIXES[@]} -eq 0 ]]
add_unique_system_prefix /usr/local
add_unique_system_prefix /usr/local/
add_unique_system_prefix /opt/homebrew
[[ ${#SYSTEM_CODEX_PREFIXES[@]} -eq 2 ]]
[[ "${SYSTEM_CODEX_PREFIXES[*]}" == '/usr/local /opt/homebrew' ]]
echo "Bash $BASH_VERSION 系统级 Codex 路径检测通过"
TEST
} | "$BASH" -eu
