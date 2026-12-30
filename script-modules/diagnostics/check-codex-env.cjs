'use strict';

// 三端共用。只允许本地版本查询，禁止回显 CLI 原文、异常详情或凭据。
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const windows = process.platform === 'win32';
const home = path.resolve(process.env.CODEX_HOME || path.join(os.homedir(), '.codex'));
const restart = windows ? '.\\restart-codex-app-server.cmd' :
  'bash restart-codex-app-server-' + (process.platform === 'darwin' ? 'mac' : 'linux') + '.sh';
let errors = 0;
let warnings = 0;

function info(message) { console.log('[INFO] ' + message); }
function warn(message) { warnings++; console.log('[WARN] ' + message); }
function error(message) { errors++; console.log('[ERROR] ' + message); }

function readFile(file) {
  const stat = fs.statSync(file);
  if (!stat.isFile() || stat.size > 4 * 1024 * 1024) throw new Error();
  return { text: fs.readFileSync(file, 'utf8').replace(/^\uFEFF/, ''), time: stat.mtimeMs };
}

// 只提取安装器模板中的单行标量。其他表中的 base_url、env_key 不能覆盖目标服务。
function readConfig(text) {
  const root = new Map();
  const providers = new Map();
  let section = root;
  for (const line of text.split(/\r?\n/)) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith('#')) continue;
    // 多行字符串内可能出现伪表头，不能继续按行推断。
    if (trimmed.includes('"""') || trimmed.includes("'''")) throw new Error();
    if (trimmed.startsWith('[')) {
      const header = trimmed.match(/^\[\s*model_providers\s*\.\s*(?:([\w-]+)|"([\w.-]+)"|'([\w.-]+)')\s*\]\s*(?:#.*)?$/);
      section = null;
      if (header) {
        const name = header[1] || header[2] || header[3];
        if (providers.has(name)) throw new Error();
        section = new Map();
        providers.set(name, section);
      }
      continue;
    }
    if (!section) continue;
    const field = trimmed.match(/^([\w-]+)\s*=\s*(.*)$/);
    if (!field) continue;
    const key = field[1];
    const names = section === root ? ['model_provider', 'model', 'cli_auth_credentials_store', 'profile'] :
      ['base_url', 'requires_openai_auth', 'env_key', 'experimental_bearer_token'];
    if (!names.includes(key)) continue;
    const literal = field[2].match(/^("(?:[^"\\]|\\.)*"|'[^']*'|true|false)\s*(?:#.*)?$/);
    if (!literal || section.has(key)) throw new Error();
    const raw = literal[1];
    const value = raw.startsWith("'") ? raw.slice(1, -1) : JSON.parse(raw);
    if (typeof value !== (key === 'requires_openai_auth' ? 'boolean' : 'string')) throw new Error();
    section.set(key, value);
  }
  const name = root.get('model_provider');
  return { root, name, provider: providers.get(name) };
}

function reportConfig(config) {
  const { root, name, provider } = config;
  const model = root.get('model');
  if (model && /^[\w.-]{1,64}$/.test(model)) info('用户配置 model = ' + model);
  if (root.has('profile')) warn('指定了 profile，实际配置可能与用户级默认值不同。');
  if (!name || !provider) {
    warn('未匹配到 model_provider 对应的自定义服务表，请确认是否使用本安装包的 CRS 2.0 配置。');
    return;
  }
  info('model_provider = ' + name + '，requires_openai_auth = ' + (provider.get('requires_openai_auth') ?? '未配置'));
  if (provider.has('env_key')) {
    const key = provider.get('env_key');
    if (!/^[A-Za-z_]\w*$/.test(key)) error('env_key 格式异常，请检查服务商配置。');
    else if (!process.env[key]?.trim()) error('当前进程缺少 env_key 指定的变量，请核对启动环境。');
    else info('env_key 指定的变量在当前进程中有值，daemon 的环境可能不同。');
  } else if (provider.get('requires_openai_auth') !== true) {
    warn('当前服务未启用 requires_openai_auth，需核对自定义认证方式。');
  }
  if (provider.has('experimental_bearer_token')) warn('服务配置包含独立的认证字段，请核对实际凭据来源。');

  try {
    const url = new URL(provider.get('base_url'));
    if (!['https:', 'http:'].includes(url.protocol)) throw new Error();
    // 保留诊断所需的服务地址和常见路由，不展示 URL 内的凭据、查询串和自定义路径。
    const route = /^\/(?:(?:openai|api)(?:\/v1)?|v1)?\/?$/.test(url.pathname);
    info('base_url = ' + url.origin + (route ? url.pathname : '/<路径已隐藏>'));
    if (url.username || url.password || url.search || url.hash) warn('base_url 含用户信息、参数或片段，请核对服务入口。');
    if (/\/responses\/?$/.test(url.pathname)) warn('base_url 已含 /responses，请确认是否会重复拼接。');
    return url;
  } catch {
    error('当前服务的 base_url 缺失或无效，请核对 config.toml。');
  }
}

