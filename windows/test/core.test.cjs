'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { createCipheriv, createDecipheriv, randomBytes } = require('node:crypto');
const d = require('../lib/domain.cjs');
const { Store } = require('../lib/store.cjs');
const backup = require('../lib/backup.cjs');
const { code } = require('../lib/totp.cjs');
const parser = require('../lib/portal-parser.cjs');
const { CATALOG_URL, CommunityCatalogLoader, parseSites } = require('../lib/community-catalog.cjs');

function fixture() {
  const providerID = d.uuid();
  const accountID = d.uuid();
  const keyID = d.uuid();
  return { version: 1, createdAt: d.now(), providers: [{ id: providerID, name: '测试站点', baseURL: 'https://api.example.test/v1',
    websiteURL: 'https://example.test', accounts: [{ id: accountID, name: '测试账号', keys: [{ id: keyID, name: '测试 Key' }] }] }],
  credentials: [{ account: keyID, value: 'synthetic-test-key' }] };
}

function vault() {
  const key = randomBytes(32);
  return {
    encrypt: (input) => {
      const nonce = randomBytes(12);
      const cipher = createCipheriv('aes-256-gcm', key, nonce);
      return Buffer.concat([nonce, cipher.update(input), cipher.final(), cipher.getAuthTag()]);
    },
    decrypt: (input) => {
      const cipher = createDecipheriv('aes-256-gcm', key, input.subarray(0, 12));
      cipher.setAuthTag(input.subarray(-16));
      return Buffer.concat([cipher.update(input.subarray(12, -16)), cipher.final()]).toString();
    }
  };
}

test('URL 校验保留路径前缀，并拒绝凭据、查询参数和非 HTTP 协议', () => {
  assert.equal(d.address('https://example.test/prefix/v1/'), 'https://example.test/prefix/v1');
  for (const value of ['file:///tmp/test', 'javascript:alert(1)', 'https://u:p@example.test', 'https://example.test?key=test', 'https://example.test#test']) {
    assert.throws(() => d.address(value));
  }
  for (const value of ['//evil.test/api', '/\\evil.test', 'https://evil.test', '/api#test', ' /api']) assert.throws(() => d.endpoint(value));
});

test('余额汇总按币种分组并精确累加', () => {
  const accounts = [
    { balance: '0.1', balanceUnit: 'usd' },
    { balance: '0.2', balanceUnit: 'USD' },
    { balance: '1.25', balanceUnit: '积分' },
    { balance: '0.05' },
    { balance: 'not a number', balanceUnit: 'USD' }
  ];

  assert.deepEqual(d.balanceTotals(accounts), [
    { unit: null, value: '0.05' },
    { unit: 'USD', value: '0.3' },
    { unit: '积分', value: '1.25' }
  ]);
});

test('汇总包含工作台和各中转站的余额合计', () => {
  const providers = [
    { id: 'provider-a', accounts: [{ balance: '10', balanceUnit: 'USD', keys: [] }, { balance: '20', balanceUnit: 'USD', keys: [] }] },
    { id: 'provider-b', accounts: [{ balance: '3', balanceUnit: 'CNY', keys: [] }] }
  ];

  const summary = d.summary(providers);
  assert.deepEqual(summary.balanceTotals, [
    { unit: 'CNY', value: '3' },
    { unit: 'USD', value: '30' }
  ]);
  assert.deepEqual(summary.providerBalanceTotals, {
    'provider-a': [{ unit: 'USD', value: '30' }],
    'provider-b': [{ unit: 'CNY', value: '3' }]
  });
});

