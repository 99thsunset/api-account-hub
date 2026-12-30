'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const vm = require('node:vm');
const { createRequire } = require('node:module');
const { EventEmitter } = require('node:events');

const browserPath = path.join(__dirname, '..', 'lib', 'browser.cjs');
const load = createRequire(browserPath);
function loadBrowsers(electron = {}, exported = 'PortalBrowsers') {
  const moduleContext = { exports: {} };
  vm.runInNewContext(require('node:fs').readFileSync(browserPath, 'utf8'), {
    require: (name) => name === 'electron' ? electron : load(name),
    module: moduleContext, __dirname: path.dirname(browserPath), clearTimeout, URL,
    setTimeout: (fn, ms) => setTimeout(fn, ms < 2000 ? 0 : ms)
  }, { filename: browserPath });
  return moduleContext.exports[exported];
}
const PortalBrowsers = loadBrowsers();

test('仅明确请求重试的 AgentRouter 待确认账号可重新登录，已成功账号始终跳过', async () => {
  const source = require('node:fs').readFileSync(path.join(__dirname, '..', 'main.cjs'), 'utf8');
  const start = source.indexOf('async function runCheckIn(input)');
  const end = source.indexOf('async function automaticCheckIns()', start);
  assert.ok(start >= 0 && end > start);
  const d = load('./domain.cjs');
  for (const websiteURL of ['https://agentrouter.org', 'https://portal.ps.air-outer.com',
    'https://other.example', 'https://agentrouter.org.other.example']) {
    const provider = { websiteURL };
    const account = { id: 'account-1', keys: [], checkInRecord: { status: 'uncertain', attemptedAt: d.now() } };
    const verifications = [];
    const run = vm.runInNewContext(`(${source.slice(start, end).trim()})`, {
      URL, d, isAgentRouter: loadBrowsers({}, 'isAgentRouter'), operations: new Map(),
      operation: async (_id, _label, callback) => callback(),
      store: { find: () => ({ provider, account }), transaction: (callback) => callback({}) },
      browsers: { checkIn: async (_provider, _account, verifyOnly) => { verifications.push(verifyOnly); return { status: 'uncertain' }; } }
    });
    await run({ providerID: 'provider-1', accountID: account.id });
    await run({ providerID: 'provider-1', accountID: account.id, retryUnconfirmed: true });
    assert.deepEqual(verifications, [true, websiteURL.includes('other.example')]);
    account.checkInRecord.completedAt = d.now();
    assert.equal((await run({ providerID: 'provider-1', accountID: account.id, retryUnconfirmed: true })).status, 'alreadyCompleted');
    assert.equal(verifications.length, 2);
  }
});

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

function portalFixture({ initialize, navigate, evaluate, settings = {} } = {}) {
  const windows = [];
  const partitions = [];
  const actions = [];
  const session = Object.assign(new EventEmitter(), {
    setPermissionRequestHandler() {}, setPermissionCheckHandler() {},
    webRequest: { onBeforeRequest(_filter, listener) { this.listener = listener; } }
  });
  class Window extends EventEmitter {
    constructor(options) {
      super();
      this.visible = options.show;
      this.destroyed = false;
      windows.push(this);
      partitions.push(options.webPreferences.partition);
      this.webContents = Object.assign(new EventEmitter(), {
        id: windows.length, session, getURL: () => this.url, isCrashed: () => false,
        isLoadingMainFrame: () => false, setWindowOpenHandler() {},
        debugger: { attach() {}, sendCommand: async (name) => initialize?.(name) },
        executeJavaScript: async (expression) => {
          if (expression.includes('document.readyState')) return true;
          const method = expression.split('.')[2].split('(')[0];
          actions.push(method);
          return evaluate?.(method) ?? { status: 'succeeded' };
        }
      });
    }
    async loadURL(url) {
      this.url = url;
      if (url !== 'about:blank') navigate?.(this, windows.length);
      this.webContents.emit('did-finish-load');
    }
    setMenu() {}
    show() { this.visible = true; }
    isVisible() { return this.visible; }
    isDestroyed() { return this.destroyed; }
    destroy() { this.destroyed = true; this.emit('closed'); }
  }
  const Browsers = loadBrowsers({ BrowserWindow: Window, Menu: { buildFromTemplate() {} }, session: { fromPartition: () => session } });
  const browser = Object.create(Browsers.prototype);
  browser.windows = new Map();
  browser.pendingOAuth = new Set();
  browser.callbacks = { busy: () => true };
  browser.store = { find: (_provider, id) => ({ provider: { websiteURL: 'https://example.test' }, account: { id, checkInSettings: settings } }) };
  browser.fill = async () => { actions.push('fill'); };
  return { browser, windows, partitions, actions, session };
}

