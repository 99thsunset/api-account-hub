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
        password: String,
        autoSubmit: Bool = false
    ) async throws -> String? {
        let result = try await evaluateLoginForm(
            using: webView,
            websiteURL: websiteURL,
            username: username,
            password: password,
            autoSubmit: autoSubmit
        )
        switch result {
        case "filled", "submitted", "needs-consent", "needs-verification", "submit-unavailable":
            return try successMessage(for: result)
        case "wrong-origin", "not-login-page", "username-field-not-found",
             "password-field-not-found", "fields-disabled":
            return nil
        default:
            throw PortalLoginAutofillError.invalidResponse
        }
    }

    private static func evaluateLoginForm(
        using webView: WKWebView,
        websiteURL: String,
        username: String,
        password: String,
        autoSubmit: Bool = false
    ) async throws -> String {
        let websiteOrigin = try EndpointAddress.normalizedOrigin(websiteURL)
        guard let currentURL = webView.url?.absoluteString,
              (try? EndpointAddress.normalizedOrigin(currentURL)) == websiteOrigin else {
            return "wrong-origin"
        }

        guard let source = Self.scriptSource else {
            throw PortalLoginAutofillError.resourceUnavailable
        }
        let function = source + "\nreturn await fillPortalCredentials(websiteOrigin, username, password, autoSubmit);"
        guard let result = try await webView.callAsyncJavaScript(
            function,
            arguments: [
                "websiteOrigin": websiteOrigin,
                "username": username,
                "password": password,
                "autoSubmit": autoSubmit
            ],
            in: nil,
            contentWorld: .page
        ) as? String else {
            throw PortalLoginAutofillError.invalidResponse
        }
        return result
    }

    private static var scriptSource: String? {
        var roots = [Bundle.main.resourceURL, Bundle.main.bundleURL].compactMap { $0 }
        var parent = Bundle.main.bundleURL
        for _ in 0..<4 {
            parent = parent.deletingLastPathComponent()
            roots.append(parent)
            roots.append(parent.appendingPathComponent("Resources", isDirectory: true))
        }
        for root in roots {
            let directURL = root.appendingPathComponent("PortalLogin.js")
            if let source = try? String(contentsOf: directURL, encoding: .utf8) {
                return source
            }
            let bundleURL = root.appendingPathComponent("APIAccountHub_APIAccountHub.bundle", isDirectory: true)
                .appendingPathComponent("PortalLogin.js")
            if let source = try? String(contentsOf: bundleURL, encoding: .utf8) {
                return source
            }
        }
        return nil
    }

    private static func successMessage(for result: String) throws -> String {
        switch result {
        case "filled":
            return "已填入登录账号和密码，请检查后手动提交。"
        case "submitted":
            return "已安全提交登录表单。如站点要求验证，请按页面提示手动完成。"
        case "needs-consent":
            return "已填入凭据；请先手动同意站点协议，再重新尝试登录。"
        case "needs-verification":
            return "已填入凭据；请先手动完成验证码，再重新尝试登录。"
        case "submit-unavailable":
            return "已填入凭据，但未识别到安全可用的登录按钮，请手动提交。"
        case "wrong-origin":
            throw PortalLoginAutofillError.wrongOrigin
        case "fields-disabled":
            throw PortalLoginAutofillError.fieldsDisabled
        case "username-field-not-found", "not-login-page":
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
    case fieldsDisabled
    case resourceUnavailable
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .wrongOrigin:
            return "当前页面与已登记官网不在同一来源，已阻止填入凭据。"
        case .usernameFieldNotFound:
            return "没有识别到登录账号输入框，请检查当前是否为登录页面。"
        case .passwordFieldNotFound:
            return "没有识别到当前密码输入框。注册或密码重置表单不会自动填入。"
        case .fieldsDisabled:
            return "登录输入框当前不可编辑；请先处理页面协议或验证后重试。"
        case .resourceUnavailable:
            return "登录辅助资源不可用，请重启应用后重试。"
        case .invalidResponse:
            return "网页登录页面没有返回有效的填入状态。"
        }
    }
}