test('公益站目录由软件预置，用户不能添加或删除且仍可快速创建中转站', (t) => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'iapi-community-site-test-'));
  t.after(() => fs.rmSync(directory, { recursive: true, force: true }));
  const store = new Store(directory, vault());
  const sites = store.state().communitySites;
  assert.equal(sites.length, 6);
  const site = sites[0];
  assert.equal(site.invitationURL, 'https://xingchiapi.com/');
  assert.equal(site.apiBaseURL, 'https://api.xingchiapi.com');
  assert.deepEqual(sites.slice(-2).map(({ name, invitationURL, apiBaseURL }) => ({ name, invitationURL, apiBaseURL })), [
    { name: '吾爱破解-aiAPI', invitationURL: 'https://aiapi.52pojie.xyz/sign-up?aff=CYIQ', apiBaseURL: 'https://aiapi.52pojie.xyz/v1' },
    { name: '贾维斯公益站', invitationURL: 'https://jarvisai.to/register?aff=U2PFGCFY7TPZ', apiBaseURL: 'https://jarvisai.to/v1' }
  ]);
  const publicCatalog = JSON.parse(fs.readFileSync(path.join(__dirname, '../../community-sites.json'), 'utf8'));
  for (const { id, name, invitationURL, apiBaseURL } of sites.slice(-2)) {
    assert.deepEqual(publicCatalog.sites.find((entry) => entry.id === id), { id, name, invitationURL, apiBaseURL });
  }
  assert.throws(() => store.mutate('saveCommunitySite', { invitationURL: 'https://user:pass@community.example/join',
    apiBaseURL: 'https://api.community.example/v1' }), /不支持/);
  assert.throws(() => store.mutate('deleteCommunitySite', { communitySiteID: site.id }), /不支持/);

  const created = store.mutate('createProviderFromCommunitySite', { communitySiteID: site.id });
  assert.equal(created.providers[0].name, '星驰 API');
  assert.equal(created.providers[0].websiteURL, 'https://xingchiapi.com');
  assert.equal(created.providers[0].baseURL, site.apiBaseURL);
  assert.deepEqual(created.providers[0].accounts, []);
  assert.deepEqual(new Store(directory, store.vault).state().communitySites, sites);

  assert.equal(store.state().communitySites.length, 6);
  assert.equal(store.state().providers.length, 1);
});

test('自动登录配置按账号保存并对旧资料默认关闭', (t) => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'iapi-auto-login-test-'));
  t.after(() => fs.rmSync(directory, { recursive: true, force: true }));
  const store = new Store(directory, vault());
  const provider = store.mutate('saveProvider', { name: '吾爱破解-aiAPI',
    websiteURL: 'https://aiapi.52pojie.xyz', baseURL: 'https://aiapi.52pojie.xyz/v1' }).providers[0];
  const added = store.mutate('saveAccount', { providerID: provider.id, name: '账号一', loginUsername: 'synthetic-user',
    autoLoginEnabled: true });
  assert.equal(added.providers[0].accounts[0].autoLoginEnabled, true);
  const updated = store.mutate('saveAccount', { providerID: provider.id, accountID: added.providers[0].accounts[0].id,
    name: '账号一', loginUsername: 'synthetic-user', autoLoginEnabled: false });
  assert.equal(updated.providers[0].accounts[0].autoLoginEnabled, false);
  const restored = d.normalizeSnapshot({ version: 1, providers: [{ ...provider, accounts: [{ id: d.uuid(), name: '旧账号', keys: [] }] }], credentials: [] });
  assert.equal(restored.providers[0].accounts[0].autoLoginEnabled, false);
});

test('公益站邀请链接接受查询参数但限定 HTTP 与 HTTPS', () => {
  assert.equal(d.invitationURL('HTTPS://Community.Example/join?code=abc'), 'https://community.example/join?code=abc');
  assert.equal(d.invitationOrigin('https://community.example/join?code=abc'), 'https://community.example');
  for (const value of ['ftp://community.example/join', 'https://user:pass@community.example/join']) {
    assert.throws(() => d.invitationURL(value));
  }
});

test('在线公益站目录校验、缓存有效版本并在下载失败时保留缓存', async (t) => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'iapi-community-catalog-test-'));
  t.after(() => fs.rmSync(directory, { recursive: true, force: true }));
  const cachePath = path.join(directory, 'community-sites-cache.json');
  const document = { version: 1, sites: [{ id: d.uuid(), name: '示例公益站', invitationURL: 'https://community.example/invite',
    apiBaseURL: 'https://api.community.example/v1' }] };
  const loader = new CommunityCatalogLoader({ cachePath, fetcher: async (url, options) => {
    assert.equal(url, CATALOG_URL);
    assert.equal(options.cache, 'no-store');
    return { ok: true, arrayBuffer: async () => Buffer.from(JSON.stringify(document)) };
  } });
  assert.equal(loader.loadCached(), null);

  const refreshed = await loader.refresh();
  assert.equal(refreshed.sites[0].name, '示例公益站');
  assert.equal(refreshed.sites[0].apiBaseURL, 'https://api.community.example/v1');
  // Windows does not expose POSIX permission bits through stat.mode.
  if (process.platform !== 'win32') assert.equal(fs.statSync(cachePath).mode & 0o777, 0o600);
  assert.deepEqual(loader.loadCached().sites, refreshed.sites);

  const failed = new CommunityCatalogLoader({ cachePath, fetcher: async () => { throw new Error('network unavailable'); } });
  await assert.rejects(failed.refresh(), /network unavailable/);
  assert.deepEqual(failed.loadCached().sites, refreshed.sites);

  assert.throws(() => parseSites({ version: 2, sites: document.sites }));
  assert.throws(() => parseSites({ version: 1, sites: [{ ...document.sites[0], apiBaseURL: 'file:///tmp' }] }));
  assert.throws(() => parseSites({ version: 1, sites: [document.sites[0], document.sites[0]] }), /重复标识/);
});

