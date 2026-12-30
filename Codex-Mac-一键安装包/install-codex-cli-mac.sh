#!/usr/bin/env bash
set -euo pipefail

# ================= 脚本操作参数 / Operation switches =================
# 这些变量对应下面 while 参数解析中的命令行开关，默认 0=关闭，1=开启。
# 用户可以直接修改默认值，或运行脚本时传入对应 -- 参数临时启用。

# --force-node-reinstall：强制重装 Node.js/npm。
FORCE_NODE_REINSTALL=0
# --force-codex-reinstall：强制重装 @openai/codex。
FORCE_CODEX_REINSTALL=0
# --remove-system-codex：检测并移除系统级 Codex，避免 PATH 命中旧版本。
REMOVE_SYSTEM_CODEX=0
# --skip-crs-config：跳过交互式生成 config.toml/auth.json。
SKIP_CRS_CONFIG=0
# --skip-no-proxy：跳过 NO_PROXY/no_proxy 绕过代理配置。
SKIP_NO_PROXY=0
# --dry-run：只输出环境摘要和计划动作，不安装、不写配置或环境。
DRY_RUN=0
# --verbose / --trace：控制日志详细程度；也可通过 CODEX_INSTALL_LOG_LEVEL 设置。
LOG_LEVEL="${CODEX_INSTALL_LOG_LEVEL:-normal}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --force-node-reinstall)
      FORCE_NODE_REINSTALL=1
      shift
      ;;
    --force-codex-reinstall)
      FORCE_CODEX_REINSTALL=1
      shift
      ;;
    --remove-system-codex)
      REMOVE_SYSTEM_CODEX=1
      shift
      ;;
    --skip-crs-config)
      SKIP_CRS_CONFIG=1
      shift
      ;;
    --skip-no-proxy)
      SKIP_NO_PROXY=1
      shift
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --verbose)
      LOG_LEVEL="verbose"
      shift
      ;;
    --trace)
      LOG_LEVEL="trace"
      shift
      ;;
    -h|--help)
      cat <<'USAGE'
Usage: install-codex-cli-mac.sh [options]

Options:
  --force-node-reinstall   Force reinstall Node.js/npm (user-only install)
  --force-codex-reinstall  Force reinstall @openai/codex
  --remove-system-codex    Explicitly remove system-level @openai/codex if detected
  --skip-crs-config        Skip interactive CRS config generation
  --skip-no-proxy          Skip NO_PROXY/no_proxy bypass setup
  --dry-run                Print environment summary and planned actions only
  --verbose                Print detailed diagnostic logs
  --trace                  Print trace-level diagnostic logs
  -h, --help               Show this help
USAGE
      exit 0
      ;;
    *)
      echo "[ERROR] Unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
LOGGING_MODULE="$REPO_ROOT/script-modules/logging/logging.sh"
if [[ -f "$LOGGING_MODULE" ]]; then
  # shellcheck source=../script-modules/logging/logging.sh
  . "$LOGGING_MODULE"
else
  log_info() { printf '[INFO] %s\n' "$*"; }
  log_warn() { printf '[WARN] %s\n' "$*"; }
  log_ok() { printf '[OK] %s\n' "$*"; }
  log_debug() {
    case "${CODEX_LOG_LEVEL:-${LOG_LEVEL:-normal}}" in
      verbose|trace) printf '[DEBUG] %s\n' "$*" ;;
    esac
  }
  log_trace() {
    case "${CODEX_LOG_LEVEL:-${LOG_LEVEL:-normal}}" in
      trace) printf '[TRACE] %s\n' "$*" ;;
    esac
  }
  codex_log_init() { CODEX_LOG_LEVEL="${1:-normal}"; }
fi
codex_log_init "$LOG_LEVEL"

cmd_exists() { command -v "$1" >/dev/null 2>&1; }

verify_download_sha256() {
  local version="$1"
  local file_name="$2"
  local file_path="$3"
  local sums_url expected actual

  sums_url="https://nodejs.org/dist/${version}/SHASUMS256.txt"
  log_info "Downloading checksum manifest: $sums_url"
  expected="$(
    curl -fsSL "$sums_url" |
      awk -v f="$file_name" '$2 == f { print $1; found=1 } END { if (!found) exit 1 }'
  )"

  if cmd_exists shasum; then
    actual="$(shasum -a 256 "$file_path" | awk '{print $1}')"
  elif cmd_exists sha256sum; then
    actual="$(sha256sum "$file_path" | awk '{print $1}')"
  else
    echo "[ERROR] shasum or sha256sum is required to verify the Node.js download." >&2
    exit 1
  fi

  actual="$(printf '%s' "$actual" | tr '[:upper:]' '[:lower:]')"
  expected="$(printf '%s' "$expected" | tr '[:upper:]' '[:lower:]')"
  if [[ "$actual" != "$expected" ]]; then
    echo "[ERROR] SHA256 verification failed for $file_name. Expected $expected, got $actual" >&2
    exit 1
  fi

  log_ok "SHA256 verified: $actual"
}