function reportAuth(config, file) {
  const provider = config?.provider;
  const store = config?.root.get('cli_auth_credentials_store') || 'file';
  const needsKey = provider?.get('requires_openai_auth') === true &&
    !provider.has('env_key') && !provider.has('experimental_bearer_token') && store === 'file';
  const problem = needsKey ? error : warn;
  if (store !== 'file') warn('使用了其他凭据存储方式，auth.json 可能不是实际来源。');
  if (process.env.CRS_OAI_KEY) warn('发现旧版 CRS_OAI_KEY，本安装包默认使用 auth.json，请核对是否混用旧配置。');
  if (process.env.OPENAI_API_KEY || process.env.CODEX_API_KEY) {
    info('当前进程另有 API Key 环境变量，未检查后台进程环境。');
  }
  try {
    const { text, time } = readFile(file);
    info('auth.json 修改时间 ' + new Date(time).toISOString());
    const auth = JSON.parse(text);
    if (!auth || typeof auth !== 'object' || Array.isArray(auth)) throw new Error();
    const key = auth.OPENAI_API_KEY;
    if (typeof key !== 'string' || !key.trim()) {
      if (auth.tokens) warn('发现其他登录方式，未找到安装包预期的 OPENAI_API_KEY。');
      else problem('auth.json 的 OPENAI_API_KEY 缺失、为空或类型不正确。');
    } else if (/\s/.test(key)) {
      problem('auth.json 的 OPENAI_API_KEY 含空白字符，请检查是否复制了多余内容。');
    } else {
      info('auth.json 的 OPENAI_API_KEY 为非空字符串，未联网验证。');
      if (process.env.OPENAI_API_KEY && key !== process.env.OPENAI_API_KEY) {
        warn('环境变量 OPENAI_API_KEY 与 auth.json 内容不同，请核对实际认证来源。');
      }
    }
    return needsKey ? time : undefined;
  } catch (e) {
    problem(e.code === 'ENOENT' ? '当前 CODEX_HOME 下没有 auth.json。' : 'auth.json 无法读取或 JSON 格式无效。');
  }
}

function reportProxy(url) {
  const proxy = ['HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY'].filter(k => process.env[k] || process.env[k.toLowerCase()]);
  info('代理变量 ' + (proxy.join('、') || '未设置'));
  const lists = [process.env.NO_PROXY, process.env.no_proxy].filter(Boolean);
  if (lists.length === 2 && lists[0] !== lists[1]) warn('NO_PROXY 与 no_proxy 不一致。');
  if (!url) {
    info('NO_PROXY/no_proxy ' + (lists.length ? '已设置' : '未设置'));
    return;
  }
  const host = url.hostname;
  const port = url.port || (url.protocol === 'https:' ? '443' : '80');
  const matched = lists.some(list => list.split(',').some(item => {
    const entry = item.trim().toLowerCase().replace(/^\*?\./, '');
    const domain = entry.endsWith(':' + port) ? entry.slice(0, -port.length - 1) : entry;
    return entry === '*' || domain === host || (domain && host.endsWith('.' + domain));
  }));
  if (matched) info('NO_PROXY/no_proxy 中找到目标主机或匹配规则。');
  else if (proxy.length) warn('NO_PROXY/no_proxy 未匹配目标主机。如需直连，请核对绕过规则。');
  else info('NO_PROXY/no_proxy 未匹配目标主机。');
}

