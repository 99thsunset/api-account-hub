import AppKit
import SwiftUI

struct ProviderDetailView: View {
    let provider: RelayProvider
    @ObservedObject var store: AccountStore
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var editorRoute: DetailEditorRoute?
    @State private var pendingDeletion: DetailDeletion?
    @State private var errorMessage: String?
    @State private var showsError = false
    @State private var copiedItem: String?
    @State private var showsBatchCheckIn = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                providerBanner
                providerSummary
                accountsSection
            }
            .padding(.horizontal, 22)
            .padding(.top, 24)
            .padding(.bottom, 34)
            .frame(maxWidth: 1080, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .background(HubTheme.canvas)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    editorRoute = .account(nil)
                } label: {
                    Label("添加账号", systemImage: "person.badge.plus")
                }

                Button {
                    editorRoute = .syncSettings
                } label: {
                    Label("同步设置", systemImage: "slider.horizontal.3")
                }

                Menu {
                    Button("编辑站点资料", systemImage: "pencil", action: onEdit)
                    Button("删除中转站", systemImage: "trash", role: .destructive, action: onDelete)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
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
            BatchCheckInSheet(store: store, providerID: provider.id)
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

    private var supportsAutoLoginSubmission: Bool {
        guard let websiteURL = provider.websiteURL,
              let origin = try? EndpointAddress.normalizedOrigin(websiteURL) else { return false }
        return ["https://aiapi.52pojie.xyz", "https://jarvisai.to"].contains(origin)
    }

    private var providerBanner: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 17) {
                providerIdentity
                    .frame(width: 205, alignment: .leading)

                Rectangle()
                    .fill(.white.opacity(0.24))
                    .frame(width: 1, height: 82)

                providerLinks
                    .frame(minWidth: 360, maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 11) {
                providerIdentity
                Rectangle()
                    .fill(.white.opacity(0.25))
                    .frame(height: 1)
                providerLinks
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 19)
        .padding(.vertical, 16)
        .background {
            RoundedRectangle(cornerRadius: 19, style: .continuous)
                .fill(HubTheme.accent)
                .overlay(alignment: .topTrailing) {
                    Circle()
                        .fill(.white.opacity(0.11))
                        .frame(width: 180, height: 180)
                        .blur(radius: 24)
                        .offset(x: 78, y: -108)
                        .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 19, style: .continuous)
                        .strokeBorder(.white.opacity(0.22), lineWidth: 1)
                }
        }
        .shadow(color: HubTheme.accent.opacity(0.13), radius: 14, y: 6)
    }

    private var providerIdentity: some View {
        HStack(spacing: 12) {
            Text(provider.name)
                .modifier(HubTheme.scaledFont(size: 25, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.78)
                .frame(maxWidth: .infinity, alignment: .leading)

            ZStack {
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .fill(.white.opacity(0.11))
                    .frame(width: 54, height: 54)

                Image(systemName: "server.rack")
                    .modifier(HubTheme.scaledFont(size: 23, weight: .light))
                    .foregroundStyle(.white)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .strokeBorder(.white.opacity(0.38), lineWidth: 1)
            }
            .accessibilityHidden(true)
        }
    }

    private var providerSummary: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(minimum: 62), spacing: 9), count: 5),
            alignment: .leading,
            spacing: 9
        ) {
            ProviderMetricView(title: "账号", value: provider.accounts.count.formatted())
            ProviderMetricView(title: "API Key", value: allKeys.count.formatted())
            ProviderMetricView(title: "已启用 Key", value: enabledKeyCount.formatted())
            ProviderMetricView(title: "有余额账号", value: accountsWithBalance.formatted())
            ProviderMetricView(title: "余额合计", value: BalanceSummary.text(for: provider.accounts))
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(HubTheme.separator.opacity(0.45), lineWidth: 1)
        }
    }

    private var providerLinks: some View {
        VStack(alignment: .leading, spacing: 7) {
            addressRow(title: "API 请求地址", value: provider.baseURL) {
                copyButton(identifier: "base-url", title: "复制 API 地址") {
                    copy(provider.baseURL, identifier: "base-url")
                }
            }

            Rectangle()
                .fill(.white.opacity(0.25))
                .frame(height: 1)

            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("服务商官网")
                        .modifier(HubTheme.scaledFont(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.8))
                    Text(provider.websiteURL ?? "这条旧记录还没有官网地址")
                        .modifier(HubTheme.scaledFont(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(provider.websiteURL ?? "这条旧记录还没有官网地址")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                VStack(alignment: .trailing, spacing: 8) {
                    if let websiteURL = provider.websiteURL {
                        websiteLoginAction
                        copyButton(identifier: "website-url", title: "复制官网地址") {
                            copy(websiteURL, identifier: "website-url")
                        }
                    } else {
                        Button("补充官网地址", action: onEdit)
                            .modifier(HubTheme.scaledFont(size: 10, weight: .semibold))
                    }
                }
                .tint(.white)
            }
        }
    }

    @ViewBuilder
    private var websiteLoginAction: some View {
        if provider.accounts.isEmpty {
            Button {
                editorRoute = .account(nil)
            } label: {
                Label("添加登录账号", systemImage: "person.badge.plus")
                    .modifier(HubTheme.scaledFont(size: 10, weight: .semibold))
            }
        } else if provider.accounts.count == 1, let account = provider.accounts.first {
            Button {
                editorRoute = .login(account)
            } label: {
                Label("网页登录", systemImage: "globe")
                    .modifier(HubTheme.scaledFont(size: 10, weight: .semibold))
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
                    .modifier(HubTheme.scaledFont(size: 10, weight: .semibold))
            }
        }
    }

    private func addressRow(
        title: String,
        value: String,
        @ViewBuilder action: () -> some View
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .modifier(HubTheme.scaledFont(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8))
                Text(value)
                    .modifier(HubTheme.scaledFont(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(value)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            action()
        }
    }

    private var accountsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) {
                    accountSectionTitle
                    Spacer(minLength: 4)
                    accountSectionActions
                }
                .fixedSize(horizontal: true, vertical: false)

                VStack(alignment: .leading, spacing: 10) {
                    accountSectionTitle
                    HStack {
                        Spacer(minLength: 0)
                        accountSectionActions
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if provider.accounts.isEmpty {
                emptyAccountState
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 180, maximum: 340), spacing: 12, alignment: .top)],
                    alignment: .leading,
                    spacing: 12
                ) {
                    ForEach(provider.accounts) { account in
                        ProviderAccountCard(
                            provider: provider,
                            account: account,
                            store: store,
                            copiedItem: copiedItem,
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
            }
        }
        .padding(.top, 2)
    }

    private var accountSectionActions: some View {
        HStack(spacing: 10) {
            Button {
                showsBatchCheckIn = true
            } label: {
                Label(
                    store.batchCheckInProgress?.isRunning == true ? "查看签到进度" : "批量签到",
                    systemImage: "calendar.badge.checkmark"
                )
                .modifier(HubTheme.scaledFont(size: 11, weight: .semibold))
            }
            .disabled(provider.accounts.isEmpty)
            addAccountButton
        }
    }

    private var accountSectionTitle: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("账号")
                .modifier(HubTheme.scaledFont(size: 20, weight: .semibold, design: .rounded))
            Text("每个账号可保存独立登录凭据和多个 API Key")
                .modifier(HubTheme.scaledFont(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var addAccountButton: some View {
        Button {
            editorRoute = .account(nil)
        } label: {
            Label("添加账号", systemImage: "plus")
                .modifier(HubTheme.scaledFont(size: 11, weight: .semibold))
        }
        .buttonStyle(.borderedProminent)
        .tint(HubTheme.accent)
        .controlSize(.small)
    }

    private var emptyAccountState: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                emptyAccountDescription
                Spacer(minLength: 4)
                addAccountButton
            }
            .fixedSize(horizontal: true, vertical: false)

            VStack(alignment: .leading, spacing: 12) {
                emptyAccountDescription
                HStack {
                    Spacer(minLength: 0)
                    addAccountButton
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(HubTheme.separator.opacity(0.45), lineWidth: 1)
        }
    }

    private var emptyAccountDescription: some View {
        HStack(spacing: 14) {
            Image(systemName: "person.crop.circle.badge.plus")
                .modifier(HubTheme.scaledFont(size: 24, weight: .light))
                .foregroundStyle(HubTheme.accent)
                .frame(width: 48, height: 48)
                .background(HubTheme.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text("还没有账号")
                    .modifier(HubTheme.scaledFont(size: 13, weight: .semibold))
                Text("添加账号后，可在账号下管理登录资料与 API Key。")
                    .modifier(HubTheme.scaledFont(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func copyButton(
        identifier: String,
        title: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(
                copiedItem == identifier ? "已复制" : title,
                systemImage: copiedItem == identifier ? "checkmark" : "doc.on.doc"
            )
            .modifier(HubTheme.scaledFont(size: 10, weight: .medium))
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .help(title)
    }

    private var enabledKeyCount: Int {
        provider.accounts.flatMap(\.keys).filter(\.isEnabled).count
    }

    private var allKeys: [APIKeyEntry] {
        provider.accounts.flatMap(\.keys)
    }

    private var accountsWithBalance: Int {
        provider.accounts.filter { $0.balance != nil }.count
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

    private func copyAPIKey(_ key: APIKeyEntry) {
        do {
            let secret = try store.secret(for: key.id)
            copy(secret, identifier: "api-key-\(key.id)")
        } catch {
            report(error)
        }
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

private struct ProviderMetricView: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .modifier(HubTheme.scaledFont(
                    size: title == "余额合计" ? 13 : 21,
                    weight: .semibold,
                    design: .rounded
                ))
                .monospacedDigit()
                .foregroundStyle(HubTheme.accent)
                .lineLimit(1)
                .truncationMode(.tail)
                .minimumScaleFactor(title == "余额合计" ? 0.55 : 0.72)
                .help(value)

            Text(title)
                .modifier(HubTheme.scaledFont(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct ProviderAccountCard: View {
    let provider: RelayProvider
    let account: ProviderAccount
    @ObservedObject var store: AccountStore
    let copiedItem: String?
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
    @State private var showsDetails = false
    @State private var keySearchText = ""
    @State private var keyFilter = APIKeyFilter.all
    @State private var selectedKeyIDs = Set<UUID>()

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
        .padding(13)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .strokeBorder(HubTheme.separator.opacity(0.46), lineWidth: 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay {
            if isCheckingIn {
                EggCheckInLoadingView()
                    .frame(maxWidth: 320)
                    .aspectRatio(1.92, contentMode: .fit)
                    .padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: .black.opacity(0.18), radius: 12, y: 5)
                    .allowsHitTesting(false)
            }
        }
        .alert("操作失败", isPresented: $showsError) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "请重试。")
        }
        .onChange(of: keySearchText) { _, _ in selectedKeyIDs.removeAll() }
        .onChange(of: keyFilter) { _, _ in selectedKeyIDs.removeAll() }
        .onChange(of: account.keys) { _, keys in
            selectedKeyIDs.formIntersection(Set(keys.map(\.id)))
        }
    }

    private var compactSummary: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    accountIdentity
                    Spacer(minLength: 4)
                    balanceSummary
                    accountMenu
                }
                .fixedSize(horizontal: true, vertical: false)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        accountIdentity
                        Spacer(minLength: 4)
                        accountMenu
                    }
                    balanceSummary
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    loginButton
                    addKeyButton
                    detailsButton
                }
                .fixedSize(horizontal: true, vertical: false)

                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 7) {
                        loginButton
                        addKeyButton
                    }
                    detailsButton
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Label(checkInSummary, systemImage: "calendar.badge.checkmark")
                .modifier(HubTheme.scaledFont(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help(checkInGuidance)

            HStack(spacing: 8) {
                keyCountSummary
                Spacer(minLength: 0)
                checkInButton
            }
        }
    }

    private var checkInButton: some View {
        Button(action: checkIn) {
            if isCheckingIn {
                ProgressView().controlSize(.mini)
            } else {
                Label("签到", systemImage: "calendar.badge.checkmark")
                    .modifier(HubTheme.scaledFont(size: 10, weight: .semibold))
            }
        }
        .buttonStyle(.bordered)
        .tint(HubTheme.accent)
        .controlSize(.small)
        .disabled(isCheckingIn || isProbingBalance || provider.websiteURL == nil || account.checkInRecord?.completedToday() == true)
    }

    private var accountDetails: some View {
        VStack(alignment: .leading, spacing: 12) {
            accountCredentials

            VStack(alignment: .leading, spacing: 5) {
                Text(checkInGuidance)
                    .modifier(HubTheme.scaledFont(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let record = account.checkInRecord {
                    Text("最近签到检查 \(record.attemptedAt.formatted(date: .abbreviated, time: .shortened))")
                        .modifier(HubTheme.scaledFont(size: 10))
                        .foregroundStyle(.secondary)
                }
                if let settings = account.checkInSettings, settings.isEnabled {
                    Text(String(format: "每天 %02d:%02d · %@ · 系统时区", settings.hour, settings.minute, settings.mode.title))
                        .modifier(HubTheme.scaledFont(size: 10))
                        .foregroundStyle(.secondary)
                }
                if let record = account.balanceProbeRecord {
                    Text("余额探测：\(balanceProbeStatus(record.status)) · \(record.attemptedAt.formatted(date: .abbreviated, time: .shortened))")
                        .modifier(HubTheme.scaledFont(size: 10))
                        .foregroundStyle(record.status == .failed ? Color.orange : Color.secondary)
                    if let message = record.message {
                        Text(message)
                            .modifier(HubTheme.scaledFont(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            HStack(spacing: 8) {
                Label("最近同步", systemImage: "clock")
                    .modifier(HubTheme.scaledFont(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text(account.lastSyncedAt?.formatted(date: .abbreviated, time: .shortened) ?? "尚未同步")
                    .modifier(HubTheme.scaledFont(size: 10, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Divider()

            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Text("API Key")
                        .modifier(HubTheme.scaledFont(size: 11, weight: .semibold))
                    Text(account.keys.count.formatted())
                        .modifier(HubTheme.scaledFont(size: 10, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                }

                if !account.keys.isEmpty {
                    TextField("搜索 Key 名称", text: $keySearchText)
                        .textFieldStyle(.roundedBorder)
                        .modifier(HubTheme.scaledFont(size: 10))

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
                    Text("没有符合搜索和筛选条件的 Key")
                        .modifier(HubTheme.scaledFont(size: 10))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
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
            Image(systemName: "person.crop.circle.fill")
                .modifier(HubTheme.scaledFont(size: 26, weight: .regular))
                .foregroundStyle(HubTheme.accent)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(account.name)
                    .modifier(HubTheme.scaledFont(size: 13, weight: .semibold))
                    .lineLimit(1)

                Text(account.loginUsername ?? "未填写登录账号")
                    .modifier(HubTheme.scaledFont(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .layoutPriority(1)
    }

    private var balanceSummary: some View {
        Text(balanceSummaryText)
            .modifier(HubTheme.scaledFont(size: 10, weight: .medium))
            .foregroundStyle(account.balance == nil ? Color.secondary : Color.primary)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: 180, alignment: .trailing)
            .help(balanceSummaryText)
    }

    private var balanceSummaryText: String {
        guard let balance = account.balance else { return "余额未同步" }
        let unit = account.balanceUnit.map { " \($0)" } ?? ""
        return "余额 \(BalanceSummary.formattedValue(balance))\(unit)"
    }

    private var keyCountSummary: some View {
        Label("\(account.keys.count.formatted()) 个 Key", systemImage: "key.horizontal")
            .modifier(HubTheme.scaledFont(size: 10, weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    private var loginButton: some View {
        Button(action: onLogin) {
            Label("网页登录", systemImage: "globe")
                .modifier(HubTheme.scaledFont(size: 10, weight: .semibold))
        }
        .buttonStyle(.bordered)
        .tint(HubTheme.accent)
        .controlSize(.small)
        .disabled(provider.websiteURL == nil)
        .help(provider.websiteURL == nil ? "请先补充服务商官网地址" : account.autoLoginEnabled
            ? "打开账号独立会话，登录页面会尝试自动填入并按账号设置提交"
            : "打开账号独立会话，登录页面会自动尝试填入已保存凭据")
    }

    private var detailsButton: some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) {
                showsDetails.toggle()
            }
        } label: {
            Label(showsDetails ? "收起" : "详情", systemImage: showsDetails ? "chevron.up" : "chevron.down")
                .modifier(HubTheme.scaledFont(size: 10, weight: .semibold))
        }
        .buttonStyle(.bordered)
        .tint(HubTheme.accent)
        .controlSize(.small)
        .accessibilityHint(showsDetails ? "收起账号凭据、Key 和模型信息" : "查看账号凭据、Key 和模型信息")
    }

    private var addKeyButton: some View {
        Button(action: onAddKey) {
            Label("添加 Key", systemImage: "plus")
                .modifier(HubTheme.scaledFont(size: 10, weight: .semibold))
        }
        .buttonStyle(.bordered)
        .tint(HubTheme.accent)
        .controlSize(.small)
    }

    private var accountMenu: some View {
        Menu {
            Button("探测余额", systemImage: "arrow.clockwise", action: probeBalance)
                .disabled(isProbingBalance || isCheckingIn || provider.websiteURL == nil)
            Button("签到设置", systemImage: "gearshape", action: onCheckInSettings)
            Divider()
            Button("编辑账号", systemImage: "pencil", action: onEditAccount)
            Button("删除账号", systemImage: "trash", role: .destructive, action: onDeleteAccount)
        } label: {
            Image(systemName: "ellipsis")
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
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
            .buttonStyle(.borderless)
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
            .buttonStyle(.bordered)
            .tint(HubTheme.accent)
            .controlSize(.small)
            .disabled(selectedEnabledKeys.isEmpty || isTestingSelectedKeys)
            .help("按顺序逐个请求选中密钥的 /models 接口")
        }
        .modifier(HubTheme.scaledFont(size: 10, weight: .medium))
    }

    private var filteredKeys: [APIKeyEntry] {
        account.keys.filter { key in
            let matchesSearch = keySearchText.isEmpty
                || key.name.localizedCaseInsensitiveContains(keySearchText.trimmingCharacters(in: .whitespacesAndNewlines))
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
        if account.checkInRecord?.completedToday() == true { return "今日已签到" }
        if store.checkInErrors[account.id] != nil { return "签到执行失败" }
        if let record = account.checkInRecord, Calendar.current.isDateInToday(record.attemptedAt) {
            return record.status.title
        }
        return account.checkInSettings?.isEnabled == true ? "等待每日签到" : "自动签到未开启"
    }

    private var checkInGuidance: String {
        if let error = store.checkInErrors[account.id] { return error }
        return account.checkInRecord?.status.guidance ?? "可立即签到，或在签到设置中开启每日自动签到。"
    }

    private func checkIn() {
        Task { @MainActor in
            do {
                try await store.checkIn(providerID: provider.id, accountID: account.id)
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
            VStack(alignment: .leading, spacing: 7) {
                Text(title)
                    .modifier(HubTheme.scaledFont(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)

                Text(models.joined(separator: "  ·  "))
                    .modifier(HubTheme.scaledFont(size: 10, weight: .medium, design: .monospaced))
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
                    .modifier(HubTheme.scaledFont(size: 9, weight: .medium))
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
                        .modifier(HubTheme.scaledFont(size: 10, weight: .medium))
                        .foregroundStyle(copiedItem == identifier ? Color.green : HubTheme.accent)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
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
            .fixedSize(horizontal: true, vertical: false)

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

            Image(systemName: "key.horizontal")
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
                            .modifier(HubTheme.scaledFont(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                    }
                }

                HStack(spacing: 8) {
                    Text("••••••••••••")
                        .modifier(HubTheme.scaledFont(size: 9, weight: .medium, design: .monospaced))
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
                        .modifier(HubTheme.scaledFont(size: 9, weight: .medium))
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
                    .frame(width: 52, height: 28)
            } else {
                Label("测试", systemImage: "waveform.path.ecg")
                    .modifier(HubTheme.scaledFont(size: 10, weight: .semibold))
                    .frame(height: 28)
                    .padding(.horizontal, 8)
            }
        }
        .buttonStyle(.bordered)
        .tint(HubTheme.accent)
        .disabled(!key.isEnabled || isTesting)
        .help("请求此地址的 /models 接口")
    }

    private var copyButton: some View {
        Button(action: onCopy) {
            Image(systemName: wasCopied ? "checkmark" : "doc.on.doc")
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(wasCopied ? Color.green : Color.secondary)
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
                .frame(width: 28, height: 30)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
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
