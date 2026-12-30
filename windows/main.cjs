'use strict';

const { app, BrowserWindow, ipcMain, dialog, clipboard, safeStorage, Menu, powerMonitor, net, shell } = require('electron');
const { autoUpdater } = require('electron-updater');
const fs = require('node:fs');
const path = require('node:path');
const { pathToFileURL } = require('node:url');
const { Store, atomicWrite } = require('./lib/store.cjs');
const { CommunityCatalogLoader } = require('./lib/community-catalog.cjs');
const { SiteAnnouncements } = require('./lib/announcements.cjs');
const d = require('./lib/domain.cjs');
const backup = require('./lib/backup.cjs');
const { probe } = require('./lib/probe.cjs');
const { PortalBrowsers, isAgentRouter } = require('./lib/browser.cjs');
const { RELEASE_PAGE, WindowsUpdater, isNsisInstalled, isUpdateActionAllowed } = require('./lib/windows-updater.cjs');

app.setName('APIAccountHubWindows');
const testMode = process.env.API_ACCOUNT_HUB_SMOKE_TEST === '1' && !app.isPackaged;
if (testMode) app.setPath('userData', fs.mkdtempSync(path.join(app.getPath('temp'), 'api-account-hub-windows-smoke-')));
const rendererFile = path.join(__dirname, 'renderer', 'index.html');
const rendererURL = pathToFileURL(rendererFile).href;
let mainWindow;
let store;
let communityCatalog;
let browsers;
let scheduler;
let balanceProbeScheduler;
let announcementScheduler;
let announcements;
let updateScheduler;
let updateStartupCheck;
let windowsUpdater;
let scheduling = false;
let quitting = false;
let maintenance = false;
const operations = new Map();

function state() {
  return { ...store.state(), busy: Object.fromEntries(operations), version: app.getVersion(),
    ...announcements?.snapshot(),
    launchAtLogin: process.platform === 'win32' && app.getLoginItemSettings().openAtLogin,
    update: windowsUpdater?.snapshot() ?? null,
    platform: process.platform, dataDirectory: app.getPath('userData') };
}
function changed() { if (mainWindow && !mainWindow.isDestroyed()) mainWindow.webContents.send('hub:state', state()); }
function notify(message, error = false) {
  if (mainWindow && !mainWindow.isDestroyed()) mainWindow.webContents.send('hub:notice', { message, error });
}
function ensureIdle() { if (operations.size || maintenance || scheduling) throw new Error('有同步、测试或签到任务正在执行，请等待完成后再修改资料。'); }

async function refreshCommunitySites(silent = false) {
  if (store.communitySitesRefreshing) return { ...state(), message: silent ? undefined : '公益站目录正在刷新。' };
  store.communitySitesRefreshing = true;
  store.communitySitesStatus = null;
  let failure;
  changed();
  try {
    const snapshot = await communityCatalog.refresh();
    store.setCommunitySites(snapshot.sites, snapshot.updatedAt);
    store.communitySitesStatus = '目录已更新。';
  } catch (error) {
    const cached = communityCatalog.loadCached();
    if (cached) store.setCommunitySites(cached.sites, cached.updatedAt);
    store.communitySitesStatus = `在线目录更新失败，继续使用${cached ? '本地缓存' : '内置目录'}。${error.message || '请检查网络后重试。'}`;
    failure = new Error(store.communitySitesStatus);
  } finally {
    store.communitySitesRefreshing = false;
    changed();
  }
  if (failure && !silent) throw failure;
  return { ...state(), message: !silent && !failure ? '公益站目录已更新。' : undefined };
}

async function refreshAnnouncements(force = false) {
  if (quitting || maintenance || windowsUpdater?.snapshot().mandatory) return;
  await announcements.refresh({ force });
  return state();
}

async function operation(id, label, perform) {
  if (operations.has(id)) throw new Error('此账号或 Key 已有任务正在执行。');
  operations.set(id, label); changed();
  try { return await perform(); }
  finally { operations.delete(id); changed(); }
}

function copySecret(value) {
  if (!value) throw new Error('尚未保存此凭据，请先编辑资料。');
  clipboard.writeText(value);
  const timer = setTimeout(() => { if (clipboard.readText() === value) clipboard.clear(); }, 45000);
  timer.unref();
  return { message: '已复制；45 秒后会清除仍未被替换的剪贴板内容。' };
}

