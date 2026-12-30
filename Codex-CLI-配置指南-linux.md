# Codex CLI 配置指南（Linux/WSL）

> 通过 CRS 服务器使用 ChatGPT Pro 的 Codex 代码助手

**适用系统**: WSL/Linux
**前提条件**: 已安装 Codex CLI（未安装可按下方步骤安装）
**预计耗时**: 5-10 分钟

---

## 📥 安装 Codex CLI（新增）

> 如果你已经能在终端运行 `codex --version`，可直接跳到“前置准备”。

### 步骤 0: 安装 Node.js（含 npm）

请先安装 **Node.js LTS（建议 >= 18）**。

```bash
node -v
npm -v
```

下面给出几种常见安装方式（按你自己的系统选择其一即可）。

#### 方式 A：使用系统包管理器（最简单）

Ubuntu / Debian / WSL（推荐先用这条）：

```bash
sudo apt update
sudo apt install -y nodejs npm
node -v
npm -v
```

Fedora / RHEL 系：

```bash
sudo dnf install -y nodejs npm
node -v
npm -v
```

Arch / Manjaro：

```bash
sudo pacman -S --noconfirm nodejs npm
node -v
npm -v
```

> 说明：部分发行版仓库自带的 Node 版本可能偏旧；如果 `node -v` 显示版本低于 18，建议改用方式 B（nvm）。

#### 方式 B：使用 nvm（版本可控，推荐）

1) 安装 nvm（Node Version Manager）：

```bash
curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.39.7/install.sh | bash
```

2) 让当前终端加载 nvm（按提示 source 你的 rc 文件；常见是 `~/.bashrc` 或 `~/.zshrc`）：

```bash
# bash
source ~/.bashrc

# zsh
# source ~/.zshrc
```

3) 安装并使用 LTS：

```bash
nvm install --lts
nvm use --lts
node -v
npm -v
```

### 步骤 1: 安装 Codex CLI

```bash
npm i -g @openai/codex
codex --version
```

> 若提示 `codex: command not found`，请重开终端，或确认 npm 全局 bin 已加入 `PATH`。

## 📋 前置准备

在开始配置前，你需要从管理员处获取：

- **CRS 2.0 base_url**: `https://your-crs-host:8443`
- **OPENAI_API_KEY / CRS 2.0 token**: 管理员提供的 token

示例：
```
CRS 2.0 base_url: https://your-crs-host:8443
OPENAI_API_KEY: sk-xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
```

---

## 🔧 配置步骤

### 步骤 1: 创建配置目录

> 如果你通过一键安装脚本启用了 ASCII 安全路径，请优先使用 `CODEX_HOME` 指向的目录；未设置时再使用 `~/.codex`。

```bash
# 创建 Codex 配置目录
mkdir -p ~/.codex
```

---

### 步骤 2: 配置 config.toml

在 `~/.codex/config.toml` 文件**开头**添加以下配置：

```bash
# 创建或编辑配置文件
nano ~/.codex/config.toml
```

粘贴以下内容：

```toml
model_provider = "OpenAI"
model = "gpt-5.5"
review_model = "gpt-5.4"
model_reasoning_effort = "xhigh"

sandbox_mode = "danger-full-access"
approval_policy = "never"
# 受限模式：用下面两项替换上面两项
# sandbox_mode = "workspace-write"
# approval_policy = "on-request"

[model_providers.OpenAI]
name = "OpenAI"
base_url = "https://your-crs-host:8443"  # 根据实际填写你服务器的地址
requires_openai_auth = true
```

**⚠️ 重要修改**：将 `base_url` 中的地址替换为管理员提供的服务器地址。

示例（CRS 2.0）：
```toml
base_url = "https://your-crs-host:8443"
```

**模型说明**：
- 默认使用 `gpt-5.5`（如管理员提供其他模型名，也可以直接替换 `model = "..."`）

**推理深度**：
- `low`: 快速响应
- `medium`: 平衡性能
- `high`: 深度思考（推荐）
- `xhigh`: 更深度思考（更慢，但更稳）

保存文件：按 `Ctrl+O` 回车保存，按 `Ctrl+X` 退出。

---

### 步骤 3: 配置 auth.json

在 `~/.codex/auth.json` 文件中直接写入 API 密钥：