contains_non_ascii() {
  local value="${1:-}"
  [[ -n "$value" ]] || return 1
  LC_ALL=C printf '%s' "$value" | grep -q '[^ -~]'
}

detect_ascii_safe_paths() {
  contains_non_ascii "${HOME:-}" || contains_non_ascii "${TMPDIR:-}"
}

require_non_root() {
  if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
    echo "[ERROR] Do not run this script as root. Please run as a normal user." >&2
    exit 1
  fi
}

require_macos() {
  if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "[ERROR] This script is for macOS only." >&2
    exit 1
  fi
}

backup_if_exists() {
  local p="$1"
  if [[ -f "$p" ]]; then
    local ts
    ts="$(date +%Y%m%d-%H%M%S)"
    local bkp="${p}.bak.${ts}"
    cp -f "$p" "$bkp"
    log_info "Backed up: $bkp"
  fi
}

toml_escape() {
  printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'
}

shell_single_quote() {
  printf "'"
  printf '%s' "$1" | sed "s/'/'\\\\''/g"
  printf "'"
}

test_preexisting_node_npm() {
  if [[ -x "$NODE_ROOT/current/bin/node" ]] && [[ -x "$NODE_ROOT/current/bin/npm" ]]; then
    return 0
  fi
  cmd_exists node && cmd_exists npm
}

test_preexisting_codex() {
  if cmd_exists codex; then
    return 0
  fi

  if [[ -x "$NPM_PREFIX/bin/codex" ]]; then
    return 0
  fi

  if test_preexisting_node_npm; then
    local npm_cmd prefix npm_bin
    npm_cmd="npm"
    if [[ -x "$NODE_ROOT/current/bin/npm" ]]; then
      npm_cmd="$NODE_ROOT/current/bin/npm"
    fi

    prefix="$("$npm_cmd" config get prefix 2>/dev/null || true)"
    npm_bin="${prefix%/}/bin"
    if [[ -n "$prefix" ]] && [[ -x "$npm_bin/codex" ]]; then
      return 0
    fi
  fi

  return 1
}

test_preexisting_node_npm_codex() {
  test_preexisting_node_npm && test_preexisting_codex
}

clear_existing_crs_config() {
  local codex_dir="$1"
  local config_path auth_path
  config_path="$codex_dir/config.toml"
  auth_path="$codex_dir/auth.json"

  if [[ -f "$config_path" ]]; then
    backup_if_exists "$config_path"
  fi
  if [[ -f "$auth_path" ]]; then
    backup_if_exists "$auth_path"
  fi

  unset CRS_OAI_KEY || true
}

read_required() {
  local prompt="$1"
  local value=''
  while true; do
    read -r -p "$prompt" value
    # Trim whitespace and drop control chars to avoid breaking exports/config.
    value="$(printf '%s' "$value" | tr -d '\000-\037\177')"
    value="${value#${value%%[![:space:]]*}}"
    value="${value%${value##*[![:space:]]}}"
    if [[ -n "$value" ]]; then
      printf '%s' "$value"
      return 0
    fi
    log_warn "Input cannot be empty." >&2
  done
}

read_secret_required() {
  local prompt="$1"
  local value=''
  while true; do
    read -r -s -p "$prompt" value
    # Print newline to terminal/stderr so it won't be captured by $(...)
    # (e.g. crs_key="$(read_secret_required ...)").
    printf '\n' >&2
    # Drop control chars (arrow keys, etc) and trim whitespace.
    value="$(printf '%s' "$value" | tr -d '\000-\037\177')"
    value="${value#${value%%[![:space:]]*}}"
    value="${value%${value##*[![:space:]]}}"
    if [[ -n "$value" ]]; then
      printf '%s' "$value"
      return 0
    fi
    log_warn "Input cannot be empty." >&2
  done
}

DEFAULT_ASCII_ROOT="/Users/Shared/Codex-$(id -u 2>/dev/null || printf 'user')"
USE_ASCII_SAFE_PATHS=0
if detect_ascii_safe_paths; then
  USE_ASCII_SAFE_PATHS=1
fi

