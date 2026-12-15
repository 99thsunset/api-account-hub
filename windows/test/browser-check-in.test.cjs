'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const vm = require('node:vm');
const { createRequire } = require('node:module');

const browserPath = path.join(__dirname, '..', 'lib', 'browser.cjs');
const load = createRequire(browserPath);
const moduleContext = { exports: {} };
vm.runInNewContext(require('node:fs').readFileSync(browserPath, 'utf8'), {
  require: (name) => name === 'electron' ? {} : load(name),
  module: moduleContext, __dirname: path.dirname(browserPath), setTimeout, clearTimeout, URL
}, { filename: browserPath });
const { PortalBrowsers } = moduleContext.exports;

test('公告在创建浏览器前拒绝 HTTP 与 URL 凭据', async () => {
  for (const websiteURL of ['http://example.test', 'https://name:password@example.test']) {
    const browser = Object.create(PortalBrowsers.prototype);
    browser.store = { find: () => ({ provider: { websiteURL } }) };
    await assert.rejects(browser.fetchAnnouncements('provider-1', null), /未加密或无效地址/);
  }
});

function fixture(status) {
  const listeners = new Map();
  let destroyed = false;
  let preventedClose = false;
  const accountID = 'account-1';
  const entry = {
    origin: 'https://agentrouter.org',
    closeAfterCheckIn: false,
    window: {
      isDestroyed: () => destroyed,
      webContents: { getURL: () => 'https://github.com/login/oauth/authorize' },
      on: (name, listener) => listeners.set(name, listener),
      close: () => {
        const event = { preventDefault: () => { preventedClose = true; } };
        listeners.get('close')?.(event);
        if (!preventedClose) {
          destroyed = true;
          listeners.get('closed')?.();
        }
      },
      hide: () => {}
    }
  };
  const browser = Object.create(PortalBrowsers.prototype);
  browser.windows = new Map([[accountID, entry]]);
  browser.pendingOAuth = new Set([accountID]);
  browser.callbacks = { busy: () => true };
  const account = { id: accountID, checkInSettings: { mode: 'automatic' } };
  browser.store = { find: () => ({
    provider: { websiteURL: 'https://agentrouter.org' }, account
  }) };
  browser.open = async () => entry;
  browser.github = async (_entry, _account, continuing) => {
    assert.equal(continuing, true);
    return { status };
  };
  listeners.set('close', (event) => {
    if (entry.closeAfterCheckIn) { entry.closeAfterCheckIn = false; return; }
    if (browser.callbacks.busy(accountID)) { event.preventDefault(); entry.window.hide(); }
  });
  listeners.set('closed', () => {
    if (browser.windows.get(accountID) === entry) browser.windows.delete(accountID);
  });
  return { browser, accountID, entry, isDestroyed: () => destroyed, wasClosePrevented: () => preventedClose };
}

test('AgentRouter 确认签到成功后关闭繁忙中的网页登录窗口', async () => {
  const state = fixture('succeeded');

  const result = await state.browser.checkIn('provider-1', state.accountID);

  assert.equal(result.status, 'succeeded');
  assert.equal(state.isDestroyed(), true);
  assert.equal(state.wasClosePrevented(), false);
  assert.equal(state.browser.windows.has(state.accountID), false);
});

test('额度未确认或需要验证时保留 AgentRouter 登录窗口', async () => {
  for (const status of ['creditNotClaimed', 'needsVerification']) {
    const state = fixture(status);
    const result = await state.browser.checkIn('provider-1', state.accountID);

    assert.equal(result.status, status);
    assert.equal(state.isDestroyed(), false);
    assert.equal(state.browser.windows.has(state.accountID), true);
  }
});
