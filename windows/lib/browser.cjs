'use strict';

const { BrowserWindow, Menu, session } = require('electron');
const fs = require('node:fs');
const path = require('node:path');
const parser = require('./portal-parser.cjs');
const d = require('./domain.cjs');
const { code } = require('./totp.cjs');
const delay = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

class PortalLoadError extends Error {
  constructor(issue) {
    super(d.checkInIssues[issue]);
    this.issue = issue;
  }
}

function loadIssue(code) {
  if (['ERR_TIMED_OUT', 'ERR_CONNECTION_TIMED_OUT', -7, -118, 408, 504].includes(code)) return 'networkTimeout';
  if (['ERR_NETWORK_CHANGED', 'ERR_CONNECTION_CLOSED', 'ERR_CONNECTION_RESET', 'ERR_CONNECTION_REFUSED',
    'ERR_CONNECTION_ABORTED', 'ERR_CONNECTION_FAILED', 'ERR_NAME_NOT_RESOLVED', 'ERR_INTERNET_DISCONNECTED',
    'ERR_ADDRESS_UNREACHABLE', -21, -100, -101, -102, -103, -104, -105, -106, -109, 502, 503].includes(code)) return 'networkFailure';
  if (code === 401) return 'needsLogin';
  return 'pageLoadFailed';
}

async function withTimeout(promise, milliseconds, issue) {
  let timer;
  try {
    return await Promise.race([promise, new Promise((_resolve, reject) => {
      timer = setTimeout(() => reject(new PortalLoadError(issue)), milliseconds);
    })]);
  } finally { clearTimeout(timer); }
}

async function loadPortal(entry, url) {
  try {
    await withTimeout(entry.window.loadURL(url), 20000, 'networkTimeout');
  } catch (error) {
    if (error instanceof PortalLoadError) throw error;
    throw new PortalLoadError(entry.loadIssue || loadIssue(error.code ?? error.errno));
  }
}

class PortalBrowsers {
  constructor(store, callbacks) {
    this.store = store;
    this.callbacks = callbacks;
    this.windows = new Map();
    this.announcementWindows = new Set();
    this.pendingOAuth = new Set();
    const assets = path.join(__dirname, '..', 'assets');
    this.checkInSource = fs.readFileSync(path.join(assets, 'PortalCheckIn.js'), 'utf8');
    this.githubSource = fs.readFileSync(path.join(assets, 'AgentRouterGitHubLogin.js'), 'utf8');
    this.syncSource = fs.readFileSync(path.join(assets, 'portal-runtime.js'), 'utf8');
    this.loginSource = fs.readFileSync(path.join(assets, 'PortalLogin.js'), 'utf8');
    this.announcementSource = fs.readFileSync(path.join(assets, 'PortalAnnouncements.js'), 'utf8');
  }

