const assert = require('node:assert/strict');
const { test } = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const source = fs.readFileSync(
    path.join(__dirname, '../../Sources/APIAccountHub/Resources/AgentRouterGitHubLogin.js'),
    'utf8'
);
const nativeSource = fs.readFileSync(
    path.join(__dirname, '../../Sources/APIAccountHub/Infrastructure/PortalCheckInService.swift'), 'utf8'
);

test('macOS receives plain GitHub handler statuses across the JavaScript bridge', () => {
    const expression = nativeSource.match(/let source = "(return [^"\n]*__iApiAgentRouterGitHub\.handleGitHubPage[^"\n]*)"/);
    assert.ok(expression, 'the native GitHub handler bridge must be present');
    const invoke = vm.compileFunction(expression[1], ['window', 'username', 'password', 'totpCode']);
    for (const status of ['submitted', 'waiting', 'needsCredentials', 'needsVerification', 'loginFailed', 'wrongOrigin']) {
        const window = { __iApiAgentRouterGitHub: { handleGitHubPage: () => status } };
        assert.equal(invoke(window, '', '', ''), status);
    }
});

function install(origin, elements = {}, overrides = {}) {
    const values = new Map([['user', '{"id":1}']]);
    const location = {
        origin,
        pathname: overrides.pathname || '/login',
        assign(pathname) { this.pathname = pathname; }
    };
    const document = {
        body: { innerText: '' },
        querySelectorAll(selector) { return elements[selector] || []; }
    };
    const window = { localStorage: {
        removeItem(key) { values.delete(key); },
        setItem(key, value) { values.set(key, value); },
        getItem(key) { return values.get(key) || null; }
    } };
    const context = {
        window,
        localStorage: window.localStorage,
        location,
        document,
        HTMLInputElement: overrides.HTMLInputElement || class HTMLInputElement {},
        Event: class Event { constructor(type) { this.type = type; } },
        fetch: overrides.fetch || (async () => ({ ok: true, json: async () => ({ success: true }) })),
        getComputedStyle: () => ({ visibility: 'visible', display: 'block' })
    };
    vm.runInNewContext(source, context);
    context.installAgentRouterGitHubLogin('https://agentrouter.org');
    return { api: window.__iApiAgentRouterGitHub, location, values };
}

function visibleElement(properties = {}) {
    return {
        disabled: false,
        getClientRects: () => [{}],
        getAttribute: () => null,
        dispatchEvent() {},
        ...properties
    };
}

test('AgentRouter logout clears browser identity and routes to its login page', async () => {
    const { api, location, values } = install('https://agentrouter.org');
    location.pathname = '/console';
    assert.equal(await api.logoutAndOpenLogin(), 'loggedOut');
    assert.equal(location.pathname, '/console');
    assert.equal(values.has('user'), false);
    assert.equal(values.get('oauth_mode'), 'login');
});

test('AgentRouter login does not continue when logout reports failure', async () => {
    const { api, values } = install('https://agentrouter.org', {}, {
        fetch: async () => ({ ok: true, json: async () => ({ success: false }) })
    });

    assert.equal(await api.logoutAndOpenLogin(), 'logoutFailed');
    assert.equal(values.has('user'), true);
});

test('GitHub credentials are filled and submitted only on github.com', () => {
    const form = { dataset: {}, querySelectorAll: () => [submit] };
    let submitted = 0;
    const login = visibleElement({ closest: () => form });
    const password = visibleElement({ closest: () => form });
    const submit = visibleElement({
        tagName: 'BUTTON',
        type: 'submit',
        click() { submitted += 1; }
    });
    const Input = class HTMLInputElement {};
    Object.defineProperty(Input.prototype, 'value', {
        set(value) { this._value = value; }
    });
    const elements = {
        'input[name="login"], #login_field': [login],
        'input[name="password"], #password': [password]
    };
    const { api } = install('https://github.com', elements, { HTMLInputElement: Input });

    assert.equal(api.handleGitHubPage('octo', 'fixture-password', ''), 'submitted');
    assert.equal(login._value, 'octo');
    assert.equal(password._value, 'fixture-password');
    assert.equal(submitted, 1);
    assert.equal(api.handleGitHubPage('octo', 'fixture-password', ''), 'waiting');
    assert.equal(submitted, 1);
});

test('GitHub verification is left for the user when no TOTP code is supplied', () => {
    const form = { dataset: {}, querySelectorAll: () => [] };
    const otp = visibleElement({ closest: () => form });
    const { api } = install('https://github.com', {
        'input[name="app_otp"], input[name="otp"], input[autocomplete="one-time-code"]': [otp]
    });

    assert.equal(api.handleGitHubPage('', '', ''), 'needsVerification');
});

test('a partially rendered GitHub login form asks for credentials without throwing', () => {
    const form = { dataset: {} };
    const { api } = install('https://github.com', {
        'input[name="login"], #login_field': [visibleElement({ closest: () => form })]
    });
    assert.equal(api.handleGitHubPage('', '', ''), 'needsCredentials');
});

test('a dated login receipt still confirms credit after the portal replaces cached user data', () => {
    const { api, values } = install('https://agentrouter.org');
    values.set('user', JSON.stringify({ id: 1 }));
    const portal = { agentRouterStatus: () => 'alreadyCompleted' };
    const context = { window: { __iApiCheckIn: portal }, localStorage: { getItem: () => values.get('user') },
        location: { origin: 'https://agentrouter.org' }, getComputedStyle: () => ({}), document: {} };
    vm.runInNewContext(source, context);
    context.installAgentRouterGitHubLogin('https://agentrouter.org');
    assert.equal(context.window.__iApiAgentRouterGitHub.callbackStatus(), 'alreadyCompleted');
    assert.equal(api.callbackStatus(), 'waiting');
});

test('GitHub OAuth consent is submitted only on its explicit authorize page', () => {
    let submitted = 0;
    const authorizeButton = visibleElement({
        innerText: 'Authorize AgentRouter',
        closest: () => ({ dataset: {}, querySelectorAll: () => [] }),
        click() { submitted += 1; }
    });
    const { api } = install('https://github.com', {
        'button[name="authorize"], #js-oauth-authorize-btn': [authorizeButton]
    }, { pathname: '/login/oauth/authorize' });

    assert.equal(api.handleGitHubPage('', '', ''), 'submitted');
    assert.equal(submitted, 1);
});

test('OAuth helper refuses unrelated origins and reports callback status only', () => {
    const result = install('https://github.com.evil.example');
    assert.equal(result.api, undefined);

    const { api, location, values } = install('https://agentrouter.org');
    location.pathname = '/console';
    values.set('user', '{"id":1,"checked_in":true,"access_token":"private"}');
    assert.equal(api.callbackStatus(), 'succeeded');
    values.set('user', '{"id":1,"checked_in":false}');
    assert.equal(api.callbackStatus(), 'creditNotClaimed');
    values.set('user', '{"id":1}');
    assert.equal(api.callbackStatus(), 'waiting');
});