function cliPaths() {
  const paths = new Map();
  for (const dir of (process.env.PATH || '').split(path.delimiter)) {
    const base = dir.replace(/^"|"$/g, '');
    if (!path.isAbsolute(base)) continue;
    for (const name of windows ? ['codex.exe', 'codex.cmd'] : ['codex']) {
      const file = path.join(base, name);
      try {
        fs.accessSync(file, fs.constants.X_OK);
        if (!fs.statSync(file).isFile()) continue;
        const identity = fs.realpathSync(file);
        if (!paths.has(identity)) paths.set(identity, file);
      } catch { /* 忽略不存在或不可执行的入口。 */ }
    }
  }
  return [...paths.values()];
}

function run(file, args) {
  const options = {
    encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'],
    windowsHide: true, timeout: 8000, maxBuffer: 128 * 1024,
  };
  // Windows npm 包装器必须由 cmd.exe 运行。命令只含固定文件名和固定参数。
  if (windows && file.endsWith('.cmd')) {
    options.cwd = path.dirname(file);
    // 入口目录与用户当前目录不同，统一相对 CODEX_HOME 的解析基准。
    options.env = { ...process.env, CODEX_HOME: home };
    args = ['/d', '/c', 'codex.cmd', ...args];
    file = path.join(process.env.SystemRoot, 'System32', 'cmd.exe');
  }
  const result = spawnSync(file, args, options);
  return result.status === 0 ? result.stdout.trim() : null;
}

