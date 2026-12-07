'use strict';
const { spawnSync } = require('node:child_process');
const path = require('node:path');
const electron = require('electron');
const result = spawnSync(electron, ['.'], { cwd: path.resolve(__dirname, '..'), stdio: 'inherit',
  env: { ...process.env, API_ACCOUNT_HUB_SMOKE_TEST: '1' }, timeout: 90000 });
if (result.error) console.error(result.error.message);
process.exitCode = result.status ?? 1;
