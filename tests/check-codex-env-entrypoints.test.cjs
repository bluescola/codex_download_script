const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

// 把入口复制到模拟安装包，避免运行真实诊断或读取用户配置。
const windows = process.platform === 'win32';
const platforms = windows ? ['windows'] : ['linux', 'mac'];

for (const platform of platforms) {
  test(`${platform} 入口校验参数、运行环境、中文路径和退出码`, (t) => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'Codex 测试 '));
    t.after(() => fs.rmSync(root, { recursive: true, force: true }));
    const bundle = windows ? 'Codex-windows一键安装包' :
      `Codex-${platform === 'mac' ? 'Mac' : 'Linux'}-一键安装包`;
    const name = windows ? 'check-codex-env.ps1' : `check-codex-env-${platform}.sh`;
    const dir = path.join(root, bundle);
    const script = path.join(dir, name);
    const bin = path.join(root, 'bin');
    const shared = path.join(root, 'script-modules', 'diagnostics');
    fs.mkdirSync(dir);
    fs.mkdirSync(bin);
    fs.mkdirSync(shared, { recursive: true });
    fs.copyFileSync(path.join(__dirname, '..', bundle, name), script);
    const env = { ...process.env };
    const pathKey = Object.keys(env).find(key => key.toUpperCase() === 'PATH');
    env[pathKey] = [bin, path.dirname(process.execPath), env[pathKey]].join(path.delimiter);
    if (!windows) {
      fs.writeFileSync(path.join(bin, 'uname'), '#!/bin/sh\necho "$MOCK_OS"\n', { mode: 0o755 });
      fs.symlinkSync('/usr/bin/dirname', path.join(bin, 'dirname'));
      env.MOCK_OS = platform === 'mac' ? 'Darwin' : 'Linux';
    }

    const invoke = (args = [], changes = {}) => {
      const command = windows ? path.join(process.env.SystemRoot, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe') : '/bin/bash';
      const flags = windows ? ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File'] : [];
      const res = spawnSync(command, [...flags, script, ...args], {
        cwd: root, env: { ...env, ...changes }, encoding: 'utf8', timeout: 15000,
      });
      assert.ifError(res.error);
      return res;
    };

    assert.equal(invoke(['--help']).status, 0);
    const invalid = invoke(['--help', 'private-fixture']);
    assert.equal(invalid.status, 2);
    assert.doesNotMatch(invalid.stdout + invalid.stderr, /private-fixture/);
    assert.equal(invoke().status, 2, '缺少共享程序');

    const core = 'check-codex-env.cjs';
    fs.writeFileSync(path.join(dir, core), 'process.exit(17)');
    assert.equal(invoke([], { [pathKey]: bin }).status, 2, '缺少 Node');
    if (!windows) {
      assert.equal(invoke([], { MOCK_OS: 'unknown' }).status, 2, '平台错误');
      const oldNode = path.join(bin, 'node');
      fs.writeFileSync(oldNode, '#!/bin/sh\necho v16.20.0\n', { mode: 0o755 });
      assert.equal(invoke().status, 2, 'Node 版本过低');
      fs.unlinkSync(oldNode);
    }
    assert.equal(invoke().status, 17, '单独拷贝的程序');
    fs.writeFileSync(path.join(shared, core), 'process.exit(process.argv.length === 2 ? 19 : 1)');
    assert.equal(invoke().status, 19, '优先调用仓库共享程序，不传递额外参数');
    if (windows) {
      const batch = 'check-codex-env.cmd';
      fs.copyFileSync(path.join(__dirname, '..', bundle, batch), path.join(dir, batch));
      const res = spawnSync('cmd.exe', ['/d', '/c', batch], {
        cwd: dir, env, input: '\r\n', timeout: 15000,
      });
      assert.ifError(res.error);
      assert.equal(res.status, 19, '双击入口保留退出码');
    }
  });
}
