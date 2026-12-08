const assert = require('node:assert/strict');
const { test } = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const source = fs.readFileSync(path.join(__dirname, '../../Sources/APIAccountHub/Resources/PortalCheckIn.js'), 'utf8');

function harness(routes = {}, elements = {}, origin = 'https://portal.example') {
    const calls = [];
    const location = { origin, href: `${origin}/dashboard`, pathname: '/dashboard' };
    const document = {
        querySelectorAll(selector) {
            if (selector.includes('input[type="password"]')) return elements.login || [];
            if (selector.includes('iframe[')) return elements.captcha || [];
            if (selector.includes('turnstile-response')) return [];
            if (selector.includes('[role="status"]')) return elements.notices || [];
            if (selector.startsWith('button,')) return elements.controls || [];
            return elements[selector] || [];
        }
    };
    class FakeXHR {
        open() {}
        setRequestHeader() {}
        send() {}
        addEventListener() {}
    }
    const window = {
        fetch: async (input, init = {}) => {
            const url = new URL(String(input), location.href);
            const method = init.method || 'GET';
            calls.push({ path: url.pathname, search: url.search, method, headers: init.headers,
                credentials: init.credentials, redirect: init.redirect, cache: init.cache });
            const route = routes[`${method} ${url.pathname}`];
            if (route instanceof Error) throw route;
            const response = typeof route === 'function' ? route() : route;
            return new Response(JSON.stringify(response?.body || {}), {
                status: response?.status || 404, headers: { 'Content-Type': 'application/json' }
            });
        }
    };
    const context = {
        window, document, location, URL, Headers, Response, TextEncoder, TextDecoder, Uint8Array, AbortController,
        XMLHttpRequest: FakeXHR, getComputedStyle: () => ({ visibility: 'visible', display: 'block' }),
        setTimeout: (fn, ms) => ms >= 15000 ? setTimeout(fn, ms).unref() : setImmediate(fn),
        clearTimeout
    };
    vm.runInNewContext(source, context);
    context.installPortalCheckIn(location.origin);
    return { api: window.__iApiCheckIn, calls, location, window };
}

function control(text, onClick = () => {}, tag = 'button') {
    return {
        innerText: text, disabled: false, title: '',
        getClientRects: () => [{}], getAttribute: () => null, click: onClick,
        matches: (selector) => selector.split(',').some((value) => value.trim().startsWith(tag))
    };
}

const newAPIStatus = (checked = false, enabled = true) => ({
    status: 200, body: { success: true, data: { enabled, stats: { checked_in_today: checked } } }
});

test('Sync GET reuses session headers in the browser and rejects cross-origin requests', async () => {
    const { api, calls, window, location } = harness({
        'GET /api/user/self': { status: 200, body: { success: true, data: { quota: 500000 } } }
    });
    await window.fetch('/api/user/self', { headers: { 'New-Api-User': 'fixture-user' } });
    const response = await api.syncGet('/api/user/self');
    assert.equal(response.status, 200);
    const request = calls.at(-1);
    assert.equal(request.headers['new-api-user'], 'fixture-user');
    assert.equal(request.method, 'GET');
    assert.equal(request.credentials, 'include');
    assert.equal(request.redirect, 'error');
    assert.equal(request.cache, 'no-store');
    assert.throws(() => api.syncGet('https://other.example/api/user/self'), /同源/);
    location.origin = 'https://github.com';
    assert.throws(() => api.syncGet('/api/user/self'), /同源/);
    assert.equal(calls.length, 2);
});

test('New API checks status before a single POST and refreshes balance', async () => {
    const { api, calls } = harness({
        'GET /api/user/checkin': newAPIStatus(),
        'POST /api/user/checkin': { status: 200, body: { success: true, data: { checkin_date: '2026-12-06', quota_awarded: 500 } } },
        'GET /api/user/self': { status: 200, body: { success: true, data: { quota: 2500 } } }
    });
    const result = await api.background('');
    assert.equal(result.status, 'succeeded');
    assert.equal(result.balanceValue, '2500');
    assert.equal(calls.filter((call) => call.method === 'POST').length, 1);
    assert.equal(calls[0].path, '/api/user/checkin');
});

test('Xingchi uses its Sub2API-branch contract and captured web-session authorization', async () => {
    const { api, calls, window } = harness({
        'GET /api/v1/auth/me': { status: 200, body: { code: 0, data: {} } },
        'GET /api/v1/user/checkin': {
            status: 200,
            body: { code: 0, message: 'success', data: { enabled: true, claimed_today: false, today: '2026-12-06' } }
        },
        'POST /api/v1/user/checkin': {
            status: 200,
            body: { code: 0, message: 'success', data: { amount: 300, status: { enabled: true, claimed_today: true } } }
        }
    });
    await window.fetch('/api/v1/auth/me', { headers: { Authorization: 'Bearer fixture-web-session' } });
    const result = await api.background('');
    assert.equal(result.status, 'succeeded');
    const statusRequest = calls.find((call) => call.path === '/api/v1/user/checkin' && call.method === 'GET');
    const submitRequest = calls.find((call) => call.path === '/api/v1/user/checkin' && call.method === 'POST');
    assert.match(statusRequest.search, /timezone=/);
    assert.equal(submitRequest.headers.authorization, 'Bearer fixture-web-session');
    assert.equal(calls.filter((call) => call.method === 'POST').length, 1);
    assert.equal(calls.some((call) => call.path === '/api/user/self'), false);
    assert.equal(JSON.stringify(result).includes('fixture-web-session'), false);
});