  async fetchAnnouncements(providerID, accountID) {
    const { provider } = this.store.find(providerID, accountID);
    if (!provider.websiteURL) throw new Error('请先设置官网地址。');
    const address = new URL(provider.websiteURL);
    if (address.protocol !== 'https:' || address.username || address.password) {
      throw new Error('官网使用未加密或无效地址，已停止公告请求以保护网页登录会话。');
    }
    const origin = address.origin;
    const partition = accountID ? `persist:account-${accountID}` : `announcements-${providerID}`;
    const portalSession = session.fromPartition(partition);
    portalSession.setPermissionRequestHandler((_wc, _permission, respond) => respond(false));
    portalSession.setPermissionCheckHandler(() => false);
    if (!portalSession.__hubDownloadGuard) {
      portalSession.on('will-download', (event) => event.preventDefault());
      portalSession.__hubDownloadGuard = true;
    }
    const window = new BrowserWindow({ show: false,
      webPreferences: { partition, nodeIntegration: false, contextIsolation: true, sandbox: true,
        webSecurity: true, allowRunningInsecureContent: false, devTools: false, backgroundThrottling: false } });
    this.announcementWindows.add(window);
    window.once('closed', () => this.announcementWindows.delete(window));
    const allow = (raw) => { try { return new URL(raw).origin === origin; } catch { return false; } };
    for (const eventName of ['will-navigate', 'will-redirect']) {
      window.webContents.on(eventName, (event, url) => { if (!allow(url)) event.preventDefault(); });
    }
    window.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
    let timer;
    try {
      return await Promise.race([(async () => {
        await window.loadURL(provider.websiteURL);
        const source = `${this.announcementSource}\nfetchPortalAnnouncements(${JSON.stringify(origin)},${JSON.stringify(provider.websiteURL)});`;
        const raw = await window.webContents.executeJavaScript(source, true);
        if (typeof raw !== 'string' || Buffer.byteLength(raw) > 512000) throw new Error('公告响应无效。');
        const reply = JSON.parse(raw);
        if (!['succeeded', 'needsLogin', 'unsupported', 'failed'].includes(reply?.status)
          || typeof reply.message !== 'string' || !Array.isArray(reply.items) || reply.items.length > 20
          || !reply.items.every((item) => item && typeof item.id === 'string' && item.id.length <= 200
            && typeof item.title === 'string' && item.title.length <= 200
            && typeof item.content === 'string' && item.content.length <= 12000
            && (item.publishedAt === null || (typeof item.publishedAt === 'string' && Number.isFinite(Date.parse(item.publishedAt)))))) {
          throw new Error('公告响应格式无效。');
        }
        return reply;
      })(), new Promise((_resolve, reject) => { timer = setTimeout(() => reject(new Error('公告读取超时。')), 60000); })]);
    } finally {
      clearTimeout(timer);
      if (!window.isDestroyed()) window.destroy();
    }
  }

  async open(providerID, accountID, show = true, verifyOnly = false) {
    const { provider, account } = this.store.find(providerID, accountID);
    if (!provider.websiteURL) throw new Error('请先设置官网地址。');
    const origin = new URL(provider.websiteURL).origin;
    const existing = this.windows.get(accountID);
    if (existing && !existing.window.isDestroyed() && existing.origin === origin) {
      if (verifyOnly) existing.verifyOnly = true;
      if (show) { existing.background = false; existing.window.show(); existing.window.focus(); }
      await existing.ready;
      return existing;
    }
    if (existing) this.dispose(existing);
    let window;
    try {
      const partition = `persist:account-${accountID}`;
      const portalSession = session.fromPartition(partition);
      portalSession.setPermissionRequestHandler((_wc, _permission, respond) => respond(false));
      portalSession.setPermissionCheckHandler(() => false);
      if (!portalSession.__hubDownloadGuard) {
        portalSession.on('will-download', (event) => event.preventDefault());
        portalSession.__hubDownloadGuard = true;
      }
      window = new BrowserWindow({ width: 1100, height: 800, minWidth: 740, minHeight: 550, show,
        icon: path.join(__dirname, '..', 'assets', 'icon.png'), backgroundColor: '#ffffff',
        webPreferences: { partition, nodeIntegration: false, contextIsolation: true, sandbox: true,
          webSecurity: true, allowRunningInsecureContent: false, devTools: false, spellcheck: false, backgroundThrottling: false } });
      const entry = { window, origin, providerID, accountID, background: !show, verifyOnly, closeAfterCheckIn: false };
      this.configureWindow(entry, provider, account);
      this.windows.set(accountID, entry);
      entry.ready = this.initialize(entry, provider.websiteURL);
      await entry.ready;
      return entry;
    } catch (error) {
      const current = this.windows.get(accountID);
      if (current && current.window === window) this.windows.delete(accountID);
      if (window && !window.isDestroyed()) window.destroy();
      if (error instanceof PortalLoadError) throw error;
      throw new PortalLoadError('browserInitialization');
    }
  }

