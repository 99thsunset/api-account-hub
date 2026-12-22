async function fillPortalCredentials(expectedOrigin, username, password, autoSubmit = false) {
    if (location.origin !== expectedOrigin) return 'wrong-origin';
    if (!username || !password) return 'missing-credentials';
    const supported = ['https://aiapi.52pojie.xyz', 'https://jarvisai.to'].includes(expectedOrigin);
    const shouldSubmit = supported && autoSubmit === true;
    const visible = (field) => field.getClientRects().length > 0
        && getComputedStyle(field).display !== 'none' && getComputedStyle(field).visibility !== 'hidden';
    const editable = (field) => visible(field) && !field.disabled && !field.readOnly;
    const setValue = (field, value) => {
        Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(field, value);
        field.dispatchEvent(new Event('input', { bubbles: true }));
        field.dispatchEvent(new Event('change', { bubbles: true }));
    };
    let lastStatus = 'password-field-not-found';
    for (let attempt = 0; attempt < (supported ? 120 : 4); attempt++) {
        if (location.origin !== expectedOrigin) return 'wrong-origin';
        if (/(?:^|\/)(?:register|sign-up|signup|reset|reset-password|forgot-password)(?:\/|$)/i.test(location.pathname)) {
            return 'not-login-page';
        }
        const inputs = [...document.querySelectorAll('input')];
        const passwords = inputs.filter((field) => visible(field) && (field.type === 'password'
            || field.autocomplete === 'current-password'));
        const passwordField = passwords.find((field) => field.autocomplete === 'current-password')
            || passwords.find((field) => !['new-password', 'one-time-code'].includes(field.autocomplete));
        if (passwordField) {
            const form = passwordField.closest('form') || document;
            const candidates = [...form.querySelectorAll('input')].filter((field) => visible(field)
                && ['text', 'email', 'tel'].includes(field.type) && field !== passwordField
                && field.autocomplete !== 'one-time-code');
            const usernameField = candidates.find((field) => ['username', 'email', 'tel'].includes(field.autocomplete))
                || candidates.find((field) => /user|email|account|phone|login|用户名|邮箱|账号/i.test(
                    [field.name, field.id, field.placeholder, field.getAttribute('aria-label')].join(' ')))
                || (candidates.length === 1 ? candidates[0] : null);
            const consentPending = [...form.querySelectorAll('input[type="checkbox"], [role="checkbox"]')].some((field) => {
                const description = [field.id, field.name, ...[...(field.labels || [])].map((label) => label.textContent),
                    field.parentElement?.textContent].join(' ');
                return visible(field) && (field.required || /agreement|consent|terms|同意|协议|条款|隐私/i.test(description))
                    && !field.checked && field.getAttribute('aria-checked') !== 'true';
            });
            if (usernameField && editable(usernameField) && editable(passwordField)) {
                const submittedPaths = window.__iApiLoginSubmittedPaths;
                if (shouldSubmit && submittedPaths?.has(location.pathname)) return 'submitted';
                if (usernameField.value !== username) setValue(usernameField, username);
                if (passwordField.value !== password) setValue(passwordField, password);
                if (!shouldSubmit) return 'filled';
                const challenge = [...document.querySelectorAll('iframe[src*="challenges.cloudflare.com"], iframe[src*="recaptcha"], .cf-turnstile, .g-recaptcha')]
                    .some(visible);
                const solved = [...document.querySelectorAll('[name="cf-turnstile-response"], [name="g-recaptcha-response"]')]
                    .some((field) => Boolean(field.value));
                if (consentPending) lastStatus = 'needs-consent';
                else if (challenge && !solved) lastStatus = 'needs-verification';
                else {
                    const buttons = [...form.querySelectorAll('button, input[type="submit"]')].filter((button) =>
                        editable(button) && /^(?:登录|登入|登錄|sign[ -]?in|log[ -]?in)$/i.test(
                            (button.innerText || button.value || button.getAttribute('aria-label') || '').trim()));
                    if (buttons.length === 1) {
                        window.__iApiLoginSubmittedPaths ??= new Set();
                        window.__iApiLoginSubmittedPaths.add(location.pathname);
                        buttons[0].click();
                        return 'submitted';
                    }
                    lastStatus = 'submit-unavailable';
                }
            } else {
                lastStatus = consentPending ? 'needs-consent' : usernameField ? 'fields-disabled' : 'username-field-not-found';
            }
        }
        if (!passwordField && attempt >= 3) return lastStatus;
        await new Promise((resolve) => setTimeout(resolve, 250));
    }
    return lastStatus;
}
