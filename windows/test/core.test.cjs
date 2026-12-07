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

test('备份规范化兼容 Swift 日期与缺省字段，拒绝重复标识和游离凭据', () => {
  const source = fixture();
  source.providers[0].accounts[0].checkInSettings = null;
  source.providers[0].createdAt = '2026-12-07T00:00:00Z';
  const normalized = d.normalizeSnapshot(source);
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

module.exports = { fixture };