  configureWindow(entry, provider, account) {
    const { window, origin, providerID, accountID } = entry;
    const allowed = (raw) => {
      try { const url = new URL(raw); return url.origin === origin || url.origin === 'https://github.com'; }
      catch { return false; }
    };
    window.webContents.on('will-navigate', (event, url) => { if (!allowed(url)) event.preventDefault(); });
    window.webContents.on('will-redirect', (event, url) => { if (!allowed(url)) event.preventDefault(); });
    window.webContents.setWindowOpenHandler(({ url }) => {
      if (allowed(url)) window.loadURL(url).catch(() => this.callbacks.notify('网页登录失败，请检查网络后重试。', true));
      return { action: 'deny' };
    });
    window.webContents.on('did-start-navigation', (event) => {
      if (event.isMainFrame && !event.isSameDocument) entry.loadIssue = null;
    });
    window.webContents.on('did-fail-load', (_event, code, _description, _url, mainFrame) => {
      if (mainFrame && code !== -3) entry.loadIssue = loadIssue(code);
    });
    window.webContents.on('render-process-gone', () => { entry.loadIssue = 'browserTerminated'; });
    window.webContents.on('did-navigate', (_event, url, httpStatus) => {
      entry.loadIssue = httpStatus >= 400 ? loadIssue(httpStatus) : null;
      const current = new URL(url);
      window.setTitle(`${current.origin} — ${provider.name} / ${account.name}`);
    });
    window.webContents.on('did-finish-load', () => {
      if (entry.verifyOnly || entry.loadIssue || window.webContents.getURL() === 'about:blank') return;
      this.fill(entry, false).catch(() => { /* No matching login form is an expected page state. */ });
    });
    window.on('close', (event) => {
      if (entry.closeAfterCheckIn) { entry.closeAfterCheckIn = false; return; }
      if (this.callbacks.busy(accountID)) { event.preventDefault(); entry.background = true; window.hide(); }
    });
    window.on('closed', () => {
      if (this.windows.get(accountID) === entry) this.windows.delete(accountID);
    });
    const run = (name) => () => this.callbacks.action(name, { providerID, accountID });
    window.setMenu(Menu.buildFromTemplate([{ label: '账号操作', submenu: [
      { label: '返回官网', click: () => window.loadURL(provider.websiteURL).catch(() => this.callbacks.notify('无法打开官网。', true)) },
      { label: '后退', click: () => { if (window.webContents.navigationHistory.canGoBack()) window.webContents.navigationHistory.goBack(); } },
      { label: '重新加载', role: 'reload' }, { type: 'separator' },
      { label: '填入登录资料', click: () => this.fill(entry, true).catch((e) => this.callbacks.notify(e.message, true)) },
      { label: '同步数据', click: run('sync') }, { label: '立即签到', click: run('checkIn') },
      { type: 'separator' }, { label: '关闭窗口', role: 'close' }
    ] }, { label: '显示', submenu: [{ role: 'zoomIn' }, { role: 'zoomOut' }, { role: 'resetZoom' }] }]));
  }

  async initialize(entry, websiteURL) {
    try {
      await withTimeout(this.installScripts(entry), 10000, 'browserInitialization');
    } catch {
      throw new PortalLoadError('browserInitialization');
    }
    this.callbacks.trace?.('loading portal');
    await loadPortal(entry, websiteURL);
    this.callbacks.trace?.('portal loaded');
  }

  async installScripts({ window, origin }) {
    // Create the renderer target before issuing CDP commands. A newly constructed
    // hidden BrowserWindow may otherwise leave Page.enable pending indefinitely.
    await window.loadURL('about:blank');
    this.callbacks.trace?.('attaching isolated portal debugger');
    window.webContents.debugger.attach('1.3');
    await window.webContents.debugger.sendCommand('Page.enable');
    this.callbacks.trace?.('installing document-start portal helpers');
    const source = `${this.checkInSource}\n${this.githubSource}\n${this.syncSource}\n${this.loginSource}\n`
      + `installPortalCheckIn(${JSON.stringify(origin)});installAgentRouterGitHubLogin(${JSON.stringify(origin)});installPortalSync(${JSON.stringify(origin)});`;
    await window.webContents.debugger.sendCommand('Page.addScriptToEvaluateOnNewDocument', { source });
  }

