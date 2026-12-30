# 脚本系统总览

本文给后续 Codex 维护者使用，说明三平台脚本系统的入口、安装链路、日志约定和排查入口。

日常开发使用 `CRS2.0`，在该分支完成测试和验证后再合并、推送到 `master` 发布。

## 目录边界

- Linux 安装包：`Codex-Linux-一键安装包/`
- macOS 安装包：`Codex-Mac-一键安装包/`
- Windows 安装包：`Codex-windows一键安装包/`
- 独立 NO_PROXY 工具：`codex绕过代理配置/`
- 独立 Node/npm 工具：`Node和npm安装和卸载脚本/`
- OpenCode 2 安装包：`opencode-一键安装包/`
- 共享脚本模块：`script-modules/`
- 维护文档：`docs/`

## 入口脚本

| 平台 | 用户入口 | 实际主脚本 | 说明 |
| --- | --- | --- | --- |
| Linux | `install-codex-cli-linux.sh` | 同文件 | 安装 nvm LTS、Codex、CRS、NO_PROXY。 |
| Linux 本地诊断 | `check-codex-env-linux.sh` | `check-codex-env.cjs` | 检查当前 Linux 或 WSL 环境。 |
| Linux app-server 重启 | `restart-codex-app-server-linux.sh` | 同文件 | 使用现有 `auth.json` 认证；停止并重新启动当前 Linux 环境的 daemon，随后检查版本。 |
| macOS | `install-codex-cli-mac.sh` | 同文件 | 安装或复用 Homebrew `node@24`，安装 Codex、CRS、NO_PROXY。 |
| macOS 本地诊断 | `check-codex-env-mac.sh` | `check-codex-env.cjs` | 在出现 401 的终端中运行。 |
| macOS app-server 重启 | `restart-codex-app-server-mac.sh` | 同文件 | 使用现有 `auth.json` 认证；停止并重新启动当前 macOS 环境的 daemon，随后检查版本。 |
| Windows | `install-codex-cli.cmd` | `install-codex-cli-and-setup-no-proxy.ps1` -> `install-codex-cli.ps1` + `setup_no_proxy_windows.ps1` | `.cmd` 负责用 `-ExecutionPolicy Bypass` 启动组合安装流程。 |
| Linux 卸载 | `uninstall-codex-cli-and-node-npm-linux.sh` | 同文件 | 先卸载 Codex CLI，再按归属判断是否清理 Node.js/npm。 |
| macOS 卸载 | `uninstall-codex-cli-and-node-npm-mac.sh` | 同文件 | 先卸载 Codex CLI，再按归属判断是否清理 Node.js/npm。 |
| Windows 卸载 | `uninstall-codex-cli-and-node-npm.cmd` | `uninstall-codex-cli-and-node-npm.ps1` | `.cmd` 负责用 `-ExecutionPolicy Bypass` 启动卸载流程，并在结束时暂停显示退出码。 |
| Windows 修复 | `check-and-repair-codex-env.cmd` | `check-and-repair-codex-env.ps1` | 安装后 PATH、执行策略、`codex.cmd`、PowerShell shim 等问题优先看这里。 |
| Windows 本地诊断 | `check-codex-env.cmd` | `check-codex-env.ps1` → `check-codex-env.cjs` | 不执行修复。自动化使用 PowerShell 入口。 |
| Windows app-server 重启 | `restart-codex-app-server.cmd` | `restart-codex-app-server.ps1` | 使用现有 `auth.json` 认证；停止并重新启动 daemon，随后检查 `codex app-server daemon version`；不启动后台 watchdog。 |
| VC++ 运行库 | `install-vc-redist-x64.cmd` | `install-vc-redist-x64.ps1` | Windows Codex 原生二进制缺 DLL 时使用。 |
| OpenCode Linux | `opencode-一键安装包/linux/install-opencode-linux.sh` | `opencode-一键安装包/shared/install-opencode.sh` | 检查系统并安装 Node.js LTS 与 `@opencode/cli`。 |
| OpenCode macOS | `opencode-一键安装包/mac/install-opencode-mac.sh` | `opencode-一键安装包/shared/install-opencode.sh` | 检查系统并通过 Homebrew 安装 Node.js 与 `@opencode/cli`。 |
| OpenCode Windows | `opencode-一键安装包/windows/install-opencode.cmd` 或同目录的 `.ps1` | `opencode-一键安装包/windows/install-opencode.ps1` | 安装 Node.js LTS 与 `@opencode/cli`；详情见 `opencode-一键安装包/README.md`。 |

## 共享模块

- `script-modules/logging/logging.sh`：Bash 主安装器日志模块。
- `script-modules/logging/logging.ps1`：PowerShell 主安装器日志模块。
- 主安装器应优先加载共享模块；模块缺失时保留最小兜底日志函数，保证单独复制安装包仍可运行。

