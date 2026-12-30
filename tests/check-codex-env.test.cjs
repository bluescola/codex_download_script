'use strict';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const { execFileSync, spawnSync } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const core = path.resolve(__dirname, '../script-modules/diagnostics/check-codex-env.cjs');
const windows = process.platform === 'win32';
const config = [
  'model_provider = "OpenAI"', 'model = "gpt-5.5"',
  '[model_providers.other]', 'base_url = "https://wrong.invalid"', 'env_key = "OTHER_KEY"',
  '[model_providers.OpenAI] # 正在使用', 'base_url = "https://api.example.invalid:8443/v1" # 接口',
  'requires_openai_auth = true', '[features]', 'apps = false',
].join('\r\n');

function fixture(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), '诊断 smoke '));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const home = path.join(root, '独立配置');
  const bin = path.join(root, 'bin');
  const cli = path.join(bin, windows ? 'codex.cmd' : 'codex');
  const calls = path.join(root, 'calls');
  const authPath = path.join(home, 'auth.json');
  const configPath = path.join(home, 'config.toml');
  fs.mkdirSync(bin);
  fs.mkdirSync(home);
  fs.writeFileSync(configPath, '\uFEFF' + config);
  fs.writeFileSync(authPath, '\uFEFF{"OPENAI_API_KEY":"fixture-PRIVATE-file"}');
  const env = {
    HOME: root, USERPROFILE: root, CODEX_HOME: home, PATH: bin, CALLS: calls,
    HTTPS_PROXY: 'http://PRIVATE-proxy:abc@example.invalid:8080', NO_PROXY: 'localhost,.example.invalid:8443',
    STATE: JSON.stringify({ status: 'running', appServerVersion: '0.180.0', managedCodexVersion: '0.170.0' }),
  };
  if (windows) {
    for (const key of ['SystemRoot', 'TEMP', 'TMP', 'ComSpec', 'PATHEXT']) env[key] = process.env[key];
  }
  fs.writeFileSync(cli, windows ? [
    '@echo off', 'echo %*>>"%CALLS%"', 'echo PRIVATE-stderr 1>&2',
    'if "%*"=="--version" (echo codex-cli 0.180.0 & exit /b 0)',
    'if "%*"=="--help" (echo --no-daemon & exit /b 0)',
    'if not "%*"=="app-server daemon version" exit /b 2',
    'if defined FAIL exit /b 1', 'echo %STATE%',
  ].join('\r\n') : [
    '#!/bin/sh', 'echo "$*" >> "$CALLS"', 'echo PRIVATE-stderr >&2',
    'case "$*" in', '  --version) echo codex-cli 0.180.0 ;;', '  --help) echo --no-daemon ;;',
    '  "app-server daemon version") [ -z "$FAIL" ] || exit 1; echo "$STATE" ;;',
    '  *) exit 2 ;;', 'esac',
  ].join('\n'), { mode: 0o755 });
  function check(expected = 0, args = []) {
    const result = spawnSync(process.execPath, [core, ...args], { cwd: root, env, encoding: 'utf8', timeout: 20000 });
    assert.ifError(result.error);
    const output = result.stdout + result.stderr;
    assert.doesNotMatch(output, /PRIVATE|wrong\.invalid/);
    assert.equal(result.status, expected, output);
    return output;
  }
  return { home, bin, cli, calls, env, configPath, authPath, check };
}

test('读取当前服务和独立目录，核对代理，只允许版本和帮助查询', t => {
  const f = fixture(t);
  const before = fs.readFileSync(f.authPath);
  const output = f.check();
  assert.match(output, /独立配置/);
  assert.match(output, /api\.example\.invalid:8443\/v1/);
  assert.match(output, /找到目标主机/);
  assert.match(output, /daemon 正在运行，版本 0\.180\.0/);
  assert.match(output, /codex --no-daemon/);
  assert.match(output, /错误 0 项，提醒 0 项/);
  assert.deepEqual(fs.readFileSync(f.calls, 'utf8').trim().split(/\r?\n/), ['--version', '--help', 'app-server daemon version']);
  assert.deepEqual(fs.readFileSync(f.authPath), before);
  assert.equal(fs.readFileSync(f.configPath, 'utf8'), '\uFEFF' + config);
  assert.deepEqual(fs.readdirSync(f.home).sort(), ['auth.json', 'config.toml']);
});

test('未设置 CODEX_HOME 时使用用户目录，旧版 CLI 不误推不支持的参数', t => {
  const f = fixture(t);
  delete f.env.CODEX_HOME;
  fs.renameSync(f.home, path.join(f.env.HOME, '.codex'));
  f.env.STATE = '{"status":"notRunning"}';
  fs.writeFileSync(f.cli, fs.readFileSync(f.cli, 'utf8').replace('--no-daemon', 'old CLI'));
  const output = f.check();
  assert.match(output, /\.codex（用户默认目录）/);
  assert.match(output, /daemon 未运行/);
  assert.doesNotMatch(output, /--no-daemon/);
});