```bash
# 创建或编辑认证文件
nano ~/.codex/auth.json
```

粘贴以下内容：

```json
{
    "OPENAI_API_KEY": "sk-xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"
}
```

**说明**：这里填写的是当前 CRS 2.0 / OpenAI-compatible 入口使用的 token。

保存并退出。

---

### 步骤 4: 可选设置 CODEX_HOME

如果安装脚本因为中文路径兼容问题启用了 ASCII 安全目录，它会持久化 `CODEX_HOME` 和对应的 `NVM_DIR` 初始化区块。安装完成后打开新终端，或执行：

```bash
source ~/.bashrc
echo "${CODEX_HOME:-$HOME/.codex}"
command -v codex
```

预期 `command -v codex` 输出位于 `/var/tmp/codex-<uid>/.nvm/versions/node/.../bin/codex` 的路径。若需要在不读取 `~/.bashrc` 的当前 shell 临时修复，可执行：

```bash
export NVM_DIR="/var/tmp/codex-$(id -u)/.nvm"
. "$NVM_DIR/nvm.sh"
nvm use default
hash -r
```

如果旧版安装器曾误用 `/var/tmp/codex-<uid>`，而新版 `--dry-run` 已显示 `ASCII-safe mode: 0`，重新完成一次 CRS 配置后，安装器会移除它自己写入的旧 `CODEX_HOME` 导出，并改用 `~/.codex`。

---

## ✅ 验证配置

### 测试 1: 检查本地认证与 app-server

在仓库根目录运行以下命令。默认安装会覆盖配置和认证，安装前请保存任务并完全退出共用这份配置的客户端。安装后请新开终端检查，独立 daemon 可能仍在运行。

```bash
bash ./Codex-Linux-一键安装包/check-codex-env-linux.sh
```

