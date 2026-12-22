import SwiftUI

struct AccountEditorDraft {
    var name: String
    var loginUsername: String
    var loginPassword: String?
    var clearLoginPassword: Bool
    var autoLoginEnabled: Bool
    var agentRouterGitHubSettings: AgentRouterGitHubSettings?
    var githubPassword: String?
    var githubTOTPSecret: String?
    var clearGitHubPassword: Bool
    var clearGitHubTOTPSecret: Bool
}

struct AccountEditorSheet: View {
    let existingAccount: ProviderAccount?
    let hasSavedPassword: Bool
    let supportsAutoLoginSubmission: Bool
    let isAgentRouterProvider: Bool
    let hasSavedGitHubPassword: Bool
    let hasSavedGitHubTOTPSecret: Bool
    let onSave: (AccountEditorDraft) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var loginUsername: String
    @State private var loginPassword = ""
    @State private var clearsLoginPassword = false
    @State private var autoLoginEnabled: Bool
    @State private var isGitHubLoginEnabled: Bool
    @State private var gitHubUsername: String
    @State private var gitHubPassword = ""
    @State private var gitHubTOTPSecret = ""
    @State private var clearsGitHubPassword = false
    @State private var clearsGitHubTOTPSecret = false
    @State private var errorMessage: String?

    init(
        existingAccount: ProviderAccount?,
        hasSavedPassword: Bool,
        supportsAutoLoginSubmission: Bool,
        isAgentRouterProvider: Bool,
        hasSavedGitHubPassword: Bool,
        hasSavedGitHubTOTPSecret: Bool,
        onSave: @escaping (AccountEditorDraft) throws -> Void
    ) {
        self.existingAccount = existingAccount
        self.hasSavedPassword = hasSavedPassword
        self.supportsAutoLoginSubmission = supportsAutoLoginSubmission
        self.isAgentRouterProvider = isAgentRouterProvider
        self.hasSavedGitHubPassword = hasSavedGitHubPassword
        self.hasSavedGitHubTOTPSecret = hasSavedGitHubTOTPSecret
        self.onSave = onSave
        _name = State(initialValue: existingAccount?.name ?? "")
        _loginUsername = State(initialValue: existingAccount?.loginUsername ?? "")
        _autoLoginEnabled = State(initialValue: existingAccount?.autoLoginEnabled ?? false)
        _isGitHubLoginEnabled = State(initialValue: existingAccount?.agentRouterGitHubSettings?.isEnabled ?? false)
        _gitHubUsername = State(initialValue: existingAccount?.agentRouterGitHubSettings?.username ?? "")
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("账号资料") {
                    TextField("账号名称（例如：个人、团队）", text: $name)
                        .textFieldStyle(.roundedBorder)

                    TextField("登录账号、邮箱或手机号（选填）", text: $loginUsername)
                        .textFieldStyle(.roundedBorder)

                    SecureField(
                        existingAccount == nil ? "登录密码（选填）" : "输入新密码，留空则保留当前密码",
                        text: $loginPassword
                    )
                    .textFieldStyle(.roundedBorder)

                    if existingAccount != nil, hasSavedPassword {
                        Toggle("删除已保存的登录密码", isOn: $clearsLoginPassword)
                            .tint(HubTheme.accent)
                    }

                    Text("登录密码保存在本机凭据库。一个账号可以添加多条 API Key。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if supportsAutoLoginSubmission {
                        Toggle("允许自动登录", isOn: $autoLoginEnabled)
                            .tint(HubTheme.accent)
                        Text("默认仅填入凭据。开启后在此站点登录页自动提交；服务协议和人机验证仍需你手动完成。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if isAgentRouterProvider {
                    Section("AgentRouter GitHub 凭据") {
                        Toggle("自动填写已保存的 GitHub 凭据", isOn: $isGitHubLoginEnabled)
                            .tint(HubTheme.accent)

                        TextField("GitHub 用户名或邮箱", text: $gitHubUsername)
                            .textFieldStyle(.roundedBorder)
                            .textContentType(.username)

                        SecureField(
                            hasSavedGitHubPassword ? "GitHub 密码（留空保留当前密码）" : "GitHub 密码（选填）",
                            text: $gitHubPassword
                        )
                        .textFieldStyle(.roundedBorder)
                        .textContentType(.password)

                        if hasSavedGitHubPassword {
                            Toggle("删除已保存的 GitHub 密码", isOn: $clearsGitHubPassword)
                                .tint(HubTheme.accent)
                        }

                        SecureField(
                            hasSavedGitHubTOTPSecret ? "Google Authenticator 密钥（Base32，留空保留）" : "Google Authenticator 密钥（Base32，可选）",
                            text: $gitHubTOTPSecret
                        )
                        .textFieldStyle(.roundedBorder)

                        if hasSavedGitHubTOTPSecret {
                            Toggle("删除已保存的二次验证密钥", isOn: $clearsGitHubTOTPSecret)
                                .tint(HubTheme.accent)
                        }

                        Text("签到时会优先使用此账号内置浏览器中的 GitHub 会话。开启后，GitHub 登录页可自动填写已保存的账号密码和 TOTP 密钥；额外安全验证仍需手动完成。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存账号", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(18)
        }
        .frame(minWidth: 500, idealWidth: 580, maxWidth: 680, minHeight: 430)
        .onChange(of: name) { _, _ in errorMessage = nil }
        .onChange(of: loginUsername) { _, _ in errorMessage = nil }
        .onChange(of: loginPassword) { _, newValue in
            errorMessage = nil
            if !newValue.isEmpty {
                clearsLoginPassword = false
            }
        }
        .onChange(of: gitHubPassword) { _, newValue in
            errorMessage = nil
            if !newValue.isEmpty { clearsGitHubPassword = false }
        }
        .onChange(of: gitHubTOTPSecret) { _, newValue in
            errorMessage = nil
            if !newValue.isEmpty { clearsGitHubTOTPSecret = false }
        }
    }

    private func save() {
        do {
            try onSave(
                AccountEditorDraft(
                    name: name,
                    loginUsername: loginUsername,
                    loginPassword: loginPassword.isEmpty ? nil : loginPassword,
                    clearLoginPassword: clearsLoginPassword,
                    autoLoginEnabled: supportsAutoLoginSubmission && autoLoginEnabled,
                    agentRouterGitHubSettings: isAgentRouterProvider
                        ? AgentRouterGitHubSettings(
                            isEnabled: isGitHubLoginEnabled,
                            username: gitHubUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? nil
                                : gitHubUsername.trimmingCharacters(in: .whitespacesAndNewlines)
                        )
                        : nil,
                    githubPassword: gitHubPassword.isEmpty ? nil : gitHubPassword,
                    githubTOTPSecret: gitHubTOTPSecret.isEmpty ? nil : gitHubTOTPSecret,
                    clearGitHubPassword: clearsGitHubPassword,
                    clearGitHubTOTPSecret: clearsGitHubTOTPSecret
                )
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