  dispose(entry) {
    if (this.windows.get(entry.accountID) === entry) this.windows.delete(entry.accountID);
    if (!entry.window.isDestroyed()) entry.window.destroy();
  }

  async evaluate(entry, expression) {
    if (entry.window.isDestroyed()) throw new Error('网页登录窗口已关闭，请重新打开。');
    return entry.window.webContents.executeJavaScript(expression, true);
  }

  async fill(entry, report) {
    const { account } = this.store.find(entry.providerID, entry.accountID);
    const password = this.store.secret(`provider.${account.id}.login-password`);
    if (!password) { if (report) throw new Error('请先在账号资料中保存登录密码。'); return; }
    const autoSubmit = !report && account.autoLoginEnabled === true;
    const result = await this.evaluate(entry, `fillPortalCredentials(${JSON.stringify(entry.origin)},`
      + `${JSON.stringify(account.loginUsername || '')},${JSON.stringify(password)},${autoSubmit})`);
    if (report) {
      if (result !== 'filled') {
        if (result === 'fields-disabled') throw new Error('登录输入框当前不可编辑；请先处理页面协议或验证后重试。');
        throw new Error('请在登记官网的登录页面重试，应用只填写可见登录表单。');
      }
      this.callbacks.notify('已填入登录资料，请核对后手动登录。');
    } else if (autoSubmit && ['submitted', 'needs-consent', 'needs-verification', 'submit-unavailable'].includes(result)) {
      const message = result === 'submitted' ? '登录表单已提交；如站点要求验证，请按页面提示手动完成。'
        : result === 'needs-consent' ? '已填入登录资料，请先手动同意站点协议后重试登录。'
          : result === 'needs-verification' ? '已填入登录资料，请先手动完成验证码后重试登录。'
            : '已填入登录资料，但未识别到登录按钮，请手动提交。';
      this.callbacks.notify(message);
    }
  }

  async quotaConversion(entry, websiteURL) {
    const prefix = new URL(websiteURL).pathname.replace(/\/$/, '');
    const endpoints = [...new Set(prefix ? [prefix + '/api/status', '/api/status'] : ['/api/status'])];
    for (const endpoint of endpoints) {
      try {
        const status = await this.evaluate(entry, `window.__iApiWindowsSync.request(${JSON.stringify(endpoint)},false)`);
        const conversion = parser.quotaConversion(status);
        if (conversion !== null) return conversion;
      } catch { /* Sites without quota conversion keep their original balance unit. */ }
    }
    return null;
  }