validate_ascii_safe_root() {
  local candidate="${1:-}"
  local leaf

  if [[ "$candidate" != "/" ]]; then
    candidate="${candidate%/}"
  fi
  if [[ -z "$candidate" || "$candidate" == "/" || "$candidate" != /Users/Shared/* ]]; then
    return 1
  fi
  if contains_non_ascii "$candidate"; then
    return 1
  fi

  leaf="${candidate#/Users/Shared/}"
  [[ "$leaf" =~ ^Codex-[A-Za-z0-9._-]+$ ]] || return 1

  if [[ -e "$candidate" || -L "$candidate" ]]; then
    [[ -d "$candidate" && ! -L "$candidate" && -O "$candidate" ]] || return 1
  fi
}

resolve_ascii_safe_root() {
  local candidate="${CODEX_UNIX_ASCII_ROOT:-$DEFAULT_ASCII_ROOT}"
  if [[ "$candidate" != "/" ]]; then
    candidate="${candidate%/}"
  fi

  if ! validate_ascii_safe_root "$candidate"; then
    echo "[ERROR] CODEX_UNIX_ASCII_ROOT must be an ASCII-only /Users/Shared/Codex-<name> directory: $candidate" >&2
    exit 1
  fi
  printf '%s\n' "$candidate"
}

if [[ "$USE_ASCII_SAFE_PATHS" -eq 1 ]]; then
  CODEX_UNIX_ROOT="$(resolve_ascii_safe_root)"
  NODE_ROOT="$CODEX_UNIX_ROOT/node"
  NPM_PREFIX="$CODEX_UNIX_ROOT/npm"
  NPM_CACHE="$CODEX_UNIX_ROOT/npm-cache"
  CODEX_HOME_DIR="$CODEX_UNIX_ROOT/.codex"
else
  CODEX_UNIX_ROOT=""
  NODE_ROOT=""
  NPM_PREFIX="$HOME/.local"
  NPM_CACHE="$HOME/.npm-cache"
  CODEX_HOME_DIR="$HOME/.codex"
fi

NODE24_PREFIX=""
NODE24_BIN=""

is_default_codex_home() {
  [[ "$CODEX_HOME_DIR" == "$HOME/.codex" ]]
}

initialize_ascii_safe_environment() {
  if [[ "$USE_ASCII_SAFE_PATHS" -eq 0 ]]; then
    unset NPM_CONFIG_PREFIX NPM_CONFIG_CACHE CODEX_HOME
    return 0
  fi

  log_warn "Detected non-ASCII characters in HOME/TMPDIR. Using an ASCII-only Codex root to avoid Node/npm/Codex path issues."
  log_info "ASCII Codex root: $CODEX_UNIX_ROOT"
  local root_existed=0
  if [[ -d "$CODEX_UNIX_ROOT" ]]; then
    root_existed=1
  fi
  mkdir -p "$CODEX_UNIX_ROOT" "$NODE_ROOT" "$NPM_PREFIX" "$NPM_CACHE" "$CODEX_HOME_DIR"
  if [[ "$root_existed" -eq 0 ]]; then
    chmod 700 "$CODEX_UNIX_ROOT" 2>/dev/null || true
  else
    log_info "Using existing validated ASCII Codex root; preserving its permissions."
  fi
  export NPM_CONFIG_PREFIX="$NPM_PREFIX"
  export NPM_CONFIG_CACHE="$NPM_CACHE"
  export CODEX_HOME="$CODEX_HOME_DIR"
}

configure_node24_runtime() {
  if ! NODE24_PREFIX="$(brew --prefix node@24 2>/dev/null)"; then
    echo "[ERROR] Homebrew node@24 prefix could not be resolved." >&2
    exit 1
  fi
  NODE24_PREFIX="${NODE24_PREFIX%/}"
  NODE24_BIN="$NODE24_PREFIX/bin"
  if [[ ! -x "$NODE24_BIN/node" || ! -x "$NODE24_BIN/npm" ]]; then
    echo "[ERROR] Homebrew node@24 is incomplete: $NODE24_PREFIX" >&2
    exit 1
  fi

  NODE_ROOT="$NODE24_PREFIX"
  if [[ "$USE_ASCII_SAFE_PATHS" -eq 0 ]]; then
    NPM_PREFIX="$NODE24_PREFIX"
  fi
  export PATH="$NODE24_BIN:$PATH"
}

install_brew_and_node() {
  log_info "Installing Node.js via Homebrew (user-space, no sudo)..."

  # Install Homebrew if not present
  if ! cmd_exists brew; then
    log_info "Installing Homebrew..."
    if ! cmd_exists curl; then
      echo "[ERROR] curl is required to install Homebrew." >&2
      exit 1
    fi
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" </dev/null

    # Add Homebrew to PATH for current session
    if [[ -x /opt/homebrew/bin/brew ]]; then
      eval "$(/opt/homebrew/bin/brew shellenv)"
    elif [[ -x /usr/local/bin/brew ]]; then
      eval "$(/usr/local/bin/brew shellenv)"
    fi

    if ! cmd_exists brew; then
      echo "[ERROR] Homebrew installation failed." >&2
      exit 1
    fi
    log_ok "Homebrew installed."
  else
    log_info "Homebrew already installed."
  fi

  # node@24 is keg-only; configure_node24_runtime puts it first for this process.
  log_info "Installing Node.js node@24 via Homebrew..."
  brew install node@24
  configure_node24_runtime

  log_ok "Node.js: $($NODE24_BIN/node -v)"
  log_ok "npm: $($NODE24_BIN/npm -v)"
}

ensure_node_npm() {
  if cmd_exists brew && brew list --versions node@24 >/dev/null 2>&1 && [[ "$FORCE_NODE_REINSTALL" -eq 0 ]]; then
    configure_node24_runtime
    log_info "Homebrew node@24 already installed."
    log_ok "Node.js: $($NODE24_BIN/node -v)"
    log_ok "npm: $($NODE24_BIN/npm -v)"
    return 0
  fi

  install_brew_and_node
}

trim_trailing_slash() {
  local p="$1"
  while [[ "$p" != "/" && "$p" == */ ]]; do
    p="${p%/}"
  done
  printf '%s\n' "$p"
}