test('认证异常不泄露 JSON、环境变量、URL 中的私密内容或子进程输出', t => {
  const f = fixture(t);
  f.env.CRS_OAI_KEY = 'PRIVATE-old';
  f.env.OPENAI_API_KEY = 'PRIVATE-new';
  f.env.NO_PROXY = 'unrelated.invalid';
  f.env.STATE = 'PRIVATE-unexpected-output';
  fs.writeFileSync(f.configPath, config.replace('https://api.example.invalid:8443/v1', 'https://user:PRIVATE@api.example.invalid/PRIVATE?a=PRIVATE'));
  const output = f.check();
  assert.match(output, /CRS_OAI_KEY/);
  assert.match(output, /内容不同/);
  assert.match(output, /未匹配目标主机/);
  assert.match(output, /无法识别/);
  fs.writeFileSync(f.authPath, '{"PRIVATE": bad}');
  assert.match(f.check(1), /JSON 格式无效/);
  for (const value of [null, '', '  ', 'PRIVATE extra', 123]) {
    fs.writeFileSync(f.authPath, JSON.stringify({ OPENAI_API_KEY: value }));
    assert.match(f.check(1), /ERROR.*OPENAI_API_KEY/);
  }
  fs.unlinkSync(f.authPath);
  assert.match(f.check(1), /没有 auth.json/);
  fs.unlinkSync(f.configPath);
  assert.match(f.check(1), /未找到 config.toml/);
});

test('自定义 env_key、非文件凭据存储与无法查询的 daemon 不会误报 Key 失效', t => {
  const f = fixture(t);
  f.env.FAIL = '1';
  fs.unlinkSync(f.authPath);
  fs.writeFileSync(f.configPath, config.replace('requires_openai_auth = true', "env_key = 'TEST_KEY'"));
  assert.match(f.check(1), /当前进程缺少 env_key/);
  f.env.TEST_KEY = 'PRIVATE-env';
  assert.match(f.check(), /无法确认 app-server daemon 状态/);
  fs.writeFileSync(f.configPath, 'cli_auth_credentials_store = "keyring"\n' + config);
  assert.match(f.check(), /其他凭据存储/);
  fs.writeFileSync(f.configPath, config.replace('https://api.example.invalid:8443/v1', 'PRIVATE-bad-url'));
  assert.match(f.check(1), /base_url 缺失或无效/);
  fs.writeFileSync(f.configPath, config + '\n[model_providers.OpenAI]');
  assert.match(f.check(1), /单行配置格式/);
});

test('辨别多版本路径、CLI 缺失和无效参数', t => {
  const f = fixture(t);
  f.env.STATE = JSON.stringify({ status: 'running', appServerVersion: '0.170.0' });
  const extra = path.join(f.home, path.basename(f.cli));
  fs.copyFileSync(f.cli, extra);
  f.env.PATH += path.delimiter + f.home;
  const output = f.check();
  assert.match(output, /其他 Codex 入口/);
  assert.match(output, /daemon 与 CLI 版本不同/);
  f.env.PATH = '';
  assert.match(f.check(1), /没有找到可执行/);
  f.check(2, ['PRIVATE-invalid']);
});

test('仅在 PID 启动时间与系统匹配时报告文件比 daemon 新', t => {
  const f = fixture(t);
  f.env.STATE = JSON.stringify({ status: 'running', backend: 'pid', appServerVersion: '0.180.0' });
  const dir = path.join(f.home, 'app-server-daemon');
  fs.mkdirSync(dir);
  const file = path.join(dir, 'daemon.pid');
  const pid = process.pid;
  const processStartTime = windows ?
    execFileSync('powershell.exe', ['-NoProfile', '-Command', '(Get-Process -Id ' + pid + ').StartTime.ToFileTimeUtc().ToString()'], { encoding: 'utf8' }).trim() :
    execFileSync('/bin/ps', ['-p', String(pid), '-o', 'lstart='], { encoding: 'utf8' }).trim();
  fs.writeFileSync(file, JSON.stringify({ pid, processStartTime }));
  const newer = new Date(Date.now() + 2000);
  fs.utimesSync(f.authPath, newer, newer);
  fs.utimesSync(f.configPath, new Date(0), new Date(0));
  assert.match(f.check(), /WARN. auth\.json 在 daemon 启动后修改/);
  fs.utimesSync(f.authPath, new Date(0), new Date(0));
  assert.doesNotMatch(f.check(), /在 daemon 启动后修改/);
  fs.writeFileSync(file, JSON.stringify({ pid, processStartTime: 'wrong' }));
  assert.match(f.check(), /无法核实 daemon 启动时间/);
});
