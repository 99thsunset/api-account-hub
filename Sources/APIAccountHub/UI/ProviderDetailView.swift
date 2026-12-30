import AppKit
import SwiftUI

struct ProviderDetailView: View {
    let provider: RelayProvider
    @ObservedObject var store: AccountStore
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State var accountSearch = ""
    @State var accountScope = WorkbenchFilter.Scope.all
    @State private var editorRoute: DetailEditorRoute?
    @State private var pendingDeletion: DetailDeletion?
    @State private var errorMessage: String?
    @State private var showsError = false
    @State private var copiedItem: String?
    @State private var showsBatchCheckIn = false
    @State private var accountColumnCount = 1

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HubTheme.Layout.sectionSpacing) {
                providerHeader
                HubSummary(providers: [provider], isDetail: true, showsPending: accountScope == .pending) {
                    accountScope = accountScope == .pending ? .all : .pending
                }
                providerInfoCard
                accountsSection
            }
            .hubPage()
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    editorRoute = .syncSettings
                } label: {
                    Label("同步设置", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(HubButtonStyle(iconOnly: true))
                .labelStyle(.iconOnly)
                .help("同步设置")

                Menu {
                    Button("编辑站点资料", systemImage: "pencil", action: onEdit)
                    Button("删除中转站", systemImage: "trash", role: .destructive, action: onDelete)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .hubIconMenu()
                .help("中转站操作")
                .accessibilityLabel("中转站操作")
            }
        }
        .sheet(item: $editorRoute) { route in
            switch route.content {
            case let .account(account):
                AccountEditorSheet(
                    existingAccount: account,
                    hasSavedPassword: account.map {
                        store.loginPasswordAvailability[$0.id] == .saved
                    } ?? false,
                    supportsAutoLoginSubmission: supportsAutoLoginSubmission,
                    isAgentRouterProvider: isAgentRouterProvider,
                    hasSavedGitHubPassword: account.map {
                        store.githubPasswordAvailability[$0.id] == .saved
                    } ?? false,
                    hasSavedGitHubTOTPSecret: account.map {
                        store.githubTOTPAvailability[$0.id] == .saved
                    } ?? false
                ) { draft in
                    if let account {
                        try store.updateAccount(
                            providerID: provider.id,
                            accountID: account.id,
                            name: draft.name,
                            loginUsername: draft.loginUsername,
                            loginPassword: draft.loginPassword,
                            clearLoginPassword: draft.clearLoginPassword,
                            autoLoginEnabled: draft.autoLoginEnabled,
                            agentRouterGitHubSettings: draft.agentRouterGitHubSettings,
                            githubPassword: draft.githubPassword,
                            githubTOTPSecret: draft.githubTOTPSecret,
                            clearGitHubPassword: draft.clearGitHubPassword,
                            clearGitHubTOTPSecret: draft.clearGitHubTOTPSecret
                        )
                    } else {
                        try store.addAccount(
                            providerID: provider.id,
                            name: draft.name,
                            loginUsername: draft.loginUsername,
                            loginPassword: draft.loginPassword,
                            autoLoginEnabled: draft.autoLoginEnabled,
                            agentRouterGitHubSettings: draft.agentRouterGitHubSettings,
                            githubPassword: draft.githubPassword,
                            githubTOTPSecret: draft.githubTOTPSecret
                        )
                        accountSearch = ""
                        accountScope = .all
                    }
                }

            case let .login(account):
                PortalLoginSheet(
                    provider: provider,
                    account: account,
                    canFillCredentials: account.loginUsername != nil
                        && store.loginPasswordAvailability[account.id] == .saved,
                    onFill: { webView in
                        try await store.fillLoginCredentials(
                            providerID: provider.id,
                            accountID: account.id,
                            using: webView
                        )
                    },
                    onAutoFill: { webView in
                        try await store.automaticallyFillLoginCredentials(
                            providerID: provider.id,
                            accountID: account.id,
                            using: webView
                        )
                    },
                    onSync: { webView, capturedResponses in
                        try await store.synchronizeFromPortal(
                            providerID: provider.id,
                            accountID: account.id,
                            using: webView,
                            capturedResponses: capturedResponses
                        )
                    },
                    onCheckIn: { webView in
                        try await store.checkIn(providerID: provider.id, accountID: account.id, using: webView)
                    },
                    onSaveSyncSettings: { settings in
                        try store.updatePortalSyncSettings(providerID: provider.id, settings: settings)
                    }
                )

            case .syncSettings:
                PortalSyncSettingsSheet(provider: provider) { settings in
                    try store.updatePortalSyncSettings(providerID: provider.id, settings: settings)
                }

            case let .checkInSettings(account):
                AccountCheckInSettingsSheet(account: account) { settings in
                    try store.updateCheckInSettings(providerID: provider.id, accountID: account.id, settings: settings)
                }

            case let .key(accountID, key):
                KeyEditorSheet(existingKey: key) { name, secret, isEnabled in
                    if let key {
                        try store.updateKey(
                            providerID: provider.id,
                            accountID: accountID,
                            keyID: key.id,
                            name: name,
                            isEnabled: isEnabled,
                            replacementSecret: secret
                        )
                    } else {
                        try store.addKey(
                            providerID: provider.id,
                            accountID: accountID,
                            name: name,
                            secret: secret ?? ""
                        )
                    }
                }
            }
        }
        .sheet(isPresented: $showsBatchCheckIn) {
            BatchCheckInSheet(store: store, providerID: provider.id, initialAccountIDs: Set(visibleAccounts.map(\.id)))
        }
        .confirmationDialog(
            deletionTitle,
            isPresented: isConfirmingDeletion,
            titleVisibility: .visible
        ) {
            if case let .account(account) = pendingDeletion {
                Button("删除账号和其中的密钥", role: .destructive) {
                    perform { try store.removeAccount(providerID: provider.id, accountID: account.id) }
                    pendingDeletion = nil
                }
            } else if case let .key(accountID, key) = pendingDeletion {
                Button("删除 API Key", role: .destructive) {
                    perform {
                        try store.removeKey(
                            providerID: provider.id,
                            accountID: accountID,
                            keyID: key.id
                        )
                    }
                    pendingDeletion = nil
                }
            }
            Button("取消", role: .cancel) { pendingDeletion = nil }
        } message: {
            Text(deletionMessage)
        }
        .alert("操作失败", isPresented: $showsError) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "请重试。")
        }
    }

    private var supportsAutoLoginSubmission: Bool {
        guard let websiteURL = provider.websiteURL,
              let origin = try? EndpointAddress.normalizedOrigin(websiteURL) else { return false }
        return ["https://aiapi.52pojie.xyz", "https://jarvisai.to"].contains(origin)
    }

    private var isAgentRouterProvider: Bool {
        if provider.name.localizedCaseInsensitiveContains("agentrouter") {
            return true
        }
        guard let websiteURL = provider.websiteURL,
            let host = URL(string: websiteURL)?.host?.lowercased()
        else {
            return false
        }
        return host == "agentrouter.org"
            || host.hasSuffix(".agentrouter.org")
            || host == "ps.air-outer.com"
            || host.hasSuffix(".ps.air-outer.com")
    }

    private var providerHeader: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: HubTheme.Layout.cardSpacing) {
                HubPageTitle(title: provider.name).help(provider.name)
                Spacer(minLength: 0)
                accountSectionActions.fixedSize()
            }
            VStack(alignment: .leading, spacing: 16) {
                HubPageTitle(title: provider.name).help(provider.name)
                accountSectionActions
            }
        }
    }

    private var providerInfoCard: some View {
        VStack(alignment: .leading, spacing: HubTheme.Layout.controlSpacing) {
            addressRow(title: "API 地址", symbol: "network", value: provider.baseURL)
            Divider()
            HStack(spacing: 12) {
                if let website = provider.websiteURL {
                    addressRow(title: "站点官网", symbol: "globe", value: website)
                    websiteLoginAction
                        .buttonStyle(HubButtonStyle())
                } else {
                    Text("尚未设置站点官网").foregroundStyle(.secondary)
                    Spacer()
                    Button("补充官网地址", action: onEdit)
                        .buttonStyle(HubButtonStyle())
                }
            }
            .frame(minHeight: HubTheme.Layout.controlHeight)
            if [provider.baseURL, provider.websiteURL].contains(where: { $0?.lowercased().hasPrefix("http:") == true }) {
                Label("HTTP 连接会明文传输登录资料或 API Key，请确认网络可信。", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(HubTheme.accent)
            }
        }
        .padding(.horizontal, HubTheme.Layout.cardPadding)
        .padding(.vertical, HubTheme.Layout.cardSpacing)
        .hubPanel()
    }

    @ViewBuilder
    private var websiteLoginAction: some View {
        if provider.accounts.isEmpty {
            Button {
                editorRoute = .account(nil)
            } label: {
                Label("添加登录账号", systemImage: "person.badge.plus")
                    .modifier(HubTheme.scaledFont(size: 12, weight: .semibold))
            }
        } else if provider.accounts.count == 1, let account = provider.accounts.first {
            Button {
                editorRoute = .login(account)
            } label: {
                Label("网页登录", systemImage: "globe")
                    .modifier(HubTheme.scaledFont(size: 12, weight: .semibold))
            }
        } else {
            Menu {
                ForEach(provider.accounts) { account in
                    Button {
                        editorRoute = .login(account)
                    } label: {
                        Label(account.name, systemImage: "person.crop.circle")
                    }
                }
            } label: {
                Label("选择账号登录", systemImage: "globe")
                    .modifier(HubTheme.scaledFont(size: 12, weight: .semibold))
            }
        }
    }

    private func addressRow(title: String, symbol: String, value: String) -> some View {
        HStack(spacing: HubTheme.Layout.cardSpacing) {
            Label(title, systemImage: symbol).foregroundStyle(.secondary).frame(width: 86, alignment: .leading)
            Text(value)
                .font(.system(.body, design: .monospaced))
                .lineLimit(1).truncationMode(.middle)
                .textSelection(.enabled).help(value)
                .frame(maxWidth: .infinity, alignment: .leading)
            HubCopyButton(title: "复制\(title)", value: value, iconOnly: true)
        }
    }

    private var visibleAccounts: [ProviderAccount] {
        let filter = WorkbenchFilter(accountSearch, scope: accountScope)
        return provider.accounts.filter { filter.includes($0, in: provider) && filter.matches($0) }
    }

    private var accountsSection: some View {
        let accounts = visibleAccounts
        return VStack(alignment: .leading, spacing: HubTheme.Layout.cardSpacing) {
            if provider.accounts.isEmpty {
                emptyAccountState
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: HubTheme.Layout.controlSpacing + 4) {
                        Text("账号 \(accounts.count)")
                            .font(.system(size: 18, weight: .semibold))
                            .fixedSize()
                        Spacer(minLength: 0)
                        HubSearchField(prompt: "搜索账号或 Key 名称", text: $accountSearch)
                            .frame(maxWidth: 260)
                        accountScopePicker
                    }
                    VStack(alignment: .leading, spacing: HubTheme.Layout.controlSpacing) {
                        Text("账号 \(accounts.count)")
                            .font(.system(size: 18, weight: .semibold))
                        HStack(spacing: HubTheme.Layout.controlSpacing) {
                            HubSearchField(prompt: "搜索账号或 Key 名称", text: $accountSearch)
                                .frame(maxWidth: 260)
                            accountScopePicker
                        }
                    }
                }
                if accounts.isEmpty {
                    HubNoMatches {
                        accountSearch = ""
                        accountScope = .all
                    }
                }
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: HubTheme.Layout.cardSpacing, alignment: .top), count: accountColumnCount),
                    alignment: .leading,
                    spacing: HubTheme.Layout.cardSpacing
                ) {
                    ForEach(accounts) { account in
                        ProviderAccountCard(
                            provider: provider,
                            account: account,
                            store: store,
                            copiedItem: copiedItem,
                            isAgentRouterProvider: isAgentRouterProvider,
                            onAddKey: { editorRoute = .key(accountID: account.id, key: nil) },
                            onLogin: { editorRoute = .login(account) },
                            onCheckInSettings: { editorRoute = .checkInSettings(account) },
                            onEditAccount: { editorRoute = .account(account) },
                            onDeleteAccount: { pendingDeletion = .account(account) },
                            onEditKey: { key in editorRoute = .key(accountID: account.id, key: key) },
                            onDeleteKey: { key in pendingDeletion = .key(accountID: account.id, key: key) },
                            onCopy: copyAccountValue
                        )
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: Int.self) {
                    min(2, max(1, Int(($0.size.width + HubTheme.Layout.cardSpacing) / (360 + HubTheme.Layout.cardSpacing))))
                } action: { accountColumnCount = $0 }
            }
        }
    }

    private var accountScopePicker: some View {
        Picker("账号状态", selection: $accountScope) {
            ForEach(WorkbenchFilter.Scope.allCases, id: \.self) { scope in
                Text(scope.rawValue).tag(scope)
            }
        }
        .labelsHidden()
        .controlSize(.regular)
        .fixedSize()
    }

    private var accountSectionActions: some View {
        HStack(spacing: HubTheme.Layout.controlSpacing) {
            Button {
                showsBatchCheckIn = true
            } label: {
                Label(
                    store.batchCheckInProgress?.isRunning == true ? "查看签到进度" : "批量签到",
                    systemImage: "calendar.badge.checkmark"
                )
            }
            .buttonStyle(HubButtonStyle())
            .disabled(visibleAccounts.isEmpty && store.batchCheckInProgress?.isRunning != true)
            .help("默认勾选当前列表里可签到的账号")
            addAccountButton
        }
    }

    private var addAccountButton: some View {
        Button {
            editorRoute = .account(nil)
        } label: {
            Label("添加账号", systemImage: "plus")
        }
        .buttonStyle(HubButtonStyle(primary: true))
    }

    private var emptyAccountState: some View {
        ContentUnavailableView("还没有账号", systemImage: "person.crop.circle.badge.plus",
                               description: Text("添加账号后，即可在这里管理登录资料和 API Key。"))
            .frame(maxWidth: .infinity, minHeight: 170)
            .hubPanel()
    }

    private var deletionTitle: String {
        if case .account = pendingDeletion {
            return "删除这个账号？"
        }
        return "删除这个 API Key？"
    }

    private var deletionMessage: String {
        if case .account = pendingDeletion {
            return "该账号的登录密码和所属 API Key 会从应用列表及本机凭据库中删除。旧钥匙串条目会保留。"
        }
        return "该密钥会从列表和本机凭据库中删除。旧钥匙串条目会保留。"
    }

    private var isConfirmingDeletion: Binding<Bool> {
        Binding(
            get: { pendingDeletion != nil },
            set: { if !$0 { pendingDeletion = nil } }
        )
    }

    private func copyAccountValue(_ value: String, identifier: String) {
        copy(value, identifier: identifier)
    }

    private func copy(_ value: String, identifier: String) {
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(value, forType: .string) else {
            report(ClipboardError.writeFailed)
            return
        }

        copiedItem = identifier
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            if copiedItem == identifier {
                copiedItem = nil
            }
        }
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
        } catch {
            report(error)
        }
    }

    private func report(_ error: Error) {
        errorMessage = error.localizedDescription
        showsError = true
    }
}