test('备份规范化兼容 Swift 日期与缺省字段，拒绝重复标识和游离凭据', () => {
  const source = fixture();
  source.communitySites = [{ id: d.uuid(), invitationURL: 'https://user.example/invite',
    apiBaseURL: 'https://api.user.example/v1', createdAt: d.now() }];
  source.providers[0].accounts[0].checkInSettings = null;
  source.providers[0].createdAt = '2026-12-07T00:00:00Z';
  const normalized = d.normalizeSnapshot(source);
  assert.deepEqual(normalized.communitySites, d.communitySiteCatalog);
  assert.equal(d.toDate(normalized.providers[0].createdAt).toISOString(), '2026-12-07T00:00:00.000Z');
  assert.equal(normalized.providers[0].accounts[0].checkInSettings.isEnabled, false);
  const repeated = fixture(); repeated.providers.push(repeated.providers[0]);
  assert.throws(() => d.normalizeSnapshot(repeated));
  const foreign = fixture(); foreign.credentials.push({ account: d.uuid(), value: 'synthetic-unreferenced' });
  assert.throws(() => d.normalizeSnapshot(foreign));
});

test('加密备份可往返；错误密码、篡改认证数据和异常迭代次数均被拒绝', async () => {
  const source = d.normalizeSnapshot(fixture());
  const password = 'synthetic-backup-password';
  const archive = await backup.encrypt(source, password);
  assert.ok(!archive.includes(Buffer.from('synthetic-test-key')));
  assert.deepEqual(await backup.decrypt(archive, password), d.normalizeSnapshot(source));
  await assert.rejects(backup.decrypt(archive, 'incorrect-test-password'), /密码不正确/);
  const envelope = JSON.parse(archive);
  const bytes = Buffer.from(envelope.sealedData, 'base64'); bytes[16] ^= 1;
  envelope.sealedData = bytes.toString('base64');
  await assert.rejects(backup.decrypt(Buffer.from(JSON.stringify(envelope)), password), /密码不正确/);
  envelope.iterations = 1;
  await assert.rejects(backup.decrypt(Buffer.from(JSON.stringify(envelope)), password), /格式无效/);
  await assert.rejects(backup.encrypt(source, 'short'), /至少需要/);
});

test('每日领取余额已满状态可持久化，且不记为今日领取完成', () => {
  const source = fixture();
  source.providers[0].accounts[0].checkInRecord = { attemptedAt: d.now(), status: 'balanceFull' };
  const record = d.normalizeSnapshot(source).providers[0].accounts[0].checkInRecord;
  assert.equal(record.status, 'balanceFull');
  assert.equal(d.sameDay(record.completedAt), false);
});

test('仅当天的待确认记录进入只读核验，旧资料和错误类型可往返', () => {
  const today = new Date(2026, 11, 29, 23, 58);
  const tomorrow = new Date(2026, 11, 30, 0, 1);
  const source = fixture();
  const account = source.providers[0].accounts[0];
  for (const status of ['uncertain', 'creditNotClaimed', 'failed', 'needsLogin', 'balanceFull']) {
    account.checkInRecord = { attemptedAt: today.toISOString(), status };
    const record = d.normalizeSnapshot(source).providers[0].accounts[0].checkInRecord;
    assert.equal(d.requiresStatusCheck(record, today), ['uncertain', 'creditNotClaimed'].includes(status));
    assert.equal(d.requiresStatusCheck(record, tomorrow), false);
    assert.equal(record.issue, undefined);
  }
  for (const issue of Object.keys(d.checkInIssues)) {
    account.checkInRecord = { attemptedAt: today.toISOString(), status: 'uncertain', issue };
    const record = d.normalizeSnapshot(source).providers[0].accounts[0].checkInRecord;
    assert.equal(record.issue, issue);
    assert.equal(d.requiresStatusCheck(record, today), true);
  }
  account.checkInRecord.issue = 'unknown';
  assert.throws(() => d.normalizeSnapshot(source), /签到错误类型无效/);
});