path_under() {
  local path root
  path="$(trim_trailing_slash "$1")"
  root="$(trim_trailing_slash "$2")"

  [[ -n "$path" && -n "$root" ]] || return 1
  [[ "$path" == "$root" || "$path" == "$root/"* ]]
}

is_user_npm_path() {
  local path="$1"
  path_under "$path" "$NPM_PREFIX" || path_under "$path" "$HOME"
}

is_system_prefix_candidate() {
  local prefix
  prefix="$(trim_trailing_slash "$1")"
  [[ -n "$prefix" ]] || return 1
  is_user_npm_path "$prefix" && return 1

  case "$prefix" in
    /opt/homebrew|/usr/local|/opt/local|/usr)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

known_system_npm_prefixes() {
  printf '%s\n' "/opt/homebrew" "/usr/local" "/opt/local" "/usr"

  local npm_prefix
  npm_prefix="$(npm config get prefix 2>/dev/null || true)"
  if is_system_prefix_candidate "$npm_prefix"; then
    printf '%s\n' "$(trim_trailing_slash "$npm_prefix")"
  fi
}

add_unique_system_prefix() {
  local prefix="$1"
  prefix="$(trim_trailing_slash "$prefix")"
  is_system_prefix_candidate "$prefix" || return 0

  local existing
  # Bash 3.2 在 set -u 下直接展开空数组会提前退出。
  for existing in "${SYSTEM_CODEX_PREFIXES[@]:-}"; do
    if [[ "$existing" == "$prefix" ]]; then
      return 0
    fi
  done

  SYSTEM_CODEX_PREFIXES+=("$prefix")
}

find_system_codex_prefixes() {
  SYSTEM_CODEX_PREFIXES=()

  local prefix cmd_path
  while IFS= read -r prefix; do
    prefix="$(trim_trailing_slash "$prefix")"
    [[ -n "$prefix" ]] || continue

    if [[ -e "$prefix/bin/codex" || -L "$prefix/bin/codex" || -e "$prefix/lib/node_modules/@openai/codex" ]]; then
      add_unique_system_prefix "$prefix"
    fi
  done < <(known_system_npm_prefixes)

  while IFS= read -r cmd_path; do
    [[ -n "$cmd_path" ]] || continue
    is_user_npm_path "$cmd_path" && continue

    if [[ "$cmd_path" == */bin/codex ]]; then
      add_unique_system_prefix "${cmd_path%/bin/codex}"
    fi

    while IFS= read -r prefix; do
      prefix="$(trim_trailing_slash "$prefix")"
      [[ -n "$prefix" ]] || continue

      if path_under "$cmd_path" "$prefix/bin"; then
        add_unique_system_prefix "$prefix"
        break
      fi
    done < <(known_system_npm_prefixes)
  done < <(type -P -a codex 2>/dev/null || true)
}

run_with_optional_sudo() {
  if "$@"; then
    return 0
  fi

  if [[ "${EUID:-$(id -u)}" -ne 0 ]] && cmd_exists sudo; then
    if sudo "$@"; then
      return 0
    fi
  fi

  return 1
}

remove_system_codex_path() {
  local target="$1"
  local prefix="$2"

  if ! path_under "$target" "$prefix"; then
    echo "[ERROR] Refusing to remove path outside system npm prefix: $target" >&2
    exit 1
  fi

  [[ -e "$target" || -L "$target" ]] || return 0

  if [[ -d "$target" && ! -L "$target" ]]; then
    if run_with_optional_sudo rm -rf "$target"; then
      log_info "Removed system Codex residue: $target"
      return 0
    fi
  else
    if run_with_optional_sudo rm -f "$target"; then
      log_info "Removed system Codex residue: $target"
      return 0
    fi
  fi

  log_warn "Failed to remove system Codex residue: $target"
  return 1
}

