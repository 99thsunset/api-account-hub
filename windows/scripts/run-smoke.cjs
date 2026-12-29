'use strict';
const { spawnSync, execFileSync } = require('node:child_process');
const path = require('node:path');
const electron = require('electron');
const root = path.resolve(__dirname, '..');
execFileSync(process.execPath, [path.join(__dirname, 'prepare.cjs')], { cwd: root, stdio: 'inherit' });
const result = spawnSync(electron, ['.'], { cwd: path.resolve(__dirname, '..'), stdio: 'inherit',
  env: { ...process.env, API_ACCOUNT_HUB_SMOKE_TEST: '1' }, timeout: 90000 });
if (result.error) console.error(result.error.message);
process.exitCode = result.status ?? 1;