private struct ProviderAccountCard: View {
    let provider: RelayProvider
    let account: ProviderAccount
    @ObservedObject var store: AccountStore
    let copiedItem: String?
    let isAgentRouterProvider: Bool
    let onAddKey: () -> Void
    let onLogin: () -> Void
    let onCheckInSettings: () -> Void
    let onEditAccount: () -> Void
    let onDeleteAccount: () -> Void
    let onEditKey: (APIKeyEntry) -> Void
    let onDeleteKey: (APIKeyEntry) -> Void
    let onCopy: (String, String) -> Void

    @State private var errorMessage: String?
    @State private var showsError = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsDetails = false
    @State private var keySearchText = ""
    @State private var keyFilter = APIKeyFilter.all
    @State private var selectedKeyIDs = Set<UUID>()
    @State private var showsCheckInRetry = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            compactSummary

            if showsDetails {
                Divider()
                    .padding(.vertical, 12)

                accountDetails
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, HubTheme.Layout.cardPadding)
        .padding(.vertical, HubTheme.Layout.cardSpacing)
        .frame(maxWidth: .infinity, minHeight: HubTheme.Layout.accountRowHeight, alignment: .leading)
        .hubPanel(interactive: true)
        .alert("操作失败", isPresented: $showsError) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "请重试。")
        }
        .confirmationDialog(
            "重新登录领取额度？", isPresented: $showsCheckInRetry, titleVisibility: .visible
        ) {
            Button("重新登录领取额度") { checkIn(retryUnconfirmed: true) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将退出此账号的 AgentRouter 会话并重新进行 GitHub 登录，由官网判断是否发放今日额度。请先确认此前的待确认操作未到账；普通签到仍只核验结果。")
        }
        .onChange(of: keySearchText) { _, _ in selectedKeyIDs.removeAll() }
        .onChange(of: keyFilter) { _, _ in selectedKeyIDs.removeAll() }
        .onChange(of: account.keys) { _, keys in
            selectedKeyIDs.formIntersection(Set(keys.map(\.id)))
        }
    }

    private var compactSummary: some View {
        VStack(alignment: .leading, spacing: HubTheme.Layout.controlSpacing) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: HubTheme.Layout.controlSpacing) {
                    accountIdentity
                    Spacer(minLength: 0)
                    if isProbingBalance { ProgressView().controlSize(.small) }
                    balanceSummary.fixedSize(horizontal: true, vertical: true)
                    accountMenu.fixedSize()
                }
                VStack(alignment: .leading, spacing: HubTheme.Layout.controlSpacing) {
                    HStack(spacing: HubTheme.Layout.controlSpacing) {
                        accountIdentity
                        Spacer(minLength: 0)
                        accountMenu.fixedSize()
                    }
                    HStack(spacing: HubTheme.Layout.controlSpacing) {
                        if isProbingBalance { ProgressView().controlSize(.small) }
                        balanceSummary
                    }
                }
            }
            .frame(minHeight: HubTheme.Layout.controlHeight)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: HubTheme.Layout.cardSpacing) {
                    accountStatus
                    Spacer(minLength: 0)
                    quickActions.fixedSize()
                }
                VStack(alignment: .leading, spacing: HubTheme.Layout.controlSpacing) {
                    accountStatus
                    quickActions
                }
            }
        }
    }

    private var accountStatus: some View {
        HStack(spacing: HubTheme.Layout.cardSpacing) {
            keyCountSummary.fixedSize()
            Label(checkInSummary, systemImage: statusSymbol)
                .font(.callout)
                .foregroundStyle(account.checkInRecord?.completedToday() == true ? Color.green : .secondary)
                .lineLimit(1)
                .help("\(checkInSummary) · \(checkInGuidance)")
        }
        .frame(minHeight: 18)
    }

    private var statusSymbol: String {
        if isCheckingIn { return "clock.arrow.circlepath" }
        if account.checkInRecord?.completedToday() == true { return "checkmark.circle.fill" }
        if store.checkInErrors[account.id] != nil { return "exclamationmark.triangle.fill" }
        if let record = account.checkInRecord, Calendar.current.isDateInToday(record.attemptedAt) {
            switch record.status {
            case .needsLogin, .requiresRelogin, .needsGitHubCredentials: return "person.badge.key.fill"
            case .needsVerification: return "hand.raised.fill"
            case .notEnabled, .unsupported, .balanceFull: return "info.circle.fill"
            default: return "exclamationmark.circle.fill"
            }
        }
        return account.checkInSettings?.isEnabled == true ? "calendar.badge.clock" : "calendar"
    }

    private var quickActions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: HubTheme.Layout.controlSpacing) {
                loginButton
                checkInButton
                addKeyButton
                detailsButton
            }
            VStack(alignment: .leading, spacing: HubTheme.Layout.controlSpacing) {
                HStack(spacing: HubTheme.Layout.controlSpacing) {
                    loginButton
                    checkInButton
                }
                HStack(spacing: HubTheme.Layout.controlSpacing) {
                    addKeyButton
                    detailsButton
                }
            }
        }
    }

    private var checkInButton: some View {
        Button { checkIn() } label: {
            Label("签到", systemImage: "calendar.badge.checkmark")
                .modifier(HubTheme.scaledFont(size: 12, weight: .semibold))
        }
        .buttonStyle(HubButtonStyle())
        .disabled(isCheckingIn || isProbingBalance || provider.websiteURL == nil || account.checkInRecord?.completedToday() == true)
    }

    private var accountDetails: some View {
        VStack(alignment: .leading, spacing: 12) {
            accountCredentials

            VStack(alignment: .leading, spacing: 5) {
                Text(checkInGuidance)
                    .modifier(HubTheme.scaledFont(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let record = account.checkInRecord {
                    Text("最近签到检查 \(record.attemptedAt.formatted(date: .abbreviated, time: .shortened))")
                        .modifier(HubTheme.scaledFont(size: 12))
                        .foregroundStyle(.secondary)
                }
                if let settings = account.checkInSettings, settings.isEnabled {
                    Text(String(format: "每天 %02d:%02d · %@ · 系统时区", settings.hour, settings.minute, settings.mode.title))
                        .modifier(HubTheme.scaledFont(size: 12))
                        .foregroundStyle(.secondary)
                }
                if let record = account.balanceProbeRecord {
                    Text("余额探测：\(balanceProbeStatus(record.status)) · \(record.attemptedAt.formatted(date: .abbreviated, time: .shortened))")
                        .modifier(HubTheme.scaledFont(size: 12))
                        .foregroundStyle(record.status == .failed ? Color.orange : Color.secondary)
                    if let message = record.message {
                        Text(message)
                            .modifier(HubTheme.scaledFont(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            HStack(spacing: 8) {
                Label("最近同步", systemImage: "clock")
                    .modifier(HubTheme.scaledFont(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text(account.lastSyncedAt?.formatted(date: .abbreviated, time: .shortened) ?? "尚未同步")
                    .modifier(HubTheme.scaledFont(size: 12, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Divider()

            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Text("API Key")
                        .modifier(HubTheme.scaledFont(size: 11, weight: .semibold))
                    Text(account.keys.count.formatted())
                        .modifier(HubTheme.scaledFont(size: 12, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                }

                if !account.keys.isEmpty {
                    HubSearchField(prompt: "搜索 Key 名称", text: $keySearchText, isPrimary: false)

                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            keyFilterPicker
                            Spacer(minLength: 4)
                            keySelectionActions
                        }
                        .fixedSize(horizontal: true, vertical: false)

                        VStack(alignment: .leading, spacing: 8) {
                            keyFilterPicker
                            keySelectionActions
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }

            if account.keys.isEmpty {
                Text("这个账号还没有 API Key")
                    .modifier(HubTheme.scaledFont(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 2)
            } else {
                if filteredKeys.isEmpty {
                    HStack {
                        Text("没有匹配的 Key").foregroundStyle(.secondary)
                        Button("清除筛选") {
                            keySearchText = ""
                            keyFilter = .all
                        }
                        .buttonStyle(HubButtonStyle())
                    }
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(filteredKeys.enumerated()), id: \.element.id) { index, key in
                            if index > 0 {
                                Divider()
                            }
                            APIKeyRow(
                                key: key,
                                state: store.connectionStates[key.id],
                                wasCopied: copiedItem == "api-key-\(key.id)",
                                isSelected: selectedKeyIDs.contains(key.id),
                                onSelectionChange: { isSelected in
                                    if isSelected {
                                        selectedKeyIDs.insert(key.id)
                                    } else {
                                        selectedKeyIDs.remove(key.id)
                                    }
                                },
                                onCopy: { copyAPIKey(key) },
                                onExport: { exportAPIKey(key) },
                                onTest: { store.test(provider: provider, key: key) },
                                onEdit: { onEditKey(key) },
                                onToggle: {
                                    perform {
                                        try store.setKeyEnabled(
                                            providerID: provider.id,
                                            accountID: account.id,
                                            keyID: key.id,
                                            isEnabled: !key.isEnabled
                                        )
                                    }
                                },
                                onDelete: { onDeleteKey(key) }
                            )
                        }
                    }
                }
            }

            modelList(
                title: "站点模型目录",
                models: Array(Set(account.syncedModels)).sorted()
            )
            modelList(
                title: "当前启用 Key 可访问模型",
                models: Array(Set(account.keys.filter(\.isEnabled).flatMap(\.availableModels))).sorted()
            )
        }
    }

    private var accountIdentity: some View {
        HStack(spacing: 9) {
            Image(systemName: "person.fill").hubGlassIcon(size: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(account.name)
                    .modifier(HubTheme.scaledFont(size: 14, weight: .semibold))
                    .lineLimit(1)
                    .help(account.name)

                Text(account.loginUsername ?? "未填写登录账号")
                    .modifier(HubTheme.scaledFont(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(account.loginUsername ?? "未填写登录账号")
            }
        }
        .layoutPriority(1)
    }

    private var balanceSummary: some View {
        HubBalanceBadge(value: balanceSummaryText, isEmpty: account.balance == nil)
            .help(account.balance.map { "\($0) \(account.balanceUnit ?? "")" } ?? balanceSummaryText)
    }

    private var balanceSummaryText: String {
        guard let balance = account.balance else { return "余额未同步" }
        let unit = account.balanceUnit.map { " \($0)" } ?? ""
        return "余额 \(BalanceSummary.formattedValue(balance))\(unit)"
    }

    private var keyCountSummary: some View {
        Label("\(account.keys.count.formatted()) 个 Key", systemImage: "key.horizontal")
            .modifier(HubTheme.scaledFont(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    private var loginButton: some View {
        Button(action: onLogin) {
            Label("网页登录", systemImage: "globe")
                .modifier(HubTheme.scaledFont(size: 12, weight: .semibold))
        }
        .buttonStyle(HubButtonStyle())
        .disabled(provider.websiteURL == nil)
        .help(provider.websiteURL == nil ? "请先补充服务商官网地址" : account.autoLoginEnabled
            ? "打开账号独立会话，登录页面会尝试自动填入并按账号设置提交"
            : "打开账号独立会话，登录页面会自动尝试填入已保存凭据")
    }

    private var detailsButton: some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                showsDetails.toggle()
            }
        } label: {
            Label(showsDetails ? "收起" : "详情", systemImage: showsDetails ? "chevron.up" : "chevron.down")
                .modifier(HubTheme.scaledFont(size: 12, weight: .semibold))
        }
        .buttonStyle(HubButtonStyle())
        .accessibilityHint(showsDetails ? "收起账号凭据、Key 和模型信息" : "查看账号凭据、Key 和模型信息")
    }

    private var addKeyButton: some View {
        Button(action: onAddKey) {
            Label("添加 Key", systemImage: "plus")
                .modifier(HubTheme.scaledFont(size: 12, weight: .semibold))
        }
        .buttonStyle(HubButtonStyle())
    }

    private var accountMenu: some View {
        Menu {
            Button("探测余额", systemImage: "arrow.clockwise", action: probeBalance)
                .disabled(isProbingBalance || isCheckingIn || provider.websiteURL == nil)
            Button("签到设置", systemImage: "gearshape", action: onCheckInSettings)
            if isAgentRouterProvider, account.checkInRecord?.requiresStatusCheck() == true,
               account.checkInRecord?.completedToday() != true {
                Button("重新登录领取额度…", systemImage: "arrow.clockwise.circle") { showsCheckInRetry = true }
                    .disabled(isCheckingIn || isProbingBalance || provider.websiteURL == nil)
            }
            Divider()
            Button("编辑账号", systemImage: "pencil", action: onEditAccount)
            Button("删除账号", systemImage: "trash", role: .destructive, action: onDeleteAccount)
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .hubIconMenu()
        .help("账号操作")
        .accessibilityLabel("账号操作")
    }

    private var isCheckingIn: Bool { store.checkingInAccountIDs.contains(account.id) }

    private var isProbingBalance: Bool { store.probingBalanceAccountIDs.contains(account.id) }

    private func probeBalance() {
        Task { @MainActor in
            do {
                _ = try await store.probeBalance(providerID: provider.id, accountID: account.id)
            } catch {
                errorMessage = error.localizedDescription
                showsError = true
            }
        }
    }

    private func balanceProbeStatus(_ status: BalanceProbeStatus) -> String {
        switch status {
        case .inProgress: isProbingBalance ? "正在读取" : "上次探测中断"
        case .succeeded: "读取成功"
        case .failed: "读取失败"
        }
    }

    private var keyFilterPicker: some View {
        Picker("筛选", selection: $keyFilter) {
            ForEach(APIKeyFilter.allCases) { filter in
                Text(filter.title).tag(filter)
            }
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 250)
        .labelsHidden()
    }

    private var keySelectionActions: some View {
        HStack(spacing: 8) {
            Button(allFilteredKeysSelected ? "取消全选" : "全选当前") {
                if allFilteredKeysSelected {
                    selectedKeyIDs.subtract(filteredKeys.map(\.id))
                } else {
                    selectedKeyIDs.formUnion(filteredKeys.map(\.id))
                }
            }
            .buttonStyle(HubButtonStyle())
            .disabled(filteredKeys.isEmpty)

            Button {
                store.testSequentially(provider: provider, keys: selectedEnabledKeys)
            } label: {
                if isTestingSelectedKeys {
                    ProgressView().controlSize(.mini)
                } else {
                    Text("批量测试 \(selectedEnabledKeys.count)")
                }
            }
            .buttonStyle(HubButtonStyle())
            .disabled(selectedEnabledKeys.isEmpty || isTestingSelectedKeys)
            .help("按顺序逐个请求选中密钥的 /models 接口")
        }
        .modifier(HubTheme.scaledFont(size: 12, weight: .medium))
    }

    private var filteredKeys: [APIKeyEntry] {
        let search = WorkbenchFilter(keySearchText)
        return account.keys.filter { key in
            let matchesSearch = search.matches(key.name)
            let matchesFilter = switch keyFilter {
            case .all: true
            case .enabled: key.isEnabled
            case .disabled: !key.isEnabled
            }
            return matchesSearch && matchesFilter
        }
    }

    private var allFilteredKeysSelected: Bool {
        !filteredKeys.isEmpty && filteredKeys.allSatisfy { selectedKeyIDs.contains($0.id) }
    }

    private var selectedEnabledKeys: [APIKeyEntry] {
        filteredKeys.filter { selectedKeyIDs.contains($0.id) && $0.isEnabled }
    }

    private var isTestingSelectedKeys: Bool {
        !store.bulkTestingKeyIDs.isEmpty
            || selectedEnabledKeys.contains { key in
                if case .testing = store.connectionStates[key.id] { return true }
                return false
            }
    }

    private var checkInSummary: String {
        if isCheckingIn { return "正在签到" }
        if provider.websiteURL == nil { return "未配置官网" }
        if account.checkInRecord?.completedToday() == true { return "今日已签到" }
        if store.checkInErrors[account.id] != nil { return "签到执行失败" }
        if let record = account.checkInRecord, Calendar.current.isDateInToday(record.attemptedAt) {
            return record.status.title(for: record.issue)
        }
        return account.checkInSettings?.isEnabled == true ? "等待每日签到" : "自动签到未开启"
    }

    private var checkInGuidance: String {
        if provider.websiteURL == nil { return "请先在站点资料中补充官网地址。" }
        if let error = store.checkInErrors[account.id] { return error }
        if let record = account.checkInRecord { return record.status.guidance(for: record.issue) }
        return "可立即签到，或在签到设置中开启每日自动签到。"
    }

    private func checkIn(retryUnconfirmed: Bool = false) {
        Task { @MainActor in
            do {
                try await store.checkIn(providerID: provider.id, accountID: account.id, retryUnconfirmed: retryUnconfirmed)
            } catch {
                errorMessage = error.localizedDescription
                showsError = true
            }
        }
    }

    private var accountCredentials: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 15) {
                credentialValue(
                    label: "登录账号",
                    value: account.loginUsername ?? "未填写",
                    isAvailable: account.loginUsername != nil,
                    identifier: "login-username-\(account.id)"
                ) {
                    if let username = account.loginUsername {
                        onCopy(username, "login-username-\(account.id)")
                    }
                }

                Rectangle()
                    .fill(HubTheme.separator.opacity(0.55))
                    .frame(width: 1, height: 32)

                credentialValue(
                    label: "登录密码",
                    value: passwordStatusValue,
                    isAvailable: passwordStatus == .saved,
                    identifier: "login-password-\(account.id)"
                ) {
                    perform {
                        let password = try store.loginPassword(for: account.id)
                        onCopy(password, "login-password-\(account.id)")
                    }
                }
            }
            .fixedSize(horizontal: true, vertical: false)

            VStack(alignment: .leading, spacing: 10) {
                credentialValue(
                    label: "登录账号",
                    value: account.loginUsername ?? "未填写",
                    isAvailable: account.loginUsername != nil,
                    identifier: "login-username-\(account.id)"
                ) {
                    if let username = account.loginUsername {
                        onCopy(username, "login-username-\(account.id)")
                    }
                }

                credentialValue(
                    label: "登录密码",
                    value: passwordStatusValue,
                    isAvailable: passwordStatus == .saved,
                    identifier: "login-password-\(account.id)"
                ) {
                    perform {
                        let password = try store.loginPassword(for: account.id)
                        onCopy(password, "login-password-\(account.id)")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private func modelList(title: String, models: [String]) -> some View {
        if !models.isEmpty {
            DisclosureGroup("\(title) · \(models.count)") {
                Text(models.joined(separator: "  ·  "))
                    .modifier(HubTheme.scaledFont(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 4)
        }
    }

    private func credentialValue(
        label: String,
        value: String,
        isAvailable: Bool,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(label)
                    .modifier(HubTheme.scaledFont(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(value)
                    .modifier(HubTheme.scaledFont(size: 11, weight: .medium, design: label == "登录密码" ? .monospaced : .default))
                    .foregroundStyle(isAvailable ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 3)

            if isAvailable {
                Button {
                    action()
                } label: {
                    Image(systemName: copiedItem == identifier ? "checkmark" : "doc.on.doc")
                        .foregroundStyle(copiedItem == identifier ? Color.green : HubTheme.accent)
                }
                .buttonStyle(HubButtonStyle(iconOnly: true))
                .help("复制\(label)")
                .accessibilityLabel("复制\(label)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var passwordStatus: CredentialAvailability {
        store.loginPasswordAvailability[account.id] ?? .unavailable
    }

    private func exportAPIKey(_ key: APIKeyEntry) {
        perform {
            try DataExportPanel.save(
                name: "APIKey",
                message: "导出这个 API Key、所属站点的 API 地址和账号名称，Key 以明文保存。"
            ) {
                try store.exportAPIKey(id: key.id)
            }
        }
    }

    private var passwordStatusValue: String {
        switch passwordStatus {
        case .saved: "••••••••••••"
        case .empty: "未设置"
        case .unavailable: "无法读取状态"
        }
    }

    private func copyAPIKey(_ key: APIKeyEntry) {
        do {
            onCopy(try store.secret(for: key.id), "api-key-\(key.id)")
        } catch {
            report(error)
        }
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
        } catch {
            report(error)
        }
    }

    private func report(_ error: Error) {
        errorMessage = error.localizedDescription
        showsError = true
    }

}

private struct APIKeyRow: View {
    let key: APIKeyEntry
    let state: ConnectionState?
    let wasCopied: Bool
    let isSelected: Bool
    let onSelectionChange: (Bool) -> Void
    let onCopy: () -> Void
    let onExport: () -> Void
    let onTest: () -> Void
    let onEdit: () -> Void
    let onToggle: () -> Void
    let onDelete: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                keyIdentity
                Spacer(minLength: 8)
                testButton
                copyButton
                actionsMenu
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    keyIdentity
                    Spacer(minLength: 4)
                    actionsMenu
                }

                HStack(spacing: 8) {
                    testButton
                    copyButton
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 9)
    }

    private var keyIdentity: some View {
        HStack(spacing: 8) {
            Toggle("选择 \(key.name)", isOn: Binding(
                get: { isSelected },
                set: { onSelectionChange($0) }
            ))
            .toggleStyle(.checkbox)
            .labelsHidden()

            Image(systemName: "key.horizontal.fill")
                .modifier(HubTheme.scaledFont(size: 14, weight: .medium))
                .foregroundStyle(key.isEnabled ? HubTheme.accent : Color.secondary)
                .frame(width: 27, height: 27)
                .background(
                    key.isEnabled ? HubTheme.accent.opacity(0.09) : Color.secondary.opacity(0.09),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(key.name)
                        .modifier(HubTheme.scaledFont(size: 11, weight: .semibold))
                        .lineLimit(1)

                    if !key.isEnabled {
                        Text("已停用")
                            .modifier(HubTheme.scaledFont(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                    }
                }

                HStack(spacing: 8) {
                    Text("••••••••••••")
                        .modifier(HubTheme.scaledFont(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)

                    if key.portalSyncStatus == .synced {
                        Text("官网同步")
                            .foregroundStyle(HubTheme.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(HubTheme.accent.opacity(0.09), in: Capsule())
                    } else if key.portalSyncStatus == .missingFromPortal {
                        Text("官网未返回")
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.10), in: Capsule())
                            .help("最近一次成功的密钥列表接口没有返回此 Key，应用不会自动删除它。")
                    }

                    if let state {
                        stateLabel(state)
                    }
                }

                if let testRecord = key.lastConnectionTest {
                    Text("上次测试\(testRecord.succeeded ? "成功" : "失败") · \(testRecord.testedAt.formatted(date: .abbreviated, time: .shortened))")
                        .modifier(HubTheme.scaledFont(size: 11, weight: .medium))
                        .foregroundStyle(testRecord.succeeded ? Color.green : Color.orange)
                        .lineLimit(1)
                        .help("最近一次连通测试时间和结果")
                }
            }
        }
    }

    private var testButton: some View {
        Button(action: onTest) {
            if isTesting {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 52)
            } else {
                Label("测试", systemImage: "waveform.path.ecg")
                    .modifier(HubTheme.scaledFont(size: 12, weight: .semibold))
            }
        }
        .buttonStyle(HubButtonStyle())
        .disabled(!key.isEnabled || isTesting)
        .help("请求此地址的 /models 接口")
    }

    private var copyButton: some View {
        Button(action: onCopy) {
            Image(systemName: wasCopied ? "checkmark" : "doc.on.doc")
                .foregroundStyle(wasCopied ? Color.green : Color.secondary)
        }
        .buttonStyle(HubButtonStyle(iconOnly: true))
        .help(wasCopied ? "已复制" : "复制 API Key")
        .accessibilityLabel(wasCopied ? "已复制 API Key" : "复制 API Key")
    }

    private var actionsMenu: some View {
        Menu {
            Button("导出 API Key（JSON）", systemImage: "square.and.arrow.up", action: onExport)
            Button("编辑密钥", systemImage: "pencil", action: onEdit)
            Button(key.isEnabled ? "停用密钥" : "启用密钥", systemImage: key.isEnabled ? "pause" : "play", action: onToggle)
            Divider()
            Button("删除密钥", systemImage: "trash", role: .destructive, action: onDelete)
        } label: {
            Image(systemName: "ellipsis")
        }
        .hubIconMenu()
        .help("密钥操作")
        .accessibilityLabel("密钥操作")
    }

    private var isTesting: Bool {
        if case .testing = state { return true }
        return false
    }

    @ViewBuilder
    private func stateLabel(_ state: ConnectionState) -> some View {
        switch state {
        case .testing:
            Label(state.message, systemImage: state.symbolName)
                .foregroundStyle(.secondary)
        case .success:
            Label(state.message, systemImage: state.symbolName)
                .foregroundStyle(.green)
        case .failure:
            Label("测试失败", systemImage: state.symbolName)
                .foregroundStyle(.red)
                .help(state.message)
        }
    }
}

private struct DetailEditorRoute: Identifiable {
    enum Content {
        case account(ProviderAccount?)
        case key(accountID: UUID, key: APIKeyEntry?)
        case login(ProviderAccount)
        case syncSettings
        case checkInSettings(ProviderAccount)
    }

    let content: Content
    let id = UUID()

    static func account(_ account: ProviderAccount?) -> DetailEditorRoute {
        DetailEditorRoute(content: .account(account))
    }

    static func key(accountID: UUID, key: APIKeyEntry?) -> DetailEditorRoute {
        DetailEditorRoute(content: .key(accountID: accountID, key: key))
    }

    static func login(_ account: ProviderAccount) -> DetailEditorRoute {
        DetailEditorRoute(content: .login(account))
    }

    static var syncSettings: DetailEditorRoute {
        DetailEditorRoute(content: .syncSettings)
    }

    static func checkInSettings(_ account: ProviderAccount) -> DetailEditorRoute {
        DetailEditorRoute(content: .checkInSettings(account))
    }
}

private enum DetailDeletion {
    case account(ProviderAccount)
    case key(accountID: UUID, key: APIKeyEntry)
}

private enum APIKeyFilter: String, CaseIterable, Identifiable {
    case all
    case enabled
    case disabled

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "全部"
        case .enabled: "启用"
        case .disabled: "停用"
        }
    }
}

private enum ClipboardError: LocalizedError {
    case writeFailed

    var errorDescription: String? {
        "无法将内容写入剪贴板。"
    }
}