async function runProbe(input) {
  const { provider, account, key } = store.find(input.providerID, input.accountID, input.keyID);
  if (!key) throw new Error('请选择要测试的 API Key。');
  if (operations.has(account.id)) throw new Error('此账号正在同步或签到，请等待完成。');
  return operation(key.id, '正在测试', async () => {
    let result;
    let failure;
    try { result = await probe(provider.baseURL, store.secret(key.id)); }
    catch (error) { failure = error; }
    store.transaction((next) => {
      const current = store.find(provider.id, account.id, key.id, next).key;
      current.lastConnectionTest = { testedAt: d.now(), succeeded: !failure };
      if (result) current.availableModels = result.models;
    });
    if (failure) throw failure;
    return result;
  });
}

async function runSync(input) {
  const { account } = store.find(input.providerID, input.accountID);
  if (account.keys.some((k) => operations.has(k.id))) throw new Error('此账号有 Key 正在测试，请等待完成。');
  return operation(account.id, '正在同步', async () => {
    const payload = await browsers.sync(input.providerID, account.id);
    store.applyPortalSync(input.providerID, account.id, payload);
    const completed = ['keys', 'balance', 'models'].filter((key) => payload[key] !== undefined)
      .map((key) => ({ keys: 'Key', balance: '余额', models: '站点模型' })[key]);
    return { message: `已同步${completed.join('、')}。${payload.failures.join(' ')}` };
  });
}

async function runBalanceProbe(input, scheduled = false) {
  if (scheduling && !scheduled) throw new Error('正在执行定时任务，请稍后重试。');
  const { provider, account } = store.find(input.providerID, input.accountID);
  if (!provider.websiteURL) throw new Error('请先设置官网地址。');
  if (account.keys.some((key) => operations.has(key.id))) throw new Error('此账号有 Key 正在测试，请等待完成。');
  return operation(account.id, '正在探测余额', async () => {
    const attemptedAt = d.now();
    store.updateBalanceProbe(input.providerID, account.id, { attemptedAt, status: 'inProgress' });
    try {
      const balance = await browsers.probeBalance(input.providerID, account.id);
      store.updateBalanceProbe(input.providerID, account.id,
        { attemptedAt, status: 'succeeded' }, balance);
      return { balance, message: `余额已更新：${balance.value}${balance.unit ? ` ${balance.unit}` : ''}。` };
    } catch (error) {
      store.updateBalanceProbe(input.providerID, account.id,
        { attemptedAt, status: 'failed', message: String(error.message || '余额探测失败。').slice(0, 2000) });
      throw error;
    }
  });
}