## 安装流程

### Linux

1. 拒绝非 Linux 和 root 运行。
2. 加载日志模块，打印 preflight 环境摘要；`--dry-run` 到这里结束。
3. 检查 HOME/TMPDIR 是否含非 ASCII，必要时使用 `/var/tmp/codex-<uid>`。
4. 检查已有 Node/npm/Codex，决定是否为旧 CRS 配置创建临时备份。
5. 通过 nvm 安装或启用 Node.js LTS。
6. 检查系统级 Codex：默认告警；传入 `--remove-system-codex` 才移除。
7. 把 Codex 安装到 nvm npm prefix。
8. 清理旧 PATH 块、旧 `NPM_CONFIG_*`，并在使用 nvm 前移除冲突的 npmrc `prefix/globalconfig` 和旧安装器 cache。
9. 使用非默认 `NVM_DIR` 时，以受管区块写入 bash/zsh 的 nvm 初始化逻辑，并在无 profile 的新 Bash 中验证 `codex` 可解析。
10. 写入 CRS 配置和 `auth.json`。
11. 调用 `setup_no_proxy_linux.sh` 写入 NO_PROXY/no_proxy。

### macOS

1. 拒绝 root 和非 Darwin 运行。
2. 加载日志模块，打印 preflight 环境摘要；`--dry-run` 到这里结束。
3. 检查 HOME/TMPDIR 是否含非 ASCII，必要时使用受限的 `/Users/Shared/Codex-<name>`；拒绝符号链接、非目录和非当前用户所有的已有根目录。
4. 检查已有 Node/npm/Codex，决定是否为旧 CRS 配置创建临时备份。
5. 安装或复用 Homebrew，安装 `node@24`。
6. 检查系统级 Codex：默认告警；传入 `--remove-system-codex` 才移除。
7. 清理旧安装器 npm 配置；`CODEX_HOME` profile 环境变量只在非默认目录时持久化。
8. 普通路径场景把 Codex 安装到 Homebrew `node@24` npm prefix；ASCII-safe 场景使用专用根目录 npm prefix。
9. 清理旧 PATH 块、旧 `NPM_CONFIG_*` 和旧 ASCII `CODEX_HOME`，并将 Codex npm bin 与 `node@24/bin` 写入 zsh/bash 受管 PATH 区块。
10. 写入 CRS 配置和 `auth.json`。
11. 调用 `setup_no_proxy_mac.sh` 合并 NO_PROXY/no_proxy，按登录 shell 写入对应 zsh 或 bash profile，并更新 `launchctl` 和 LaunchAgent。

### Windows

1. `.cmd` 以 `powershell.exe -NoProfile -ExecutionPolicy Bypass` 启动组合包装器。
2. `install-codex-cli.ps1` 初始化 ASCII-safe 路径设置，加载日志模块，打印 preflight 环境摘要；`-DryRun` 到这里结束。
3. 如果用户路径含非 ASCII，使用 `C:\Codex` 或受限的 `CODEX_WINDOWS_ASCII_ROOT`，并设置 `CODEX_HOME`；只对新建根目录设置 ACL。
4. 检查已有 Node/npm/Codex，决定是否清理旧 CRS 配置。
5. 若 Node/npm 不可用，下载 Node.js LTS zip，校验 SHA256，并原子替换到用户目录。
6. 检查系统级 Codex：默认告警；传入 `-RemoveSystemCodex` 才移除。
7. 使用显式 `npm install -g --prefix <prefix> --cache <cache> @openai/codex` 安装。
8. 写入用户 PATH，探测 `codex.cmd`、普通 PowerShell、`PowerShell -NoProfile`。
9. 写入 CRS 配置和 `auth.json`。
10. 组合包装器调用 `setup_no_proxy_windows.ps1`，按 CRS `base_url` 写入用户级 NO_PROXY。

### Windows app-server 手动重启

`Codex-windows一键安装包/restart-codex-app-server.ps1` 是独立的手动维护入口，按当前进程 `CODEX_HOME`、当前用户持久化 `CODEX_HOME`、`%USERPROFILE%\.codex` 的顺序解析配置目录，只为本次 Codex 子进程设置 `CODEX_HOME`。脚本优先使用当前 PowerShell 实际解析到的 `codex.cmd` 或 Codex npm bin 路径，先输出 Codex 版本，再经确认执行：

```powershell
codex app-server daemon stop
codex app-server daemon start
codex app-server daemon version
```