  async sync(providerID, accountID) {
    const entry = await this.open(providerID, accountID, true);
    if (new URL(entry.window.webContents.getURL()).origin !== entry.origin) throw new Error('请返回服务商官网页面后再同步。');
    const { provider } = this.store.find(providerID, accountID);
    const settings = provider.syncSettings || d.syncSettings();
    const captured = (await this.evaluate(entry, 'window.__iApiWindowsSync?.captured() || []')).reverse();
    const payload = { failures: [] };
    const fallbacks = {
      keys: ['/api/v1/keys', '/api/token/?p=0&size=1000'],
      balance: ['/api/v1/user/profile', '/api/v1/auth/me', '/api/user/self'],
      models: ['/api/v1/model-plaza', '/api/user/models', '/api/models']
    };
    const prefix = new URL(provider.websiteURL).pathname.replace(/\/$/, '');
    const conversion = await this.quotaConversion(entry, provider.websiteURL);
    for (const category of ['keys', 'balance', 'models']) {
      const configured = settings[`${category}Endpoint`];
      if (!configured) for (const item of captured) {
        try {
          const keyPath = /(?:^|[/_.-])(?:keys?|tokens?|apikeys?)(?:[/_.?-]|$)/i.test(item.path);
          const modelPath = /model/i.test(item.path);
          if ((category === 'keys' && !keyPath) || (category === 'models' && !modelPath)
            || (category === 'balance' && (keyPath || modelPath))) continue;
          const body = category === 'balance'
            ? await this.evaluate(entry, `window.__iApiWindowsSync.request(${JSON.stringify(item.path)},false)`)
            : JSON.parse(item.body);
          const parsed = parser.parse(category, body, settings, false, { endpoint: item.path, quotaConversion: conversion });
          if (parsed !== null) { payload[category] = parsed; break; }
        } catch { /* Invalid captures cannot update local data. */ }
      }
      if (payload[category] !== undefined) continue;
      const paths = configured ? [configured] : [...new Set(fallbacks[category].flatMap((p) => prefix ? [prefix + p, p] : [p]))];
      for (const endpoint of paths) {
        try {
          const pagination = category === 'keys' && /\/api\/v1\/keys(?:[/?]|$)/.test(endpoint);
          const body = await this.evaluate(entry,
            `window.__iApiWindowsSync.request(${JSON.stringify(endpoint)},${pagination})`);
          const parsed = parser.parse(category, body, settings, !!configured, { endpoint, quotaConversion: conversion });
          if (parsed !== null) { payload[category] = parsed; break; }
        } catch { /* Fall through to the next documented read-only endpoint. */ }
      }
      if (payload[category] === undefined) payload.failures.push(({ keys: 'Key', balance: '余额', models: '站点模型' })[category] + '未读取：请确认已登录并打开对应管理页面，或设置同步接口。');
    }
    if (['keys', 'balance', 'models'].every((key) => payload[key] === undefined)) throw new Error(payload.failures.join('\n'));
    await this.evaluate(entry, 'window.__iApiWindowsSync.clear()');
    return payload;
  }

  async probeBalance(providerID, accountID) {
    const entry = await this.open(providerID, accountID, false);
    const { provider } = this.store.find(providerID, accountID);
    if (new URL(entry.window.webContents.getURL()).origin !== new URL(provider.websiteURL).origin) {
      throw new Error('请先在账号的网页登录窗口完成登录，然后重试余额探测。');
    }
    const settings = provider.syncSettings || d.syncSettings();
    const prefix = new URL(provider.websiteURL).pathname.replace(/\/$/, '');
    const conversion = await this.quotaConversion(entry, provider.websiteURL);

    const captured = (await this.evaluate(entry, 'window.__iApiWindowsSync?.captured() || []')).reverse();
    const isBalanceRead = (pathname) => /(?:^|\/)(?:balance|quota|wallet|credits?)(?:\/|$)|(?:^|\/)(?:auth\/me|(?:user|account)\/(?:self|info|detail|profile|current))(?:\/|$)/i.test(pathname);
    const candidates = [];
    const configured = settings.balanceEndpoint?.trim();
    if (configured) candidates.push({ endpoint: configured, custom: true });
    for (const item of captured.slice(0, 64)) {
      let url;
      let body;
      try {
        url = new URL(item.path, entry.origin);
        body = JSON.parse(item.body);
      } catch { continue; /* Captures that are not JSON balance responses are not probe candidates. */ }
      if (url.origin !== entry.origin || !/\/api\//i.test(url.pathname)
        || /(?:key|token|model|credential|secret|login|logout|sign.?in|session|oauth|password|captcha|refresh|delete|remove|reset|redeem|claim|check.?in|transfer|withdraw|recharge|update|edit|create)/i.test(url.pathname)
        || !isBalanceRead(url.pathname) || !parser.balance(body)) continue;
      candidates.push({ endpoint: url.pathname, custom: false });
    }
    const known = ['/api/v1/user/profile', '/api/v1/auth/me', '/api/user/self', '/api/user/info'];
    for (const path of known) for (const endpoint of prefix ? [prefix + path, path] : [path]) {
      candidates.push({ endpoint, custom: false });
    }

    const seen = new Set();
    let authenticationFailed = false;
    for (const candidate of candidates) {
      if (seen.has(candidate.endpoint)) continue;
      seen.add(candidate.endpoint);
      try {
        const body = await this.evaluate(entry,
          `window.__iApiWindowsSync.request(${JSON.stringify(candidate.endpoint)},false)`);
        const balance = parser.parse('balance', body, settings, candidate.custom, {
          endpoint: candidate.endpoint,
          quotaConversion: conversion
        });
        if (balance) {
          await this.evaluate(entry, 'window.__iApiWindowsSync.clear()');
          return balance;
        }
      } catch (error) {
        if (/HTTP (?:401|403)\b/.test(error.message || '')) authenticationFailed = true;
      }
    }
    if (authenticationFailed) {
      entry.window.show();
      entry.window.focus();
      throw new Error('余额接口返回 HTTP 401/403，请在账号网页登录窗口重新登录后重试。');
    }
    throw new Error('余额未读取：请确认账号已登录，或在站点同步设置中填写余额接口。');
  }

