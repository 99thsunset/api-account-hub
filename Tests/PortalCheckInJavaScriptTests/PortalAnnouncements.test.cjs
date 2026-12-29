'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const source = fs.readFileSync(path.join(__dirname, '../../Sources/APIAccountHub/Resources/PortalAnnouncements.js'), 'utf8');

function response(status, body, contentType = 'application/json') {
  const bytes = new TextEncoder().encode(typeof body === 'string' ? body : JSON.stringify(body));
  let sent = false;
  return { status, ok: status >= 200 && status < 300, headers: { get: (name) => name.toLowerCase() === 'content-type' ? contentType : null },
    body: { getReader: () => ({ read: async () => sent ? { done: true } : (sent = true, { done: false, value: bytes }), releaseLock() {} }) } };
}

function harness(fetcher, { origin = 'https://openminds.one', token = 'portal-session-token' } = {}) {
  const calls = [];
  const context = { URL, AbortController, TextDecoder, Uint8Array, setTimeout, clearTimeout,
    location: { origin, protocol: new URL(origin).protocol },
    localStorage: { getItem: (key) => key === 'auth_token' ? token : null },
    fetch: async (url, options) => { calls.push({ url: new URL(url).pathname, options }); return fetcher(url, options); } };
  vm.runInNewContext(source, context);
  return { calls, fetch: async (websiteURL = origin + '/') => JSON.parse(await context.fetchPortalAnnouncements(origin, websiteURL)) };
}

test('OpenMinds 公告复用网页登录令牌，只读取列表并将 HTML 内容转为纯文本', async () => {
  const fixture = harness(async () => response(200, { data: [
    { id: 7, title: '<b>服务通知</b>', content: '<script>alert(1)</script><p>维护 &amp; 升级</p>', created_at: 1_700_000_000 }
  ] }));
  const result = await fixture.fetch();
  assert.equal(result.status, 'succeeded');
  assert.deepEqual(JSON.parse(JSON.stringify(result.items)), [{
    id: '7', title: '服务通知', content: '维护 & 升级', publishedAt: new Date(1_700_000_000_000).toISOString()
  }]);
  assert.equal(fixture.calls.length, 1);
  assert.equal(fixture.calls[0].url, '/api/v1/announcements');
  assert.equal(fixture.calls[0].options.method, 'GET');
  assert.equal(fixture.calls[0].options.headers.Authorization, 'Bearer portal-session-token');
});

test('公告在缓存截取前按发布时间倒序排列，兼容秒、毫秒、时区和无日期记录', async () => {
  const items = Array.from({ length: 21 }, (_, id) => ({ id, title: '公告', content: '', published_at: null }));
  items[2].published_at = '2026-12-29T09:00:00+08:00';
  items[8].published_at = Date.parse('2026-12-29T02:00:00Z') / 1000;
  items[20].published_at = Date.parse('2026-12-29T03:00:00Z');
  const fixture = harness(async () => response(200, { data: items }));
  const result = await fixture.fetch();
  assert.equal(result.items.length, 20);
  assert.deepEqual(result.items.slice(0, 5).map((item) => item.id), ['20', '8', '2', '0', '1']);
  assert.equal(result.items[0].publishedAt, '2026-12-29T03:00:00.000Z');
});

test('New API 公告接口不可用时回退到同源 /api/notice', async () => {
  const fixture = harness(async (url) => {
    const pathname = new URL(url).pathname;
    if (pathname.endsWith('/api/v1/announcements') || pathname === '/gateway/api/notice') return response(404, 'missing', 'text/plain');
    return response(200, { success: true, data: '<p>站点公告</p>' });
  }, { origin: 'https://example.test' });
  const result = await fixture.fetch('https://example.test/gateway/');
  assert.equal(result.status, 'succeeded');
  assert.deepEqual(JSON.parse(JSON.stringify(result.items)), [{ id: 'notice', title: '站点公告', content: '站点公告', publishedAt: null }]);
  assert.deepEqual(fixture.calls.map((call) => call.url), [
    '/gateway/api/v1/announcements', '/api/v1/announcements', '/gateway/api/notice', '/api/notice'
  ]);
});

test('登录失效会显示需要网页登录，当前源以外不会发请求', async () => {
  const fixture = harness(async (url) => url.endsWith('/api/v1/announcements')
    ? response(401, '{}') : response(404, '{}', 'text/plain'));
  const result = await fixture.fetch();
  assert.equal(result.status, 'needsLogin');
  assert.equal(fixture.calls.every((call) => new URL(call.url, 'https://openminds.one').origin === 'https://openminds.one'), true);
  const wrongOrigin = await fixture.fetch('https://other.test/');
  assert.equal(wrongOrigin.status, 'needsLogin');
  assert.equal(fixture.calls.length, 2);
});

test('HTTP 站点不发起公告请求，避免泄露网页登录 Cookie', async () => {
  const fixture = harness(async () => response(200, []), { origin: 'http://example.test' });
  const result = await fixture.fetch();
  assert.equal(result.status, 'failed');
  assert.match(result.message, /未加密连接/);
  assert.equal(fixture.calls.length, 0);
});

test('公告超过响应大小上限或结构异常时不接受部分内容', async () => {
  const oversized = harness(async () => response(200, 'x'.repeat(512001)));
  const oversizedReply = await oversized.fetch();
  assert.equal(oversizedReply.status, 'failed');
  assert.deepEqual(oversizedReply.items, []);
  assert.match(oversizedReply.message, /512 KB/);
  const malformed = harness(async () => response(200, { data: [{ id: 1, title: '缺少正文' }] }));
  assert.equal((await malformed.fetch()).status, 'failed');
});
