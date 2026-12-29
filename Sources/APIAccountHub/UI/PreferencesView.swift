import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct PreferencesView: View {
    @ObservedObject var store: AccountStore
    @ObservedObject var updater: AppUpdater
    @StateObject private var launchAtLogin = LaunchAtLoginManager()
    @State private var exportPassword = ""
    @State private var exportPasswordConfirmation = ""
    @State private var importPassword = ""
    @State private var encryptedBackup: Data?
    @State private var backupSummary: BackupSummary?
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var launchErrorMessage: String?
    @State private var isBusy = false
    @State private var confirmsRestore = false
    @State private var balanceProbeEnabled = false
    @State private var balanceProbeIntervalHours = 24
    @State private var balanceProbeMessage: String?
    @State private var balanceProbeError: String?

    var body: some View {
        Form {
            Section("软件更新") {
                Toggle("自动检查更新", isOn: $updater.automaticallyChecksForUpdates)

                Text("应用会在后台检查 GitHub 上的新版本，下载和安装前会显示更新内容并征求确认。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack {
                    Text("当前版本")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(appVersion)
                        .monospacedDigit()
                }
                .font(.caption)

                Button("立即检查更新", action: updater.checkForUpdates)
            }

            Section("自动签到") {
                Toggle("登录 macOS 时启动应用", isOn: launchAtLoginBinding)
                    .disabled(!launchAtLogin.isAvailable || isBusy)

                Text(launchAtLogin.statusDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if launchAtLogin.requiresApproval {
                    Button("打开 macOS 登录项设置", action: launchAtLogin.openSystemSettings)
                }

                if let launchErrorMessage {
                    Label(launchErrorMessage, systemImage: "exclamationmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text("每日自动签到由应用运行时的后台任务执行。应用退出或 Mac 休眠期间会暂停，到期后重新打开应用时会检查当天是否需要补执行。登录项可以让应用在你登录 macOS 后启动。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("余额探测") {
                Toggle("开启定时余额探测", isOn: $balanceProbeEnabled)
                    .disabled(isBusy)

                Picker("探测周期", selection: $balanceProbeIntervalHours) {
                    ForEach(BalanceProbeSettings.intervalOptions, id: \.self) { hours in
                        Text("每 \(hours) 小时").tag(hours)
                    }
                }
                .disabled(isBusy)

                Text("探测会复用各账号独立的官网网页登录会话，只读取余额，不改动 API Key。应用运行且 Mac 唤醒时执行；登录启动可帮助它在你登录后运行。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack {
                    Button("保存探测设置", action: saveBalanceProbeSettings)
                        .disabled(isBusy)
                    Button("立即探测全部账号", action: probeAllBalances)
                        .disabled(isBusy || !store.probingBalanceAccountIDs.isEmpty || !hasBalanceProbeAccounts)
                }

                if let balanceProbeMessage {
                    Label(balanceProbeMessage, systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let balanceProbeError {
                    Label(balanceProbeError, systemImage: "exclamationmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section("加密备份") {
                Text("将站点、账号、API Key、登录凭据和设置保存为加密文件。恢复时会先预览内容，再由你确认替换当前资料。请保管好备份密码，应用无法找回。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                SecureField("备份密码（至少 12 个字符）", text: $exportPassword)
                    .textFieldStyle(HubTextFieldStyle())
                    .disabled(isBusy)
                SecureField("再次输入备份密码", text: $exportPasswordConfirmation)
                    .textFieldStyle(HubTextFieldStyle())
                    .disabled(isBusy)

                if !exportPasswordConfirmation.isEmpty && exportPassword != exportPasswordConfirmation {
                    Text("两次输入的备份密码不一致。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button(action: exportBackup) {
                    if isBusy {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("导出加密备份", systemImage: "square.and.arrow.up")
                    }
                }
                .disabled(isBusy || exportPassword.count < 12 || exportPassword != exportPasswordConfirmation)

                Divider()

                SecureField("恢复备份密码", text: $importPassword)
                    .textFieldStyle(HubTextFieldStyle())
                    .disabled(isBusy)

                HStack {
                    Button("选择并检查备份文件", action: selectBackup)
                        .disabled(isBusy || importPassword.isEmpty)

                    if backupSummary != nil {
                        Button(role: .destructive) {
                            confirmsRestore = true
                        } label: {
                            if isBusy {
                                ProgressView().controlSize(.small)
                            } else {
                                Text("覆盖并恢复")
                            }
                        }
                        .disabled(isBusy || encryptedBackup == nil)
                    }
                }

                if let backupSummary {
                    Text("备份内容：\(backupSummary.providerCount) 个中转站、\(backupSummary.communitySiteCount) 个公益站目录项、\(backupSummary.accountCount) 个账号、\(backupSummary.keyCount) 个 API Key。恢复会替换当前资料。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let statusMessage {
                    Label(statusMessage, systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section("本地凭据") {
                Text("密码和 API Key 保存在当前 macOS 用户的本地凭据文件中，目录权限为 700、文件权限为 600。日常凭据文件内容未加密，同一用户运行的程序仍可能读取。导出的备份使用独立密码加密。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .buttonStyle(HubButtonStyle())
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .top, spacing: 0) {
            HubSheetHeading(title: "设置与备份", symbol: "gearshape.fill")
                .padding(.bottom, 12)
        }
        .background { HubBackdrop() }
        .tint(HubTheme.accent)
        .frame(minWidth: 520, idealWidth: 580, minHeight: 560, idealHeight: 640)
        .confirmationDialog(
            "替换当前所有资料？",
            isPresented: $confirmsRestore,
            titleVisibility: .visible
        ) {
            Button("替换并恢复备份", role: .destructive, action: restoreBackup)
            Button("取消", role: .cancel) {}
        } message: {
            Text("当前中转站、账号和密钥将由备份内容替换。恢复后的账号需要重新网页登录。")
        }
        .onChange(of: importPassword) { _, _ in
            encryptedBackup = nil
            backupSummary = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            launchAtLogin.refresh()
        }
        .onAppear {
            balanceProbeEnabled = store.balanceProbeSettings.isEnabled
            balanceProbeIntervalHours = store.balanceProbeSettings.intervalHours
        }
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { launchAtLogin.isEnabled },
            set: { enabled in
                do {
                    try launchAtLogin.setEnabled(enabled)
                    launchErrorMessage = nil
                } catch {
                    launchErrorMessage = error.localizedDescription
                }
            }
        )
    }

    private func saveBalanceProbeSettings() {
        do {
            try store.updateBalanceProbeSettings(BalanceProbeSettings(
                isEnabled: balanceProbeEnabled,
                intervalHours: balanceProbeIntervalHours
            ))
            balanceProbeMessage = balanceProbeEnabled
                ? "已开启余额探测，每 \(balanceProbeIntervalHours) 小时检查一次。"
                : "已关闭定时余额探测。"
            balanceProbeError = nil
        } catch {
            balanceProbeError = error.localizedDescription
            balanceProbeMessage = nil
        }
    }

    private func probeAllBalances() {
        isBusy = true
        balanceProbeMessage = nil
        balanceProbeError = nil
        Task { @MainActor in
            defer { isBusy = false }
            do {
                let failures = try await store.probeAllBalances()
                let eligibleCount = store.providers.filter { $0.websiteURL != nil }
                    .reduce(0) { $0 + $1.accounts.count }
                let successes = eligibleCount - failures.count
                if failures.isEmpty {
                    balanceProbeMessage = "已完成 \(successes) 个账号的余额探测。"
                } else {
                    balanceProbeError = "探测完成，\(failures.count) 个账号未成功；\(failures.values.prefix(2).joined(separator: "；"))"
                    balanceProbeMessage = "成功读取 \(successes) 个账号。"
                }
            } catch {
                balanceProbeError = error.localizedDescription
            }
        }
    }

    private var hasBalanceProbeAccounts: Bool {
        store.providers.contains { $0.websiteURL != nil && !$0.accounts.isEmpty }
    }

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "未知"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        return build.map { "\(version)（\($0)）" } ?? version
    }

    private func exportBackup() {
        guard exportPassword == exportPasswordConfirmation else {
            errorMessage = "两次输入的备份密码不一致。"
            return
        }
        isBusy = true
        errorMessage = nil
        statusMessage = nil

        Task { @MainActor in
            defer { isBusy = false }
            do {
                let data = try await store.makeEncryptedBackup(password: exportPassword)
                let panel = NSSavePanel()
                let filenameDate = DateFormatter()
                filenameDate.locale = Locale(identifier: "en_US_POSIX")
                filenameDate.dateFormat = "yyyyMMdd-HHmmss"
                panel.nameFieldStringValue = "API账号聚合备份-\(filenameDate.string(from: .now)).iapibackup"
                panel.allowedContentTypes = [backupFileType]
                panel.canCreateDirectories = true
                guard panel.runModal() == .OK, let url = panel.url else { return }
                try data.write(to: url, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                statusMessage = "加密备份已保存。请妥善保管备份密码。"
                exportPassword = ""
                exportPasswordConfirmation = ""
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func selectBackup() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [backupFileType]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        isBusy = true
        errorMessage = nil
        statusMessage = nil
        Task { @MainActor in
            defer { isBusy = false }
            do {
                let data = try BackupArchive.read(from: url)
                let summary = try await store.previewEncryptedBackup(data, password: importPassword)
                encryptedBackup = data
                backupSummary = summary
                statusMessage = "备份密码正确，内容校验通过。"
            } catch {
                encryptedBackup = nil
                backupSummary = nil
                errorMessage = error.localizedDescription
            }
        }
    }

    private func restoreBackup() {
        guard let backupData = encryptedBackup else { return }
        isBusy = true
        errorMessage = nil
        statusMessage = nil
        Task { @MainActor in
            defer { isBusy = false }
            do {
                let summary = try await store.restoreEncryptedBackup(backupData, password: importPassword)
                backupSummary = nil
                encryptedBackup = nil
                importPassword = ""
                statusMessage = "已恢复 \(summary.providerCount) 个中转站、\(summary.communitySiteCount) 个公益站目录项、\(summary.accountCount) 个账号和 \(summary.keyCount) 个 API Key。"
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private var backupFileType: UTType {
        UTType(filenameExtension: "iapibackup") ?? .data
    }
}

@MainActor
private final class LaunchAtLoginManager: ObservableObject {
    @Published private(set) var status = SMAppService.mainApp.status

    var isAvailable: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }

    var isEnabled: Bool {
        status == .enabled || status == .requiresApproval
    }

    var requiresApproval: Bool {
        status == .requiresApproval
    }

    var statusDescription: String {
        guard isAvailable else {
            return "从打包后的 API账号聚合.app 运行时可以设置登录项。"
        }
        switch status {
        case .enabled:
            return "应用已加入 macOS 登录项。"
        case .requiresApproval:
            return "macOS 需要在登录项设置中批准启动。"
        case .notRegistered:
            return "应用不会在 macOS 登录时自动启动。"
        case .notFound:
            return "当前应用包未被 macOS 识别为可注册的登录项。"
        @unknown default:
            return "无法读取 macOS 登录项状态。"
        }
    }

    func setEnabled(_ enabled: Bool) throws {
        guard isAvailable else { return }
        defer { refresh() }
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    func refresh() {
        status = SMAppService.mainApp.status
    }

    func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
