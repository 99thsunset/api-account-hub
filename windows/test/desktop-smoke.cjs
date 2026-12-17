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
  let phase = 'startup';
  const step = (name) => { phase = name; console.log('SMOKE_STEP', name); };
  const evaluate = async (source) => {
    let timeout;
    try {
      return await Promise.race([mainWindow.webContents.executeJavaScript(source, true),
        new Promise((_resolve, reject) => {
          timeout = setTimeout(() => reject(new Error(`Renderer evaluation timed out during ${phase}`)), 20000);
        })]);
    } finally { clearTimeout(timeout); }
  };
  const bridge = (name, input = {}) => evaluate(`window.hub.invoke(${JSON.stringify(name)},${JSON.stringify(input)})`);
  const settle = async () => {
    await evaluate('new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))');
    await delay(150);
  };
  const capture = async (name) => {
    await settle();
    let timeout;
    try {
      const image = await Promise.race([mainWindow.webContents.capturePage(),
        new Promise((_resolve, reject) => {
          timeout = setTimeout(() => reject(new Error(`Screenshot ${name} timed out during ${phase}`)), 10000);
        })]);
      fs.writeFileSync(path.join(directory, name), image.toPNG());
    } finally { clearTimeout(timeout); }
  };
  for (let i = 0; i < 50; i++) {
    if (await evaluate("document.querySelector('#main [data-action=addProvider]')")) break;
    await delay(50);
  }
  assert.equal(await evaluate("document.querySelectorAll('#main [data-action=addProvider]').length === 1"), true);
  assert.equal(await evaluate("!document.querySelector('.sidebar [data-action=addProvider]')"), true);
  assert.equal(await evaluate("!!document.querySelector('#main [data-action=communitySites]')"), true);
  assert.equal(await evaluate("!document.querySelector('.sidebar [data-action=communitySites]')"), true);
  assert.deepEqual(await evaluate(`[
    '8493.561124', '4196.3498799', '12.5', '-12.5', '-0.1', '9007199254740993.5', '1.25e2', '未同步'
  ].map(balanceValue)`), ['8494', '4196', '13', '-13', '0', '9007199254740994', '125', '未同步']);
  assert.equal(await evaluate("typeof require === 'undefined'"), true);
  const updateState = await bridge('checkForUpdates');
  assert.equal(updateState.phase, 'current');
  assert.equal(updateState.installed, false);
  step('six-second video playback');
  const currentState = await bridge('getState');
  mainWindow.show();
  await settle();
  mainWindow.webContents.send('hub:state', { ...currentState, busy: { first: '正在签到', second: '正在签到' } });
  await settle();
  assert.equal(await evaluate("!document.querySelector('#eggCheckInLoading').hidden"), true);
  await evaluate("document.querySelector('#eggCheckInLoading video').load()");
  for (let i = 0; i < 100; i++) {
    if (await evaluate("document.querySelector('#eggCheckInLoading video').readyState >= 2")) break;
    await delay(50);
  }
  assert.equal(await evaluate("document.querySelector('#eggCheckInLoading video').error === null"), true);
  assert.equal(await evaluate("Math.abs(document.querySelector('#eggCheckInLoading video').duration - 6) < .05"), true);
  await evaluate("document.querySelector('#eggCheckInLoading video').play()");
  for (let i = 0; i < 100; i++) {
    if (await evaluate("document.querySelector('#eggCheckInLoading video').currentTime > 0")) break;
    await delay(50);
  }
  assert.equal(await evaluate("document.querySelector('#eggCheckInLoading video').currentTime > 0 && !document.querySelector('#eggCheckInLoading video').paused"), true);
  await capture('egg-loading.png');
  mainWindow.webContents.send('hub:state', { ...currentState, busy: { second: '正在签到' } });
  await settle();
  assert.equal(await evaluate("!document.querySelector('#eggCheckInLoading').hidden"), true);
  mainWindow.webContents.send('hub:state', currentState);
  await settle();
  assert.equal(await evaluate("document.querySelector('#eggCheckInLoading').hidden && document.querySelector('#eggCheckInLoading video').paused"), true);
  step('optional and mandatory update rendering');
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
  let authenticatedReads = 0;
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, 'http://127.0.0.1');
    if (url.pathname === '/portal') {
      res.setHeader('Content-Type', 'text/html; charset=utf-8');
      res.end(`<!doctype html><html><body><h1>合成测试门户</h1><form id="login"><input autocomplete="username" name="username"><input type="password" autocomplete="current-password"><button type="submit">登录</button></form><button id="checkin">签到</button><script>
        document.querySelector('#login').addEventListener('submit',event=>{event.preventDefault();window.loginSubmitted=true});
        document.querySelector('#checkin').addEventListener('click',()=>{document.querySelector('#checkin').innerText='今日已签到';fetch('/record-checkin',{method:'POST'})});
        fetch('/api/user/self',{headers:{Authorization:'Bearer synthetic-browser-session'}});
      </script></body></html>`);
      return;
    }
    res.setHeader('Content-Type', 'application/json');
    if (url.pathname === '/record-checkin') { submissions++; res.end('{}'); return; }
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
    step('portal autofill and account isolation');
    await bridge('saveProvider', { name: '合成测试站点', websiteURL: `${origin}/portal`, baseURL: `${origin}/v1` });
    const p = store.data.providers[0];
    await bridge('saveAccount', { providerID: p.id, name: '开发测试账号', loginUsername: 'synthetic-user', loginPassword: 'synthetic-login-password',
      checkInSettings: { mode: 'page', buttonSelector: '#checkin' } });
    const a = store.data.providers[0].accounts[0];
    const ids = { providerID: p.id, accountID: a.id };
    await assert.rejects(browsers.fetchAnnouncements(p.id, a.id), /未加密/);
    const first = await browsers.open(p.id, a.id, false);
    await delay(300);
    await browsers.fill(first, false);
    const autofill = await browsers.evaluate(first, `({ user: document.querySelector('[name=username]').value === 'synthetic-user',
      password: document.querySelector('[type=password]').value === 'synthetic-login-password', submitted: !!window.loginSubmitted,
      nodeExposed: typeof require !== 'undefined', bridgeExposed: typeof window.hub !== 'undefined' })`);
    assert.deepEqual(autofill, { user: true, password: true, submitted: false, nodeExposed: false, bridgeExposed: false });
    await browsers.evaluate(first, "document.querySelector('#login').remove()");
    await first.window.webContents.session.cookies.set({ url: origin, name: 'synthetic-cookie', value: 'first-account-only' });
    await bridge('saveAccount', { providerID: p.id, name: '备用测试账号', loginUsername: 'synthetic-secondary' });
    const secondAccount = store.data.providers[0].accounts[1];
    await bridge('saveAccount', { providerID: p.id, name: '第三个布局测试账号',
      checkInSettings: { mode: 'page', buttonSelector: '#checkin' } });
    const thirdAccount = store.data.providers[0].accounts[2];
    const second = await browsers.open(p.id, secondAccount.id, false);
    const third = await browsers.open(p.id, thirdAccount.id, false);
    await browsers.evaluate(second, "document.querySelector('#login').remove()");
    await browsers.evaluate(third, "document.querySelector('#login').remove()");
    assert.equal((await second.window.webContents.session.cookies.get({ url: origin, name: 'synthetic-cookie' })).length, 0);
    const forbiddenIPC = await first.window.webContents.executeJavaScript("typeof window.hub === 'undefined'");
    assert.equal(forbiddenIPC, true);
    step('authenticated portal sync');
    await action('sync', ids);
    assert.ok(authenticatedReads >= 1);
    assert.equal(store.data.providers[0].accounts[0].keys.length, 2);
    assert.equal(store.data.providers[0].accounts[0].balance, '12.5');
    assert.deepEqual(store.data.providers[0].accounts[0].syncedModels, ['example-model-a', 'example-model-b']);
    const lastSyncedAt = store.data.providers[0].accounts[0].lastSyncedAt;
    step('read-only balance probe');
    const balanceProbe = await action('probeBalance', ids);
    assert.equal(balanceProbe.balance.value, '12.5');
    assert.equal(store.data.providers[0].accounts[0].balanceProbeRecord.status, 'succeeded');
    assert.equal(store.data.providers[0].accounts[0].lastSyncedAt, lastSyncedAt);
    step('single check-in submission');
    const checkIn = await action('checkIn', ids);
    assert.equal(checkIn.status, 'succeeded');
    const repeated = await action('checkIn', ids);
    assert.equal(repeated.status, 'alreadyCompleted');
    assert.equal(submissions, 1);

    step('workbench and announcement rendering');
    for (let index = 1; index <= 3; index++) {
      await bridge('saveProvider', {
        name: `布局测试站点 ${index}`,
        websiteURL: `https://portal-${index}.example.test`,
        baseURL: `https://api-${index}.example.test/v1`
      });
    }
    mainWindow.setContentSize(1280, 850);
    await evaluate("document.querySelector('[data-action=dashboard]').click()");
    await settle();
    assert.equal(await evaluate('window.innerWidth'), 1280);
    assert.equal(await evaluate("document.querySelectorAll('.provider-card').length === 4"), true);
    assert.equal(await evaluate("getComputedStyle(document.querySelector('.provider-grid')).gridTemplateColumns.split(' ').length === 4"), true);
    assert.equal(await evaluate("document.querySelectorAll('.summary-item').length === 5 && getComputedStyle(document.querySelector('.summary-strip')).gridTemplateRows.split(' ').length === 1"), true);
    assert.equal(await evaluate("Math.abs(document.querySelector('.page-header .actions').getBoundingClientRect().right - document.querySelector('.summary-strip').getBoundingClientRect().right) < 1"), true);
    assert.equal(await evaluate("!!document.querySelector('#main [data-action=probeAllBalances]') && !document.querySelector('.sidebar [data-action=communitySites]')"), true);
    assert.equal(await evaluate("document.querySelector('.provider-card').innerText.includes('API') && document.querySelector('.provider-card').innerText.includes('官网')"), true);
    const announcementState = await bridge('getState');
    mainWindow.webContents.send('hub:state', { ...announcementState, announcementFeeds: [{
      providerID: p.id, websiteURL: p.websiteURL, accountID: a.id, status: 'succeeded', message: '',
      fetchedAt: new Date().toISOString(), items: [{ id: 'synthetic-1', title: '<b>公告标题</b>',
        content: '<img src=x onerror=alert(1)>仅作为文字显示', publishedAt: null }]
    }] });
    await settle();
    assert.equal(await evaluate("document.querySelector('.announcement-item summary').innerText.includes('<b>公告标题</b>') && !document.querySelector('.announcement-item img')"), true);
    await capture('announcements.png');
    mainWindow.webContents.send('hub:state', announcementState);
    await settle();
    await capture('workbench.png');
    step('batch balance probes');
    await evaluate("document.querySelector('#main [data-action=probeAllBalances]').click()");
    for (let i = 0; i < 200; i++) {
      if (await evaluate("document.querySelector('#toast').innerText.includes('余额探测完成')")) break;
      await delay(100);
    }
    assert.equal(await evaluate("document.querySelector('#toast').innerText.includes('余额探测完成：3 个成功，0 个失败')"), true);
    step('provider layout and key form');
    await evaluate(`document.querySelector('[data-action="provider"][data-provider="${p.id}"]').click()`);
    await settle();
    assert.equal(await evaluate("!!document.querySelector('.provider-banner .provider-info') && document.querySelector('.provider-banner').getBoundingClientRect().bottom <= document.querySelector('.provider-stats').getBoundingClientRect().top"), true);
    assert.equal(await evaluate("getComputedStyle(document.querySelector('.provider-info')).gridTemplateColumns.split(' ').length === 2"), true);
    await evaluate("document.querySelector('.provider-login-menu > summary').click()");
    assert.equal(await evaluate("document.querySelectorAll('.provider-login-menu [data-action=openPortal]').length === 3"), true);
    await evaluate(`document.querySelector('.provider-login-menu [data-account="${a.id}"]').click()`);
    await delay(150);
    assert.equal(browsers.windows.get(a.id)?.window.isVisible(), true);
    await evaluate("document.querySelector('.provider-login-menu').open = false");
    await capture('desktop.png');
    mainWindow.setContentSize(860, 740);
    await capture('compact.png');
    const noOuterOverflow = await evaluate('document.documentElement.scrollWidth <= window.innerWidth');
    assert.equal(noOuterOverflow, true);
    await evaluate(`document.querySelector('[data-account-panel="${a.id}"] > summary').click()`);
    await settle();
    assert.equal(await evaluate("getComputedStyle(document.querySelector('.account-grid')).gridTemplateColumns.split(' ').length === 3"), true);
    assert.equal(await evaluate("document.querySelector('.account-meta').innerText.includes('13 USD')"), true);
    assert.equal(store.data.providers[0].accounts[0].balance, '12.5');
    await evaluate(`document.querySelector('[data-action="addKey"][data-account="${a.id}"]').click()`);
    assert.equal(await evaluate('document.querySelector("#editor").open'), true);
    await evaluate(`document.querySelector('[name="name"]').value='表单测试 Key';document.querySelector('[name="secret"]').value='synthetic-form-key';document.querySelector('#editorForm').requestSubmit()`);
    for (let i = 0; i < 50 && store.data.providers[0].accounts[0].keys.length !== 3; i++) await delay(50);
    assert.equal(store.data.providers[0].accounts[0].keys.length, 3);
    const formKey = store.data.providers[0].accounts[0].keys.find((k) => k.name === '表单测试 Key');
    assert.ok(formKey);
    await bridge('deleteKey', { ...ids, keyID: formKey.id });
    assert.equal(store.secret(formKey.id), undefined);
    step('batch check-in validation');
    await evaluate("document.querySelector('[data-action=batchCheckIn]').click();document.querySelectorAll('[name=batchAccount]').forEach(v=>v.checked=false);document.querySelector('#editorForm').requestSubmit()");
    await settle();
    assert.equal(await evaluate("document.querySelector('#dialogError').innerText.includes('至少选择') && !document.querySelector('#dialogSubmit').disabled"), true);
    await evaluate("document.querySelector('#editor').close()");
    step('batch queue animation and sequential records');
    const chooseBatchScript = "document.querySelector('[data-action=batchCheckIn]').click();"
      + "const chosen=new Set(['" + secondAccount.id + "','" + thirdAccount.id + "']);"
      + "document.querySelectorAll('[name=batchAccount]').forEach(v=>v.checked=chosen.has(v.value));"
      + "document.querySelector('#editorForm').requestSubmit()";
    await evaluate(chooseBatchScript);
    await settle();
    assert.equal(await evaluate("!document.querySelector('#batchProgressHero').hidden"), true);
    assert.equal(await evaluate("document.querySelector('#batchAnimation video').getAttribute('src').endsWith('/assets/api-queue-checkin.mp4')"), true);
    assert.equal(await evaluate("document.querySelector('#batchProgressTitle').innerText === '正在签到 1 / 2'"), true);
    assert.equal(await evaluate("document.querySelector('#batchProgressAccount').innerText.includes('备用测试账号')"), true);
    assert.equal(await evaluate("document.querySelectorAll('#batchAnimation video').length === 1 && document.querySelectorAll('.batch-queue-animation').length === 1"), true);
    assert.equal(await evaluate("[...document.querySelectorAll('.batch-item')].filter(v=>!v.hidden).length === 1"), true);
    await evaluate("document.querySelector('#batchAnimation video').load()");
    for (let i = 0; i < 100; i++) {
      if (await evaluate("document.querySelector('#batchAnimation video').readyState >= 2")) break;
      await delay(50);
    }
    assert.equal(await evaluate("document.querySelector('#batchAnimation video').error === null && Math.abs(document.querySelector('#batchAnimation video').duration - 30) < .05"), true);
    await capture('batch-checkin-progress.png');
    let sawSecondAccount = false;
    for (let i = 0; i < 160; i++) {
      const progress = await evaluate(`({ title: document.querySelector('#batchProgressTitle').textContent,
        visibleRows: [...document.querySelectorAll('.batch-item')].filter(v => !v.hidden).length,
        firstStatus: document.querySelector('[data-batch-status=\"${secondAccount.id}\"]').className,
        secondStatus: document.querySelector('[data-batch-status=\"${thirdAccount.id}\"]').className })`);
      if (progress.title === '正在签到 2 / 2') {
        assert.equal(progress.visibleRows, 2);
        assert.match(progress.firstStatus, /is-complete/);
        assert.match(progress.secondStatus, /is-running/);
        sawSecondAccount = true;
        break;
      }
      if (progress.title === '批量签到完成') break;
      await delay(50);
    }
    assert.equal(sawSecondAccount, true);
    for (let i = 0; i < 160; i++) {
      if (await evaluate("document.querySelector('#dialogSubmit').textContent === '已完成'")) break;
      await delay(100);
    }
    assert.equal(await evaluate("document.querySelector('#batchProgressTitle').textContent === '批量签到完成'"), true);
    assert.equal(await evaluate("document.querySelector('#batchProgressCount').textContent === '2 / 2'"), true);
    assert.equal(await evaluate("document.querySelectorAll('.batch-item:not([hidden])').length === 2 && document.querySelectorAll('.batch-status.is-complete').length === 2"), true);
    assert.equal(submissions, 3);
    await evaluate("document.querySelector('#editor').close()");
    const communitySite = store.state().communitySites[0];
    await evaluate("document.querySelector('[data-action=dashboard]').click()");
    await settle();
    assert.equal(await evaluate("document.querySelectorAll('.summary-item').length === 5 && getComputedStyle(document.querySelector('.summary-strip')).gridTemplateRows.split(' ').length === 1"), true);
    assert.equal(await evaluate("Math.abs(document.querySelector('.page-header .actions').getBoundingClientRect().right - document.querySelector('.summary-strip').getBoundingClientRect().right) < 1"), true);
    assert.equal(await evaluate("getComputedStyle(document.querySelector('.provider-grid')).gridTemplateColumns.split(' ').length === 2 && document.querySelector('.provider-card h3').getBoundingClientRect().width > 40"), true);
    await capture('workbench-compact.png');
    mainWindow.setContentSize(1280, 850);
    await settle();
    step('community directory and VPN guidance');
    await evaluate("document.querySelector('[data-action=communitySites]').click()");
    await settle();
    assert.equal(await evaluate("document.querySelector('main h1').innerText === '公益站目录'"), true);
    assert.equal(await evaluate("document.querySelectorAll('.community-site').length === 4"), true);
    assert.equal(await evaluate("getComputedStyle(document.querySelector('.community-sites')).gridTemplateColumns.split(' ').length === 2"), true);
    assert.equal(await evaluate("getComputedStyle(document.querySelector('.community-site')).paddingTop === '13px'"), true);
    assert.equal(await evaluate("document.querySelector('.community-site').getBoundingClientRect().height < 155"), true);
    assert.equal(await evaluate("!document.querySelector('[data-action=addCommunitySite]') && !document.querySelector('[data-action=editCommunitySite]') && !document.querySelector('[data-action=deleteCommunitySite]')"), true);
    assert.equal(await evaluate("!document.querySelector('main').innerText.includes('https://xingchiapi.com/') && !document.querySelector('main').innerText.includes('https://api.xingchiapi.com')"), true);
    assert.equal(await evaluate("!document.querySelector('[data-action=openCommunityInvitation]')"), true);
    assert.equal(await evaluate("document.querySelectorAll('[data-action=openVpnSettings]').length === 1 && document.querySelector('.community-site-network-help').innerText.includes('第三方 VPN')"), true);
    await capture('community-directory.png');
    mainWindow.setContentSize(860, 740);
    await settle();
    assert.equal(await evaluate("getComputedStyle(document.querySelector('.community-sites')).gridTemplateColumns.split(' ').length === 1 && document.documentElement.scrollWidth <= window.innerWidth"), true);
    await capture('community-directory-compact.png');
    await evaluate(`document.querySelector('[data-action="createProviderFromCommunitySite"][data-community-site="${communitySite.id}"]').click()`);
    await settle();
    const communityProvider = store.data.providers.at(-1);
    assert.equal(communityProvider.name, '星驰 API');
    assert.equal(communityProvider.websiteURL, 'https://xingchiapi.com');
    assert.equal(communityProvider.baseURL, 'https://api.xingchiapi.com');
    assert.equal(await evaluate("document.querySelector('main h1').innerText === '星驰 API'"), true);
    assert.equal(await evaluate("document.querySelector('.provider-info').innerText.includes('API 请求地址') && document.querySelector('.provider-info').innerText.includes('服务商官网')"), true);
    assert.equal(await evaluate("!!document.querySelector('.provider-stats .summary-item.balance-metric')"), true);
    await bridge('updateBalanceProbeSettings', { isEnabled: false, intervalHours: 48 });
    await evaluate("document.querySelector('#settingsNav').click()");
    await settle();
    assert.equal(await evaluate("!document.querySelector('#balanceProbeEnabled').checked && document.querySelector('#balanceProbeInterval').value === '48'"), true);
    await capture('settings.png');
    console.log('SMOKE_RESULT', JSON.stringify({ ipcCRUD: true, rendererIsolation: true, portalIsolation: true, accountCookieIsolation: true,
      originAutofillManualSubmit: true, authenticatedPortalSync: true, readOnlyBalanceProbe: true,
      singleCheckInSubmission: true, keyForm: true, balanceProbeSettings: true,
      compactLayout: true, emptyBatchRecoverable: true, batchSequentialProgress: true, communitySiteDirectory: true, quickProviderCreation: true,
      sixSecondVideoPlayback: true, concurrentCheckInLoading: true, safeAnnouncementRendering: true, vpnGuidance: true,
      runtime: process.platform, screenshotDirectory: directory }));
  } finally { server.closeAllConnections(); await new Promise((resolve) => server.close(resolve)); }
};