检查输出中的 `CODEX_HOME`、服务地址、模型、认证状态和 daemon 版本。脚本仅做本地检查，不验证服务端是否接受 Key。不要打印或分享 `auth.json`。详见[认证与 401 排查](docs/script-system-overview.md#认证与-401-排查)。

### 测试 2: 检查配置文件

```bash
ls -la "${CODEX_HOME:-$HOME/.codex}"
```

确认同一目录下存在 `config.toml` 和 `auth.json`。

### 测试 3: 测试连接

```bash
# 简单测试
codex "Hello, 你好"
```

**预期结果**：Codex 应该正常回复你的问候。

### 测试 4: 测试代码生成

```bash
# 测试代码生成
codex "写一个 Python 函数计算斐波那契数列"
```

**预期结果**：应该生成完整的 Python 函数代码。

---

## 📊 配置检查清单

完成配置后，确认以下内容：

```
□ ~/.codex/config.toml 已创建并配置正确的 base_url
□ ~/.codex/auth.json 已创建并写入 OPENAI_API_KEY
□ 如使用 ASCII 安全目录，CODEX_HOME 已指向对应 .codex 目录
□ codex "Hello" 测试成功
```

---

## 💡 日常使用

### 基本命令

```bash
# 单次提问
codex "如何在 Python 中读取 CSV 文件？"

# 交互模式（连续对话）
codex

# 生成代码
codex "写一个快速排序算法"

# 解释代码
codex "解释这段代码的功能: [粘贴代码]"
```

### 切换模型

如果想使用更快的模型，编辑 `~/.codex/config.toml`：

```toml
# 更快响应：降低推理深度（越低越快）
model_reasoning_effort = "medium"

# 如果管理员提供了其他模型名，也可以直接切换 model，例如：
# model = "gpt-5.5"
```

切换模型后新建会话验证。若更换了认证或服务地址，旧会话和后台进程可能仍在使用原配置。请先做本地检查，再按需重启。

### 手动重启 app-server

```bash
bash ./Codex-Linux-一键安装包/restart-codex-app-server-linux.sh
```

跳过确认：

```bash
bash ./Codex-Linux-一键安装包/restart-codex-app-server-linux.sh --force
```

脚本会执行 `codex app-server daemon stop`、`codex app-server daemon start` 和 `codex app-server daemon version`。本安装包的 Key 保存在 `auth.json` 的 `OPENAI_API_KEY` 字段中，无需设置 `CRS_OAI_KEY`。仅当自定义配置使用 `env_key` 时，才需要在运行脚本的环境中设置对应变量。

验证：

```bash
codex app-server daemon version
```

若正在运行的 daemon 可能仍使用旧认证或服务地址，先保存任务再重启。版本检查成功仅说明 daemon 可以响应。

---

## 🔧 常见问题

### Q1: 提示 "Error: ECONNREFUSED"

**原因**：无法连接到 CRS 服务器

**排查步骤**：

1. 检查配置文件中的服务器地址：
```bash
cat ~/.codex/config.toml | grep base_url
```

2. 测试 CRS 2.0 Responses 入口连通性：
```bash
base_url="https://your-crs-host:8443"
curl -i -X POST "$base_url/responses" -H "Content-Type: application/json" -d '{}'
```

3. 联系管理员确认服务器状态

---

### Q2: 提示 "401 Unauthorized" 或 "INVALID_API_KEY"

1. 运行 `bash ./Codex-Linux-一键安装包/check-codex-env-linux.sh`，核对服务入口、配置目录和认证来源。401 表示请求未通过认证，单凭状态码无法判断 daemon 是否使用了旧 Key。
2. 如果当前版本支持，在同一终端、同一目录分别用 `codex`、`codex --no-daemon` 新建会话，选择同一模型测试。只有普通会话失败时，保存任务并按上文重启 daemon 后重试。
3. 两种方式都返回 401 时，优先向管理员核对服务地址、Key 归属和有效状态。无认证的连通性探测也可能返回 401，不能用于判断 Key 是否有效。

---

### Q3: 每次打开新终端都找不到配置

**原因**：使用了非默认 ASCII-safe 目录，但 shell 未加载 `CODEX_HOME` 或 nvm。

**解决方法**：

1. 确认当前终端是否加载了配置和 nvm：
```bash
echo "${CODEX_HOME:-$HOME/.codex}"
ls -la "${CODEX_HOME:-$HOME/.codex}"
echo "${NVM_DIR:-$HOME/.nvm}"
command -v codex
```

2. 使用一键安装脚本后，重新打开终端或加载对应 shell 配置：
```bash
source ~/.bashrc
codex --version
```

3. 若仍找不到，检查 `~/.bashrc` 是否有 `# >>> codex nvm >>>` 区块；没有时用上方“步骤 4”的临时修复命令加载 nvm，然后重新运行最新版安装器。

---

### Q4: 提示 "stdin is not a terminal"

**原因**：在非交互式环境中运行

**解决方法**：使用单次提问模式，不要直接运行 `codex` 进入交互模式

```bash
# 正确
codex "你的问题"

# 错误（在脚本或管道中）
echo "问题" | codex
```

---

## 📁 配置文件结构

完整的配置目录结构：

```
~/.codex/
├── config.toml       # 主配置（服务器地址、模型）
├── auth.json         # 认证配置（OPENAI_API_KEY）
└── ...               # 其他自动生成的文件
```

---

## 🔐 安全提醒

⚠️ **保护好你的 API Key**：
- 不要分享给其他人
- 不要提交到 Git 仓库
- 不要在公开场合展示或截图

⚠️ **合理使用**：
- API Key 可能有使用配额限制
- 避免滥用或高频请求
- 仅供个人学习和开发使用

---

## 📝 配置要点总结

完整配置需要修改三个位置：

### 1. `~/.codex/config.toml`
- 设置 `base_url` 为 CRS 2.0 OpenAI-compatible 入口地址
- 配置 `model` 和 `model_reasoning_effort`
- 使用 `model_provider = "OpenAI"` 和 `requires_openai_auth = true`

### 2. `~/.codex/auth.json`
- 写入 `"OPENAI_API_KEY": "你的密钥"`

### 3. 可选 `CODEX_HOME`
- 仅当配置目录不是默认 `~/.codex` 时设置
- 若使用 zsh，则改为写入/加载 `~/.zshrc`

---

## 🎉 配置完成

配置成功后，你可以：
- 在终端直接使用 `codex "问题"` 提问
- 进入交互模式进行连续对话
- 生成、解释、优化代码
- 集成到日常开发工作流中

**享受 AI 辅助编程！** 🚀

---

**文档版本**: 2.0
**更新时间**: 2026-12-30
**维护者**: 请联系管理员
