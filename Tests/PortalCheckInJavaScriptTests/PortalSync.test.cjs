const assert = require('node:assert/strict');
const { test } = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const swift = fs.readFileSync(path.join(__dirname, '../../Sources/APIAccountHub/Infrastructure/PortalSyncService.swift'), 'utf8');

function extractRequestSource(source) {
    const normalized = source.replace(/\r\n/g, '\n');
    return normalized.slice(normalized.indexOf('private static func request('))
        .split('let function = """\n')[1].split('\n        """')[0];
}

const requestSource = extractRequestSource(swift);

async function request(endpoints, fetcher, useSessionHelper = true) {
    const calls = [];
    const window = { location: { origin: 'https://example.test' } };
    const fetch = async (raw, options) => {
        calls.push({ url: new URL(raw), options });
        return fetcher(new URL(raw), options);
    };
    if (useSessionHelper) window.__iApiCheckIn = {
        syncGet: (url, signal) => fetch(url, { method: 'GET', signal, sessionHelper: true })
    };
    const response = await vm.runInNewContext(`(async () => { ${requestSource}\n })()`, {
        endpoints, websiteOrigin: 'https://example.test', window, fetch,
        URL, AbortController, TextDecoder, TextEncoder, Uint8Array, setTimeout, clearTimeout
    });
    return { responses: JSON.parse(response), calls, window };
}

test('Swift 同步脚本提取兼容 Windows CRLF 换行', () => {
    const crlfSource = swift.replace(/\r\n/g, '\n').replace(/\n/g, '\r\n');
    assert.equal(extractRequestSource(crlfSource), requestSource);
});

test('macOS 同步请求脚本通过已有会话助手读取余额与配置', async () => {
    const result = await request({ 'balance.new-api': '/api/user/self', 'status.new-api': '/api/status' },
        async () => Response.json({ success: true, data: { quota: 500000 } }));

    assert.equal(result.responses['balance.new-api'].status, 200);
    assert.equal(JSON.parse(result.responses['balance.new-api'].body).data.quota, 500000);
    assert.equal(result.responses['status.new-api'].status, 200);
    assert.equal(result.calls.every((call) => call.options.sessionHelper === true), true);
    assert.equal(result.window.__apiAccountHubSyncRequest, undefined);
});

test('macOS 会话助手未就绪时使用同源 GET，禁用缓存并拒绝跨源接口', async () => {
    const result = await request({ balance: '/api/user/self', foreign: 'https://other.test/api/user/self' },
        async () => Response.json({ data: { balance: 12.5 } }), false);

    assert.equal(result.responses.balance.status, 200);
    assert.match(result.responses.foreign.error, /同源/);
    assert.equal(result.calls.length, 1);
    assert.equal(result.calls[0].options.method, 'GET');
    assert.equal(result.calls[0].options.credentials, 'include');
    assert.equal(result.calls[0].options.redirect, 'error');
    assert.equal(result.calls[0].options.cache, 'no-store');
});

test('macOS Sub2API 分页也复用会话助手并合并完整列表', async () => {
    const result = await request({ 'keys.sub2api': '/api/v1/keys' }, async (url) => {
        const page = Number(url.searchParams.get('page'));
        return Response.json({ data: { total: 101,
            items: Array.from({ length: page === 1 ? 100 : 1 }, (_, i) => ({ key: `test-${page}-${i}` })) } });
    });

    assert.equal(JSON.parse(result.responses['keys.sub2api'].body).data.items.length, 101);
    assert.deepEqual(result.calls.map((call) => call.url.searchParams.get('page')), ['1', '2']);
    assert.equal(result.calls.every((call) => call.options.sessionHelper === true), true);
});

test('macOS 同步请求保留认证错误并拒绝超过 2 MB 的余额响应', async () => {
    const denied = await request({ balance: '/api/user/self' }, async () => new Response('', { status: 401 }));
    assert.equal(denied.responses.balance.status, 401);
    assert.equal(denied.responses.balance.body, undefined);
    const oversized = await request({ balance: '/api/user/self' }, async () =>
        new Response('x', { headers: { 'Content-Length': '2000001' } }));
    assert.match(oversized.responses.balance.error, /2 MB/);
});