async function runCheckIn(input) {
  const { provider, account } = store.find(input.providerID, input.accountID);
  if (!provider.websiteURL) throw new Error('请先设置官网地址。');
  if (d.sameDay(account.checkInRecord?.completedAt)) return { status: 'alreadyCompleted', message: '今日已签到。' };
  if (account.keys.some((k) => operations.has(k.id))) throw new Error('此账号有 Key 正在测试，请等待完成。');
  return operation(account.id, '正在签到', async () => {
    const attemptedAt = d.now();
    const verifyOnly = d.requiresStatusCheck(account.checkInRecord, d.toDate(attemptedAt))
      && !(input.retryUnconfirmed === true && isAgentRouter(new URL(provider.websiteURL).origin));
    store.transaction((next) => {
      const current = store.find(input.providerID, account.id, null, next).account;
      current.checkInRecord = { completedAt: current.checkInRecord?.completedAt, attemptedAt, status: 'uncertain' };
    });
    let reply;
    try { reply = await browsers.checkIn(input.providerID, account.id, verifyOnly); }
    catch { reply = { status: 'uncertain' }; }
    if (!d.statuses.has(reply?.status)) reply = { status: 'uncertain' };
    const issue = typeof reply.issue === 'string' && Object.hasOwn(d.checkInIssues, reply.issue) ? reply.issue : null;
    store.transaction((next) => {
      const current = store.find(input.providerID, account.id, null, next).account;
      current.checkInRecord = { ...current.checkInRecord, attemptedAt, status: reply.status,
        ...(issue ? { issue } : {}),
        ...(['succeeded', 'alreadyCompleted'].includes(reply.status) ? { completedAt: d.now() } : {}) };
      if (['succeeded', 'alreadyCompleted'].includes(reply.status) && typeof reply.balanceValue === 'string') {
        current.balance = reply.balanceValue; current.balanceUnit = String(reply.balanceUnit ?? '');
      }
    });
    const messages = {
      succeeded: '签到成功。', alreadyCompleted: '今日已签到。', needsLogin: d.checkInIssues.needsLogin,
      needsVerification: '请在网页登录窗口完成人工验证或授权后重试。', needsGitHubCredentials: '请在网页登录窗口登录 GitHub，或在账号设置中保存 GitHub 凭据。',
      requiresRelogin: '请重新登录官网领取额度。', creditNotClaimed: '已登录，官网尚未确认今日额度。当天再次签到只核验领取状态。',
      notEnabled: '站点未开放签到。', unsupported: '未识别签到方式，可在账号设置中指定页面与按钮。',
      balanceFull: '余额已满，暂时无需领取；使用部分额度后可手动重试签到。',
      uncertain: '签到结果待确认，请在官网核对。当天再次签到只核验结果。', failed: '签到失败，请核对官网状态。'
    };
    let message = messages[reply.status];
    if (issue) message = d.checkInIssues[issue] + (reply.status === 'uncertain' ? messages.uncertain : '');
    return { status: reply.status, issue, message };
  });
}

async function automaticCheckIns() {
  if (scheduling || quitting || operations.size || maintenance || windowsUpdater?.snapshot().mandatory) return;
  scheduling = true;
  try {
    const now = new Date();
    const due = store.data.providers.flatMap((p) => p.accounts.filter((a) => {
      const s = a.checkInSettings;
      return s?.isEnabled && now.getHours() * 60 + now.getMinutes() >= s.hour * 60 + s.minute
        && !d.sameDay(a.checkInRecord?.attemptedAt, now);
    }).map((a) => ({ providerID: p.id, accountID: a.id })));
    for (const item of due) {
      if (quitting || windowsUpdater?.snapshot().mandatory) break;
      try { const result = await runCheckIn(item); notify(result.message, !['succeeded', 'alreadyCompleted'].includes(result.status)); }
      catch { notify('自动签到未完成，请在账号详情中查看状态后重试。', true); }
    }
  } finally { scheduling = false; }
}

async function automaticBalanceProbes() {
  if (scheduling || quitting || operations.size || maintenance || windowsUpdater?.snapshot().mandatory
    || !store?.data.balanceProbeSettings.isEnabled) return;
  scheduling = true;
  try {
    const now = new Date();
    const due = store.data.providers.flatMap((provider) => provider.websiteURL
      ? provider.accounts.filter((account) => d.balanceProbeDue(store.data.balanceProbeSettings, account.balanceProbeRecord, now)
        && !operations.has(account.id)).map((account) => ({ providerID: provider.id, accountID: account.id }))
      : []);
    for (const item of due) {
      if (quitting || windowsUpdater?.snapshot().mandatory) break;
      try {
        const result = await runBalanceProbe(item, true);
        notify(result.message);
      } catch (error) {
        notify(`余额探测失败：${error.message || '请检查网页登录状态和站点余额接口。'}`, true);
      }
    }
  } finally { scheduling = false; }
}

