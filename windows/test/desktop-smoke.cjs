'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const http = require('node:http');
const delay = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

module.exports = async function desktopSmoke({ mainWindow, browsers, store, action }) {
  const directory = path.join(os.tmpdir(), `api-account-hub-windows-smoke-${process.pid}`);
  fs.mkdirSync(directory, { recursive: true });
  const evaluate = async (source) => {
    try { return await mainWindow.webContents.executeJavaScript(source, true); }
    catch (error) { throw new Error("Renderer check failed (" + source.slice(0, 220) + "): " + error.message); }
  };
  const bridge = (name, input = {}) => evaluate(`window.hub.invoke(${JSON.stringify(name)},${JSON.stringify(input)})`);
  const enterSearch = (selector, text) => evaluate(`(() => {
    const input = document.querySelector(${JSON.stringify(selector)});
    input.focus();
    input.value = ${JSON.stringify(text)};
    input.dispatchEvent(new Event('input', { bubbles: true }));
  })()`);
  const settle = async () => {
    await evaluate('new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))');
    await delay(150);
  };
  const capture = async (name) => { await settle(); fs.writeFileSync(path.join(directory, name), (await mainWindow.webContents.capturePage()).toPNG()); };
  for (let i = 0; i < 50; i++) {
    if (await evaluate("document.querySelector('#main [data-action=addProvider]')")) break;
    await delay(50);
  }
  assert.equal(await evaluate("document.querySelectorAll('#main [data-action=addProvider]').length === 1"), true);
  assert.equal(await evaluate("!document.querySelector('.sidebar [data-action=addProvider]')"), true);
  assert.equal(await evaluate("!!document.querySelector('#main [data-action=communitySites]')"), true);
  await evaluate("document.querySelector('[data-section=announcements]').click()");
  assert.equal(await evaluate("!!document.querySelector('#main .announcements-section [data-action=refreshAnnouncements]')"), true);
  await evaluate("document.querySelector('[data-section=providers]').click()");
  assert.equal(await evaluate("typeof require === 'undefined'"), true);
  const updateState = await bridge('checkForUpdates');
  assert.equal(updateState.phase, 'current');
  assert.equal(updateState.installed, false);
  const currentState = await bridge('getState');
  mainWindow.webContents.send('hub:state', { ...currentState, update: {
    phase: 'available', currentVersion: '0.1.0', availableVersion: '0.2.0', installed: false
  } });
  await settle();
  assert.equal(await evaluate("document.querySelector('#updateNav').innerText.includes('发现新版本')"), true);
  assert.equal(await evaluate("document.querySelector('.update-banner').innerText.includes('下载便携版')"), true);
  mainWindow.webContents.send('hub:state', currentState);
  await settle();
  mainWindow.webContents.send('hub:state', { ...currentState, update: {
    phase: 'available', currentVersion: '0.1.1', availableVersion: '0.1.2', installed: false, mandatory: true
  } });
  await settle();
  assert.equal(await evaluate("document.body.classList.contains('update-required')"), true);
  assert.equal(await evaluate("document.querySelector('.mandatory-update').innerText.includes('必须安装 Windows 版 0.1.2')"), true);
  assert.equal(await evaluate("document.querySelector('.mandatory-update button').innerText.includes('下载便携版 0.1.2')"), true);
  await capture('mandatory-update.png');
  mainWindow.webContents.send('hub:state', currentState);
  await settle();
  assert.equal(await evaluate("document.body.classList.contains('update-required')"), false);
  await evaluate("document.querySelector('#updateNav').click()");
  for (let i = 0; i < 50; i++) {
    if (await evaluate("document.querySelector('#toast').innerText.includes('已是最新版本')")) break;
    await delay(50);
  }
  assert.equal(await evaluate("document.querySelector('#toast').innerText.includes('已是最新版本')"), true);
  await capture('empty.png');
  let submissions = 0;
  const submissionOrder = [];
  const portalRequests = [];
  let authenticatedReads = 0;
  let recoveryLoads = 0;
  let recoveryWrites = 0;
  let recoveryConfirmed = false;
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, 'http://127.0.0.1');
    portalRequests.push(`${req.method} ${url.pathname}`);
    if (url.pathname === '/timeout' || (url.pathname === '/recovery' && ++recoveryLoads === 1)) {
      res.writeHead(url.pathname === '/timeout' ? 504 : 503, { 'Content-Type': 'text/html', 'Cache-Control': 'no-store' });
      res.end('<body>Temporary failure</body>');
      return;
    }
    if (url.pathname === '/recovery') {
      res.writeHead(200, { 'Content-Type': 'text/html', 'Cache-Control': 'no-store' });
      res.end('<body>Test portal</body>');
      return;
    }
    if (url.pathname === '/recovery/api/user/checkin') {
      if (req.method === 'POST') {
        recoveryWrites++;
        res.destroy();
        return;
      }
      res.setHeader('Content-Type', 'application/json');
      res.end(JSON.stringify({ success: true, data: { enabled: true, stats: { checked_in_today: recoveryConfirmed } } }));
      return;
    }
    if (url.pathname === '/portal') {
      res.setHeader('Content-Type', 'text/html; charset=utf-8');
      res.end(`<!doctype html><html><body><h1>合成测试门户</h1><form id="login"><input autocomplete="username" name="username"><input type="password" autocomplete="current-password"><button type="submit">登录</button></form><button id="checkin">签到</button><button id="checkin-second">签到</button><button id="checkin-third">签到</button><script>
        document.querySelector('#login').addEventListener('submit',event=>{event.preventDefault();window.loginSubmitted=true});
        for(const id of ['checkin','checkin-second','checkin-third'])document.querySelector('#'+id).addEventListener('click',()=>{document.querySelector('#'+id).innerText='今日已签到';fetch('/record-checkin/'+id,{method:'POST'})});
        fetch('/api/user/self',{headers:{Authorization:'Bearer synthetic-browser-session'}});
      </script></body></html>`);
      return;
    }
    res.setHeader('Content-Type', 'application/json');
    if (url.pathname.startsWith('/record-checkin/')) { submissions++; submissionOrder.push(url.pathname.slice('/record-checkin/'.length)); res.end('{}'); return; }
    if (url.pathname === '/api/user/self') { res.end(JSON.stringify({ success: true, data: { balance: 12.5, currency: 'USD' } })); return; }
    if (url.pathname === '/api/v1/keys') {
      if (req.headers.authorization !== 'Bearer synthetic-browser-session') { res.writeHead(401); res.end('{}'); return; }
      authenticatedReads++;
      res.end(JSON.stringify({ data: { total: 2, items: [{ name: '开发测试 Key', key: 'synthetic-portal-key-a' }, { name: '备用测试 Key', key: 'synthetic-portal-key-b' }] } })); return;
    }
    if (url.pathname === '/api/v1/model-plaza') { res.end(JSON.stringify({ data: { groups: [{ models: ['example-model-a', 'example-model-b'] }] } })); return; }
    res.writeHead(404); res.end('{}');
  });
  await new Promise((resolve, reject) => { server.once('error', reject); server.listen(0, '127.0.0.1', resolve); });
  const origin = `http://127.0.0.1:${server.address().port}`;
  try {
    await bridge('saveProvider', { name: '合成测试站点', websiteURL: `${origin}/portal`, baseURL: `${origin}/v1` });
    const p = store.data.providers[0];
    await bridge('saveAccount', { providerID: p.id, name: '开发测试账号', loginUsername: 'synthetic-user', loginPassword: 'synthetic-login-password',
      checkInSettings: { mode: 'page', buttonSelector: '#checkin' } });
    const a = store.data.providers[0].accounts[0];
    const ids = { providerID: p.id, accountID: a.id };
    const first = await browsers.open(p.id, a.id, false);
    await delay(300);
    await browsers.fill(first, false);
    const autofill = await browsers.evaluate(first, `({ user: document.querySelector('[name=username]').value === 'synthetic-user',
      password: document.querySelector('[type=password]').value === 'synthetic-login-password', submitted: !!window.loginSubmitted,
      nodeExposed: typeof require !== 'undefined', bridgeExposed: typeof window.hub !== 'undefined' })`);
    assert.deepEqual(autofill, { user: true, password: true, submitted: false, nodeExposed: false, bridgeExposed: false });
    await browsers.evaluate(first, "document.querySelector('#login').remove()");
    await first.window.webContents.session.cookies.set({ url: origin, name: 'synthetic-cookie', value: 'first-account-only' });
    await bridge('saveAccount', { providerID: p.id, name: '备用测试账号', loginUsername: 'synthetic-secondary',
      checkInSettings: { mode: 'page', buttonSelector: '#checkin-second' } });
    const secondAccount = store.data.providers[0].accounts[1];
    await bridge('saveAccount', { providerID: p.id, name: '第三个布局测试账号',
      checkInSettings: { mode: 'page', buttonSelector: '#checkin-third' } });
    const thirdAccount = store.data.providers[0].accounts[2];
    const second = await browsers.open(p.id, secondAccount.id, false);
    assert.equal((await second.window.webContents.session.cookies.get({ url: origin, name: 'synthetic-cookie' })).length, 0);
    await second.window.webContents.session.cookies.set({ url: origin, name: 'second-only', value: 'fixture' });
    const third = await browsers.open(p.id, thirdAccount.id, false);
    await browsers.evaluate(second, "document.querySelector('#login').remove()");
    await browsers.evaluate(third, "document.querySelector('#login').remove()");
    const forbiddenIPC = await first.window.webContents.executeJavaScript("typeof window.hub === 'undefined'");
    assert.equal(forbiddenIPC, true);
    await action('sync', ids);
    assert.ok(authenticatedReads >= 1);
    assert.equal(store.data.providers[0].accounts[0].keys.length, 2);
    assert.equal(store.data.providers[0].accounts[0].balance, '12.5');
    assert.deepEqual(store.data.providers[0].accounts[0].syncedModels, ['example-model-a', 'example-model-b']);
    const lastSyncedAt = store.data.providers[0].accounts[0].lastSyncedAt;
    const balanceProbe = await action('probeBalance', ids);
    assert.equal(balanceProbe.balance.value, '12.5');
    assert.equal(store.data.providers[0].accounts[0].balanceProbeRecord.status, 'succeeded');
    assert.equal(store.data.providers[0].accounts[0].lastSyncedAt, lastSyncedAt);
    const idle = await bridge('getState');
    await evaluate(`document.querySelector('#providers [data-provider="${p.id}"]').click()`);
    mainWindow.webContents.send('hub:state', { ...idle, busy: { [a.id]: '正在同步' } });
    await settle();
    assert.equal(await evaluate("!!document.querySelector('.checkin-loading')"), false);
    mainWindow.webContents.send('hub:state', { ...idle, busy: { [a.id]: '正在签到' } });
    await settle();
    assert.equal(await evaluate("!!document.querySelector('.checkin-loading')"), false);
    assert.equal(await evaluate("document.querySelector('.account .badge').textContent"), '正在签到');
    mainWindow.webContents.send('hub:state', idle);
    await settle();
    await evaluate("document.querySelector('#dashboardNav').click()");
    const checkIn = await action('checkIn', ids);
    assert.equal(checkIn.status, 'succeeded');
    const repeated = await action('checkIn', ids);
    assert.equal(repeated.status, 'alreadyCompleted');
    assert.equal(submissions, 1);
    assert.equal(first.window.isDestroyed(), false, 'a visible login window belongs to the user');

    for (let index = 1; index <= 3; index++) {
      await bridge('saveProvider', {
        name: `布局测试站点 ${index}`,
        websiteURL: `https://portal-${index}.example.test`,
        baseURL: `https://api-${index}.example.test/v1`
      });
    }
    await evaluate("document.querySelector('[data-action=dashboard]').click()");
    await settle();
    assert.equal(await evaluate("document.querySelectorAll('.provider-card').length === 4"), true);
    assert.equal(await evaluate("getComputedStyle(document.querySelector('.provider-grid')).gridTemplateColumns.split(' ').length"), 2);
    mainWindow.setContentSize(1500, 850);
    await settle();
    assert.equal(await evaluate("getComputedStyle(document.querySelector('.provider-grid')).gridTemplateColumns.split(' ').length"), 3);
    assert.equal(await evaluate("new Set([...document.querySelectorAll('.provider-card')].map(node => node.offsetHeight)).size"), 1);
    assert.equal(await evaluate("new Set([...document.querySelectorAll('.summary-item')].map(node => node.offsetHeight)).size"), 1);
    assert.equal(await evaluate("document.querySelector('.checkin-metric progress').value"), 1);
    assert.equal(await evaluate("document.querySelector('.checkin-metric progress').max"), 3);
    assert.equal(await evaluate("document.querySelectorAll('.provider-card code, .provider-card [data-action=copyAddress], .provider-card [data-action=copyWebsiteAddress]').length"), 0);
    assert.equal(await evaluate("document.querySelector('.provider-card').offsetHeight <= 120"), true);
    assert.equal(await evaluate("Math.abs(document.querySelector('.provider-card-heading .glass-icon').getBoundingClientRect().top - document.querySelector('.provider-identity strong').getBoundingClientRect().top) < 12"), true);
    assert.equal(await evaluate("document.querySelector('.site-metrics').getBoundingClientRect().top > document.querySelector('.provider-identity strong').getBoundingClientRect().bottom"), true);
    assert.equal(await evaluate("Math.abs((document.querySelector('.site-metrics').getBoundingClientRect().top + document.querySelector('.site-metrics').getBoundingClientRect().height / 2) - (document.querySelector('.provider-balance').getBoundingClientRect().top + document.querySelector('.provider-balance').getBoundingClientRect().height / 2)) < 3"), true);
    await capture('workbench.png');
    const dashboardState = await bridge('getState');
    const announcementFeed = { providerID: p.id, websiteURL: p.websiteURL, status: 'succeeded', items: [
      { id: '1', title: '原始公告', content: '未提供日期', publishedAt: null },
      { id: '2', title: '升级完成', content: '服务已恢复', publishedAt: '2026-12-27T17:00:00Z' },
      { id: '3', title: '最新通知', content: '新增模型与计费方案', publishedAt: '2026-12-29T01:00:00Z' },
      { id: '4', title: '维护计划', content: '凌晨进行网络维护', publishedAt: '2026-12-28T02:00:00Z' }
    ] };
    mainWindow.webContents.send('hub:state', { ...dashboardState, announcementFeeds: [announcementFeed] });
    await settle();
    await evaluate("document.querySelector('[data-section=announcements]').click()");
    assert.equal(await evaluate("document.querySelector('.announcement-feed > .announcement-item h4').textContent"), '最新通知');
    assert.equal(await evaluate("document.querySelector('.announcement-history').open"), false);
    assert.equal(await evaluate("document.querySelector('.announcement-history summary').textContent"), '历史公告（3）');
    await evaluate("document.querySelector('.announcement-history summary').click()");
    await settle();
    assert.deepEqual(await evaluate("Array.from(document.querySelectorAll('.announcement-history h4'), h => h.textContent)"),
      ['维护计划', '升级完成', '原始公告']);
    await capture('announcements.png');
    await enterSearch('[data-history-search]', '服务已恢复');
    assert.equal(await evaluate("document.querySelectorAll('.announcement-history h4').length"), 1);
    await enterSearch('[data-history-search]', '没有这条公告');
    assert.equal(await evaluate("document.querySelector('.announcement-history [role=status]').textContent"), '没有匹配的历史公告');
    await evaluate("document.querySelector('.announcement-history summary').click()");
    assert.equal(await evaluate("document.querySelector('.announcement-history').open"), false);
    await enterSearch('[data-search=announcements]', '维护计划');
    assert.equal(await evaluate("document.querySelector('.announcement-history').open"), true);
    assert.equal(await evaluate("document.querySelector('.announcement-history h4').textContent"), '维护计划');
    await enterSearch('[data-search=announcements]', '');
    assert.equal(await evaluate("document.querySelector('.announcement-history').open"), false);
    mainWindow.webContents.send('hub:state', dashboardState);
    await evaluate("document.querySelector('[data-section=providers]').click()");
    await evaluate("document.querySelector('[data-action=togglePending]').click()");
    assert.equal(await evaluate("document.querySelectorAll('.provider-card').length"), 1);
    assert.equal(await evaluate("document.querySelector('[data-scope=providers]').value"), 'pending');
    await evaluate("document.querySelector('[data-action=togglePending]').click()");
    assert.equal(await evaluate("document.querySelectorAll('.provider-card').length"), 4);
    await evaluate("document.querySelector('[data-action=toggleLayout]').click()");
    assert.equal(await evaluate("document.querySelector('.provider-card').clientWidth >= document.querySelector('.provider-grid').clientWidth - 2"), true);
    await capture('workbench-list.png');
    assert.equal(await evaluate("document.querySelectorAll('.provider-card code').length"), 0);
    await evaluate("document.querySelector('[data-action=toggleLayout]').click()");
    await evaluate("document.querySelector('[data-section=models]').click()");
    assert.equal(await evaluate("document.querySelectorAll('.model-source').length"), 2);
    await enterSearch('[data-search=models]', '  EXAMPLE-MODEL-A  ');
    assert.equal(await evaluate("document.querySelectorAll('.model-source').length"), 1);
    await capture('models.png');
    await evaluate("document.querySelector('[data-section=providers]').click()");
    await enterSearch('[data-search=providers]', '备用测试');
    assert.equal(await evaluate("document.querySelectorAll('.provider-card').length"), 1);
    await evaluate("document.querySelector('[data-action=openResult]').click()");
    // The first account has a matching Key name and the second a matching account name.
    assert.equal(await evaluate("document.querySelectorAll('[data-account-panel]').length"), 2);
    await enterSearch('[data-search=accounts]', '备用测试账号');
    assert.equal(await evaluate("document.querySelectorAll('[data-account-panel]').length"), 1);
    await evaluate("document.querySelector('[data-action=batchCheckIn]').click()");
    assert.deepEqual(await evaluate("Array.from(document.querySelectorAll('[name=batchAccount]:checked'), item => item.value)"), [secondAccount.id]);
    await enterSearch('#batchSearch', '第三个');
    assert.equal(await evaluate("document.querySelector('#batchSelection').textContent.includes('搜索结果外')"), true);
    await evaluate("document.querySelector('[data-action=selectBatch]').click()");
    assert.deepEqual(await evaluate("Array.from(document.querySelectorAll('[name=batchAccount]:checked'), item => item.value)"), [thirdAccount.id]);
    await capture('batch-filtered.png');
    await evaluate("document.querySelector('#editor').close(); document.querySelector('#dashboardNav').click()");
    await settle();
    await enterSearch('[data-search=providers]', 'no-results-123');
    await evaluate("document.querySelector('[data-action=clearFilters]').click()");
    assert.equal(await evaluate("document.querySelectorAll('.provider-card').length"), 4);
    await evaluate(`document.querySelector('[data-action="provider"][data-provider="${p.id}"]').click()`);
    assert.deepEqual(await evaluate("Array.from(document.querySelectorAll('.provider-info code'), node => node.textContent)"), [p.baseURL, p.websiteURL]);
    assert.equal(await evaluate("document.querySelectorAll('.provider-info [data-action=copyAddress], .provider-info [data-action=copyWebsiteAddress]').length"), 2);
    const accountLayoutState = await bridge('getState');
    const wideBalanceState = structuredClone(accountLayoutState);
    const wideBalanceAccount = wideBalanceState.providers.find((provider) => provider.id === p.id).accounts[0];
    wideBalanceAccount.balance = '123456789.4';
    wideBalanceAccount.balanceUnit = 'CNY';
    wideBalanceAccount.name = '较长的账号名称用于检查双列布局';
    mainWindow.webContents.send('hub:state', wideBalanceState);
    for (const [width, columns] of [[980, 1], [1024, 2], [1180, 2], [1500, 2]]) {
      mainWindow.setContentSize(width, 850);
      await settle();
      assert.equal(await evaluate("getComputedStyle(document.querySelector('.account-grid')).gridTemplateColumns.split(' ').length"), columns,
        `account columns at ${width}px`);
      assert.equal(await evaluate("document.querySelector('.account-balance').textContent.includes('123456789 CNY')"), true);
      assert.equal(await evaluate(`(() => {
        const main = document.querySelector('#main');
        return main.scrollWidth <= main.clientWidth && [...document.querySelectorAll('.account > summary')].every(summary => {
          const outer = summary.getBoundingClientRect();
          return [...summary.children].every(child => {
            const bounds = child.getBoundingClientRect();
            return bounds.left >= outer.left && bounds.right <= outer.right + 1 && child.scrollWidth <= child.clientWidth + 1;
          });
        });
      })()`), true, `account contents stay inside cards at ${width}px`);
      await capture(`accounts-${width}.png`);
    }
    mainWindow.webContents.send('hub:state', accountLayoutState);
    await settle();
    await capture('desktop.png');
    mainWindow.setContentSize(860, 740);
    await capture('compact.png');
    const noOuterOverflow = await evaluate('document.documentElement.scrollWidth <= window.innerWidth');
    assert.equal(noOuterOverflow, true);
    await evaluate(`document.querySelector('[data-account-panel="${a.id}"] > summary').click()`);
    await settle();
    assert.equal(await evaluate("document.querySelector('.account[open]').clientWidth >= document.querySelector('.account-grid').clientWidth - 2"), true);
    assert.equal(await evaluate("document.querySelector('#main').scrollWidth <= document.querySelector('#main').clientWidth"), true);
    await capture('expanded-account.png');
    await evaluate("document.querySelector('.account[open] [data-select-all]').click()");
    assert.equal(await evaluate("document.querySelector('.account[open] [data-action=batchProbe]').disabled"), false);
    await enterSearch('.account[open] [data-key-search]', 'no-matching-key');
    assert.equal(await evaluate("document.querySelector('.account[open] [data-action=batchProbe]').disabled"), true);
    await enterSearch('.account[open] [data-key-search]', '');
    assert.equal(await evaluate("document.querySelectorAll('[data-select-key]:checked').length"), 0);
    await evaluate(`document.querySelector('[data-action="addKey"][data-account="${a.id}"]').click()`);
    assert.equal(await evaluate('document.querySelector("#editor").open'), true);
    await evaluate(`document.querySelector('[name="name"]').value='表单测试 Key';document.querySelector('[name="secret"]').value='synthetic-form-key';document.querySelector('#editorForm').requestSubmit()`);
    for (let i = 0; i < 50 && store.data.providers[0].accounts[0].keys.length !== 3; i++) await delay(50);
    assert.equal(store.data.providers[0].accounts[0].keys.length, 3);
    const formKey = store.data.providers[0].accounts[0].keys.find((k) => k.name === '表单测试 Key');
    assert.ok(formKey);
    await bridge('deleteKey', { ...ids, keyID: formKey.id });
    assert.equal(store.secret(formKey.id), undefined);
    await evaluate("document.querySelector('[data-action=batchCheckIn]').click();document.querySelectorAll('[name=batchAccount]').forEach(v=>v.checked=false);document.querySelector('#editorForm').requestSubmit()");
    await settle();
    assert.equal(await evaluate("document.querySelector('#dialogError').innerText.includes('至少选择') && !document.querySelector('#dialogSubmit').disabled"), true);
    await evaluate("document.querySelector('#editor').close()");
    const batchSubmissionStart = submissions;
    // Read the initial state synchronously so slow virtual-display frames cannot skip the first item.
    const batchProgress = await evaluate(`(() => {
      document.querySelector('[data-action=batchCheckIn]').click();
      document.querySelectorAll('[name=batchAccount]').forEach(v => { v.checked = ['${secondAccount.id}','${thirdAccount.id}'].includes(v.value); });
      document.querySelector('#editorForm').requestSubmit();
      return {
        heroVisible: !document.querySelector('#batchProgressHero').hidden,
        title: document.querySelector('#batchProgressTitle').textContent,
        mediaCount: document.querySelectorAll('#batchAnimation video, #batchAnimation img').length,
        letters: document.querySelectorAll('#batchAnimation .checkin-slogan span').length
      };
    })()`);
    assert.equal(batchProgress.heroVisible, true);
    assert.equal(batchProgress.title, '正在签到 1 / 2');
    assert.equal(batchProgress.mediaCount, 0);
    assert.ok(batchProgress.letters > 0);
    await capture('batch-checkin-progress.png');
    for (let i = 0; i < 160; i++) {
      if (await evaluate("document.querySelector('#dialogSubmit').textContent === '已完成'")) break;
      await delay(100);
    }
    assert.equal(await evaluate("document.querySelector('#batchProgressTitle').textContent === '批量签到完成'"), true);
    assert.equal(await evaluate("document.querySelector('#batchProgressCount').textContent === '2 / 2'"), true);
    assert.equal(second.window.isDestroyed(), true);
    assert.equal(third.window.isDestroyed(), true);
    assert.equal(browsers.windows.size, 1);
    const reopened = await browsers.open(p.id, secondAccount.id, false);
    assert.equal((await reopened.window.webContents.session.cookies.get({ url: origin, name: 'second-only' })).length, 1);
    assert.equal((await first.window.webContents.session.cookies.get({ url: origin, name: 'second-only' })).length, 0);
    reopened.window.destroy();
    assert.equal(await evaluate("document.querySelectorAll('.checkin-loading').length"), 0);
    assert.deepEqual(submissionOrder.slice(batchSubmissionStart), ['checkin-second', 'checkin-third'], JSON.stringify({
      portalRequests,
      outcomes: await evaluate(`['${secondAccount.id}','${thirdAccount.id}'].map(id => document.querySelector('[data-batch-status=\"'+id+'\"]').textContent)`)
    }));
    assert.equal(await evaluate(`document.querySelector('[data-batch-status="${secondAccount.id}"]').classList.contains('is-complete') && document.querySelector('[data-batch-status="${thirdAccount.id}"]').classList.contains('is-complete')`), true);
    await evaluate("document.querySelector('#editor').close()");
    const communitySite = store.state().communitySites[0];
    await evaluate("document.querySelector('[data-action=dashboard]').click()");
    await settle();
    assert.deepEqual(await evaluate("Array.from(document.querySelectorAll('.summary-item.balance-metric .balance-total'), node => [node.querySelector('span').textContent, node.querySelector('strong').textContent])"), [['USD', '13']]);
    assert.equal(await evaluate("getComputedStyle(document.querySelector('.summary-strip')).gridTemplateColumns.split(' ').length"), 2);
    assert.equal(await evaluate("getComputedStyle(document.querySelector('.provider-grid')).gridTemplateColumns.split(' ').length"), 1);
    assert.equal(await evaluate("new Set([...document.querySelectorAll('.search-controls > *')].map(node => node.offsetTop)).size"), 1);
    assert.equal(await evaluate("document.querySelector('#main').scrollWidth <= document.querySelector('#main').clientWidth"), true);
    await capture('workbench-compact.png');
    await evaluate("document.querySelector('[data-action=communitySites]').click()");
    await settle();
    assert.equal(await evaluate("document.querySelector('main h1').innerText === '公益站目录'"), true);
    assert.equal(await evaluate("document.querySelectorAll('.community-site').length === 6"), true);
    assert.equal(await evaluate("new Set([...document.querySelectorAll('.community-site')].map(node => node.offsetHeight)).size"), 1);
    assert.equal(await evaluate("document.querySelectorAll('[data-action=openVpnSettings]').length"), 1);
    assert.equal(await evaluate("!document.querySelector('[data-action=addCommunitySite]') && !document.querySelector('[data-action=editCommunitySite]') && !document.querySelector('[data-action=deleteCommunitySite]')"), true);
    assert.equal(await evaluate("!document.querySelector('main').innerText.includes('https://xingchiapi.com/') && !document.querySelector('main').innerText.includes('https://api.xingchiapi.com')"), true);
    assert.equal(await evaluate("!document.querySelector('[data-action=openCommunityInvitation]')"), true);
    await capture('community-directory.png');
    await enterSearch('[data-search=communitySites]', '星驰');
    assert.equal(await evaluate("document.querySelectorAll('[data-action=openVpnSettings]').length"), 0);
    assert.equal(await evaluate("document.querySelectorAll('.community-site').length"), 1);
    await evaluate(`document.querySelector('[data-action="createProviderFromCommunitySite"][data-community-site="${communitySite.id}"]').click()`);
    await settle();
    const communityProvider = store.data.providers.at(-1);
    assert.equal(communityProvider.name, '星驰 API');
    assert.equal(communityProvider.websiteURL, 'https://xingchiapi.com');
    assert.equal(communityProvider.baseURL, 'https://api.xingchiapi.com');
    assert.equal(await evaluate("document.querySelector('main h1').innerText === '星驰 API'"), true);
    assert.equal(await evaluate("document.querySelector('.provider-info').innerText.includes('API 请求地址') && document.querySelector('.provider-info').innerText.includes('服务商官网')"), true);
    assert.equal(await evaluate("!!document.querySelector('.summary-strip .summary-item.balance-metric')"), true);
    await bridge('updateBalanceProbeSettings', { isEnabled: false, intervalHours: 48 });
    await evaluate("document.querySelector('#settingsNav').click()");
    await settle();
    assert.equal(await evaluate("!document.querySelector('#balanceProbeEnabled').checked && document.querySelector('#balanceProbeInterval').value === '48'"), true);
    await capture('settings.png');
    for (const name of ['timeout', 'recovery']) {
      await bridge('saveProvider', { name, websiteURL: origin + '/' + name, baseURL: origin + '/' + name + '/v1' });
      const providerID = store.data.providers.find((provider) => provider.name === name).id;
      await bridge('saveAccount', { providerID, name, checkInSettings: { mode: 'automatic' } });
      const accountID = store.data.providers.find((provider) => provider.id === providerID).accounts[0].id;
      const target = { providerID, accountID };
      const reply = await action('checkIn', target);
      assert.equal(browsers.windows.has(accountID), false);
      if (name === 'timeout') {
        assert.equal(reply.status, 'failed');
        assert.equal(reply.issue, 'networkTimeout');
        assert.match(reply.message, /网络超时/);
        assert.equal(portalRequests.filter((value) => value === 'GET /timeout').length, 2);
        continue;
      }
      assert.equal(recoveryLoads, 2);
      assert.equal(reply.status, 'uncertain');
      assert.equal(recoveryWrites, 1);
      assert.equal((await action('checkIn', target)).status, 'uncertain');
      recoveryConfirmed = true;
      assert.equal((await action('checkIn', target)).status, 'alreadyCompleted');
      assert.equal(recoveryWrites, 1);
      assert.equal(browsers.windows.has(accountID), false);
      assert.equal(store.find(providerID, accountID).account.checkInRecord.issue, undefined);
    }
    // Drive the actual batch button and IPC with synthetic accounts; never contact the live provider.
    await bridge('saveProvider', { name: 'AgentRouter 批量回归', websiteURL: 'https://agentrouter.org', baseURL: 'https://agentrouter.org/v1' });
    const retryProvider = store.data.providers.at(-1);
    const retryAccounts = [];
    for (const name of ['待确认甲', '待确认乙', '今日已完成']) {
      await bridge('saveAccount', { providerID: retryProvider.id, name });
      retryAccounts.push(store.data.providers.at(-1).accounts.at(-1));
    }
    store.transaction((next) => {
      const accounts = next.providers.find((provider) => provider.id === retryProvider.id).accounts;
      const time = (Date.now() - 978307200000) / 1000;
      for (const [index, account] of accounts.entries()) account.checkInRecord = {
        attemptedAt: time, status: index === 2 ? 'succeeded' : 'uncertain', ...(index === 2 ? { completedAt: time } : {})
      };
    });
    mainWindow.webContents.send('hub:state', await bridge('getState'));
    await evaluate("document.querySelector('[data-action=dashboard]').click()");
    await settle();
    await evaluate(`document.querySelector('[data-action="provider"][data-provider="${retryProvider.id}"]').click()`);
    await settle();
    await evaluate("document.querySelector('[data-action=batchCheckIn]').click()");
    assert.equal(await evaluate("document.querySelector('#batchAgentRouterRetry').checked"), true);
    assert.equal(await evaluate("document.querySelector('#batchAgentRouterRetryLabel').textContent.includes('2 个')"), true);
    assert.equal(await evaluate("document.querySelector('#dialogSubmit').textContent"), '签到并重登');
    assert.equal(await evaluate(`document.querySelector('[name="batchAccount"][value="${retryAccounts[2].id}"]').disabled`), true);
    await capture('batch-agentrouter-relogin.png');
    const batchChecks = [];
    const originalCheckIn = browsers.checkIn;
    browsers.checkIn = async (providerID, accountID, verifyOnly) => {
      assert.equal(providerID, retryProvider.id);
      batchChecks.push({ accountID, verifyOnly });
      return { status: 'uncertain' };
    };
    try {
      await evaluate("document.querySelector('#editorForm').requestSubmit()");
      for (let count = 0; count < 100 && batchChecks.length < 2; count++) await delay(50);
      await settle();
      assert.deepEqual(batchChecks, retryAccounts.slice(0, 2).map((account) => ({ accountID: account.id, verifyOnly: false })));
      assert.equal(await evaluate("document.querySelector('#dialogSubmit').textContent"), '已完成');
      await evaluate("document.querySelector('#editor').close()");
      await settle();
      await evaluate("document.querySelector('[data-action=batchCheckIn]').click()");
      await evaluate("document.querySelector('#batchAgentRouterRetry').click()");
      assert.equal(await evaluate("document.querySelector('#dialogSubmit').textContent"), '开始签到');
      await evaluate("document.querySelector('#editorForm').requestSubmit()");
      for (let count = 0; count < 100 && batchChecks.length < 4; count++) await delay(50);
      await settle();
      assert.deepEqual(batchChecks.slice(2), retryAccounts.slice(0, 2).map((account) => ({ accountID: account.id, verifyOnly: true })));
      await evaluate("document.querySelector('#editor').close()");
    } finally { browsers.checkIn = originalCheckIn; }
    console.log('SMOKE_RESULT', JSON.stringify({ ipcCRUD: true, rendererIsolation: true, portalIsolation: true, accountCookieIsolation: true,
      originAutofillManualSubmit: true, authenticatedPortalSync: true, readOnlyBalanceProbe: true,
      singleCheckInSubmission: true, checkInText: true, announcementHistory: true, keyForm: true, balanceProbeSettings: true,
      boundedLoadRetry: true, checkInWindowCleanup: true, readOnlyCheckInRecovery: true, explicitAgentRouterBatchRelogin: true,
      compactLayout: true, emptyBatchRecoverable: true, batchSequentialProgress: true, communitySiteDirectory: true, quickProviderCreation: true,
      runtime: process.platform, screenshotDirectory: directory }));
  } finally { server.closeAllConnections(); await new Promise((resolve) => server.close(resolve)); }
};