  async checkIn(providerID, accountID, verifyOnly = false) {
    const { provider, account } = this.store.find(providerID, accountID);
    const settings = d.checkInSettings(account.checkInSettings);
    const prefix = new URL(provider.websiteURL).pathname.replace(/\/$/, '');
    let canRetry = !verifyOnly && !this.pendingOAuth.has(accountID);
    while (true) {
      let entry;
      try {
        entry = await this.open(providerID, accountID, false, verifyOnly);
        const current = entry.window.webContents.getURL();
        if (!verifyOnly && this.pendingOAuth.has(accountID) && current && new URL(current).origin === 'https://github.com') {
          return await this.finishGitHubCheckIn(entry, account, true);
        }
        if (entry.loadIssue) throw new PortalLoadError(entry.loadIssue);
        await delay(1500);
        await this.checkPageReady(entry);
        const reply = await this.runCheckIn(entry, settings, prefix, verifyOnly);
        if (!verifyOnly && !reply.submitted && ['requiresRelogin', 'needsLogin'].includes(reply.status) && isAgentRouter(entry.origin)) {
          return await this.finishGitHubCheckIn(entry, account, false);
        }
        return this.attention(entry, reply);
      } catch (error) {
        if (!(error instanceof PortalLoadError)) return { status: 'uncertain' };
        const issue = error.issue;
        const transient = ['networkTimeout', 'networkFailure', 'browserTerminated'].includes(issue);
        if (!canRetry || !transient || (entry && !entry.background)) {
          const status = issue === 'needsLogin' ? 'needsLogin' : 'failed';
          const reply = { status: verifyOnly ? 'uncertain' : status, issue };
          return entry ? this.attention(entry, reply) : reply;
        }
        canRetry = false;
      } finally {
        if (entry) {
          entry.verifyOnly = false;
          if (entry.background && !entry.window.isDestroyed() && !entry.window.isVisible()) this.dispose(entry);
        }
      }
      await delay(500);
    }
  }

  async checkPageReady(entry) {
    const { window } = entry;
    const deadline = Date.now() + 20000;
    while (!window.isDestroyed() && window.webContents.isLoadingMainFrame()) {
      if (Date.now() >= deadline) throw new PortalLoadError('networkTimeout');
      await delay(100);
    }
    if (window.isDestroyed() || window.webContents.isCrashed()) throw new PortalLoadError('browserTerminated');
    if (entry.loadIssue) throw new PortalLoadError(entry.loadIssue);
    const url = window.webContents.getURL();
    if (!url || url === 'about:blank') throw new PortalLoadError('pageLoadFailed');
    if (new URL(url).origin !== entry.origin) throw new PortalLoadError('needsLogin');
    try {
      const ready = await withTimeout(this.evaluate(entry,
        "document.readyState === 'complete' && typeof window.__iApiCheckIn?.verify === 'function'"), 10000, 'browserInitialization');
      if (!ready) throw new PortalLoadError('browserInitialization');
    } catch {
      throw new PortalLoadError(entry.loadIssue || 'browserInitialization');
    }
  }

