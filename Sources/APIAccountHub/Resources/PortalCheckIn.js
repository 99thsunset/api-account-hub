function installPortalCheckIn(expectedOrigin) {
    if (location.origin !== expectedOrigin || window.__iApiCheckIn) return;
    const portalHost = new URL(expectedOrigin).hostname.toLowerCase();
    const loginTriggeredCheckIn = ['agentrouter.org', 'ps.air-outer.com']
        .some((host) => portalHost === host || portalHost.endsWith(`.${host}`));
    const openMindsPortal = expectedOrigin === 'https://openminds.one';
    const agentRouterReceiptKey = '__iApiAgentRouterCheckInReceipt';
    const agentRouterLoginRequest = (url, method) => loginTriggeredCheckIn && url && (
        method === 'GET' && url.pathname === '/api/oauth/github'
        || method === 'POST' && url.pathname === '/api/user/login'
    );
    const agentRouterStatus = () => {
        if (!loginTriggeredCheckIn) return null;
        try {
            const receipt = JSON.parse(window.localStorage.getItem(agentRouterReceiptKey) || 'null');
            const user = JSON.parse(window.localStorage.getItem('user') || 'null');
            if (!user?.id || receipt?.userID !== String(user.id) || receipt.date !== new Date().toDateString()) return null;
            return receipt.checkedIn === true ? 'alreadyCompleted' : receipt.checkedIn === false ? 'creditNotClaimed' : null;
        } catch (_) {
            return null;
        }
    };
    const rememberAgentRouterReceipt = (url, method, status, body) => {
        if (!agentRouterLoginRequest(url, method) || status < 200 || status >= 300
            || body?.success !== true || body.message === 'bind' || typeof body.data?.checked_in !== 'boolean') return;
        const id = body.data.id;
        if (!(Number.isSafeInteger(id) && id > 0 || typeof id === 'string' && id.trim() && id.length <= 100)) return;
        try {
            const receipt = { userID: String(id), date: new Date().toDateString(), checkedIn: body.data.checked_in };
            let previous;
            try { previous = JSON.parse(window.localStorage.getItem(agentRouterReceiptKey) || 'null'); }
            catch (_) { /* A fresh server receipt replaces malformed local data. */ }
            if (previous?.userID === receipt.userID && previous.date === receipt.date && previous.checkedIn === true) return;
            // Keep only the dated outcome, never the login response or its credentials.
            window.localStorage.setItem(agentRouterReceiptKey, JSON.stringify(receipt));
        } catch (_) {
            // Unavailable storage must leave recovery unconfirmed.
        }
    };

    // Session headers stay inside this account's WebView and are never sent to Swift.
    const sessionHeaders = {};
    const headerNames = new Set(['authorization', 'new-api-user', 'x-csrf-token', 'x-xsrf-token']);
    const originalFetch = window.fetch;
    const originalOpen = XMLHttpRequest.prototype.open;
    const originalSend = XMLHttpRequest.prototype.send;
    const originalSetHeader = XMLHttpRequest.prototype.setRequestHeader;
    const requests = new WeakMap();
    const controllers = new Set();
    let cancelled = false;

    const sameOrigin = (rawURL) => {
        try {
            const url = new URL(rawURL, location.href);
            return url.origin === expectedOrigin ? url : null;
        } catch (_) {
            return null;
        }
    };
    const rememberHeaders = (url, method, headers, status) => {
        if (!url || method !== 'GET' || status < 200 || status >= 300
            || !url.pathname.includes('/api/')) return;
        new Headers(headers).forEach((value, name) => {
            if (headerNames.has(name.toLowerCase()) && value.length <= 8192) {
                sessionHeaders[name.toLowerCase()] = value;
            }
        });
    };
    window.fetch = function(input, init) {
        const url = sameOrigin(typeof input === 'string' || input instanceof URL ? String(input) : input?.url);
        const method = String(init?.method || input?.method || 'GET').toUpperCase();
        const headers = new Headers(init?.headers || input?.headers || {});
        const promise = originalFetch.apply(this, arguments);
        promise.then(async (response) => {
            rememberHeaders(url, method, headers, response.status);
            if (agentRouterLoginRequest(url, method)) {
                rememberAgentRouterReceipt(url, method, response.status, await readJSON(response.clone()));
            }
        }).catch(() => { /* Observing a receipt must not change the portal's request result. */ });
        return promise;
    };
    XMLHttpRequest.prototype.open = function(method, url) {
        requests.set(this, { url: sameOrigin(String(url)), method: String(method).toUpperCase(), headers: {} });
        return originalOpen.apply(this, arguments);
    };
    XMLHttpRequest.prototype.setRequestHeader = function(name, value) {
        const request = requests.get(this);
        if (request && headerNames.has(String(name).toLowerCase())) request.headers[name] = value;
        return originalSetHeader.apply(this, arguments);
    };
    XMLHttpRequest.prototype.send = function() {
        const request = requests.get(this);
        if (request) this.addEventListener('load', () => {
            rememberHeaders(request.url, request.method, request.headers, this.status);
            if (!agentRouterLoginRequest(request.url, request.method)) return;
            try {
                let body;
                if (this.responseType === 'json') body = this.response;
                else if ((!this.responseType || this.responseType === 'text') && this.responseText.length <= 256000) {
                    body = JSON.parse(this.responseText);
                }
                rememberAgentRouterReceipt(request.url, request.method, this.status, body);
            } catch (_) { /* An unreadable response cannot establish a check-in receipt. */ }
        }, { once: true });
        return originalSend.apply(this, arguments);
    };

    const result = (status, extra = {}) => ({ status, ...extra });
    const visible = (element) => element.getClientRects().length > 0
        && getComputedStyle(element).visibility !== 'hidden'
        && getComputedStyle(element).display !== 'none';
    const label = (element) => (element.innerText || element.getAttribute('aria-label') || element.title || '')
        .trim().replace(/\s+/g, ' ');
    const completedText = /^(?:今日已签到|今天已签到|已签到|签到成功|checked[ -]?in(?: today)?|already checked[ -]?in(?: today)?|check[ -]?in successful)[.!！。]?$/i;
    const actionText = /^(?:签到|每日签到|今日签到|立即签到|签到领(?:取)?奖励|打卡|check[ -]?in|daily check[ -]?in|check[ -]?in now)[!！]?$/i;
    const requiresLogin = () => /(?:^|\/)(?:login|sign-in|signin)(?:\/|$)/i.test(location.pathname)
        || [...document.querySelectorAll('input[type="password"]')].some(visible);
    const requiresVerification = () => {
        const solved = [...document.querySelectorAll('[name="cf-turnstile-response"], [name="g-recaptcha-response"]')]
            .some((field) => field.value?.length > 0);
        return !solved && [...document.querySelectorAll('iframe[src*="challenges.cloudflare.com"], iframe[src*="recaptcha"], .cf-turnstile, .g-recaptcha')]
            .some(visible);
    };
    const responseReason = (body) => {
        const reason = body?.reason || body?.data?.reason || body?.error?.reason || '';
        return typeof reason === 'string' ? reason : '';
    };
    const failureStatus = (body, fallback) => {
        const message = String(body?.message || body?.msg || body?.error || '');
        const reason = responseReason(body);
        if (/DAILY_CHECKIN_DISABLED|CHECKIN_DISABLED|CHECK_IN_DISABLED|check-in feature is not enabled|签到功能未(?:启用|开放)/i.test(`${reason} ${message}`)) return 'notEnabled';
        if (/captcha|turnstile|人机|验证码/i.test(message)) return 'needsVerification';
        if (/unauthori[sz]ed|not logged|login required|未登录|登录已过期|登录失效/i.test(message)) return 'needsLogin';
        return fallback;
    };
    const readJSON = async (response) => {
        if (!/json/i.test(response.headers.get('Content-Type') || '')) return null;
        const reader = response.body?.getReader();
        if (!reader) return null;
        const chunks = [];
        let length = 0;
        try {
            while (true) {
                const { done, value } = await reader.read();
                if (done) break;
                length += value.byteLength;
                if (length > 256000) {
                    await reader.cancel();
                    return null;
                }
                chunks.push(value);
            }
        } finally {
            reader.releaseLock();
        }
        const bytes = new Uint8Array(length);
        let offset = 0;
        for (const chunk of chunks) {
            bytes.set(chunk, offset);
            offset += chunk.byteLength;
        }
        try { return JSON.parse(new TextDecoder().decode(bytes)); } catch (_) { return null; }
    };
    const request = async (path, method = 'GET') => {
        const url = sameOrigin(path);
        const openMindsRequest = openMindsPortal && url && (
            method === 'GET' && url.pathname === '/claim/api/status'
            || method === 'POST' && url.pathname === '/claim/api/daily'
        );
        if (cancelled || location.origin !== expectedOrigin || !url
            || (!openMindsRequest && !/(?:\/api\/user\/(?:checkin|self)|\/api\/status|\/api\/v1\/(?:user\/checkin|redeem\/checkin(?:\/status)?))$/.test(url.pathname))) {
            return { status: 0, body: null };
        }
        const controller = new AbortController();
        controllers.add(controller);
        const timer = setTimeout(() => controller.abort(), 15000);
        try {
            const headers = { ...sessionHeaders, Accept: 'application/json' };
            if (openMindsRequest) {
                // The official /claim/ page uses these browser-local session keys.
                // Prefer the current browser token; never return it or put it in a URL.
                let token;
                try {
                    token = (location.pathname.startsWith('/claim/') && window.sessionStorage?.getItem('gy_tok'))
                        || window.localStorage?.getItem('auth_token');
                } catch (_) { /* Storage may be unavailable; cookie authentication can still be tried. */ }
                if (typeof token === 'string' && token.trim() && token.length <= 8192) {
                    headers.authorization = `Bearer ${token}`;
                }
            }
            const response = await originalFetch.call(window, url.href, {
                method, credentials: 'include', redirect: 'error', cache: 'no-store',
                headers, signal: controller.signal
            });
            return { status: response.status, body: await readJSON(response) };
        } catch (error) {
            const timedOut = controller.signal.aborted || error?.name === 'TimeoutError';
            return { status: 0, body: null, issue: timedOut ? 'networkTimeout' : 'networkFailure' };
        } finally {
            clearTimeout(timer);
            controllers.delete(controller);
        }
    };
    const networkIssue = (response) => {
        if (response?.status === 408 || response?.status === 504) return 'networkTimeout';
        if (response?.status === 502 || response?.status === 503) return 'networkFailure';
        return response?.issue;
    };
    const unconfirmed = (submitted, confirmed) => {
        const issue = confirmed?.status === 401 ? 'needsLogin' : networkIssue(submitted) || networkIssue(confirmed);
        return result('uncertain', issue ? { issue } : {});
    };
    const apiState = (response, protocol) => {
        const { status, body } = response;
        if (status === 404 || status === 405) return 'unsupported';
        if (status === 401) return 'needsLogin';
        if (status === 403) return failureStatus(body, 'failed');
        if (status < 200 || status >= 300 || !body) return 'failed';
        const success = protocol === 'new-api' ? body.success === true : body.code === 0 || body.code === '0';
        if (!success) return failureStatus(body, 'failed');
        const data = body.data;
        const checked = protocol === 'new-api'
            ? data?.stats?.checked_in_today
            : protocol === 'xingchi' ? data?.claimed_today
                : protocol === 'apifuli' ? data?.checked_in : data?.checked_in_today;
        if (data?.enabled === false) return 'notEnabled';
        if (data?.enabled !== true || typeof checked !== 'boolean') return 'failed';
        return checked ? 'alreadyCompleted' : 'ready';
    };
    const finiteAmount = (value) => (typeof value === 'number' || typeof value === 'string')
        && String(value).trim() !== '' && Number.isFinite(Number(value));

    const openMindsState = ({ status, body }) => {
        if (status === 401) return 'needsLogin';
        if (status === 404 || status === 405) return 'unsupported';
        if (status < 200 || status >= 300 || !body || body.error || body.success === false) {
            return failureStatus(body, 'failed');
        }
        if (body.enabled === false) return 'notEnabled';
        if (body.enabled !== true || typeof body.claimed_today !== 'boolean') return 'failed';
        if (body.claimed_today) return 'alreadyCompleted';
        if (!finiteAmount(body.available)) return 'failed';
        return Number(body.available) < 0.01 ? 'balanceFull' : 'ready';
    };
    const openMindsBalance = (body) => finiteAmount(body?.balance)
        ? { balanceValue: String(body.balance), balanceUnit: 'USD' } : {};
    const claimOpenMinds = async (selector = null) => {
        if (cancelled) return result('uncertain');
        const status = await request('/claim/api/status');
        if (cancelled) return result('uncertain');
        if (location.origin !== expectedOrigin) return result('needsLogin');
        const state = openMindsState(status);
        const issue = networkIssue(status);
        if (issue) return result('failed', { issue, retryableLoad: true });
        if (state !== 'ready') return result(state, state === 'alreadyCompleted' ? openMindsBalance(status.body) : {});
        if (requiresVerification()) return result('needsVerification');

        let submitted;
        if (selector !== null) {
            let button;
            for (let attempt = 0; attempt < 20; attempt++) {
                if (cancelled) return result('uncertain');
                if (location.origin !== expectedOrigin || requiresLogin()) return result('needsLogin');
                if (requiresVerification()) return result('needsVerification');
                let matches;
                try { matches = [...document.querySelectorAll(selector || '#b1')].filter(visible); }
                catch (_) { return result('failed'); }
                // This page also has an invitation-reward button; never click that action.
                if (matches.length > 1 || matches.some((control) => control.id !== 'b1' || !control.matches('button'))) {
                    return result('unsupported');
                }
                button = matches[0];
                if (button && !button.disabled && button.getAttribute('aria-disabled') !== 'true') break;
                await new Promise((resolve) => setTimeout(resolve, 400));
            }
            if (!button || button.disabled || button.getAttribute('aria-disabled') === 'true') return result('unsupported');
            if (cancelled) return result('uncertain');
            if (location.origin !== expectedOrigin || requiresLogin()) return result('needsLogin');
            if (requiresVerification()) return result('needsVerification');
            button.click();
        } else {
            // Exactly one daily claim. Invitation rewards are a separate action.
            submitted = await request('/claim/api/daily', 'POST');
        }
        const submittedSucceeded = submitted && submitted.status >= 200 && submitted.status < 300
            && !submitted.body?.error && submitted.body?.success !== false
            && finiteAmount(submitted.body?.amount) && Number(submitted.body.amount) > 0;
        let confirmed;
        for (let attempt = 0; attempt < (selector === null ? 1 : 4); attempt++) {
            if (selector !== null) await new Promise((resolve) => setTimeout(resolve, 350));
            confirmed = await request('/claim/api/status');
            const confirmedState = openMindsState(confirmed);
            if (confirmedState === 'alreadyCompleted') {
                const success = selector !== null || submittedSucceeded;
                return result(success ? 'succeeded' : 'alreadyCompleted', openMindsBalance(confirmed.body));
            }
            if (confirmedState !== 'ready') break;
        }
        // OpenMinds' official page treats a positive amount from the daily endpoint as the claim receipt.
        // Status can lag behind that write, so use it for balance/recovery without overriding the receipt.
        if (selector === null && submittedSucceeded) return result('succeeded');
        if (submitted?.status === 401) return result('needsLogin');
        const failure = failureStatus(submitted?.body, 'uncertain');
        return failure === 'uncertain' ? unconfirmed(submitted, confirmed) : result(failure);
    };

    const readStatus = async (prefix) => {
        const timezone = Intl.DateTimeFormat().resolvedOptions().timeZone || 'Asia/Shanghai';
        const siteMonth = new Intl.DateTimeFormat('en-CA', {
            timeZone: 'Asia/Shanghai', year: 'numeric', month: '2-digit'
        }).formatToParts(new Date());
        const checkinMonth = `${siteMonth.find((part) => part.type === 'year')?.value}-${siteMonth.find((part) => part.type === 'month')?.value}`;
        const candidates = [
            { protocol: 'new-api', status: '/api/user/checkin', submit: '/api/user/checkin' },
            { protocol: 'xingchi', status: `/api/v1/user/checkin?timezone=${encodeURIComponent(timezone)}`, submit: '/api/v1/user/checkin' },
            { protocol: 'sub2api-pro', status: '/api/v1/redeem/checkin/status', submit: '/api/v1/redeem/checkin' },
            {
                protocol: 'apifuli',
                status: `/api/v1/redeem/checkin?month=${encodeURIComponent(checkinMonth)}&page=1&page_size=20`,
                submit: '/api/v1/redeem/checkin'
            }
        ];
        const prefixes = prefix ? [prefix, ''] : [''];
        let failure = 'unsupported';
        for (const candidate of candidates) {
            for (const base of prefixes) {
                const statusPath = base + candidate.status;
                const response = await request(statusPath);
                if (cancelled) return result('uncertain');
                const issue = networkIssue(response);
                if (issue) return result('failed', { issue, retryableLoad: true });
                const state = apiState(response, candidate.protocol);
                if (state === 'alreadyCompleted') return result(state);
                if (state === 'needsLogin') return result(state, { allowPageFallback: false });
                if (state === 'ready') return { status: state, candidate, base, statusPath };
                if (state !== 'unsupported') failure = state;
            }
        }
        if (failure === 'unsupported' && loginTriggeredCheckIn) return result('requiresRelogin');
        return result(failure, { allowPageFallback: ['unsupported', 'failed', 'needsVerification'].includes(failure) });
    };

    // Status may lag behind an interrupted write. Recovery cannot reach a click or POST.
    const verify = async (prefix) => {
        if (cancelled) return result('uncertain');
        if (location.origin !== expectedOrigin || requiresLogin()) return result('uncertain', { issue: 'needsLogin' });
        if (loginTriggeredCheckIn) {
            if (agentRouterStatus() === 'alreadyCompleted') return result('alreadyCompleted');
            // This profile read diagnoses an expired session; its cached flags do not prove a daily grant.
            return unconfirmed(null, await request('/api/user/self'));
        }
        if (openMindsPortal) {
            const response = await request('/claim/api/status');
            if (openMindsState(response) === 'alreadyCompleted') return result('alreadyCompleted', openMindsBalance(response.body));
            return unconfirmed(null, response);
        }
        const controls = [...document.querySelectorAll('button, [role="button"], a[href]')].filter(visible);
        if (controls.some((control) => completedText.test(label(control)))) return result('alreadyCompleted');
        const state = await readStatus(prefix);
        if (state.status === 'alreadyCompleted') return state;
        if (state.status === 'needsLogin' || state.status === 'needsVerification') return result('uncertain', { issue: state.status });
        return result('uncertain', state.issue ? { issue: state.issue } : {});
    };

    const background = async (prefix) => {
        if (location.origin !== expectedOrigin || requiresLogin()) return result('needsLogin');
        if (loginTriggeredCheckIn) {
            return result(agentRouterStatus() === 'alreadyCompleted' ? 'alreadyCompleted' : 'requiresRelogin');
        }
        if (openMindsPortal) return claimOpenMinds();
        const state = await readStatus(prefix);
        if (state.status !== 'ready') return state;
        const { candidate, base, statusPath } = state;
        if (candidate.protocol === 'new-api') {
            const site = await request(base + '/api/status');
            const issue = networkIssue(site);
            if (issue) return result('failed', { issue, retryableLoad: true });
            if (site.status === 401) return result('needsLogin');
            if (site.body?.data?.turnstile_check === true || site.body?.data?.turnstile_enabled === true) {
                return result('needsVerification', { allowPageFallback: true });
            }
        }
        if (cancelled) return result('uncertain');
        if (location.origin !== expectedOrigin || requiresLogin()) return result('needsLogin');
        // Exactly one write. After a timeout only the status endpoint is read again.
        const submitted = await request(base + candidate.submit, 'POST');
        const body = submitted.body;
        const data = body?.data;
        if (candidate.protocol === 'xingchi' && responseReason(body) === 'CHECKIN_ALREADY_CLAIMED') {
            return result('alreadyCompleted');
        }
        const success = submitted.status >= 200 && submitted.status < 300 && (
            candidate.protocol === 'new-api'
                ? body?.success === true && typeof data?.checkin_date === 'string' && finiteAmount(data?.quota_awarded)
                : candidate.protocol === 'xingchi'
                    ? (body?.code === 0 || body?.code === '0') && finiteAmount(data?.amount)
                        && Number(data.amount) >= 0 && data?.status?.claimed_today === true
                : candidate.protocol === 'apifuli'
                    ? body?.code === 0 && finiteAmount(data?.reward) && Number(data.reward) >= 0
                : body?.code === 0 && finiteAmount(data?.new_balance) && typeof data?.checked_in_at === 'string'
        );
        if (success) {
            if (candidate.protocol === 'sub2api-pro') return result('succeeded', { balanceValue: String(data.new_balance) });
            if (candidate.protocol === 'xingchi') return result('succeeded');
            if (candidate.protocol === 'apifuli') {
                const confirmed = await request(statusPath);
                return apiState(confirmed, candidate.protocol) === 'alreadyCompleted'
                    ? result('succeeded') : unconfirmed(submitted, confirmed);
            }
            const profile = await request(base + '/api/user/self');
            const quota = profile.body?.success === true ? profile.body?.data?.quota : null;
            return result('succeeded', finiteAmount(quota) ? { balanceValue: String(quota), balanceUnit: '额度' } : {});
        }
        const confirmed = await request(statusPath);
        if (apiState(confirmed, candidate.protocol) === 'alreadyCompleted') return result('alreadyCompleted');
        if (submitted.status === 401) return result('needsLogin', { submitted: true });
        const failure = failureStatus(body, 'uncertain');
        return failure === 'uncertain' ? unconfirmed(submitted, confirmed) : result(failure, { submitted: true });
    };

    const page = async (selector, allowNavigation) => {
        if (location.origin !== expectedOrigin || requiresLogin()) return result('needsLogin');
        if (loginTriggeredCheckIn) {
            return result(agentRouterStatus() === 'alreadyCompleted' ? 'alreadyCompleted' : 'requiresRelogin');
        }
        if (openMindsPortal) {
            if (cancelled) return result('uncertain');
            if (location.pathname !== '/claim/') {
                return allowNavigation ? result('navigate', { path: `${expectedOrigin}/claim/` }) : result('unsupported');
            }
            return claimOpenMinds(selector || '');
        }
        let button = null;
        for (let attempt = 0; attempt < 20; attempt++) {
            if (cancelled) return result('uncertain');
            if (requiresLogin()) return result('needsLogin');
            const controls = [...document.querySelectorAll('button, [role="button"], a[href]')].filter(visible);
            if (controls.some((control) => completedText.test(label(control)))) return result('alreadyCompleted');
            if (requiresVerification()) return result('needsVerification');
            let matches;
            try {
                matches = selector
                    ? [...document.querySelectorAll(selector)].filter(visible)
                    : controls.filter((control) => actionText.test(label(control)));
            } catch (_) {
                return result('failed');
            }
            const buttons = matches.filter((control) => control.matches('button, [role="button"], input[type="button"], input[type="submit"]'));
            if (buttons.length > 1) return result('unsupported');
            button = buttons[0];
            if (button && !button.disabled && button.getAttribute('aria-disabled') !== 'true') break;
            if (allowNavigation) {
                const link = matches.find((control) => control.matches('a[href]'))
                    || controls.find((control) => control.matches('a[href]') && /^(?:签到中心|每日签到|个人设置|个人中心|控制台|dashboard|console|daily check[ -]?in)$/i.test(label(control)));
                const url = link && sameOrigin(link.href);
                if (url && url.href !== location.href) return { status: 'navigate', path: url.href };
            }
            await new Promise((resolve) => setTimeout(resolve, 400));
        }
        if (!button || button.disabled || button.getAttribute('aria-disabled') === 'true') {
            return result(loginTriggeredCheckIn ? 'requiresRelogin' : 'unsupported');
        }
        if (location.origin !== expectedOrigin || requiresLogin()) return result('needsLogin');
        if (cancelled) return result('uncertain');
        const noticeSelector = '[role="status"], [role="alert"], .semi-toast-content, .ant-message-notice-content, [data-sonner-toast]';
        const previousNotices = new Set([...document.querySelectorAll(noticeSelector)].map(label));
        button.click();
        for (let attempt = 0; attempt < 24; attempt++) {
            await new Promise((resolve) => setTimeout(resolve, 350));
            if (cancelled) return result('uncertain');
            const controls = [...document.querySelectorAll('button, [role="button"]')].filter(visible);
            if (controls.some((control) => completedText.test(label(control)))) return result('succeeded');
            const notices = [...document.querySelectorAll(noticeSelector)].filter(visible);
            if (notices.some((notice) => !previousNotices.has(label(notice)) && completedText.test(label(notice)))) return result('succeeded');
            if (requiresLogin()) return result('uncertain', { issue: 'needsLogin' });
            if (requiresVerification()) return result('uncertain', { issue: 'needsVerification' });
        }
        return result('uncertain');
    };
    const cancel = () => {
        cancelled = true;
        controllers.forEach((controller) => controller.abort());
    };
    const syncGet = (path, signal) => {
        const url = sameOrigin(path);
        if (location.origin !== expectedOrigin || !url || url.username || url.password || url.hash) {
            throw new Error('同步接口必须与官网同源');
        }
        return originalFetch.call(window, url.href, {
            method: 'GET', credentials: 'include', redirect: 'error', cache: 'no-store',
            headers: { ...sessionHeaders, Accept: 'application/json' }, signal
        });
    };
    window.__iApiCheckIn = { background, page, verify, cancel, syncGet, agentRouterStatus };
}
