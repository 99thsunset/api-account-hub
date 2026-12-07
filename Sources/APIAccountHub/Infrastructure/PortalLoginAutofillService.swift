import Foundation
import WebKit

@MainActor
enum PortalLoginAutofillService {
    static func fill(
        using webView: WKWebView,
        websiteURL: String,
        username: String,
        password: String
    ) async throws -> String {
        let result = try await evaluateLoginForm(
            using: webView,
            websiteURL: websiteURL,
            username: username,
            password: password
        )
        return try successMessage(for: result)
    }

    static func fillIfLoginForm(
        using webView: WKWebView,
        websiteURL: String,
        username: String,
        password: String
    ) async throws -> String? {
        for attempt in 0..<4 {
            let result = try await evaluateLoginForm(
                using: webView,
                websiteURL: websiteURL,
                username: username,
                password: password
            )

            if result == "filled" {
                return try successMessage(for: result)
            }
            if result == "wrong-origin" {
                return nil
            }
            guard result == "username-field-not-found" || result == "password-field-not-found" else {
                throw PortalLoginAutofillError.invalidResponse
            }
            if attempt < 3 {
                try await Task.sleep(for: .milliseconds(350))
            }
        }

        return nil
    }

    private static func evaluateLoginForm(
        using webView: WKWebView,
        websiteURL: String,
        username: String,
        password: String
    ) async throws -> String {
        let websiteOrigin = try EndpointAddress.normalizedOrigin(websiteURL)
        guard let currentURL = webView.url?.absoluteString,
              (try? EndpointAddress.normalizedOrigin(currentURL)) == websiteOrigin else {
            return "wrong-origin"
        }

        let function = """
        if (window.location.origin !== websiteOrigin) {
            return 'wrong-origin';
        }

        const isVisible = (element) => {
            const style = window.getComputedStyle(element);
            return element.getClientRects().length > 0
                && style.display !== 'none'
                && style.visibility !== 'hidden'
                && !element.disabled
                && !element.readOnly;
        };

        const findField = (root, selectors) => {
            for (const selector of selectors) {
                const field = Array.from(root.querySelectorAll(selector)).find(isVisible);
                if (field) return field;
            }
            return null;
        };

        const passwordFields = Array.from(document.querySelectorAll('input[type="password"]'))
            .filter(isVisible);
        const passwordField = passwordFields.find(field => field.autocomplete === 'current-password')
            || passwordFields.find(field => field.autocomplete !== 'new-password'
                && field.autocomplete !== 'one-time-code');
        if (!passwordField) return 'password-field-not-found';

        const form = passwordField.closest('form') || document;
        const usernameSelectors = [
            'input[autocomplete="username"]',
            'input[autocomplete="email"]',
            'input[autocomplete="tel"]',
            'input[type="email"]',
            'input[type="tel"]',
            'input[name*="user" i]',
            'input[id*="user" i]',
            'input[name*="email" i]',
            'input[id*="email" i]',
            'input[name*="account" i]',
            'input[id*="account" i]',
            'input[name*="phone" i]',
            'input[id*="phone" i]'
        ];
        const usernameField = findField(form, usernameSelectors)
            || findField(document, usernameSelectors);
        if (!usernameField) return 'username-field-not-found';

        const setValue = (field, value) => {
            const setter = Object.getOwnPropertyDescriptor(
                window.HTMLInputElement.prototype,
                'value'
            ).set;
            setter.call(field, value);
            field.dispatchEvent(new Event('input', { bubbles: true }));
            field.dispatchEvent(new Event('change', { bubbles: true }));
        };

        setValue(usernameField, username);
        setValue(passwordField, password);
        return 'filled';
        """

        guard let result = try await webView.callAsyncJavaScript(
            function,
            arguments: [
                "websiteOrigin": websiteOrigin,
                "username": username,
                "password": password
            ],
            in: nil,
            contentWorld: .page
        ) as? String else {
            throw PortalLoginAutofillError.invalidResponse
        }

        return result
    }

    private static func successMessage(for result: String) throws -> String {
        switch result {
        case "filled":
            return "已填入登录账号和密码，请检查后手动提交。"
        case "wrong-origin":
            throw PortalLoginAutofillError.wrongOrigin
        case "username-field-not-found":
            throw PortalLoginAutofillError.usernameFieldNotFound
        case "password-field-not-found":
            throw PortalLoginAutofillError.passwordFieldNotFound
        default:
            throw PortalLoginAutofillError.invalidResponse
        }
    }
}

private enum PortalLoginAutofillError: LocalizedError {
    case wrongOrigin
    case usernameFieldNotFound
    case passwordFieldNotFound
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .wrongOrigin:
            return "当前页面与已登记官网不在同一来源，已阻止填入凭据。"
        case .usernameFieldNotFound:
            return "没有识别到登录账号输入框，请检查当前是否为登录页面。"
        case .passwordFieldNotFound:
            return "没有识别到当前密码输入框。注册或密码重置表单不会自动填入。"
        case .invalidResponse:
            return "网页登录页面没有返回有效的填入状态。"
        }
    }
}