async function exportJSON(input) {
  let contents;
  let name = 'APIAccountHub-all-information.json';
  if (input.keyID) {
    const { provider, account, key } = store.find(input.providerID, input.accountID, input.keyID);
    contents = { version: 1, exportedAt: new Date().toISOString(), providerName: provider.name, websiteURL: provider.websiteURL,
      baseURL: provider.baseURL, accountName: account.name, loginUsername: account.loginUsername,
      key: { ...key, apiKey: store.secret(key.id) ?? null } };
    name = 'APIAccountHub-key.json';
  } else {
    const providers = structuredClone(store.data.providers);
    for (const p of providers) for (const a of p.accounts) {
      a.loginPassword = store.secret(`provider.${a.id}.login-password`) ?? null;
      a.githubPassword = store.secret(`provider.${a.id}.agentrouter.github-password`) ?? null;
      a.githubTOTPSecret = store.secret(`provider.${a.id}.agentrouter.github-totp`) ?? null;
      for (const k of a.keys) k.apiKey = store.secret(k.id) ?? null;
    }
    contents = { version: 1, exportedAt: new Date().toISOString(), providers,
      balanceProbeSettings: structuredClone(store.data.balanceProbeSettings),
      communitySites: structuredClone(store.communitySites) };
  }
  const selected = await dialog.showSaveDialog(mainWindow, { title: '导出 JSON（包含所选范围的明文凭据）',
    defaultPath: name, filters: [{ name: 'JSON 文件', extensions: ['json'] }] });
  if (selected.canceled) return { canceled: true };
  atomicWrite(selected.filePath, JSON.stringify(contents, null, 2));
  return { message: 'JSON 已导出，包含明文凭据，请妥善保管。' };
}