  async runCheckIn(entry, settings, prefix, verifyOnly) {
    if (!verifyOnly && settings.mode !== 'page') {
      const reply = await this.checkInAction(entry, `window.__iApiCheckIn.background(${JSON.stringify(prefix)})`, prefix);
      if (settings.mode === 'background' || reply.submitted || reply.allowPageFallback !== true
        || !['unsupported', 'failed', 'needsVerification'].includes(reply.status)) return reply;
    }
    if (settings.mode !== 'background' && settings.pagePath) {
      const target = new URL(settings.pagePath, entry.origin);
      if (!verifyOnly || target.href !== entry.window.webContents.getURL()) {
        await loadPortal(entry, target.href);
        await this.checkPageReady(entry);
      }
    }
    if (verifyOnly) return this.verifyCheckIn(entry, prefix);
    for (let i = 0; i < 3; i++) {
      const reply = await this.checkInAction(entry,
        `window.__iApiCheckIn.page(${JSON.stringify(settings.buttonSelector)},${i < 2})`, prefix);
      if (reply.status !== 'navigate' || reply.submitted) return reply;
      const next = new URL(reply.path);
      if (next.origin !== entry.origin) return { status: 'needsVerification' };
      await loadPortal(entry, next.href);
      await this.checkPageReady(entry);
    }
    return { status: 'unsupported' };
  }

  async checkInAction(entry, expression, prefix) {
    const contents = entry.window.webContents;
    const partition = contents.session;
    const contentsID = contents.id;
    let submitted = false;
    // Chromium may resend a POST on another socket if a reused connection closes
    // before the response headers. Start the known claim on a fresh connection
    // in this account's partition, without clearing cookies or site storage.
    partition.webRequest.onBeforeRequest({ urls: ['http://*/*', 'https://*/*'] }, (details, callback) => {
      const url = new URL(details.url);
      if (details.method !== 'POST' || details.webContentsId !== contentsID || url.origin !== entry.origin
        || !/\/(?:api\/(?:v1\/)?(?:user|redeem)\/checkin|claim\/api\/daily)$/.test(url.pathname)) {
        callback({});
        return;
      }
      if (submitted) { callback({ cancel: true }); return; }
      submitted = true;
      partition.closeAllConnections().then(
        () => callback({ cancel: entry.window.isDestroyed() }),
        () => callback({ cancel: true })
      );
    });
    let reply;
    try {
      reply = await withTimeout(this.evaluate(entry, expression), 65000, 'networkTimeout');
    } catch (error) {
      // A lost script result may follow a click or POST. Only read status from here.
      if (error instanceof PortalLoadError && !entry.window.isDestroyed()) {
        this.evaluate(entry, 'window.__iApiCheckIn?.cancel()').catch(() => { /* The page may already be gone. */ });
      }
      return this.verifyCheckIn(entry, prefix, error.issue || entry.loadIssue);
    } finally {
      partition.webRequest.onBeforeRequest(null);
    }
    if (!reply || reply.status === 'uncertain' || (!d.statuses.has(reply.status) && reply.status !== 'navigate')) {
      return this.verifyCheckIn(entry, prefix, reply?.issue);
    }
    if (submitted) reply.submitted = true;
    if (reply.status === 'failed' && !reply.submitted && reply.retryableLoad === true
      && ['networkTimeout', 'networkFailure'].includes(reply.issue)) throw new PortalLoadError(reply.issue);
    return reply;
  }

  async verifyCheckIn(entry, prefix, issue) {
    entry.verifyOnly = true;
    try {
      await this.checkPageReady(entry);
      const reply = await withTimeout(this.evaluate(entry, `window.__iApiCheckIn.verify(${JSON.stringify(prefix)})`), 20000, 'networkTimeout');
      if (reply?.status === 'alreadyCompleted') return reply;
      return { status: 'uncertain', issue: reply?.issue || issue };
    } catch (error) {
      return { status: 'uncertain', issue: error.issue || issue };
    }
  }

