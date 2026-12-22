'use strict';

const assert = require('node:assert/strict');
const { test } = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const source = fs.readFileSync(path.join(__dirname, '../../Sources/APIAccountHub/Resources/PortalLogin.js'), 'utf8');

function createPage({ origin = 'https://aiapi.52pojie.xyz', pathname = '/login', consentChecked = true, challenge = false, solved = false, delayedConsent = false, noLoginForm = false } = {}) {
    let submissionCount = 0;
    let timerCount = 0;
    class HTMLInputElement {
        constructor(type, autocomplete, name, value = '') {
            this.type = type;
            this.autocomplete = autocomplete;
            this.name = name;
            this.id = '';
            this.placeholder = '';
            this._value = value;
            this.readOnly = false;
            this.labels = [];
            this.parentElement = { textContent: '' };
            this.checked = consentChecked;
            this.required = false;
            this.events = [];
        }
        get value() { return this._value; }
        set value(value) { this._value = value; }
        get disabled() { return delayedConsent && !consent.checked; }
        getClientRects() { return [{}]; }
        getAttribute(name) { return name === 'aria-label' || name === 'aria-checked' ? null : null; }
        closest() { return form; }
        dispatchEvent(event) { this.events.push(event.type); }
    }
    const username = new HTMLInputElement('email', 'username', 'email');
    const password = new HTMLInputElement('password', 'current-password', 'password');
    const consent = new HTMLInputElement('checkbox', '', 'terms');
    consent.id = 'terms';
    consent.parentElement.textContent = 'I agree to the terms';
    const inputs = noLoginForm ? [] : [username, password, consent];
    const loginButton = {
        innerText: '登录', value: '', disabled: false, readOnly: false,
        getClientRects: () => [{}], getAttribute: () => null,
        click: () => { submissionCount++; }
    };
    const form = {
        querySelectorAll(selector) {
            if (selector === 'input') return inputs;
            if (selector.includes('checkbox')) return [consent];
            if (selector === 'button, input[type="submit"]') return [loginButton];
            return [];
        }
    };
    const location = { origin, pathname };
    const document = { querySelectorAll: (selector) => selector === 'input' ? inputs
        : selector.includes('iframe[') || selector.startsWith('.cf-turnstile') ? challenge ? [{ getClientRects: () => [{}] }] : []
            : selector.startsWith('[name="cf-turnstile-response"]') ? solved ? [{ value: 'synthetic-solved-token' }] : []
                : [] };
    const window = {};
    const context = {
        location, document, window, HTMLInputElement, Event: class { constructor(type) { this.type = type; } },
        getComputedStyle: () => ({ display: 'block', visibility: 'visible' }),
        setTimeout: (callback) => {
            timerCount++;
            setImmediate(() => {
                if (delayedConsent && timerCount === 1) consent.checked = true;
                callback();
            });
            return timerCount;
        }
    };
    vm.runInNewContext(source, context);
    return { context, username, password, consent, submissionCount: () => submissionCount, timerCount: () => timerCount };
}

async function fill(page, autoSubmit = false, origin = page.context.location.origin) {
    return vm.runInNewContext(
        `fillPortalCredentials(${JSON.stringify(origin)}, 'synthetic-user', 'synthetic-password', ${autoSubmit})`,
        page.context
    );
}

test('登录自动填入不自动提交，且触发输入事件', async () => {
    const page = createPage();
    assert.equal(await fill(page), 'filled');
    assert.equal(page.username.value, 'synthetic-user');
    assert.equal(page.password.value, 'synthetic-password');
    assert.deepEqual(page.username.events, ['input', 'change']);
    assert.equal(page.submissionCount(), 0);
});

test('账号明确开启自动登录后只提交一次受支持站点登录表单', async () => {
    const page = createPage();
    assert.equal(await fill(page, true), 'submitted');
    assert.equal(await fill(page, true), 'submitted');
    assert.equal(page.submissionCount(), 1);

    const jarvis = createPage({ origin: 'https://jarvisai.to' });
    assert.equal(await fill(jarvis, true), 'submitted');
    assert.equal(jarvis.submissionCount(), 1);
});

test('服务协议未同意时只填入凭据，不自动提交', async () => {
    const page = createPage({ consentChecked: false });
    assert.equal(await fill(page, true), 'needs-consent');
    assert.equal(page.username.value, 'synthetic-user');
    assert.equal(page.submissionCount(), 0);
});

test('Turnstile 或 reCAPTCHA 未解决时不提交登录表单', async () => {
    const page = createPage({ challenge: true });
    assert.equal(await fill(page, true), 'needs-verification');
    assert.equal(page.submissionCount(), 0);
});

test('表单输入框因协议暂时禁用时会等待变为可编辑再填入', async () => {
    const page = createPage({ consentChecked: false, delayedConsent: true });
    assert.equal(await fill(page), 'filled');
    assert.equal(page.username.value, 'synthetic-user');
    assert.equal(page.password.value, 'synthetic-password');

    const autoLogin = createPage({ consentChecked: false, delayedConsent: true });
    assert.equal(await fill(autoLogin, true), 'submitted');
    assert.equal(autoLogin.submissionCount(), 1);
});

test('仅在已检测到已解决的验证码后允许显式开启的自动登录', async () => {
    const page = createPage({ challenge: true, solved: true });
    assert.equal(await fill(page, true), 'submitted');
    assert.equal(page.submissionCount(), 1);
});

test('自动提交限制在两个登记站点，注册页绝不填入或提交', async () => {
    const wrongOrigin = createPage();
    assert.equal(await fill(wrongOrigin, true, 'https://jarvisai.to'), 'wrong-origin');
    assert.equal(wrongOrigin.username.value, '');

    const otherSite = createPage({ origin: 'https://other.example' });
    assert.equal(await fill(otherSite, true), 'filled');
    assert.equal(otherSite.submissionCount(), 0);

    const registration = createPage({ pathname: '/sign-up' });
    assert.equal(await fill(registration, true), 'not-login-page');
    assert.equal(registration.submissionCount(), 0);
    assert.equal(registration.username.value, '');
});

test('普通已登录页面没有密码框时快速退出，不阻塞页面会话', async () => {
    const page = createPage({ noLoginForm: true });
    assert.equal(await fill(page), 'password-field-not-found');
    assert.equal(page.timerCount(), 3);
});