async function action(name, input = {}) {
  if (typeof name !== 'string' || !input || typeof input !== 'object' || Array.isArray(input)) throw new Error('操作参数无效。');
  if (name === 'getState') return state();
  if (!isUpdateActionAllowed(name, windowsUpdater?.snapshot())) {
    throw new Error('此 Windows 版本必须先完成软件更新，才能继续使用。');
  }
  if (maintenance) throw new Error('正在恢复资料，请稍后重试。');
  if (name === 'refreshCommunitySites') return refreshCommunitySites();
  if (name === 'refreshAnnouncements') return refreshAnnouncements(true);
  if (name === 'checkForUpdates') {
    const update = await windowsUpdater.check({ manual: true });
    const messages = {
      current: '已是最新版本。',
      available: `发现 Windows 版 ${update.availableVersion}，可在页面顶部下载。`,
      downloading: '正在下载 Windows 更新。',
      downloaded: '更新已下载，可在页面顶部确认安装。',
      portable: '便携版需手动更新，请前往 GitHub Release 下载新版安装包。',
      error: update.error || '检查更新失败，请稍后重试。'
    };
    if (update.phase === 'available' && !update.installed) {
      messages.available = `发现便携版 ${update.availableVersion}，可打开对应的 Windows Release 下载。`;
    }
    return { ...update, message: messages[update.phase] || '正在检查更新。' };
  }
  if (name === 'downloadUpdate') return windowsUpdater.download();
  if (name === 'installUpdate') return windowsUpdater.install();
  if (name === 'openWindowsRelease') {
    await shell.openExternal(windowsUpdater.snapshot().releasePage || RELEASE_PAGE);
    return { message: '已打开 Windows 版 GitHub Releases。' };
  }
  if (name === 'openVpnSettings') {
    if (process.platform !== 'win32') throw new Error('当前系统无法打开 Windows VPN 设置。');
    await shell.openExternal('ms-settings:network-vpn');
    return { message: '已打开 Windows VPN 设置。请手动断开 VPN，再返回公益站目录重试。' };
  }
  if (name === 'openPortal') { await browsers.open(input.providerID, input.accountID); return { message: '已打开此账号的独立网页登录窗口。' }; }
  if (name === 'probe') return runProbe(input);
  if (name === 'probeBalance') return runBalanceProbe(input);
  if (name === 'probeAllBalances') {
    ensureIdle();
    const accounts = store.data.providers.flatMap((provider) => provider.websiteURL
      ? provider.accounts.map((account) => ({ providerID: provider.id, accountID: account.id })) : []);
    if (!accounts.length) throw new Error('没有可探测的账号，请先添加账号并填写官网地址。');
    scheduling = true;
    let succeeded = 0;
    const failures = [];
    try {
      for (const account of accounts) {
        try { await runBalanceProbe(account, true); succeeded++; }
        catch (error) { failures.push(error.message || '探测失败'); }
      }
    } finally { scheduling = false; }
    return { message: `余额探测完成：${succeeded} 个成功，${failures.length} 个失败。${failures.slice(0, 3).join('；')}` };
  }
  if (name === 'updateBalanceProbeSettings') {
    ensureIdle();
    const settings = store.updateBalanceProbeSettings(input);
    changed();
    if (settings.isEnabled) setTimeout(() => automaticBalanceProbes().catch(() => notify('自动余额探测失败，请检查网页登录状态。', true)), 0).unref();
    return { message: settings.isEnabled ? `已开启余额探测，每 ${settings.intervalHours} 小时检查一次。` : '已关闭定时余额探测。' };
  }
  if (name === 'sync') return runSync(input);
  if (name === 'checkIn') return runCheckIn(input);
  if (name === 'copy') {
    const { provider, account, key } = store.find(input.providerID, input.accountID, input.keyID);
    if (input.kind === 'apiAddress') { clipboard.writeText(provider.baseURL); return { message: '已复制 API 地址。' }; }
    if (input.kind === 'websiteAddress' && provider.websiteURL) { clipboard.writeText(provider.websiteURL); return { message: '已复制服务商官网地址。' }; }
    if (input.kind === 'username' && account) { clipboard.writeText(account.loginUsername || ''); return { message: '已复制登录账号。' }; }
    if (input.kind === 'password' && account) return copySecret(store.secret(`provider.${account.id}.login-password`));
    if (input.kind === 'key' && key) return copySecret(store.secret(key.id));
    throw new Error('不支持的复制操作。');
  }
  if (name === 'copyCommunitySite') {
    const site = store.communitySites.find((entry) => entry.id === String(input.communitySiteID || '').toUpperCase());
    if (!site) throw new Error('公益站目录项不存在，请刷新后重试。');
    const value = input.field === 'invitationURL' ? site.invitationURL
      : input.field === 'apiBaseURL' ? site.apiBaseURL : null;
    if (!value) throw new Error('不支持的公益站地址。');
    clipboard.writeText(value);
    return { message: input.field === 'invitationURL' ? '已复制邀请链接，粘贴后即可查看。' : '已复制 API 调用地址，粘贴后即可查看。' };
  }
  if (name === 'exportJSON') return exportJSON(input);
  if (name === 'backup') {
    const snapshot = structuredClone(store.data);
    snapshot.communitySites = structuredClone(store.communitySites);
    snapshot.createdAt = d.now();
    const archive = await backup.encrypt(snapshot, input.password);
    const selected = await dialog.showSaveDialog(mainWindow, { title: '保存加密备份', defaultPath: `APIAccountHub-${new Date().toISOString().slice(0, 10)}.iapibackup`,
      filters: [{ name: 'APIAccountHub 加密备份', extensions: ['iapibackup', 'json'] }] });
    if (selected.canceled) return { canceled: true };
    atomicWrite(selected.filePath, archive);
    return { message: '加密备份已保存，可在 Windows 或 macOS 版本中恢复。' };
  }
  if (name === 'restore') {
    ensureIdle();
    const selected = await dialog.showOpenDialog(mainWindow, { title: '打开 macOS 或 Windows 加密备份', properties: ['openFile'],
      filters: [{ name: '加密备份', extensions: ['iapibackup', 'json', 'apiaccountbackup', 'backup'] }, { name: '所有文件', extensions: ['*'] }] });
    if (selected.canceled) return { canceled: true };
    const file = selected.filePaths[0];
    if (fs.statSync(file).size > backup.MAX_ARCHIVE) throw new Error('备份文件超过允许大小。');
    const snapshot = await backup.decrypt(fs.readFileSync(file), input.password);
    const counts = d.summary(snapshot.providers, snapshot.communitySites);
    const confirmation = await dialog.showMessageBox(mainWindow, { type: 'warning', title: '确认恢复备份',
      message: `将恢复 ${counts.providerCount} 个站点、${counts.communitySiteCount} 个公益站目录项、${counts.accountCount} 个账号和 ${counts.keyCount} 个 Key。`,
      detail: '这会替换当前保存的全部资料和凭据，并清除当前账号的网页登录会话。建议先创建当前资料的加密备份。',
      buttons: ['取消', '替换并恢复'], defaultId: 0, cancelId: 0, noLink: true });
    if (confirmation.response !== 1) return { canceled: true };
    ensureIdle();
    const previousIDs = store.data.providers.flatMap((p) => p.accounts.map((a) => a.id));
    const nextIDs = snapshot.providers.flatMap((p) => p.accounts.map((a) => a.id));
    maintenance = true;
    try {
      announcements.reset();
      browsers.closeAll();
      for (const id of new Set([...previousIDs, ...nextIDs])) await browsers.remove(id);
      store.commit(snapshot, true); changed();
    } finally { maintenance = false; }
    return { message: '备份已恢复，请重新登录各账号的官网。' };
  }
  if (name === 'launchAtLogin') {
    if (process.platform !== 'win32') throw new Error('登录启动设置仅在 Windows 上可用。');
    if (typeof input.enabled !== 'boolean') throw new Error('登录启动设置无效。');
    app.setLoginItemSettings({ openAtLogin: input.enabled, path: process.execPath });
    changed(); return { message: input.enabled ? '已启用登录 Windows 时启动。' : '已关闭登录 Windows 时启动。' };
  }
  ensureIdle();
  const previous = structuredClone(store.data.providers);
  const result = store.mutate(name, input);
  changed();
  const nextAccounts = new Map(store.data.providers.flatMap((p) => p.accounts.map((a) => [a.id, p.websiteURL])));
  for (const provider of previous) for (const account of provider.accounts) {
    if (!nextAccounts.has(account.id) || nextAccounts.get(account.id) !== provider.websiteURL) {
      try { await browsers.remove(account.id); }
      catch { notify('资料已保存，但清除旧网页登录会话失败；请退出后重试。', true); }
    }
  }
  return result;
}

