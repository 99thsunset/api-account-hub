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
        addEventListener(event, listener) { if (event === 'load') this.onLoad = listener; }
        respond(status, body, responseType = '') {
            this.status = status;
            this.responseType = responseType;
            this.response = body;
            this.responseText = JSON.stringify(body);
            this.onLoad?.();
        }
    }
    const storage = new Map(Object.entries(elements.localStorage || {}));
    const window = {
        localStorage: {
            getItem: (key) => storage.get(key) ?? null,
            setItem: (key, value) => storage.set(key, value),
            removeItem: (key) => storage.delete(key)
        },
        sessionStorage: { getItem: (key) => elements.sessionStorage?.[key] ?? null },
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
    return { api: window.__iApiCheckIn, calls, location, window, storage, XHR: FakeXHR };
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

const openMindsOrigin = 'https://openminds.one';
const openMindsStatus = (overrides = {}) => ({
    status: 200, body: { enabled: true, claimed_today: false, available: 12.5, balance: 7.5, target_usd: 20, ...overrides }
});

test('OpenMinds uses its independent daily-claim contract, confirms once and returns the actual USD balance', async () => {
    let reads = 0;
    const { api, calls } = harness({
        'GET /claim/api/status': () => ++reads === 1 ? openMindsStatus()
            : openMindsStatus({ claimed_today: true, available: 0, balance: 20 }),
        'POST /claim/api/daily': { status: 200, body: { amount: 12.5 } }
    }, { localStorage: { auth_token: 'synthetic-openminds-session' } }, openMindsOrigin);
    const result = await api.background('/dashboard');
    assert.equal(result.status, 'succeeded');
    assert.equal(result.balanceValue, '20');
    assert.equal(result.balanceUnit, 'USD');
    assert.deepEqual(calls.map(({ path, method }) => `${method} ${path}`), [
        'GET /claim/api/status', 'POST /claim/api/daily', 'GET /claim/api/status'
    ]);
    for (const call of calls) {
        assert.equal(call.headers.authorization, 'Bearer synthetic-openminds-session');
        assert.equal(call.search, '');
        assert.equal(call.credentials, 'include');
        assert.equal(call.redirect, 'error');
    }
    assert.equal(JSON.stringify(result).includes('synthetic-openminds-session'), false);
});

test('OpenMinds accepts its positive claim receipt while status is still stale', async () => {
    const { api, calls } = harness({
        'GET /claim/api/status': openMindsStatus(),
        'POST /claim/api/daily': { status: 200, body: { amount: 12.5 } }
    }, {}, openMindsOrigin);
    const result = await api.background('');
    assert.equal(result.status, 'succeeded');
    assert.equal(calls.filter((call) => call.method === 'POST').length, 1);
    assert.equal(calls.filter((call) => call.method === 'GET').length, 2);
});

test('OpenMinds falls back to captured authorization when browser storage is unavailable', async () => {
    const { api, window, calls } = harness({
        'GET /api/v1/auth/me': { status: 200, body: { code: 0, data: {} } },
        'GET /claim/api/status': openMindsStatus({ claimed_today: true })
    }, {}, openMindsOrigin);
    await window.fetch('/api/v1/auth/me', { headers: { Authorization: 'Bearer synthetic-captured-session' } });
    window.localStorage.getItem = () => { throw new Error('Storage must not be accessed'); };
    const result = await api.background('');
    assert.equal(result.status, 'alreadyCompleted');
    assert.equal(calls.at(-1).headers.authorization, 'Bearer synthetic-captured-session');
    assert.equal(JSON.stringify(result).includes('synthetic-captured-session'), false);
});

test('OpenMinds prefers its current browser token over a captured older authorization header', async () => {
    const { api, window, calls } = harness({
        'GET /api/v1/auth/me': { status: 200, body: { code: 0, data: {} } },
        'GET /claim/api/status': openMindsStatus({ claimed_today: true })
    }, { localStorage: { auth_token: 'synthetic-current-session' } }, openMindsOrigin);
    await window.fetch('/api/v1/auth/me', { headers: { Authorization: 'Bearer synthetic-old-session' } });
    const result = await api.background('');
    assert.equal(result.status, 'alreadyCompleted');
    assert.equal(calls.at(-1).headers.authorization, 'Bearer synthetic-current-session');
    assert.equal(JSON.stringify(result).includes('synthetic-current-session'), false);
});

test('OpenMinds claim page reuses its session token without exposing it in a URL or result', async () => {
    const { api, location, calls } = harness({
        'GET /claim/api/status': openMindsStatus({ claimed_today: true })
    }, { sessionStorage: { gy_tok: 'synthetic-claim-session' } }, openMindsOrigin);
    location.pathname = '/claim/';
    location.href = `${openMindsOrigin}/claim/`;
    const result = await api.page('', true);
    assert.equal(result.status, 'alreadyCompleted');
    assert.equal(calls[0].headers.authorization, 'Bearer synthetic-claim-session');
    assert.equal(calls[0].search, '');
    assert.equal(JSON.stringify(result).includes('synthetic-claim-session'), false);
});

test('OpenMinds disabled, claimed and full-balance states never submit', async () => {
    for (const [overrides, expected] of [
        [{ enabled: false }, 'notEnabled'],
        [{ claimed_today: true }, 'alreadyCompleted'],
        [{ available: 0 }, 'balanceFull'],
        [{ available: '0.009' }, 'balanceFull']
    ]) {
        const { api, calls } = harness({ 'GET /claim/api/status': openMindsStatus(overrides) }, {}, openMindsOrigin);
        assert.equal((await api.background('')).status, expected);
        assert.equal(calls.length, 1);
        assert.equal(calls.some((call) => call.method === 'POST'), false);
    }
});

test('OpenMinds rejects authentication errors, malformed states and non-2xx responses before a claim', async () => {
    for (const [response, expected] of [
        [{ status: 401, body: { error: '请先登录' } }, 'needsLogin'],
        [{ status: 403, body: { error: '请完成人机验证' } }, 'needsVerification'],
        [{ status: 404 }, 'unsupported'],
        [{ ...openMindsStatus(), status: 503 }, 'failed'],
        [openMindsStatus({ error: 'fixture business error' }), 'failed'],
        [openMindsStatus({ enabled: 'true' }), 'failed'],
        [openMindsStatus({ claimed_today: 'false' }), 'failed'],
        [openMindsStatus({ available: null }), 'failed'],
        [openMindsStatus({ available: '' }), 'failed'],
        [openMindsStatus({ available: 'NaN' }), 'failed']
    ]) {
        const { api, calls } = harness({ 'GET /claim/api/status': response }, {}, openMindsOrigin);
        const result = await api.background('');
        assert.equal(result.status, expected);
        assert.notEqual(result.allowPageFallback, true);
        assert.equal(calls.length, 1);
        assert.equal(calls.some((call) => call.method === 'POST'), false);
    }
});

test('OpenMinds does not replay a claim without a positive receipt or confirmed status', async () => {
    for (const submission of [
        { status: 200, body: { amount: 0 } },
        { status: 200, body: { error: 'fixture rejected' } },
        new Error('fixture timeout')
    ]) {
        const { api, calls } = harness({
            'GET /claim/api/status': openMindsStatus(),
            'POST /claim/api/daily': submission
        }, {}, openMindsOrigin);
        const result = await api.background('');
        assert.equal(result.status, 'uncertain');
        assert.notEqual(result.allowPageFallback, true);
        assert.equal(result.balanceValue, undefined);
        assert.equal(calls.filter((call) => call.method === 'POST').length, 1);
        assert.equal(calls.filter((call) => call.method === 'GET').length, 2);
    }
});

test('OpenMinds confirms an interrupted claim using status without a second POST', async () => {
    let reads = 0;
    const { api, calls } = harness({
        'GET /claim/api/status': () => openMindsStatus({ claimed_today: ++reads > 1, balance: '20' }),
        'POST /claim/api/daily': new Error('fixture timeout after submission')
    }, {}, openMindsOrigin);
    const result = await api.background('');
    assert.equal(result.status, 'alreadyCompleted');
    assert.equal(result.balanceValue, '20');
    assert.equal(calls.filter((call) => call.method === 'POST').length, 1);
});

test('OpenMinds requires status confirmation when the claim response has no positive amount', async () => {
    for (const [submission, confirmed] of [
        [{ status: 200, body: {} }, { status: 401, body: { error: '请先登录' } }],
        [{ status: 200, body: { amount: 0 } }, { status: 200, body: {} }],
        [{ status: 200, body: { amount: 0 } }, { ...openMindsStatus({ claimed_today: true }), status: 500 }]
    ]) {
        let reads = 0;
        const { api, calls } = harness({
            'GET /claim/api/status': () => ++reads === 1 ? openMindsStatus() : confirmed,
            'POST /claim/api/daily': submission
        }, {}, openMindsOrigin);
        const result = await api.background('');
        assert.equal(result.status, 'uncertain');
        assert.equal(calls.filter((call) => call.method === 'POST').length, 1);
    }
});

test('OpenMinds never submits while verification is pending, cancelled, or on another origin', async () => {
    const verified = harness({ 'GET /claim/api/status': openMindsStatus() }, { captcha: [control('captcha')] }, openMindsOrigin);
    assert.equal((await verified.api.background('')).status, 'needsVerification');
    assert.equal(verified.calls.some((call) => call.method === 'POST'), false);
    const cancelled = harness({ 'GET /claim/api/status': openMindsStatus() }, {}, openMindsOrigin);
    cancelled.api.cancel();
    assert.equal((await cancelled.api.background('')).status, 'uncertain');
    assert.equal(cancelled.calls.length, 0);
    const changed = harness({}, {}, openMindsOrigin);
    changed.location.origin = 'https://other.example';
    assert.equal((await changed.api.background('')).status, 'needsLogin');
    assert.equal(changed.calls.length, 0);
});

test('OpenMinds-specific tokens and endpoints are never used for an unrelated origin', async () => {
    for (const origin of ['https://portal.example', 'https://openminds.one.other.example', 'http://openminds.one']) {
        const { api, window, calls } = harness({}, {}, origin);
        window.localStorage.getItem = () => { throw new Error('Storage must not be accessed'); };
        assert.equal((await api.background('')).status, 'unsupported');
        assert.equal(calls.some((call) => call.path.startsWith('/claim/')), false);
        assert.equal(calls.some((call) => call.method === 'POST'), false);
    }
});

test('OpenMinds page mode navigates to the official claim page without credentials in the URL', async () => {
    const { api, calls } = harness({}, {}, openMindsOrigin);
    assert.equal((await api.page('', true)).path, `${openMindsOrigin}/claim/`);
    assert.equal((await api.page('', false)).status, 'unsupported');
    assert.equal(calls.length, 0);
});

test('OpenMinds page mode clicks only the daily button and confirms the claim via status', async () => {
    let clicks = 0;
    const button = control('领取', () => { clicks++; });
    button.id = 'b1';
    let reads = 0;
    const { api, location, calls } = harness({
        'GET /claim/api/status': () => openMindsStatus({ claimed_today: clicks > 0 && ++reads > 1, balance: 20 })
    }, { '#b1': [button] }, openMindsOrigin);
    location.pathname = '/claim/';
    assert.equal((await api.page('', true)).status, 'succeeded');
    assert.equal(clicks, 1);
    assert.equal(calls.every((call) => call.path === '/claim/api/status' && call.method === 'GET'), true);
});

test('OpenMinds page mode rejects invitation rewards and cannot infer success from stale notices', async () => {
    let clicks = 0;
    const reward = control('领取邀请奖励', () => { clicks++; });
    reward.id = 'b2';
    const invalid = harness({ 'GET /claim/api/status': openMindsStatus() }, { '#b2': [reward] }, openMindsOrigin);
    invalid.location.pathname = '/claim/';
    assert.equal((await invalid.api.page('#b2', true)).status, 'unsupported');
    assert.equal(clicks, 0);
    const button = control('领取', () => { clicks++; });
    button.id = 'b1';
    const stale = harness({ 'GET /claim/api/status': openMindsStatus() }, { '#b1': [button], notices: [control('已到账 $12.50')] }, openMindsOrigin);
    stale.location.pathname = '/claim/';
    assert.equal((await stale.api.page('', true)).status, 'uncertain');
    assert.equal(clicks, 1);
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
        assert.equal(calls.length, 0, 'login-triggered credit must not probe unrelated check-in APIs');

        const page = harness({}, {}, origin);
        assert.equal((await page.api.page('', true)).status, 'requiresRelogin');
    }
});