  attention(entry, reply) {
    if (!entry.window.isDestroyed() && (['needsLogin', 'needsVerification', 'needsGitHubCredentials', 'requiresRelogin'].includes(reply.status)
      || ['needsLogin', 'needsVerification'].includes(reply.issue))) {
      entry.background = false;
      entry.window.show();
    }
    return reply;
  }

  async finishGitHubCheckIn(entry, account, continuing) {
    let result;
    try { result = await this.github(entry, account, continuing); }
    catch (error) { return { status: 'uncertain', issue: error.issue || entry.loadIssue }; }
    if (['succeeded', 'alreadyCompleted'].includes(result.status) && !entry.window.isDestroyed()) {
      entry.closeAfterCheckIn = true;
      entry.window.close();
    }
    return result;
  }

  async github(entry, account, continuing) {
    entry.background = false;
    entry.window.show();
    const evaluate = (expression) => withTimeout(this.evaluate(entry, expression), 20000, 'networkTimeout');
    if (!continuing) {
      const logout = await evaluate('window.__iApiAgentRouterGitHub.logoutAndOpenLogin()');
      if (logout !== 'loggedOut') return { status: 'failed' };
      await loadPortal(entry, `${entry.origin}/login`);
      await delay(500);
      if (await evaluate('window.__iApiAgentRouterGitHub.startGitHubOAuth()') !== 'oauthStarted') return { status: 'needsVerification' };
    }
    this.pendingOAuth.add(account.id);
    const submitted = new Set();
    for (let i = 0; i < 120; i++) {
      await delay(500);
      if (entry.window.isDestroyed()) return { status: 'uncertain' };
      const url = new URL(entry.window.webContents.getURL());
      if (url.origin === 'https://github.com') {
        if (submitted.has(url.pathname)) continue;
        const enabled = account.agentRouterGitHubSettings?.isEnabled === true;
        const username = enabled ? account.agentRouterGitHubSettings.username : null;
        const password = enabled ? this.store.secret(`provider.${account.id}.agentrouter.github-password`) : null;
        const secret = enabled ? this.store.secret(`provider.${account.id}.agentrouter.github-totp`) : null;
        if (secret && 30 - (Math.floor(Date.now() / 1000) % 30) <= 5) continue;
        const result = await evaluate(`location.origin === 'https://github.com' ? window.__iApiAgentRouterGitHub.handleGitHubPage(${JSON.stringify(username)},${JSON.stringify(password)},${JSON.stringify(secret ? code(secret) : null)}) : 'wrongOrigin'`);
        if (result === 'submitted') submitted.add(url.pathname);
        else if (['needsCredentials', 'loginFailed'].includes(result)) return { status: 'needsGitHubCredentials' };
        else if (result === 'needsVerification') return { status: 'needsVerification' };
      } else if (url.origin === entry.origin) {
        const result = await evaluate('window.__iApiAgentRouterGitHub.callbackStatus()');
        if (['succeeded', 'alreadyCompleted', 'creditNotClaimed'].includes(result)) {
          this.pendingOAuth.delete(account.id); return { status: result };
        }
      }
    }
    return { status: 'needsVerification' };
  }

  async remove(accountID) {
    const entry = this.windows.get(accountID);
    if (entry) { entry.window.destroy(); this.windows.delete(accountID); }
    this.pendingOAuth.delete(accountID);
    await session.fromPartition(`persist:account-${accountID}`).clearStorageData();
    await session.fromPartition(`persist:account-${accountID}`).clearCache();
  }

  closeAll() {
    for (const entry of this.windows.values()) entry.window.destroy();
    this.windows.clear();
    for (const window of this.announcementWindows) if (!window.isDestroyed()) window.destroy();
    this.announcementWindows.clear();
  }
}

function isAgentRouter(origin) {
  const host = new URL(origin).hostname;
  return ['agentrouter.org', 'ps.air-outer.com'].some((v) => host === v || host.endsWith(`.${v}`));
}

module.exports = { PortalBrowsers, isAgentRouter };