function createWindow() {
  mainWindow = new BrowserWindow({ width: 1280, height: 850, minWidth: 820, minHeight: 600,
    show: !testMode,
    title: 'API 账号聚合', backgroundColor: '#fff8f2', icon: path.join(__dirname, 'assets', 'icon.png'),
    webPreferences: { preload: path.join(__dirname, 'preload.cjs'), contextIsolation: true, sandbox: true,
      nodeIntegration: false, webSecurity: true, spellcheck: false, backgroundThrottling: !testMode } });
  mainWindow.webContents.on('will-navigate', (event, url) => { if (url !== rendererURL) event.preventDefault(); });
  mainWindow.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
  mainWindow.on('closed', () => { if (!quitting) app.quit(); });
  Menu.setApplicationMenu(Menu.buildFromTemplate([
    ...(process.platform === 'darwin' ? [{ role: 'appMenu' }] : []),
    { label: '编辑', submenu: [{ role: 'undo' }, { role: 'redo' }, { type: 'separator' }, { role: 'cut' }, { role: 'copy' }, { role: 'paste' }, { role: 'selectAll' }] },
    { label: '显示', submenu: [{ role: 'zoomIn' }, { role: 'zoomOut' }, { role: 'resetZoom' }, { role: 'togglefullscreen' }] }
  ]));
  mainWindow.loadFile(rendererFile);
}

ipcMain.handle('hub:action', async (event, name, input) => {
  if (!mainWindow || event.sender !== mainWindow.webContents || event.senderFrame !== mainWindow.webContents.mainFrame
    || event.senderFrame.url !== rendererURL) return { ok: false, error: '不允许的请求来源。' };
  try { return { ok: true, value: await action(name, input) }; }
  catch (error) { return { ok: false, error: error.message || '操作未完成，请重试。' }; }
});