test('全局余额探测周期校验并按成功周期、失败重试间隔判断到期', () => {
  const start = new Date('2026-12-13T00:00:00Z');
  const settings = d.balanceProbeSettings({ isEnabled: true, intervalHours: 24 });
  assert.equal(d.balanceProbeDue(settings, null, start), true);
  assert.equal(d.balanceProbeDue(settings, { attemptedAt: d.now(), status: 'succeeded' }, start), false);

  const prior = (start.getTime() - 23 * 60 * 60 * 1000 - 1) / 1000 - 978307200;
  assert.equal(d.balanceProbeDue(settings, { attemptedAt: prior, status: 'succeeded' }, start), false);
  assert.equal(d.balanceProbeDue(settings, { attemptedAt: prior - 3600, status: 'succeeded' }, start), true);

  const failedAt = d.now() - 3599;
  assert.equal(d.balanceProbeDue(settings, { attemptedAt: failedAt, status: 'failed' }, new Date()), false);
  assert.equal(d.balanceProbeDue(settings, { attemptedAt: failedAt - 2, status: 'failed' }, new Date()), true);
  assert.equal(d.balanceProbeDue(d.balanceProbeSettings(), null, start), false);
  assert.throws(() => d.balanceProbeSettings({ intervalHours: 0 }));
  assert.throws(() => d.balanceProbeSettings({ intervalHours: 169 }));
});

test('余额探测设置、最近结果和账号余额在本机资料中持久化', (t) => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'iapi-balance-probe-test-'));
  t.after(() => fs.rmSync(directory, { recursive: true, force: true }));
  const encryption = vault();
  const store = new Store(directory, encryption);
  const source = fixture();
  store.commit(source);
  const provider = store.data.providers[0];
  const account = provider.accounts[0];
  const settings = { isEnabled: true, intervalHours: 48 };

  store.updateBalanceProbeSettings(settings);
  const attemptedAt = d.now();
  store.updateBalanceProbe(provider.id, account.id, { attemptedAt, status: 'succeeded' }, { value: '12.75', unit: 'USD' });
  const restored = new Store(directory, encryption);
  assert.deepEqual(restored.data.balanceProbeSettings, settings);
  assert.equal(restored.data.providers[0].accounts[0].balance, '12.75');
  assert.deepEqual(restored.data.providers[0].accounts[0].balanceProbeRecord, { attemptedAt, status: 'succeeded' });
  assert.equal(restored.data.providers[0].accounts[0].keys.length, 1);
});

test('本地资料加密、查询不返回明文、删除账号会删除关联凭据', (t) => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'iapi-store-test-'));
  t.after(() => fs.rmSync(directory, { recursive: true, force: true }));
  const encryption = vault();
  const store = new Store(directory, encryption);
  store.commit(fixture());
  const p = store.data.providers[0]; const a = p.accounts[0];
  store.mutate('saveAccount', { providerID: p.id, accountID: a.id, name: a.name, loginUsername: 'test-user', loginPassword: 'synthetic-login-password' });
  assert.ok(!fs.readFileSync(store.file, 'utf8').includes('synthetic-test-key'));
  assert.ok(!JSON.stringify(store.state()).includes('synthetic-login-password'));
  assert.equal(store.state().providers[0].accounts[0].hasLoginPassword, true);
  assert.deepEqual(new Store(directory, encryption).data, store.data);
  store.mutate('deleteAccount', { providerID: p.id, accountID: a.id });
  assert.equal(store.data.credentials.length, 0);
  assert.equal(store.data.providers[0].accounts.length, 0);
});

test('写盘失败不改变内存或原始资料，损坏文件不会自动覆盖', (t) => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'iapi-rollback-test-'));
  t.after(() => fs.rmSync(directory, { recursive: true, force: true }));
  const encryption = vault();
  const store = new Store(directory, encryption);
  store.commit(fixture());
  const before = structuredClone(store.data);
  const beforeFile = fs.readFileSync(store.file);
  store.vault = { encrypt: () => { throw new Error('simulated write failure'); } };
  assert.throws(() => store.mutate('deleteProvider', { providerID: before.providers[0].id }));
  assert.deepEqual(store.data, before);
  assert.deepEqual(fs.readFileSync(store.file), beforeFile);
  fs.writeFileSync(store.file, 'invalid test data');
  assert.throws(() => new Store(directory, encryption), /原文件已保留/);
  assert.equal(fs.readFileSync(store.file, 'utf8'), 'invalid test data');
});