test('Xingchi disabled and already-claimed states are reported without duplicate submissions', async () => {
    const disabled = harness({
        'GET /api/v1/user/checkin': {
            status: 200,
            body: { code: 0, message: 'success', data: { enabled: false, claimed_today: false } }
        }
    });
    assert.equal((await disabled.api.background('')).status, 'notEnabled');
    assert.equal(disabled.calls.some((call) => call.method === 'POST'), false);

    const alreadyClaimed = harness({
        'GET /api/v1/user/checkin': {
            status: 200,
            body: { code: 0, message: 'success', data: { enabled: true, claimed_today: false } }
        },
        'POST /api/v1/user/checkin': {
            status: 409,
            body: { code: 'CONFLICT', message: 'Already claimed', reason: 'CHECKIN_ALREADY_CLAIMED' }
        }
    });
    assert.equal((await alreadyClaimed.api.background('')).status, 'alreadyCompleted');
    assert.equal(alreadyClaimed.calls.filter((call) => call.method === 'POST').length, 1);
});

test('standard Sub2API without a check-in route is reported as unrecognized', async () => {
    const { api, calls } = harness();
    const result = await api.background('');
    assert.equal(result.status, 'unsupported');
    assert.equal(result.allowPageFallback, true);
    assert.equal(calls.some((call) => call.method === 'POST'), false);
});

test('AgentRouter explains that a GitHub re-login triggers daily credit on supported hosts', async () => {
    for (const origin of [
        'https://agentrouter.org',
        'https://portal.agentrouter.org',
        'https://ps.air-outer.com',
        'https://portal.ps.air-outer.com'
    ]) {
        const { api, calls } = harness({}, {}, origin);
        const result = await api.background('');
        assert.equal(result.status, 'requiresRelogin');
        assert.equal(result.allowPageFallback, undefined);
        assert.equal(calls.some((call) => call.method === 'POST'), false);

        const page = harness({}, {}, origin);
        assert.equal((await page.api.page('', true)).status, 'requiresRelogin');
    }
});

test('already completed, disabled and malformed status never submit', async () => {
    for (const [response, expected] of [
        [newAPIStatus(true), 'alreadyCompleted'],
        [newAPIStatus(false, false), 'notEnabled'],
        [{ status: 200, body: { success: true, data: {} } }, 'failed']
    ]) {
        const { api, calls } = harness({ 'GET /api/user/checkin': response });
        assert.equal((await api.background('')).status, expected);
        assert.equal(calls.filter((call) => call.method === 'POST').length, 0);
    }
});

test('authentication errors do not cause a POST', async () => {
    const { api, calls } = harness({
        'GET /api/user/checkin': { status: 401 },
        'GET /api/v1/redeem/checkin/status': { status: 401 }
    });
    assert.equal((await api.background('')).status, 'needsLogin');
    assert.equal(calls.some((call) => call.method === 'POST'), false);
});

test('Turnstile requires the webpage before any submission', async () => {
    const { api, calls } = harness({
        'GET /api/user/checkin': newAPIStatus(),
        'GET /api/status': { status: 200, body: { success: true, data: { turnstile_check: true } } }
    });
    const result = await api.background('');
    assert.equal(result.status, 'needsVerification');
    assert.equal(result.allowPageFallback, true);
    assert.equal(calls.some((call) => call.method === 'POST'), false);
});

test('an uncertain submission is checked with GET and never replayed', async () => {
    const { api, calls } = harness({
        'GET /api/user/checkin': newAPIStatus(),
        'POST /api/user/checkin': new Error('fixture timeout')
    });
    const result = await api.background('');
    assert.equal(result.status, 'uncertain');
    assert.notEqual(result.allowPageFallback, true);
    assert.equal(calls.filter((call) => call.method === 'POST').length, 1);
    assert.equal(calls.filter((call) => call.path === '/api/user/checkin' && call.method === 'GET').length, 2);
});

test('HTTP 200 with a business error is not a successful check-in', async () => {
    const { api } = harness({
        'GET /api/user/checkin': newAPIStatus(),
        'POST /api/user/checkin': { status: 200, body: { success: false, message: 'fixture rejected' } }
    });
    assert.equal((await api.background('')).status, 'uncertain');
});

