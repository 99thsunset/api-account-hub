'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { createRequire } = require('node:module');
const d = require('../lib/domain.cjs');

const browserPath = path.join(__dirname, '..', 'lib', 'browser.cjs');
const load = createRequire(browserPath);
const moduleContext = { exports: {} };
vm.runInNewContext(fs.readFileSync(browserPath, 'utf8'), {
  require: (name) => name === 'electron' ? {} : load(name),
  module: moduleContext, __dirname: path.dirname(browserPath), setTimeout, clearTimeout, URL
}, { filename: browserPath });
const { PortalBrowsers } = moduleContext.exports;

function harness(captured, routes, syncSettings = d.syncSettings()) {
  const calls = [];
  let cleared = false;
  let visible = false;
  let focused = false;
  const browser = Object.create(PortalBrowsers.prototype);
  browser.store = { find: () => ({ provider: { websiteURL: 'https://example.test', syncSettings } }) };
  const entry = { origin: 'https://example.test', window: { webContents: { getURL: () => 'https://example.test/console' },
    show: () => { visible = true; }, focus: () => { focused = true; } } };
  browser.open = async () => entry;
  const window = { __iApiWindowsSync: {
    captured: () => structuredClone(captured),
    clear: () => { cleared = true; },
    request: async (endpoint) => {
      calls.push(endpoint);
      if (!(endpoint in routes)) throw new Error('HTTP 404');
      if (routes[endpoint] instanceof Error) throw routes[endpoint];
      return structuredClone(routes[endpoint]);
    }
  } };
  browser.evaluate = async (_entry, expression) => vm.runInNewContext(expression, { window });
  return { browser, calls, cleared: () => cleared, visible: () => visible, focused: () => focused };
}

const status = { success: true, data: { quota_per_unit: 500000, display_in_currency: true } };

test('同步重新读取最新余额并应用站点比例，捕获的旧金额不会直接写入', async () => {
  const fixture = harness([
    { path: '/api/wallet', body: JSON.stringify({ balance: 999 }) },
    { path: '/api/user/self', body: JSON.stringify({ data: { quota: 999000000 } }) }
  ], {
    '/api/status': status,
    '/api/user/self': { success: true, data: { quota: 12375000 } },
    '/api/v1/keys': { data: { items: [], total: 0 } },
    '/api/v1/model-plaza': { data: { groups: [] } }
  });

  const payload = await fixture.browser.sync('provider', 'account');

  assert.equal(payload.balance.value, '24.75');
  assert.equal(payload.balance.unit, 'USD');
  assert.equal(fixture.calls.includes('/api/user/self'), true);
  assert.equal(fixture.calls.includes('/api/wallet'), false);
  assert.equal(fixture.cleared(), true);
});

test('余额刷新失败时报告未读取，不会使用缓存成功响应伪装更新成功', async () => {
  const fixture = harness([{ path: '/api/user/self', body: JSON.stringify({ data: { quota: 999000000 } }) }], {
    '/api/status': status,
    '/api/user/self': new Error('HTTP 401'),
    '/api/v1/keys': { data: { items: [], total: 0 } },
    '/api/v1/model-plaza': { data: { groups: [] } }
  });

  const payload = await fixture.browser.sync('provider', 'account');

  assert.equal(payload.balance, undefined);
  assert.equal(payload.failures.some((message) => message.startsWith('余额未读取')), true);
});

test('定时余额探测只读取同源账户余额并沿用 New API 金额换算', async () => {
  const fixture = harness([], {
    '/api/status': status,
    '/api/user/self': { success: true, data: { quota: 6375000 } }
  });

  const balance = await fixture.browser.probeBalance('provider', 'account');

  assert.deepEqual(balance, { value: '12.75', unit: 'USD' });
  assert.equal(fixture.calls.includes('/api/user/self'), true);
  assert.equal(fixture.cleared(), true);
});

test('余额探测把登录失效明确交给用户处理', async () => {
  const fixture = harness([], {
    '/api/status': status,
    '/api/user/self': new Error('HTTP 401')
  });

  await assert.rejects(fixture.browser.probeBalance('provider', 'account'), /HTTP 401\/403.*重新登录/);
  assert.equal(fixture.visible(), true);
  assert.equal(fixture.focused(), true);
});

test('余额探测忽略包含余额字段的名单、签到和写入接口', async () => {
  const fixture = harness([
    { path: '/api/users', body: JSON.stringify({ data: [{ balance: 999 }] }) },
    { path: '/api/check-in', body: JSON.stringify({ balance: 999 }) },
    { path: '/api/user/update', body: JSON.stringify({ balance: 999 }) }
  ], {
    '/api/status': status,
    '/api/v1/user/profile': { success: true, data: { balance: 12.75 } }
  });

  const result = await fixture.browser.probeBalance('provider', 'account');

  assert.deepEqual(result, { value: '12.75', unit: '' });
  assert.equal(fixture.calls.includes('/api/users'), false);
  assert.equal(fixture.calls.includes('/api/check-in'), false);
  assert.equal(fixture.calls.includes('/api/user/update'), false);
});