test('初始化失败与登录失效均不重试，只有需要登录的窗口保留给用户', async () => {
  const failed = portalFixture({ initialize: () => { throw new Error('fixture initialization error'); } });
  const reply = await failed.browser.checkIn('provider', 'a');
  assert.equal(reply.status, 'failed');
  assert.equal(reply.issue, 'browserInitialization');
  assert.equal(failed.windows.length, 1);
  assert.equal(failed.windows[0].destroyed, true);
  assert.equal(failed.browser.windows.size, 0);
  const expired = portalFixture({ evaluate: () => ({ status: 'needsLogin' }) });
  assert.equal((await expired.browser.checkIn('provider', 'b')).status, 'needsLogin');
  assert.equal(expired.windows.length, 1);
  assert.equal(expired.windows[0].visible, true);
  assert.equal(expired.windows[0].destroyed, false);
});

test('主页面加载失败只重建一次，账号分区不变且逐项释放隐藏窗口', async () => {
  const fixture = portalFixture({ navigate: (window, count) => {
    if (count === 1) throw Object.assign(new Error('fixture'), { code: 'ERR_CONNECTION_RESET' });
    window.webContents.emit('did-fail-load', {}, -7, '', '', false);
  } });
  for (const id of ['a', 'b']) {
    const reply = await fixture.browser.checkIn('provider', id);
    assert.equal(reply.status, 'succeeded');
    assert.equal(fixture.browser.windows.size, 0);
  }
  assert.deepEqual(fixture.partitions, ['persist:account-a', 'persist:account-a', 'persist:account-b']);
  assert.ok(fixture.windows.every((window) => window.destroyed));
  assert.equal(fixture.session.webRequest.listener, undefined);
  const stalled = portalFixture({ navigate: () => { throw Object.assign(new Error('fixture'), { code: 'ERR_TIMED_OUT' }); } });
  assert.equal((await stalled.browser.checkIn('provider', 'c')).issue, 'networkTimeout');
  assert.equal(stalled.windows.length, 2);
  assert.deepEqual(stalled.actions, []);
});

test('脚本回执中断后只核验，既不重开窗口也不调用备用签到按钮', async () => {
  for (const mode of ['automatic', 'page']) {
    const fixture = portalFixture({ settings: { mode }, evaluate: (method) => {
      if (method === 'verify') return { status: 'alreadyCompleted' };
      throw new Error('fixture renderer lost');
    } });
    const reply = await fixture.browser.checkIn('provider', 'a');
    assert.equal(reply.status, 'alreadyCompleted');
    assert.deepEqual(fixture.actions, ['fill', mode === 'page' ? 'page' : 'background', 'verify']);
    assert.equal(fixture.windows.length, 1);
    assert.equal(fixture.windows[0].destroyed, true);
  }
});

test('核验时禁用自动登录和提交路径，失败仍保留待确认', async () => {
  const fixture = portalFixture({ settings: { mode: 'page', pagePath: '/reward' },
    evaluate: () => ({ status: 'uncertain', issue: 'needsLogin' }) });
  const reply = await fixture.browser.checkIn('provider', 'a', true);
  assert.equal(reply.status, 'uncertain');
  assert.equal(reply.issue, 'needsLogin');
  assert.deepEqual(fixture.actions, ['verify']);
  assert.equal(fixture.windows[0].visible, true);
  const failed = portalFixture({ navigate: () => { throw Object.assign(new Error('fixture'), { errno: -7 }); } });
  const result = await failed.browser.checkIn('provider', 'b', true);
  assert.equal(result.status, 'uncertain');
  assert.equal(result.issue, 'networkTimeout');
  assert.equal(failed.windows.length, 1);
});