test('Sub2API Pro uses its own strict status and result fields', async () => {
    const { api, calls } = harness({
        'GET /api/v1/redeem/checkin/status': { status: 200, body: { code: 0, data: { enabled: true, checked_in_today: false } } },
        'POST /api/v1/redeem/checkin': { status: 200, body: { code: 0, data: { new_balance: 12.5, checked_in_at: '2026-12-06T01:00:00Z' } } }
    });
    const result = await api.background('');
    assert.equal(result.status, 'succeeded');
    assert.equal(result.balanceValue, '12.5');
    assert.equal(calls.filter((call) => call.method === 'POST').length, 1);
});

test('APIfuli checks its Sub2API check-in state before and after submitting once', async () => {
    let statusReads = 0;
    const { api, calls } = harness({
        'GET /api/v1/redeem/checkin': () => ({
            status: 200,
            body: {
                code: 0,
                data: { enabled: true, checked_in: ++statusReads > 1, date: '2026-12-07', reward: 10 }
            }
        }),
        'POST /api/v1/redeem/checkin': {
            status: 200,
            body: { code: 0, data: { reward: 10 } }
        }
    });

    const result = await api.background('');
    assert.equal(result.status, 'succeeded');
    assert.equal(statusReads, 2);
    assert.equal(calls.filter((call) => call.method === 'POST').length, 1);
    const statusRequest = calls.find((call) => call.method === 'GET' && call.path === '/api/v1/redeem/checkin');
    assert.match(statusRequest.search, /month=\d{4}-\d{2}/);
    assert.match(statusRequest.search, /page=1/);
    assert.match(statusRequest.search, /page_size=20/);
});

test('APIfuli disabled and completed states do not submit a check-in', async () => {
    const disabled = harness({
        'GET /api/v1/redeem/checkin': {
            status: 200,
            body: { code: 0, data: { enabled: false, checked_in: false } }
        }
    });
    assert.equal((await disabled.api.background('')).status, 'notEnabled');
    assert.equal(disabled.calls.some((call) => call.method === 'POST'), false);

    const completed = harness({
        'GET /api/v1/redeem/checkin': {
            status: 200,
            body: { code: 0, data: { enabled: true, checked_in: true } }
        }
    });
    assert.equal((await completed.api.background('')).status, 'alreadyCompleted');
    assert.equal(completed.calls.some((call) => call.method === 'POST'), false);
});

test('APIfuli does not report success until the submitted check-in appears in status', async () => {
    const { api, calls } = harness({
        'GET /api/v1/redeem/checkin': {
            status: 200,
            body: { code: 0, data: { enabled: true, checked_in: false, reward: 10 } }
        },
        'POST /api/v1/redeem/checkin': {
            status: 200,
            body: { code: 0, data: { reward: 10 } }
        }
    });

    assert.equal((await api.background('')).status, 'uncertain');
    assert.equal(calls.filter((call) => call.method === 'POST').length, 1);
    assert.equal(calls.filter((call) => call.method === 'GET' && call.path === '/api/v1/redeem/checkin').length, 2);
});

test('session headers remain in the page and are reused only on the same origin', async () => {
    const { api, window, calls } = harness({
        'GET /api/v1/auth/me': { status: 200, body: {} },
        'GET /api/user/checkin': newAPIStatus(true)
    });
    await window.fetch('/api/v1/auth/me', { headers: { Authorization: 'fixture-session-token', 'X-Unrelated': 'discard' } });
    const result = await api.background('');
    assert.equal(calls.at(-1).headers.authorization, 'fixture-session-token');
    assert.equal(calls.at(-1).headers['x-unrelated'], undefined);
    assert.equal(JSON.stringify(result).includes('fixture-session-token'), false);
});

test('page mode clicks a single explicit button and verifies the result', async () => {
    let clicks = 0;
    const button = control('立即签到', () => { clicks += 1; button.innerText = '今日已签到'; });
    const { api } = harness({}, { controls: [button] });
    assert.equal((await api.page('', true)).status, 'succeeded');
    assert.equal(clicks, 1);
});

test('page mode rejects ambiguous actions and unrelated buttons', async () => {
    let clicks = 0;
    const { api } = harness({}, { controls: [control('签到', () => clicks++), control('立即签到', () => clicks++)] });
    assert.equal((await api.page('', true)).status, 'unsupported');
    assert.equal(clicks, 0);
    const unrelated = harness({}, { controls: [control('删除账号', () => clicks++)] });
    assert.equal((await unrelated.api.page('', true)).status, 'unsupported');
    assert.equal(clicks, 0);
});

test('a stale success notice cannot confirm a new click', async () => {
    const { api } = harness({}, { controls: [control('签到')], notices: [control('签到成功')] });
    assert.equal((await api.page('', true)).status, 'uncertain');
});

test('cancelled tasks and cross-origin pages cannot submit', async () => {
    let clicks = 0;
    const { api, calls } = harness({ 'GET /api/user/checkin': newAPIStatus() }, { controls: [control('签到', () => clicks++)] });
    api.cancel();
    await api.page('', true);
    await api.background('');
    assert.equal(clicks, 0);
    assert.equal(calls.length, 0);
    const other = harness();
    other.location.origin = 'https://different.example';
    assert.equal((await other.api.background('')).status, 'needsLogin');
    assert.equal(other.calls.length, 0);
});