test('AgentRouter dated login receipts recover check-in without replaying OAuth or trusting an old cached flag', async () => {
    const origin = 'https://agentrouter.org';
    const receiptKey = '__iApiAgentRouterCheckInReceipt';
    let clicks = 0;
    const { api, window, storage, calls } = harness({
        'GET /api/oauth/github': { status: 200, body: { success: true, data: { id: 42, checked_in: true, access_token: 'synthetic-private-token' } } }
    }, { localStorage: { user: JSON.stringify({ id: 42, checked_in: true }) }, controls: [control('签到', () => clicks++)] }, origin);
    assert.equal((await api.verify('')).status, 'uncertain', 'an undated cached flag cannot confirm today');
    const response = await window.fetch('/api/oauth/github?code=synthetic-code&state=synthetic-state');
    await response.json();
    await new Promise(setImmediate);
    const receipt = JSON.parse(storage.get(receiptKey));
    assert.deepEqual(receipt, { userID: '42', date: new Date().toDateString(), checkedIn: true });
    assert.equal(JSON.stringify(receipt).includes('synthetic-'), false);
    // Portal refreshes may replace user data with a profile lacking the callback flag.
    storage.set('user', JSON.stringify({ id: 42 }));
    assert.equal((await api.verify('')).status, 'alreadyCompleted');
    assert.equal((await api.background('')).status, 'alreadyCompleted');
    assert.equal((await api.page('', true)).status, 'alreadyCompleted');
    assert.equal(clicks, 0);
    assert.equal(calls.filter((call) => call.path === '/api/oauth/github').length, 1);
    assert.ok(calls.every((call) => call.method === 'GET' && ['/api/oauth/github', '/api/user/self'].includes(call.path)));
    storage.set('user', JSON.stringify({ id: 99, checked_in: true }));
    assert.equal((await api.verify('')).status, 'uncertain', 'another website identity cannot reuse the receipt');
    storage.set('user', JSON.stringify({ id: 42 }));
    const yesterday = new Date(Date.now() - 86400000).toDateString();
    storage.set(receiptKey, JSON.stringify({ ...receipt, date: yesterday }));
    assert.equal((await api.verify('')).status, 'uncertain');
    assert.equal((await api.background('')).status, 'requiresRelogin');
});