// Codex 0.180 的 version 不一定返回 pid。只在 pid 后端核对当前目录的记录和系统启动时间，
// 避免把其他 CODEX_HOME 的进程、过期记录或复用的 PID 当成本次的 daemon。
function daemonStart(state) {
  if (state.backend !== 'pid') return;
  try {
    const legacy = state.managedCodexPath?.startsWith(path.join(home, 'packages', 'standalone') + path.sep);
    const record = path.join(home, 'app-server-daemon', legacy ? 'app-server.pid' : 'daemon.pid');
    const { pid, processStartTime } = JSON.parse(readFile(record).text);
    if (!Number.isSafeInteger(pid) || pid < 1 || pid > 0xffffffff || (state.pid && state.pid !== pid)) return;
    if (typeof processStartTime !== 'string' || !processStartTime) return;
    if (windows) {
      const powershell = path.join(process.env.SystemRoot, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe');
      const time = run(powershell, ['-NoProfile', '-NonInteractive', '-Command',
        '(Get-Process -Id ' + pid + ' -ErrorAction Stop).StartTime.ToFileTimeUtc().ToString()']);
      if (time === processStartTime && /^\d{16,19}$/.test(time)) return Number(BigInt(time) / 10000n) - 11644473600000;
    } else {
      const status = run('/bin/ps', ['-p', String(pid), '-o', 'stat=', '-o', 'lstart=']);
      const match = status?.match(/^(\S+)\s+(.+)$/);
      if (match && !match[1].startsWith('Z') && match[2] === processStartTime) return Date.parse(processStartTime);
    }
  } catch { /* 状态文件不存在、版本不兼容或没有权限时，保留未知状态。 */ }
}

function version(text) {
  return typeof text === 'string' ? text.match(/^(?:codex-cli\s+)?v?(\d+\.\d+\.\d+(?:-[\w.-]+)?)$/)?.[1] : undefined;
}

function reportDaemon(cli, cliVersion, times) {
  const raw = run(cli, ['app-server', 'daemon', 'version']);
  if (raw === null) {
    warn('无法确认 app-server daemon 状态。可能未运行、当前版本不支持查询或本地连接失败。');
    return;
  }
  let state;
  try { state = JSON.parse(raw); } catch { /* 不回显可能含私密信息的错误输出。 */ }
  if (state?.status === 'notRunning' || state?.status === 'stopped') {
    info('app-server daemon 未运行。');
    return;
  }
  if (state?.status !== 'running') {
    warn('无法识别 app-server daemon version 的返回格式。');
    return;
  }
  const server = version(state.appServerVersion);
  info('app-server daemon 正在运行，版本 ' + (server || '未知') + '。当前会话是否使用它仍需对照。');
  if (server && cliVersion && server !== cliVersion) warn('daemon 与 CLI 版本不同，请核对是否仍在使用旧版本。');
  const started = daemonStart(state);
  if (!Number.isFinite(started)) {
    info('无法核实 daemon 启动时间，不能判断配置先后顺序。');
    return;
  }
  info('daemon 启动时间 ' + new Date(started).toISOString());
  // Unix ps 的 lstart 只精确到秒，同一秒内无法判断先后。
  const newer = Object.keys(times).filter(name => times[name] >= started + (windows ? 1 : 1000));
  if (newer.length) warn(newer.join('、') + ' 在 daemon 启动后修改，可能仍使用旧配置。请保存任务后按需重启。');
}

function main() {
  if (process.argv.length !== 2) {
    console.error('[ERROR] 诊断程序不接受参数。');
    return 2;
  }
  info('Codex 401 / INVALID_API_KEY 本地检查，不向模型接口发送请求。');
  info('CODEX_HOME = ' + home + (process.env.CODEX_HOME ? '（当前环境）' : '（用户默认目录）'));
  const times = {};
  let config;
  let url;
  try {
    const { text, time } = readFile(path.join(home, 'config.toml'));
    times['config.toml'] = time;
    info('config.toml 修改时间 ' + new Date(time).toISOString());
    config = readConfig(text);
    url = reportConfig(config);
  } catch (e) {
    if (e.code === 'ENOENT') error('未找到 config.toml，请核对当前 CODEX_HOME。');
    else error('config.toml 无法读取或超出安装包支持的单行配置格式，请手动核对。');
  }
  times['auth.json'] = reportAuth(config, path.join(home, 'auth.json'));
  reportProxy(url);

  const paths = cliPaths();
  let supportsNoDaemon = false;
  if (!paths.length) error('PATH 中没有找到可执行的 Codex，请在安装后的新终端检查。');
  else {
    const cli = paths[0];
    info('Codex 路径 ' + cli);
    if (paths.length > 1) warn('PATH 中还有其他 Codex 入口，请确认版本和启动路径：' + paths.slice(1).join('、'));
    const cliVersion = version(run(cli, ['--version']));
    if (!cliVersion) error('无法获取 Codex CLI 版本，请检查当前安装。');
    else {
      info('Codex CLI 版本 ' + cliVersion);
      supportsNoDaemon = /(?:^|\s)--no-daemon(?:\s|$)/m.test(run(cli, ['--help']) || '');
      if (fs.statSync(home, { throwIfNoEntry: false })?.isDirectory()) reportDaemon(cli, cliVersion, times);
    }
  }
  info('检查结束，错误 ' + errors + ' 项，提醒 ' + warnings + ' 项。未验证服务器是否接受 Key。');
  if (errors) {
    info('请先处理上方 ERROR，再次运行检查。请勿发送 Key 或 auth.json。');
  } else if (supportsNoDaemon) {
    info('如遇 401，请在同一终端、同一目录分别新开 codex 和 codex --no-daemon，使用相同模型对照。');
    info('仅普通会话失败时，保存任务并退出相关客户端，在安装包目录执行 ' + restart + ' 后重试。');
    info('两者均返回 401 时，优先核对服务地址、Key 归属及有效状态。请勿发送 Key 或 auth.json。');
  } else {
    info('遇到 401 请先核对服务地址、Key 归属及有效状态。仅旧会话异常时，保存任务后按需运行 ' + restart + '。');
  }
  return errors ? 1 : 0;
}

try {
  process.exitCode = main();
} catch {
  console.error('[ERROR] 诊断未完成，请检查路径、权限和 Node.js 环境。');
  process.exitCode = 2;
}