test('修改 Key 名称保留原凭据；状态和签到设置有效性被校验', (t) => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'iapi-mutate-test-'));
  t.after(() => fs.rmSync(directory, { recursive: true, force: true }));
  const store = new Store(directory, vault()); store.commit(fixture());
  const p = store.data.providers[0]; const a = p.accounts[0]; const k = a.keys[0];
  store.mutate('saveKey', { providerID: p.id, accountID: a.id, keyID: k.id, name: '已改名', secret: '' });
  assert.equal(store.secret(k.id), 'synthetic-test-key');
  store.mutate('setKeyEnabled', { providerID: p.id, accountID: a.id, keyID: k.id, isEnabled: false });
  assert.equal(store.state().summary.enabledKeyCount, 0);
  assert.throws(() => d.checkInSettings({ hour: 24 }));
  assert.throws(() => d.checkInSettings({ pagePath: '/checkin?submit=true' }));
});

test('TOTP 与 RFC 6238 测试向量一致', () => {
  const secret = 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ';
  assert.equal(code(secret, 59000), '287082');
  assert.equal(code(secret, 1111111109000), '081804');
});

test('解析器拒绝不完整 Key 分页和掩码，不把单 Key 额度当账号余额', () => {
  assert.equal(parser.keys({ data: { total: 2, items: [{ key: 'synthetic-test-key' }] } }), null);
  assert.equal(parser.keys({ data: [{ key: 'sk-***' }] }), null);
  assert.equal(parser.balance({ data: { items: [{ quota: 100 }] } }), null);
  assert.deepEqual(parser.balance({ data: { profile: { balance: 12.5, currency: 'USD' } } }), { value: '12.5', unit: 'USD' });
  assert.deepEqual(parser.models({ data: { groups: [{ models: ['model-a', 'model-b'] }, { models: ['model-b'] }] } }), ['model-a', 'model-b']);
  assert.equal(parser.keys({ success: false, data: [{ key: 'synthetic-test-key' }] }), null);
});

test('AgentRouter 按站点配置将 quota 换算为 USD，金额字段不会重复换算', () => {
  const status = { success: true, data: { quota_per_unit: 500000, display_in_currency: true } };
  const conversion = parser.quotaConversion(status);
  const context = { quotaConversion: conversion };
  assert.deepEqual(parser.parse('balance', { data: { quota: 12375000 } }, {}, false, context), { value: '24.75', unit: 'USD' });
  assert.deepEqual(parser.parse('balance', { data: { quota: 0 } }, {}, false, context), { value: '0', unit: 'USD' });
  assert.deepEqual(parser.parse('balance', { data: { balance: 24.75, currency: 'USD' } }, {}, false, context), { value: '24.75', unit: 'USD' });
  assert.deepEqual(parser.balance({ data: { quota: 12375000 } }), { value: '12375000', unit: '额度' });
  for (const ratio of [0, -1, true, 'NaN', 'Infinity']) {
    assert.equal(parser.quotaConversion({ success: true, data: { quota_per_unit: ratio, display_in_currency: true } }), null);
  }
  assert.equal(parser.quotaConversion({ ...status, success: false }), null);
  assert.equal(parser.quotaConversion({ success: true, data: { quota_per_unit: 500000, display_in_currency: false } }), null);
  assert.deepEqual(parser.parse('balance', { data: { quota: 12375000 } },
    { balancePath: 'data.quota', balanceUnitPath: 'data.currency' }, true, context), { value: '24.75', unit: 'USD' });
});

test('New API 的 token 列表补一次 sk-，自定义 Key 接口保持实际值', () => {
  const body = { success: true, data: [{ name: '官网名称', key: ' test-token\n' }] };
  assert.equal(parser.parse('keys', body, {}, false, { endpoint: '/api/token/?p=1' })[0].secret, 'sk-test-token');
  assert.equal(parser.parse('keys', body, {}, false, { endpoint: '/api/v1/keys' })[0].secret, 'test-token');
  assert.equal(parser.normalizeSecret(' sk-test-token\n', true), 'sk-test-token');
});

