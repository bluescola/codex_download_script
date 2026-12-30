# Codex macOS 一键安装包

## 入口

```bash
bash install-codex-cli-mac.sh
```

请以目标普通用户运行，不要用 `sudo`。建议复制整个目录运行，因为安装器会调用同目录的 `setup_no_proxy_mac.sh`。

## 行为摘要

- 开头打印 preflight 环境摘要，便于排查 Node/npm/Codex、Homebrew、路径和代理问题。
- 使用 Homebrew `node@24` 作为明确 LTS 目标；普通路径场景把 Codex 安装到 `brew --prefix node@24`，ASCII-safe 场景安装到专用根目录的 npm prefix。
- 将 Codex npm bin 和 `node@24/bin` 以受管区块写入 zsh/bash profile 的 PATH 前面，并在安装时验证该 PATH 可解析目标 `codex`。
- 清理旧安装器写入的 npm prefix/cache 配置，以及旧 ASCII-safe `CODEX_HOME` profile 导出。
- 不长期写入 `NPM_CONFIG_PREFIX`、`NPM_CONFIG_CACHE`。
- 写入 CRS 配置和 `auth.json`；写入失败时保留本次备份，成功后清理本次备份。
- 调用 `setup_no_proxy_mac.sh` 合并 NO_PROXY/no_proxy，按登录 shell 写入对应 zsh 或 bash profile，并覆盖终端和 GUI 会话。
- HOME/TMPDIR 含非 ASCII 时使用 ASCII-safe 根目录。自定义 `CODEX_UNIX_ASCII_ROOT` 仅允许 `/Users/Shared/Codex-<name>`；拒绝符号链接、非目录和非当前用户所有的已有目录。

## 常用参数

- `--dry-run`：只打印环境摘要，不安装、不写文件、不改环境。
- `--verbose`：打印详细诊断。
- `--trace`：打印 trace 级诊断。
- `--force-node-reinstall`：强制重装 Node.js/npm。
- `--force-codex-reinstall`：强制重装 `@openai/codex`。
- `--remove-system-codex`：显式移除检测到的系统级 Codex。
- `--skip-crs-config`：跳过 CRS 配置交互。
- `--skip-no-proxy`：跳过 NO_PROXY/no_proxy 配置。

## 认证与 401 排查

默认安装会覆盖 `config.toml` 和 `auth.json`。请先保存任务，完全退出共用这份配置的 ChatGPT、Codex 客户端和 CLI 会话。关闭窗口后，独立 daemon 仍可能运行。

安装完成后，在新终端进入本目录执行以下检查。

```bash
bash check-codex-env-mac.sh
```

需要 Node.js 18 或以上版本。若只复制安装包，请将 [check-codex-env.cjs](../script-modules/diagnostics/check-codex-env.cjs) 一并复制到本目录。脚本检查本地配置、认证字段、代理和 daemon，不显示 Key，不启停服务，也不请求模型接口。

如遇 `401 INVALID_API_KEY`，按[诊断说明](../docs/script-system-overview.md#认证与-401-排查)对照普通会话和 `codex --no-daemon`。确认需要重启时，先保存任务，重启后再打开客户端。

## 手动重启 app-server

更新认证或配置后，使用 macOS 原生脚本重新加载 app-server：

```bash
bash restart-codex-app-server-mac.sh
```

跳过确认：

```bash
bash restart-codex-app-server-mac.sh --force
```

本安装包将 Sub2API 客户端 Key 保存在 `CODEX_HOME/auth.json` 的 `OPENAI_API_KEY` 字段中，重启时无需再输入 Key。若自行在 `config.toml` 配置了 `env_key`，需要在运行脚本的环境中设置该字段指定的变量。

脚本会停止旧 daemon，再启动新 daemon，并检查 daemon 版本。

验证：

```bash
codex app-server daemon version
```

若正在运行的 daemon 可能仍使用旧认证或服务地址，先保存任务再重启。版本检查成功仅说明 daemon 可以响应。此脚本只管理当前 macOS 环境中的 Codex。

## 维护入口

- 总览：[../docs/script-system-overview.md](../docs/script-system-overview.md)
- 决策记录：[../docs/decisions.md](../docs/decisions.md)
- 流程图：[../docs/graphs/mac-install.drawio](../docs/graphs/mac-install.drawio)
- 用户配置指南：[../Codex-CLI-配置指南-mac.md](../Codex-CLI-配置指南-mac.md)