test('AgentRouter observes Axios login receipts and keeps a confirmed daily grant after a second login', async () => {
    for (const responseType of ['', 'text', 'json']) {
        const { api, storage, XHR } = harness({}, { localStorage: { user: JSON.stringify({ id: 7 }) } }, 'https://ps.air-outer.com');
        const login = (checked_in) => {
            const xhr = new XHR();
            xhr.open('POST', '/api/user/login');
            xhr.send();
            xhr.respond(200, { success: true, data: { id: 7, checked_in } }, responseType);
        };
        login(false);
        assert.equal((await api.verify('')).status, 'uncertain');
        login(true);
        assert.equal((await api.verify('')).status, 'alreadyCompleted');
        login(false);
        assert.equal((await api.verify('')).status, 'alreadyCompleted');
        const reloaded = harness({}, { localStorage: Object.fromEntries(storage) }, 'https://ps.air-outer.com');
        assert.equal((await reloaded.api.verify('')).status, 'alreadyCompleted');
    }
});

test('AgentRouter rejects failed, unrelated and malformed login receipts', async () => {
    for (const [path, method, status, body] of [
        ['/api/oauth/github', 'GET', 500, { success: true, data: { id: 42, checked_in: true } }],
        ['/api/oauth/github', 'GET', 200, { success: false, data: { id: 42, checked_in: true } }],
        ['/api/oauth/github', 'GET', 200, { success: true, message: 'bind', data: { id: 42, checked_in: true } }],
        ['/api/oauth/github', 'GET', 200, { success: true, data: { id: 42, checked_in: 'true' } }],
        ['/api/oauth/github', 'GET', 200, { success: true, data: { checked_in: true } }],
        ['/api/user/self', 'GET', 200, { success: true, data: { id: 42, checked_in: true } }],
        ['/api/oauth/github', 'POST', 200, { success: true, data: { id: 42, checked_in: true } }],
        ['https://other.example/api/oauth/github', 'GET', 200, { success: true, data: { id: 42, checked_in: true } }]
    ]) {
        const route = method + ' ' + new URL(path, 'https://agentrouter.org').pathname;
        const { api, window, storage } = harness({ [route]: { status, body } },
            { localStorage: { user: JSON.stringify({ id: 42 }) } }, 'https://agentrouter.org');
        await (await window.fetch(path, { method })).json();
        await new Promise(setImmediate);
        assert.equal((await api.verify('')).status, 'uncertain', `${method} ${path}`);
        assert.equal(storage.has('__iApiAgentRouterCheckInReceipt'), false);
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
        'GET /api/user/checkin': { status: 401, body: { success: false, message: 'Unauthorized, invalid access token' } },
        'GET /api/v1/redeem/checkin/status': { status: 401, body: { success: false, message: 'Unauthorized, invalid access token' } }
    });
    const result = await api.background('');
    assert.equal(result.status, 'needsLogin');
    assert.equal(result.allowPageFallback, false);
    assert.equal(calls.some((call) => call.method === 'POST'), false);
});

