function installAgentRouterGitHubLogin(expectedOrigin) {
    if ((location.origin !== expectedOrigin && location.origin !== 'https://github.com')
        || window.__iApiAgentRouterGitHub) return;

    const visible = (element) => element.getClientRects().length > 0
        && getComputedStyle(element).visibility !== 'hidden'
        && getComputedStyle(element).display !== 'none';
    const textOf = (element) => (element.innerText || element.getAttribute('aria-label')
        || element.value || element.title || '').trim().replace(/\s+/g, ' ');
    const clickSubmit = (form) => {
        const submit = [...form.querySelectorAll('button[type="submit"], input[type="submit"]')]
            .find((element) => visible(element) && !element.disabled);
        if (submit) {
            submit.click();
            return true;
        }
        if (typeof form.requestSubmit === 'function') {
            form.requestSubmit();
            return true;
        }
        return false;
    };
    const setInputValue = (field, value) => {
        const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
        setter.call(field, value);
        field.dispatchEvent(new Event('input', { bubbles: true }));
        field.dispatchEvent(new Event('change', { bubbles: true }));
    };
    const challengeIsVisible = () => {
        const text = document.body?.innerText || '';
        return /verify you are human|captcha|unusual traffic|security challenge|verify your account/i.test(text)
            || [...document.querySelectorAll('iframe[src*="captcha"], iframe[src*="challenge"], [data-captcha]')]
                .some(visible);
    };

    const logoutAndOpenLogin = async () => {
        if (location.origin !== expectedOrigin) return 'wrongOrigin';
        const response = await fetch('/api/user/logout', {
            method: 'GET', credentials: 'include', cache: 'no-store', redirect: 'error'
        });
        if (!response.ok) return 'logoutFailed';
        let payload;
        try {
            payload = await response.json();
        } catch (_) {
            return 'logoutFailed';
        }
        if (payload?.success !== true) return 'logoutFailed';
        localStorage.removeItem('user');
        localStorage.setItem('oauth_mode', 'login');
        return 'loggedOut';
    };

    const startGitHubOAuth = () => {
        if (location.origin !== expectedOrigin) return 'wrongOrigin';
        const controls = [...document.querySelectorAll('button, a[href], [role="button"]')]
            .filter(visible);
        const button = controls.find((element) => /github/i.test(textOf(element))
            || /github\.com/i.test(element.getAttribute('href') || ''));
        if (!button) return 'githubButtonMissing';
        button.click();
        return 'oauthStarted';
    };

    const handleGitHubPage = (username, password, totpCode) => {
        if (location.origin !== 'https://github.com'
            || (!location.pathname.startsWith('/login') && !location.pathname.startsWith('/sessions/'))) {
            return 'wrongOrigin';
        }
        if (challengeIsVisible()) return 'needsVerification';
        const pageText = document.body?.innerText || '';

        if (location.pathname.startsWith('/login/oauth/authorize')) {
            const authorizeButton = [...document.querySelectorAll(
                'button[name="authorize"], #js-oauth-authorize-btn'
            )].find((element) => visible(element) && !element.disabled
                && /^authorize(?:\s+.+)?$/i.test(textOf(element)));
            if (!authorizeButton) return 'needsVerification';
            const form = authorizeButton.closest('form');
            if (form?.dataset.agentRouterSubmitted === 'true') return 'waiting';
            if (form) form.dataset.agentRouterSubmitted = 'true';
            authorizeButton.click();
            return 'submitted';
        }

        const loginField = [...document.querySelectorAll('input[name="login"], #login_field')]
            .find(visible);
        const passwordField = [...document.querySelectorAll('input[name="password"], #password')]
            .find(visible);
        if (loginField || passwordField) {
            const form = passwordField?.closest('form') || loginField?.closest('form');
            if (!form) return 'needsVerification';
            if (form.dataset.agentRouterSubmitted === 'true') {
                return /incorrect username or password|invalid username or password|incorrect password/i.test(pageText)
                    ? 'loginFailed'
                    : 'waiting';
            }
            if (!loginField || !passwordField || !username || !password) return 'needsCredentials';
            setInputValue(loginField, username);
            setInputValue(passwordField, password);
            form.dataset.agentRouterSubmitted = 'true';
            return clickSubmit(form) ? 'submitted' : 'needsVerification';
        }

        const totpField = [...document.querySelectorAll(
            'input[name="app_otp"], input[name="otp"], input[autocomplete="one-time-code"]'
        )].find(visible);
        if (totpField) {
            const form = totpField.closest('form');
            if (!form) return 'needsVerification';
            if (form.dataset.agentRouterSubmitted === 'true') return 'waiting';
            if (!totpCode) return 'needsVerification';
            setInputValue(totpField, totpCode);
            form.dataset.agentRouterSubmitted = 'true';
            return clickSubmit(form) ? 'submitted' : 'needsVerification';
        }

        return 'needsVerification';
    };

    const callbackStatus = () => {
        if (location.origin !== expectedOrigin) return 'waiting';
        try {
            const user = JSON.parse(localStorage.getItem('user') || 'null');
            const confirmed = window.__iApiCheckIn?.agentRouterStatus?.();
            if (confirmed === 'alreadyCompleted') return user?.checked_in === true ? 'succeeded' : 'alreadyCompleted';
            if (user && typeof user.checked_in === 'boolean') {
                return user.checked_in ? 'succeeded' : 'creditNotClaimed';
            }
        } catch (_) {}
        return 'waiting';
    };

    window.__iApiAgentRouterGitHub = {
        logoutAndOpenLogin,
        startGitHubOAuth,
        handleGitHubPage,
        callbackStatus
    };
}
