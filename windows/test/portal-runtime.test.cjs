'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const source = fs.readFileSync(path.join(__dirname, '..', 'assets', 'portal-runtime.js'), 'utf8');

function context(fetcher, origin = 'https://example.test') {
  class XHR { open() {} send() {} setRequestHeader() {} }
  const location = { origin, href: `${origin}/console` };
  const window = { fetch: fetcher };
  const sandbox = { window, location, URL, Headers, Response, TextEncoder, TextDecoder, AbortController, XMLHttpRequest: XHR, setTimeout, clearTimeout };
  vm.runInNewContext(`${source}\ninstallPortalSync('https://example.test');`, sandbox);
  return { window, location };
}

test('同步请求仅同源 GET，保持会话 Cookie 并拒绝重定向', async () => {
  const calls = [];
  const { window } = context(async (url, options) => { calls.push({ url, options }); return Response.json({ data: [] }); });
  await window.__iApiWindowsSync.request('/api/v1/keys', false);
  assert.equal(calls[0].options.method, 'GET');
  assert.equal(calls[0].options.credentials, 'include');
  assert.equal(calls[0].options.redirect, 'error');
  await assert.rejects(window.__iApiWindowsSync.request('https://other.test/api', false), /同源/);
  assert.equal(calls.length, 1);
});

test('Sub2API 多页完整合并，后页失败和超过上限均拒绝部分列表', async () => {
  const pages = [];
  const full = context(async (raw) => {
    const page = Number(new URL(raw).searchParams.get('page')); pages.push(page);
    return Response.json({ data: { total: 101, items: Array.from({ length: page === 1 ? 100 : 1 }, (_, i) => ({ key: `synthetic-${page}-${i}` })) } });
  });
  const result = await full.window.__iApiWindowsSync.request('/api/v1/keys', true);
  assert.equal(result.data.items.length, 101);
  assert.deepEqual(pages, [1, 2]);
  const failed = context(async (raw) => Number(new URL(raw).searchParams.get('page')) === 1
    ? Response.json({ data: { total: 101, items: Array.from({ length: 100 }, () => ({})) } }) : new Response('', { status: 500 }));
  await assert.rejects(failed.window.__iApiWindowsSync.request('/api/v1/keys', true), /HTTP 500/);
  const tooMany = context(async () => Response.json({ data: { total: 1001, items: Array.from({ length: 100 }, () => ({})) } }));
  await assert.rejects(tooMany.window.__iApiWindowsSync.request('/api/v1/keys', true), /1000 条/);
});

test('浏览器同步同样限制响应体；跨源页面不会安装同步工具', async () => {
  const oversized = context(async () => new Response('x'.repeat(2000001), { headers: { 'content-length': '2000001' } }));
  await assert.rejects(oversized.window.__iApiWindowsSync.request('/api/user/self', false), /2 MB/);
  const foreign = context(async () => Response.json({}), 'https://other.test');
  assert.equal(foreign.window.__iApiWindowsSync, undefined);
});