test('Turnstile requires the webpage before any submission', async () => {
    const { api, calls } = harness({
        'GET /api/user/checkin': newAPIStatus(),
        'GET /api/status': { status: 200, body: { success: true, data: { turnstile_check: true } } }
    }, {}, 'https://aiapi.52pojie.xyz');
    const result = await api.background('');
    assert.equal(result.status, 'needsVerification');
    assert.equal(result.allowPageFallback, true);
    assert.equal(calls.some((call) => call.method === 'POST'), false);
});

test('Jarvis has no confirmed daily check-in contract and is not sent speculative writes', async () => {
    const { api, calls } = harness({}, {}, 'https://jarvisai.to');
    const result = await api.background('');
    assert.equal(result.status, 'unsupported');
    assert.equal(calls.some((call) => call.method === 'POST'), false);
    assert.equal(calls.every((call) => call.method === 'GET'), true);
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

test('only transient failures before submission carry a reload hint', async () => {
    const timeout = Object.assign(new Error('fixture'), { name: 'TimeoutError' });
    for (const [route, issue] of [[timeout, 'networkTimeout'], [{ status: 504 }, 'networkTimeout'],
        [new Error('fixture'), 'networkFailure'], [{ status: 503 }, 'networkFailure']]) {
        for (const [origin, routes] of [
            ['https://portal.example', { 'GET /api/user/checkin': route }],
            ['https://portal.example', { 'GET /api/user/checkin': newAPIStatus(), 'GET /api/status': route }],
            [openMindsOrigin, { 'GET /claim/api/status': route }]
        ]) {
            const { api, calls } = harness(routes, {}, origin);
            const reply = await api.background('');
            assert.equal(reply.status, 'failed');
            assert.equal(reply.issue, issue);
            assert.equal(reply.retryableLoad, true);
            assert.notEqual(reply.allowPageFallback, true);
            assert.ok(calls.every((call) => call.method === 'GET'));
        }
        const { api, calls } = harness({ 'GET /api/user/checkin': newAPIStatus(), 'POST /api/user/checkin': route });
        const reply = await api.background('');
        assert.equal(reply.status, 'uncertain');
        assert.equal(reply.issue, issue);
        assert.notEqual(reply.retryableLoad, true);
        assert.notEqual(reply.allowPageFallback, true);
        assert.equal(calls.filter((call) => call.method === 'POST').length, 1);
    }
});

test('verification handles stale and confirmed states across protocols without a write or a button click', async () => {
    const cases = [
        ['https://portal.example', '/console/api/user/checkin', newAPIStatus],
        ['https://portal.example', '/api/v1/user/checkin', (checked) => ({ status: 200, body: { code: 0, data: { enabled: true, claimed_today: checked } } })],
        ['https://portal.example', '/api/v1/redeem/checkin/status', (checked) => ({ status: 200, body: { code: 0, data: { enabled: true, checked_in_today: checked } } })],
        ['https://portal.example', '/api/v1/redeem/checkin', (checked) => ({ status: 200, body: { code: 0, data: { enabled: true, checked_in: checked } } })],
        [openMindsOrigin, '/claim/api/status', (checked) => openMindsStatus({ claimed_today: checked, balance: 20 })]
    ];
    for (const [origin, path, status] of cases) {
        let checked = false;
        let clicks = 0;
        const button = control('签到', () => clicks++);
        const { api, calls } = harness({ ['GET ' + path]: () => status(checked) }, { controls: [button], '#b1': [button] }, origin);
        const pending = await api.verify('/console');
        assert.equal(pending.status, 'uncertain');
        assert.notEqual(pending.allowPageFallback, true);
        checked = true;
        const confirmed = await api.verify('/console');
        assert.equal(confirmed.status, 'alreadyCompleted');
        if (origin === openMindsOrigin) assert.equal(confirmed.balanceValue, '20');
        assert.equal(clicks, 0);
        assert.ok(calls.every((call) => call.method === 'GET'));
    }
});

test('recovery keeps login and network errors pending and refuses OAuth or page fallback', async () => {
    for (const [route, issue] of [[{ status: 401 }, 'needsLogin'], [{ status: 504 }, 'networkTimeout'], [{ status: 404 }, undefined]]) {
        const { api, calls } = harness({ 'GET /api/user/self': route }, {}, 'https://agentrouter.org');
        const result = await api.verify('');
        assert.equal(result.status, 'uncertain');
        assert.equal(result.issue, issue);
        assert.notEqual(result.retryableLoad, true);
        assert.notEqual(result.allowPageFallback, true);
        assert.ok(calls.every((call) => call.method === 'GET' && !call.path.includes('logout')));
    }
    const changed = harness();
    changed.location.origin = 'https://other.example';
    assert.equal((await changed.api.verify('')).issue, 'needsLogin');
    assert.equal(changed.calls.length, 0);
});

test('a login page after a click remains uncertain until the page confirms completion', async () => {
    let clicks = 0;
    const elements = { notices: [control('签到成功')] };
    const button = control('签到', () => { clicks++; elements.login = [control('password')]; });
    elements.controls = [button];
    const { api, calls } = harness({}, elements);
    const result = await api.page('', true);
    assert.equal(result.status, 'uncertain');
    assert.equal(result.issue, 'needsLogin');
    elements.login = [];
    assert.equal((await api.verify('')).status, 'uncertain');
    button.innerText = '今日已签到';
    assert.equal((await api.verify('')).status, 'alreadyCompleted');
    assert.equal(clicks, 1);
    assert.ok(calls.every((call) => call.method === 'GET'));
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