test('Jarvis 兼容接口响应可同步 Key、账户余额和模型目录', () => {
  const settings = d.syncSettings();
  const keys = parser.parse('keys', { code: 0, data: [{ name: '主要', key: 'synthetic-portal-key' }] }, settings, false,
    { endpoint: '/api/v1/keys' });
  const balance = parser.parse('balance', { code: 0, data: { balance: 12.5, currency: 'USD' } }, settings, false,
    { endpoint: '/api/v1/user/profile' });
  const models = parser.parse('models', { code: 0, data: { groups: [{ models: [{ id: 'model-one' }] }] } }, settings, false,
    { endpoint: '/api/v1/model-plaza' });

  assert.deepEqual(keys.map(({ name, secret }) => ({ name, secret })), [{ name: '主要', secret: 'synthetic-portal-key' }]);
  assert.deepEqual(balance, { value: '12.5', unit: 'USD' });
  assert.deepEqual(models, ['model-one']);
});

test('同步更新原 Key 并合并前缀重复项，重复同步不添加，账号之间相互独立', (t) => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'iapi-sync-test-'));
  t.after(() => fs.rmSync(directory, { recursive: true, force: true }));
  const store = new Store(directory, vault());
  const data = fixture();
  const p = data.providers[0]; const a = p.accounts[0]; const original = a.keys[0];
  original.isEnabled = false;
  original.availableModels = ['model-a'];
  data.credentials[0].value = ' sk-test-token\n';
  const duplicateID = d.uuid();
  a.keys.push({ id: duplicateID, name: '历史重复', portalSyncStatus: 'synced' });
  data.credentials.push({ account: duplicateID, value: 'test-token' });
  const otherID = d.uuid(); const otherKeyID = d.uuid();
  p.accounts.push({ id: otherID, name: '其他账号', keys: [{ id: otherKeyID, name: '其他 Key' }] });
  data.credentials.push({ account: otherKeyID, value: 'sk-test-token' });
  store.commit(data);
  const other = structuredClone(store.find(p.id, otherID).account);
  const payload = { keys: [
    { name: '官网名称', secret: 'test-token', usesNewAPITokenFormat: true },
    { name: '响应重复', secret: 'sk-test-token', usesNewAPITokenFormat: true }
  ] };

  store.applyPortalSync(p.id, a.id, payload);
  store.applyPortalSync(p.id, a.id, payload);

  const current = store.find(p.id, a.id).account;
  assert.equal(current.keys.length, 1);
  assert.equal(current.keys[0].id, original.id);
  assert.equal(current.keys[0].name, '官网名称');
  assert.equal(current.keys[0].isEnabled, false);
  assert.deepEqual(current.keys[0].availableModels, ['model-a']);
  assert.equal(current.keys[0].portalSyncStatus, 'synced');
  assert.equal(store.secret(original.id), 'sk-test-token');
  assert.equal(store.secret(duplicateID), undefined);
  assert.deepEqual(store.find(p.id, otherID).account, other);
  store.applyPortalSync(p.id, a.id, { keys: [{ name: '官网名称', secret: 'distinct-token' }] });
  assert.equal(store.find(p.id, a.id).account.keys.length, 2);
  assert.equal(store.find(p.id, a.id).account.keys[0].portalSyncStatus, 'missingFromPortal');
});

test('Key 合并、凭据规范化与新增在写盘失败时整体回滚', (t) => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'iapi-sync-rollback-test-'));
  t.after(() => fs.rmSync(directory, { recursive: true, force: true }));
  const encryption = vault();
  const store = new Store(directory, encryption);
  const data = fixture(); const p = data.providers[0]; const a = p.accounts[0];
  data.credentials[0].value = 'test-token';
  const duplicateID = d.uuid();
  a.keys.push({ id: duplicateID, name: '重复项' });
  data.credentials.push({ account: duplicateID, value: 'sk-test-token' });
  store.commit(data);
  const previous = structuredClone(store.data);
  encryption.encrypt = () => { throw new Error('模拟写盘失败'); };

  assert.throws(() => store.applyPortalSync(p.id, a.id, { keys: [
    { name: '更新名称', secret: 'test-token', usesNewAPITokenFormat: true },
    { name: '新增', secret: 'new-token', usesNewAPITokenFormat: true }
  ] }), /模拟写盘失败/);
  assert.deepEqual(store.data, previous);
});

module.exports = { fixture };