uninstall_system_codex_at_prefix() {
  local prefix="$1"
  local npm_cmd
  npm_cmd="$(command -v npm 2>/dev/null || true)"

  [[ -n "$npm_cmd" ]] || {
    log_warn "npm was not found; cannot uninstall system-level Codex with npm."
    return 1
  }

  log_info "Uninstalling system-level Codex CLI from npm prefix: $prefix"
  if "$npm_cmd" uninstall -g --prefix "$prefix" @openai/codex >/dev/null 2>&1; then
    return 0
  fi

  if [[ "${EUID:-$(id -u)}" -ne 0 ]] && cmd_exists sudo; then
    sudo "$npm_cmd" uninstall -g --prefix "$prefix" @openai/codex >/dev/null 2>&1 || return 1
    return 0
  fi

  return 1
}

ensure_no_system_codex() {
  find_system_codex_prefixes
  if ((${#SYSTEM_CODEX_PREFIXES[@]} == 0)); then
    log_info "No system-level Codex CLI detected."
    return 0
  fi

  local prefix
  for prefix in "${SYSTEM_CODEX_PREFIXES[@]}"; do
    log_warn "Detected system-level Codex CLI: $prefix"
  done

  for prefix in "${SYSTEM_CODEX_PREFIXES[@]}"; do
    uninstall_system_codex_at_prefix "$prefix" || log_warn "npm uninstall did not fully remove Codex from: $prefix"
    remove_system_codex_path "$prefix/bin/codex" "$prefix" || true
    remove_system_codex_path "$prefix/lib/node_modules/@openai/codex" "$prefix" || true
  done

  find_system_codex_prefixes
  if ((${#SYSTEM_CODEX_PREFIXES[@]} > 0)); then
    echo "[ERROR] System-level Codex CLI is still present:" >&2
    for prefix in "${SYSTEM_CODEX_PREFIXES[@]}"; do
      echo "  - $prefix" >&2
    done
    echo "[ERROR] Remove it with sudo/admin rights and rerun this installer." >&2
    exit 1
  fi

  log_ok "System-level Codex CLI removed."
}

warn_system_codex() {
  find_system_codex_prefixes
  if ((${#SYSTEM_CODEX_PREFIXES[@]} == 0)); then
    log_info "No system-level Codex CLI detected."
    return 0
  fi

  local prefix
  for prefix in "${SYSTEM_CODEX_PREFIXES[@]}"; do
    log_warn "Detected system-level Codex CLI: $prefix"
  done
  log_warn "Leaving system-level Codex untouched. This installer puts the user npm bin directory first in PATH."
  log_warn "If you explicitly want to remove system-level Codex, rerun with --remove-system-codex."
}

ensure_codex() {
  local npm_bin="$NPM_PREFIX/bin"

  if [[ "$FORCE_CODEX_REINSTALL" -eq 1 ]]; then
    log_info "Force reinstall enabled: removing existing Codex CLI in user prefix..."
    npm uninstall -g --prefix "$NPM_PREFIX" @openai/codex >/dev/null 2>&1 || true
  else
    if [[ -x "$npm_bin/codex" ]]; then
      if "$npm_bin/codex" --version >/dev/null 2>&1; then
        log_info "Codex CLI already installed in user prefix: $("$npm_bin/codex" --version)"
        return 0
      fi
      log_warn "codex exists in user prefix but failed to run; will reinstall."
    fi
  fi

  log_info "Installing Codex CLI (user npm prefix)..."
  npm install -g --prefix "$NPM_PREFIX" @openai/codex

  if [[ -x "$npm_bin/codex" ]]; then
    log_ok "Codex CLI: $("$npm_bin/codex" --version)"
  else
    echo "[ERROR] codex command not found under user npm prefix after installation." >&2
    exit 1
  fi

  if cmd_exists codex; then
    local resolved
    resolved="$(command -v codex)"
    if [[ "$resolved" != "$npm_bin/codex" ]]; then
      log_warn "PATH resolves codex to: $resolved"
      log_warn "Expected user prefix: $npm_bin/codex"
      log_warn "Open a new terminal or ensure PATH has $npm_bin first."
    fi
  else
    log_warn "codex is not in PATH yet. Open a new terminal or run: source ~/.zshrc"
  fi
}

upsert_env_in_file() {
  local file="$1"
  local key="$2"
  local value="$3"
  local quoted
  quoted="$(shell_single_quote "$value")"

  if [[ ! -f "$file" ]]; then
    touch "$file"
  fi

  if grep -qE "^[[:space:]]*export[[:space:]]+${key}=" "$file"; then
    local tmp
    tmp="$(mktemp)"
    awk -v k="$key" -v q="$quoted" '
      BEGIN{done=0}
      $0 ~ "^[[:space:]]*export[[:space:]]+" k "=" {
        if (!done) {
          print "export " k "=" q
          done=1
        }
        next
      }
      { print }
    ' "$file" > "$tmp"
    mv "$tmp" "$file"
  else
    printf '\nexport %s=%s\n' "$key" "$quoted" >> "$file"
  fi
}

remove_env_from_file() {
  local file="$1"
  local key="$2"
  local expected_value="${3:-}"
  local expected_quoted=""

  if [[ ! -f "$file" ]]; then
    return 0
  fi

  if [[ -n "$expected_value" ]]; then
    expected_quoted="$(shell_single_quote "$expected_value")"
  fi

  if grep -qE "^[[:space:]]*export[[:space:]]+${key}=" "$file"; then
    local tmp
    tmp="$(mktemp)"
    awk -v k="$key" -v expected="$expected_value" -v expected_quoted="$expected_quoted" '
      $0 ~ "^[[:space:]]*export[[:space:]]+" k "=" {
        rhs = $0
        sub("^[[:space:]]*export[[:space:]]+" k "=", "", rhs)
        sub("^[[:space:]]*", "", rhs)
        if (expected == "" ||
            rhs == expected ||
            rhs == expected_quoted ||
            rhs == "\"" expected "\"") {
          next
        }
      }
      { print }
    ' "$file" > "$tmp"
    mv "$tmp" "$file"
  fi
}

escape_json_string() {
  local value="${1:-}"
  value="${value//\\/\\\\}"
  value="${value//\"/\\\"}"
  value="${value//$'\n'/\\n}"
  value="${value//$'\r'/\\r}"
  value="${value//$'\t'/\\t}"
  printf '%s' "$value"
}

cleanup_obsolete_profile_env() {
  for rc_file in "$HOME/.zshrc" "$HOME/.zprofile" "$HOME/.bash_profile" "$HOME/.bashrc"; do
    remove_env_from_file "$rc_file" "NPM_CONFIG_PREFIX"
    remove_env_from_file "$rc_file" "NPM_CONFIG_CACHE"
    if is_default_codex_home; then
      remove_env_from_file "$rc_file" "CODEX_HOME" "$HOME/.codex"
      remove_managed_ascii_codex_home_from_file "$rc_file"
    fi
  done
}

remove_managed_ascii_codex_home_from_file() {
  local file="$1"
  local tmp
  [[ -f "$file" ]] || return 0
  grep -qE '^[[:space:]]*export[[:space:]]+CODEX_HOME=' "$file" || return 0

  tmp="$(mktemp)"
  awk '
    /^[[:space:]]*export[[:space:]]+CODEX_HOME=/ {
      value = $0
      sub("^[[:space:]]*export[[:space:]]+CODEX_HOME=", "", value)
      sub("^[[:space:]]*", "", value)
      if ((value ~ /^\047\/Users\/Shared\/Codex-[A-Za-z0-9._-]+\/\.codex\047$/) ||
          (value ~ /^\"\/Users\/Shared\/Codex-[A-Za-z0-9._-]+\/\.codex\"$/) ||
          (value ~ /^\/Users\/Shared\/Codex-[A-Za-z0-9._-]+\/\.codex$/)) {
        next
      }
    }
    { print }
  ' "$file" > "$tmp"
  mv "$tmp" "$file"
}

remove_profile_block() {
  local file="$1"
  local start="$2"
  local end="$3"
  local tmp
  [[ -f "$file" ]] || return 0
  grep -qF "$start" "$file" 2>/dev/null || return 0

  tmp="$(mktemp)"
  awk -v start="$start" -v end="$end" '
    index($0, start) { inblock=1; next }
    index($0, end) { inblock=0; next }
    !inblock { print }
  ' "$file" > "$tmp"
  mv "$tmp" "$file"
}

ensure_node_path_profiles() {
  local block_start="# >>> codex node@24 paths >>>"
  local block_end="# <<< codex node@24 paths <<<"
  local rc_file
  local path_entry

  for rc_file in "$HOME/.zshrc" "$HOME/.zprofile" "$HOME/.bash_profile" "$HOME/.bashrc"; do
    [[ -f "$rc_file" ]] || touch "$rc_file"
    remove_profile_block "$rc_file" "$block_start" "$block_end"
    {
      printf '\n%s\n' "$block_start"
      # Add node first, then Codex, so Codex is the final first PATH entry.
      for path_entry in "$NODE24_BIN" "$NPM_PREFIX/bin"; do
        local quoted_path
        quoted_path="$(shell_single_quote "$path_entry")"
        printf 'case ":$PATH:" in *:%s:*) ;; *) PATH=%s:"$PATH" ;; esac\n' "$quoted_path" "$quoted_path"
      done
      printf 'export PATH\n'
      printf '%s\n' "$block_end"
    } >> "$rc_file"
  done
  log_ok "Persisted Codex and node@24 PATH in zsh/bash profile files."
}

verify_managed_codex_path() {
  local expected="$NPM_PREFIX/bin/codex"
  local resolved
  [[ -x "$expected" ]] || {
    echo "[ERROR] codex is missing from expected PATH location: $expected" >&2
    exit 1
  }
  resolved="$(PATH="$NPM_PREFIX/bin:$NODE24_BIN:$PATH" command -v codex 2>/dev/null || true)"
  if [[ "$resolved" != "$expected" ]]; then
    echo "[ERROR] Managed PATH does not resolve codex to $expected (got: ${resolved:-not found})." >&2
    exit 1
  fi
  log_ok "Managed PATH resolves Codex CLI: $resolved"
}

print_preflight_summary() {
  local command_path
  log_info "Preflight environment summary:"
  log_info "  Platform: $(uname -s) $(uname -m)"
  log_info "  User: $(id -un) (uid=$(id -u))"
  log_info "  HOME: ${HOME:-not set}"
  log_info "  TMPDIR: ${TMPDIR:-not set}"
  log_info "  ASCII-safe mode: $USE_ASCII_SAFE_PATHS"
  log_info "  ASCII Codex root: ${CODEX_UNIX_ROOT:-not used}"
  log_info "  Planned Node source: Homebrew node@24"
  if [[ "$USE_ASCII_SAFE_PATHS" -eq 1 ]]; then
    log_info "  Planned Codex npm prefix: $NPM_PREFIX"
  else
    log_info "  Planned Codex npm prefix: Homebrew node@24 prefix (resolved during install)"
  fi
  for command_path in node npm codex brew; do
    log_info "  $command_path: $(command -v "$command_path" 2>/dev/null || printf 'not found')"
  done
}

ensure_codex_home_profile_env() {
  if is_default_codex_home; then
    return 0
  fi

  export CODEX_HOME="$CODEX_HOME_DIR"
  for rc_file in "$HOME/.zshrc" "$HOME/.zprofile" "$HOME/.bash_profile" "$HOME/.bashrc"; do
    upsert_env_in_file "$rc_file" "CODEX_HOME" "$CODEX_HOME_DIR"
  done
  log_ok "Persisted CODEX_HOME in zsh/bash profile files: $CODEX_HOME_DIR"
}

probe_crs_responses_route() {
  local base_url="$1"
  local probe_url status
  probe_url="${base_url%/}/responses"

  if ! cmd_exists curl; then
    printf '000'
    return 0
  fi

  if ! status="$(
    curl -sS -o /dev/null -w '%{http_code}' \
      --max-time 8 \
      -X POST \
      -H 'Content-Type: application/json' \
      --data '{}' \
      "$probe_url" 2>/dev/null
  )"; then
    status='000'
  fi
  printf '%s' "$status"
}

resolve_crs_base_url() {
  local input="$1"
  local trimmed status candidate candidate_status
  trimmed="$(trim_trailing_slash "$input")"

  if [[ -z "$trimmed" ]]; then
    printf '%s' "$input"
    return 0
  fi

  if ! cmd_exists curl; then
    log_warn "curl not found; skipping CRS /responses route probe." >&2
    printf '%s' "$trimmed"
    return 0
  fi

  status="$(probe_crs_responses_route "$trimmed")"
  if [[ "$status" != "404" && "$status" != "000" ]]; then
    log_info "CRS Responses route probe: $status ${trimmed%/}/responses" >&2
    printf '%s' "$trimmed"
    return 0
  fi

  if [[ "$status" == "404" ]]; then
    log_warn "CRS Responses route probe returned 404: ${trimmed%/}/responses" >&2
  else
    log_warn "Could not verify CRS Responses route: ${trimmed%/}/responses" >&2
  fi

  candidate=''
  case "$trimmed" in
    http://*/api|https://*/api)
      candidate="${trimmed%/api}/openai"
      ;;
  esac

  if [[ -n "$candidate" ]]; then
    candidate_status="$(probe_crs_responses_route "$candidate")"
    if [[ "$candidate_status" != "404" && "$candidate_status" != "000" ]]; then
      log_warn "The entered CRS base_url does not expose /responses. Using detected OpenAI-compatible base_url instead: $candidate" >&2
      log_info "CRS Responses route probe: $candidate_status ${candidate%/}/responses" >&2
      printf '%s' "$candidate"
      return 0
    fi
  fi

  log_warn "Could not verify that the CRS base_url exposes the Responses API. Codex may fail if /responses is not available." >&2
  printf '%s' "$trimmed"
}

configure_crs() {
  local clean_existing="${1:-0}"
  local codex_dir config_path auth_path base_url_input base_url openai_key escaped_openai_key
  codex_dir="$CODEX_HOME_DIR"
  config_path="$codex_dir/config.toml"
  auth_path="$codex_dir/auth.json"

  log_info "Starting CRS configuration..."
  base_url_input="$(read_required 'Enter CRS 2.0 base_url (must expose /responses, example: https://your-crs-host:8443): ')"
  openai_key="$(read_secret_required 'Enter OPENAI_API_KEY / CRS 2.0 token (hidden input): ')"
  base_url="$(resolve_crs_base_url "$base_url_input")"
  escaped_openai_key="$(escape_json_string "$openai_key")"

  mkdir -p "$codex_dir"
  if [[ "$clean_existing" -eq 1 ]]; then
    log_info "Detected existing node/npm/codex; backing up old CRS configuration before regenerating..."
  fi
  backup_if_exists "$config_path"
  backup_if_exists "$auth_path"

  cat > "$config_path" <<CFG
model_provider = "OpenAI"
model = "gpt-5.5"
review_model = "gpt-5.4"
model_reasoning_effort = "xhigh"

sandbox_mode = "danger-full-access"
approval_policy = "never"
# Restricted mode: replace the two settings above.
# sandbox_mode = "workspace-write"
# approval_policy = "on-request"

[model_providers.OpenAI]
name = "OpenAI"
base_url = "$base_url"
requires_openai_auth = true
CFG

  printf '{\n  "OPENAI_API_KEY": "%s"\n}\n' "$escaped_openai_key" > "$auth_path"

  unset CRS_OAI_KEY || true
  for rc_file in "$HOME/.zshrc" "$HOME/.zprofile" "$HOME/.bash_profile" "$HOME/.bashrc"; do
    remove_env_from_file "$rc_file" "CRS_OAI_KEY"
  done

  log_ok "Wrote: $config_path"
  log_ok "Wrote: $auth_path"
  log_ok "Auth file updated for CRS 2.0 / OpenAI-compatible mode"
}

cleanup_legacy_path_block() {
  # Remove stale # >>> codex user paths >>> blocks
  # written by previous versions of this installer (pre-Homebrew era).
  local block_start="# >>> codex user paths >>>"
  local block_end="# <<< codex user paths <<<"

  for rc_file in "$HOME/.zshrc" "$HOME/.zprofile" "$HOME/.bash_profile" "$HOME/.bashrc"; do
    if [[ -f "$rc_file" ]] && grep -qF "$block_start" "$rc_file" 2>/dev/null; then
      log_info "Removing legacy path block from: $rc_file"
      local tmp
      tmp="$(mktemp)"
      awk -v start="$block_start" -v end="$block_end" '
        index($0, start) { inblock=1; next }
        index($0, end)   { inblock=0; next }
        !inblock { print }
      ' "$rc_file" > "$tmp"
      mv "$tmp" "$rc_file"
    fi
  done
}

configure_no_proxy() {
  local script_dir no_proxy_script
  script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  no_proxy_script="$script_dir/setup_no_proxy_mac.sh"

  if [[ ! -f "$no_proxy_script" ]]; then
    log_warn "NO_PROXY setup script not found next to installer: $no_proxy_script"
    log_warn "Skipping NO_PROXY/no_proxy configuration."
    return 0
  fi

  log_info "Configuring NO_PROXY/no_proxy bypass..."
  bash "$no_proxy_script"
}

main() {
  require_non_root
  require_macos
  print_preflight_summary
  if [[ "$DRY_RUN" -eq 1 ]]; then
    log_ok "Dry run complete. No packages, files, environment variables, or PATH entries were changed."
    return 0
  fi
  if [[ "$SKIP_CRS_CONFIG" -eq 0 ]]; then
    log_warn "This install will replace config.toml and auth.json. Save your work and fully quit ChatGPT/Codex apps and CLI sessions using this configuration."
    log_warn "A separate app-server daemon may keep running with the old credentials."
  fi
  initialize_ascii_safe_environment
  cleanup_obsolete_profile_env

  local clean_existing_config=0
  if test_preexisting_node_npm_codex; then
    clean_existing_config=1
  fi

  log_info "Starting one-click install for macOS Codex CLI package..."
  ensure_node_npm
  if [[ "$REMOVE_SYSTEM_CODEX" -eq 1 ]]; then
    log_info "--remove-system-codex requested; checking system-level Codex CLI."
    ensure_no_system_codex
  else
    warn_system_codex
  fi
  ensure_codex_home_profile_env
  ensure_codex
  ensure_node_path_profiles
  verify_managed_codex_path

  # Clean up legacy path blocks and env vars from pre-Homebrew installer versions.
  cleanup_legacy_path_block

  if [[ "$SKIP_CRS_CONFIG" -eq 0 ]]; then
    configure_crs "$clean_existing_config"
    log_info "After installation, run bash check-codex-env-mac.sh from this installer directory in a new terminal."
    log_info "If the daemon needs a restart, save active tasks and run bash restart-codex-app-server-mac.sh before reopening your clients."
  fi

  if [[ "$SKIP_NO_PROXY" -eq 0 ]]; then
    configure_no_proxy
  fi

  printf '\n'
  log_ok "Done."
  log_info "If environment variables are not visible, open a new terminal or source the updated zsh/bash profile file."
}

main "$@"
