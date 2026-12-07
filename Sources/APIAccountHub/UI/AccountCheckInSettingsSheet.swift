import SwiftUI

struct AccountCheckInSettingsSheet: View {
    let account: ProviderAccount
    let onSave: (AccountCheckInSettings) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var settings: AccountCheckInSettings
    @State private var errorMessage: String?

    init(account: ProviderAccount, onSave: @escaping (AccountCheckInSettings) throws -> Void) {
        self.account = account
        self.onSave = onSave
        _settings = State(initialValue: account.checkInSettings ?? AccountCheckInSettings())
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(account.name) {
                    Toggle("每日自动签到", isOn: $settings.isEnabled)
                        .tint(HubTheme.accent)
                    DatePicker("执行时间", selection: scheduledTime, displayedComponents: .hourAndMinute)
                        .disabled(!settings.isEnabled)
                    Picker("签到方式", selection: $settings.mode) {
                        ForEach(AccountCheckInMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    Text(modeDescription)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if settings.mode != .background {
                    Section("网页签到") {
                        TextField("签到页面（选填）", text: $settings.pagePath, prompt: Text("/console/personal"))
                            .textFieldStyle(.roundedBorder)
                        TextField("按钮 CSS 选择器（选填）", text: $settings.buttonSelector, prompt: Text("button[data-action=checkin]"))
                            .textFieldStyle(.roundedBorder)
                        Text("留空会自动查找官网内的签到入口与按钮。特殊站点可指定页面和按钮。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Section {
                    Text("请先通过此账号的网页登录完成登录。应用运行期间按系统时区执行，错过时间会在下次打开时补执行。遇到登录失效或人机验证时会提示处理。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("支持 New API、星驰 API、Sub2API Pro 和 APIfuli 的已知接口。星驰需网页登录。AgentRouter 会自动退出站点并启动 GitHub 重新登录；需要密码或验证时，请在此账号的网页登录窗口继续。标准 Sub2API 没有统一签到接口。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let errorMessage {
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
                Button("保存签到设置", action: save)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(HubTheme.accent)
            }
            .padding(18)
        }
        .frame(minWidth: 500, idealWidth: 560, minHeight: 440, idealHeight: 540)
        .onChange(of: settings) { _, _ in errorMessage = nil }
    }

    private var modeDescription: String {
        switch settings.mode {
        case .automatic: "优先识别 New API、星驰 API、Sub2API Pro 或 APIfuli 的签到接口。AgentRouter 会启动 GitHub 重新登录领取额度。"
        case .page: "在账号的独立网页会话中查找并点击签到按钮，可在网页登录窗口内查看过程。"
        case .background: "使用账号的隔离网页会话执行签到。AgentRouter 会启动 GitHub 重新登录，交互验证需在网页登录窗口完成。"
        }
    }

    private var scheduledTime: Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: settings.hour, minute: settings.minute, second: 0, of: .now) ?? .now
        } set: { value in
            settings.hour = Calendar.current.component(.hour, from: value)
            settings.minute = Calendar.current.component(.minute, from: value)
        }
    }

    private func save() {
        do {
            try onSave(settings.validated())
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