直接运行：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\restart-codex-app-server.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\restart-codex-app-server.ps1 -Force
```

命令提示符入口为 `restart-codex-app-server.cmd`。本安装包把 Sub2API 客户端 Key 写入 `auth.json` 的 `OPENAI_API_KEY` 字段，重启脚本不额外要求 `CRS_OAI_KEY`；自定义配置若使用 `env_key`，需在运行脚本的环境中设置对应变量。更新 `auth.json` 或重新登录、修改 `provider`/`base_url`/`env_key` 等配置、CLI 正常但 app-server 子模块返回 401，或 daemon 状态异常时，应显式停止后重新启动；重启可能中断正在运行的 app-server 任务。

该入口不杀掉所有 Codex 进程，不修改 `config.toml`、`auth.json`、PATH 或 NO_PROXY，也不调用 WSL。WSL daemon 必须在 WSL 内单独执行：

```powershell
wsl.exe -- sh -lc 'codex app-server daemon stop'
wsl.exe -- sh -lc 'codex app-server daemon start'
wsl.exe -- sh -lc 'codex app-server daemon version'
```

### Linux/macOS app-server 手动重启

Linux 和 macOS 使用各自安装包目录中的原生 Bash 入口：

```bash
bash ./Codex-Linux-一键安装包/restart-codex-app-server-linux.sh
bash ./Codex-Linux-一键安装包/restart-codex-app-server-linux.sh --force
bash ./Codex-Mac-一键安装包/restart-codex-app-server-mac.sh
bash ./Codex-Mac-一键安装包/restart-codex-app-server-mac.sh --force
```

本安装包把 Sub2API 客户端 Key 写入 `auth.json` 的 `OPENAI_API_KEY` 字段，重启脚本不额外要求 `CRS_OAI_KEY`；自定义配置若使用 `env_key`，需在运行脚本的环境中设置对应变量。daemon stop/start 或版本检查失败时脚本会退出失败。这些脚本不会调用 Windows `.ps1` 或 WSL；每个脚本只管理它运行所在的平台环境。

## CRS 配置

三平台都写入同类配置：

- `model_provider = "OpenAI"`
- `requires_openai_auth = true`
- `model`、`review_model`、`model_reasoning_effort` 指定 CRS 支持的模型和推理深度
- `sandbox_mode = "danger-full-access"`、`approval_policy = "never"` 保持当前安装器的默认执行策略
- `auth.json` 中写入 `OPENAI_API_KEY`

不再写入已移除的 TUI 功能开关、无效的顶层联网和响应存储设置，也不预填模型迁移提示记录。`apps` 使用 Codex 默认值；需要禁用连接器时由用户自行配置。

维护重点：

- 写入前为旧 `config.toml`、`auth.json` 创建临时备份；写入成功后删除本次备份，失败时保留。
- base_url 必须探测 `/<base>/responses`。
- 如果用户输入形如 `/api` 且 `/responses` 返回 404，脚本可尝试改为 `/openai`。
- 不要把 CRS key 写入日志。

## NO_PROXY

三平台 NO_PROXY 脚本都应保持幂等：

- 读取 CRS `base_url`，加入 host 和 host:port。
- 固定加入 `localhost`、`127.0.0.1`。
- 移除旧版固定 IP：`3.27.43.117`、`3.27.43.117:10086`。
- 保留用户已有项并去重。

平台差异：

- Linux 同时合并 `NO_PROXY` 和 `no_proxy`，写 shell profile 和 `~/.config/environment.d/99-codex-no-proxy.conf`。
- macOS 同时合并 `NO_PROXY` 和 `no_proxy`，按登录 shell 只写对应的 zsh 或 bash profile，并通过 `launchctl` 和 LaunchAgent 覆盖 GUI 会话。
- Windows 合并 User/Process 级 `NO_PROXY`，写 User 环境变量，更新当前进程，并广播环境变更；当前不维护小写 `no_proxy`。

## 日志级别

- `[INFO]`：步骤和非敏感上下文。
- `[WARN]`：可继续但需要关注。
- `[OK]` / `[ OK ]`：关键步骤通过。
- `[ERROR]` / `[FAIL]`：不可继续。
- 时间戳日志：NO_PROXY 脚本专用，保留现状。

## 维护边界

- 只改对应平台脚本时，不要同步改另一个平台的行为，除非这是明确的跨平台决策。
- 不要把 `NPM_CONFIG_PREFIX`、`NPM_CONFIG_CACHE` 长期写入用户环境；Windows 还要继续清理旧版本曾写入的 `NPM_CONFIG_USERCONFIG`。
- Windows npm 安装必须继续显式传 `--prefix` 和 `--cache`。
- Linux Codex 安装目标必须继续在 nvm prefix 下。
- macOS 普通路径场景的 Codex 安装目标必须继续在 Homebrew `node@24` prefix 下；ASCII-safe 场景只能使用受限专用根目录。
- macOS/Windows ASCII-safe 根目录不得接受任意环境变量路径，必须拒绝系统目录、用户主目录、磁盘根目录、符号链接或重解析点。
- 系统级 Codex 默认只告警；删除必须由显式参数触发。
- 包内 README 不属于维护文档任务范围。

## 认证与 401 排查

只安装 CLI 通常无需退出客户端。默认安装还会改写 `config.toml` 和 `auth.json`，建议先保存任务，完全退出共用配置的 ChatGPT、Codex 客户端和旧 CLI 会话。Windows 更换 Node 或重试安装时可能停止相关进程。安装完成后新开终端，先诊断再决定是否重启。独立 daemon 可能在客户端退出后继续运行。

三个入口共用 [check-codex-env.cjs](../script-modules/diagnostics/check-codex-env.cjs)，需要 Node.js 18 或以上版本，无需安装 npm 依赖。单独复制安装包时请把该文件放到入口旁边。在出现异常的系统和用户环境运行，Windows 与 WSL 分开检查。

1. 检查 PATH 中的可执行入口、当前进程的 `CODEX_HOME` 或默认用户目录，以及配置文件修改时间。只识别安装器使用的单行 TOML 字段，按 `model_provider` 匹配服务。项目、启动参数、profile 和凭据管理器可能覆盖用户配置。
2. 核对目标服务、模型、认证字段、旧版 `CRS_OAI_KEY` 和代理。报告只显示常见 URL 路径和主机，不回显密码、查询参数、Key 或代理值。NO_PROXY 仅检查常见主机、域名后缀、端口和通配规则。分享报告前请遮盖本地路径和内部域名。
3. 脚本只查询 CLI 版本、帮助和 `codex app-server daemon version`，不改配置、不启停服务、不向模型接口发请求。仅在 PID 记录与系统启动时间吻合时比对文件时间。文件更新晚于进程启动提示有使用旧配置的可能，无法证明进程实际使用了哪把 Key。版本查询失败也无法说明认证失败。
4. 对于 `401 INVALID_API_KEY`，若帮助列出 `--no-daemon`，在同一目录、同一终端、同一模型下分别用 `codex` 与 `codex --no-daemon` 新建会话并发送相同测试消息。这一步会实际请求服务。仅普通会话失败时，保存任务后运行对应平台的重启脚本，再打开客户端复测。两者均失败时，优先向管理员核对服务地址、Key 归属和有效状态。可提供请求时间及 request ID，勿提供 Key。

退出码 `0` 表示未发现明确的本地错误，仍可能有提醒，不能证明远端认证成功。`1` 表示 CLI 或本地配置检查发现错误，`2` 表示参数、平台、运行环境有误或诊断未完成。

回归时在仓库根目录运行 `node --test tests/check-codex-env.test.cjs tests/check-codex-env-entrypoints.test.cjs`。Windows 覆盖 PowerShell 和 CMD，Unix 分别模拟 Linux 与 Darwin 入口。模拟测试不覆盖真实桌面应用和服务端认证。

## 排查先看哪里

| 问题 | 优先查看 |
| --- | --- |
| Linux 安装失败 | `Codex-Linux-一键安装包/install-codex-cli-linux.sh` 的 `ensure_node_npm`、`ensure_codex`、`resolve_crs_base_url` |
| macOS 安装失败 | `Codex-Mac-一键安装包/install-codex-cli-mac.sh` 的 `ensure_node_npm`、`configure_node24_runtime`、`ensure_codex` |
| Windows 安装失败 | `Codex-windows一键安装包/install-codex-cli.ps1` 的 `Initialize-CodexPathSettings`、`Ensure-Node`、`Ensure-Codex` |
| Windows 安装后 `codex` 不可用 | `Codex-windows一键安装包/check-and-repair-codex-env.ps1` |
| Windows app-server 认证或 daemon 状态异常 | `Codex-windows一键安装包/check-codex-env.cmd` |
| Linux app-server 认证或 daemon 状态异常 | `Codex-Linux-一键安装包/check-codex-env-linux.sh` |
| macOS app-server 认证或 daemon 状态异常 | `Codex-Mac-一键安装包/check-codex-env-mac.sh` |
| 独立 Node/npm 安装或卸载 | `Node和npm安装和卸载脚本/`，流程见 `docs/graphs/node-npm.drawio` |
| Windows DLL 缺失 | `install-vc-redist-x64.*`，并查看 `Get-CodexRuntimeHint` |
| CRS 不通 | 三平台主安装脚本中的 `Resolve-CrsBaseUrl` / `resolve_crs_base_url` |
| NO_PROXY 不生效 | 对应平台 `setup_no_proxy_*` 脚本 |
| 旧安装污染 | 系统级 Codex 检测函数、旧 `NPM_CONFIG_*` 清理逻辑、旧 PATH block 清理逻辑 |