if (!app.requestSingleInstanceLock()) app.quit();
else {
  app.on('second-instance', () => { if (mainWindow) { mainWindow.restore(); mainWindow.show(); mainWindow.focus(); } });
  app.whenReady().then(async () => {
    try {
      const mockVault = testMode && process.platform !== 'win32';
      if (!mockVault && !await safeStorage.isAsyncEncryptionAvailable()) throw new Error('Windows 系统凭据加密暂不可用，无法安全保存资料。');
      const vault = mockVault ? { encrypt: (value) => Buffer.from(value), decrypt: (value) => value.toString() }
        : { encrypt: (value) => safeStorage.encryptString(value), decrypt: (value) => safeStorage.decryptString(value) };
      windowsUpdater = new WindowsUpdater({
        currentVersion: app.getVersion(),
        installed: app.isPackaged && process.platform === 'win32' && isNsisInstalled(process.execPath),
        mandatoryUpdates: !testMode,
        autoUpdater,
        fetcher: testMode
          ? async () => ({ ok: true, text: async () => '[]' })
          : (url, options) => net.fetch(url, options),
        onChange: () => changed()
      });
      store = new Store(app.getPath('userData'), vault);
      communityCatalog = new CommunityCatalogLoader({
        cachePath: path.join(app.getPath('userData'), 'community-sites-cache.json'),
        fetcher: (url, options) => net.fetch(url, options)
      });
      const cachedCatalog = communityCatalog.loadCached();
      if (cachedCatalog) store.setCommunitySites(cachedCatalog.sites, cachedCatalog.updatedAt);
      browsers = new PortalBrowsers(store, { busy: (id) => operations.has(id), notify,
        trace: testMode ? (message) => console.log('SMOKE_BROWSER', message) : undefined,
        action: (name, input) => action(name, input).then((result) => { if (result.message) notify(result.message); }).catch((e) => notify(e.message, true)) });
      announcements = new SiteAnnouncements({
        cachePath: path.join(app.getPath('userData'), 'site-announcements-cache.json'),
        providers: () => store.data.providers, fetcher: (providerID, accountID) => browsers.fetchAnnouncements(providerID, accountID),
        onChange: changed
      });
      createWindow();
      if (testMode) {
        mainWindow.webContents.once('did-finish-load', async () => {
          try {
            await require('./test/desktop-smoke.cjs')({ mainWindow, browsers, store, action });
            browsers.closeAll(); app.exit(0);
          } catch (error) { console.error('SMOKE_FAILED', error.stack); browsers.closeAll(); app.exit(1); }
        });
      } else {
        setTimeout(() => refreshCommunitySites(true), 0).unref();
        setTimeout(() => refreshAnnouncements().catch(() => notify('公告刷新失败，请在工作台重试。', true)), 0).unref();
        announcementScheduler = setInterval(() => refreshAnnouncements()
          .catch(() => notify('公告刷新失败，请在工作台重试。', true)), 60000);
        announcementScheduler.unref();
        powerMonitor.on('resume', () => refreshAnnouncements()
          .catch(() => notify('唤醒后公告刷新失败，请在工作台重试。', true)));
        scheduler = setInterval(() => automaticCheckIns().catch(() => notify('自动签到检查失败，请重启应用后重试。', true)), 60000);
        scheduler.unref();
        powerMonitor.on('resume', () => automaticCheckIns().catch(() => notify('唤醒后签到检查失败，请手动重试。', true)));
        balanceProbeScheduler = setInterval(() => automaticBalanceProbes()
          .catch(() => notify('自动余额探测失败，请检查网页登录状态。', true)), 60000);
        balanceProbeScheduler.unref();
        powerMonitor.on('resume', () => automaticBalanceProbes()
          .catch(() => notify('唤醒后余额探测失败，请检查网页登录状态。', true)));
        updateStartupCheck = setTimeout(() => windowsUpdater.check({ manual: false }), 0);
        updateStartupCheck.unref();
        updateScheduler = setInterval(() => windowsUpdater.check({ manual: false }), 12 * 60 * 60 * 1000);
        updateScheduler.unref();
        powerMonitor.on('resume', () => {
          const checkedAt = windowsUpdater.snapshot().checkedAt;
          if (!checkedAt || Date.now() - Date.parse(checkedAt) >= 6 * 60 * 60 * 1000) {
            windowsUpdater.check({ manual: false });
          }
        });
        setTimeout(() => automaticCheckIns().catch(() => notify('启动后签到检查失败，请手动重试。', true)), 5000).unref();
        setTimeout(() => automaticBalanceProbes().catch(() => notify('启动后余额探测失败，请检查网页登录状态。', true)), 5000).unref();
      }
    } catch (error) { dialog.showErrorBox('无法启动 API 账号聚合', error.message); app.quit(); }
  });
  app.on('before-quit', () => {
    quitting = true;
    clearInterval(scheduler);
    clearInterval(balanceProbeScheduler);
    clearInterval(announcementScheduler);
    announcements?.stop();
    clearInterval(updateScheduler);
    clearTimeout(updateStartupCheck);
    browsers?.closeAll();
  });
  app.on('window-all-closed', () => app.quit());
}
