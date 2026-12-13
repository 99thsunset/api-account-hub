import SwiftUI

struct ContentView: View {
    @ObservedObject var store: AccountStore
    @ObservedObject var updater: AppUpdater

    @State private var selectedDestination: SidebarDestination? = .workbench
    @State private var providerEditor: ProviderEditorRoute?
    @State private var communitySiteEditor: CommunitySiteEditorRoute?
    @State private var pendingDeleteCommunitySite: CommunitySite?
    @State private var pendingDeleteProvider: RelayProvider?
    @State private var errorMessage: String?
    @State private var showsError = false
    @State private var showsBatchCheckIn = false

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detailContent
        }
        .tint(HubTheme.accent)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let failure = store.firstPortalSessionCleanupFailure {
                HStack(spacing: 12) {
                    Label("浏览器登录数据未能清除", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: true, vertical: false)

                    Text(failure.message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button("重试") {
                        store.retryPortalSessionCleanup(accountID: failure.accountID)
                    }

                    Button("关闭") {
                        store.dismissPortalSessionCleanupFailure(accountID: failure.accountID)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(HubTheme.separator)
                        .frame(height: 1)
                }
            }
        }
        .frame(minWidth: 620, minHeight: 420)
        .sheet(item: $providerEditor) { route in
            ProviderEditorSheet(existingProvider: route.provider) {
                name, baseURL, websiteURL in
                if let provider = route.provider {
                    try store.updateProvider(
                        id: provider.id,
                        name: name,
                        baseURL: baseURL,
                        websiteURL: websiteURL
                    )
                } else {
                    let providerID = try store.addProvider(
                        name: name,
                        baseURL: baseURL,
                        websiteURL: websiteURL
                    )
                    selectedDestination = .provider(providerID)
                }
            }
        }
        .sheet(item: $communitySiteEditor) { route in
            CommunitySiteEditorSheet(existingSite: route.site) { id, invitationURL, apiBaseURL in
                _ = try store.saveCommunitySite(
                    id: id,
                    invitationURL: invitationURL,
                    apiBaseURL: apiBaseURL
                )
            }
        }
        .sheet(isPresented: $showsBatchCheckIn) {
            BatchCheckInSheet(store: store)
        }
        .confirmationDialog(
            "删除这个中转站？",
            isPresented: isConfirmingProviderDeletion,
            titleVisibility: .visible
        ) {
            Button("删除中转站、账号和全部密钥", role: .destructive) {
                guard let provider = pendingDeleteProvider else { return }
                perform {
                    try store.removeProvider(id: provider.id)
                    if selectedDestination == .provider(provider.id) {
                        selectedDestination = .workbench
                    }
                }
                pendingDeleteProvider = nil
            }
            Button("取消", role: .cancel) {
                pendingDeleteProvider = nil
            }
        } message: {
            Text("该中转站下的账号、登录密码和 API Key 会从应用列表及本机凭据库中删除。旧钥匙串条目会保留。")
        }
        .confirmationDialog(
            "删除这个公益站目录项？",
            isPresented: isConfirmingCommunitySiteDeletion,
            titleVisibility: .visible
        ) {
            Button("删除目录项", role: .destructive) {
                guard let site = pendingDeleteCommunitySite else { return }
                perform { try store.removeCommunitySite(id: site.id) }
                pendingDeleteCommunitySite = nil
            }
            Button("取消", role: .cancel) { pendingDeleteCommunitySite = nil }
        } message: {
            Text("只会移除公益站目录记录，不会影响已创建的中转站。")
        }
        .alert("操作失败", isPresented: $showsError) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "请重试。")
        }
        .onChange(of: store.providers) { _, providers in
            if case let .provider(providerID) = selectedDestination,
               !providers.contains(where: { $0.id == providerID }) {
                selectedDestination = .workbench
            }
        }
        .onAppear {
            if selectedDestination == nil {
                selectedDestination = .workbench
            }
        }
        .preferredColorScheme(.light)
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HubBrandMark(size: 38)

                VStack(alignment: .leading, spacing: 3) {
                    Text("API 账号聚合")
                        .modifier(HubTheme.scaledFont(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("本地凭据工作台")
                        .modifier(HubTheme.scaledFont(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 15)
            .padding(.top, 24)
            .padding(.bottom, 24)

            HStack(alignment: .center) {
                Text("导航")
                    .modifier(HubTheme.scaledFont(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)

                Spacer()

                Button(action: beginAddingProvider) {
                    Image(systemName: "plus")
                        .modifier(HubTheme.scaledFont(size: 12, weight: .bold))
                        .foregroundStyle(HubTheme.accent)
                        .frame(width: 28, height: 28)
                        .background(HubTheme.accent.opacity(0.10), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(store.startupError != nil)
                .help("添加中转站")
                .accessibilityLabel("添加中转站")
            }
            .padding(.horizontal, 15)
            .padding(.bottom, 8)

            List(selection: $selectedDestination) {
                Section {
                    Label("工作台", systemImage: "square.grid.2x2.fill")
                        .tag(SidebarDestination.workbench)
                        .listRowSeparator(.hidden)

                    Label("公益站目录", systemImage: "heart.text.square")
                        .tag(SidebarDestination.communitySites)
                        .listRowSeparator(.hidden)
                }

                Section {
                    ForEach(store.providers) { provider in
                        ProviderSidebarRow(provider: provider)
                            .tag(SidebarDestination.provider(provider.id))
                            .listRowSeparator(.hidden)
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .background(HubTheme.sidebar)

            sidebarSummary
        }
        .background(HubTheme.sidebar)
        .navigationSplitViewColumnWidth(min: 170, ideal: 215, max: 275)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button(action: updater.checkForUpdates) {
                    Label("检查更新", systemImage: "arrow.clockwise")
                }
                .help("检查 macOS 版更新")

                Button {
                    perform {
                        try DataExportPanel.save(
                            name: "API账号聚合全部信息",
                            message: "JSON 文件包含全部站点、公益站目录、账号、密码、API Key、GitHub 凭据和设置，凭据以明文保存。",
                            makeData: store.exportAllInformation
                        )
                    }
                } label: {
                    Label("导出全部信息", systemImage: "square.and.arrow.up")
                }
                .disabled(store.startupError != nil || (store.providers.isEmpty && store.communitySites.isEmpty))
                .help("导出全部信息（JSON）")

                Button(action: beginAddingProvider) {
                    Label("添加中转站", systemImage: "plus")
                }
                .disabled(store.startupError != nil)
                .keyboardShortcut("n", modifiers: .command)
            }
        }
    }

    private var sidebarSummary: some View {
        HStack(spacing: 0) {
            summaryMetric(value: store.providers.count, title: "中转站")

            Rectangle()
                .fill(HubTheme.separator.opacity(0.65))
                .frame(width: 1, height: 30)

            summaryMetric(value: store.providers.reduce(0) { $0 + $1.accounts.count }, title: "账号")

            Rectangle()
                .fill(HubTheme.separator.opacity(0.65))
                .frame(width: 1, height: 30)

            summaryMetric(
                value: store.providers.reduce(0) { total, provider in
                    total + provider.accounts.reduce(0) { $0 + $1.keys.count }
                },
                title: "API Key"
            )
        }
        .padding(.vertical, 15)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(HubTheme.separator.opacity(0.55))
                .frame(height: 1)
        }
    }

    private func summaryMetric(value: Int, title: String) -> some View {
        VStack(spacing: 3) {
            Text(value.formatted())
                .modifier(HubTheme.scaledFont(size: 15, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
            Text(title)
                .modifier(HubTheme.scaledFont(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var detailContent: some View {
        if let startupError = store.startupError {
            ContentUnavailableView {
                Label("无法读取本地数据", systemImage: "externaldrive.badge.exclamationmark")
            } description: {
                Text(startupError)
            } actions: {
                Button("重试读取", action: store.reload)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(HubTheme.canvas)
        } else if selectedDestination == .communitySites {
            CommunitySiteDirectoryView(
                sites: store.communitySites,
                onAdd: { communitySiteEditor = CommunitySiteEditorRoute(site: nil) },
                onEdit: { communitySiteEditor = CommunitySiteEditorRoute(site: $0) },
                onCreateProvider: { site in
                    perform {
                        let providerID = try store.createProvider(fromCommunitySiteID: site.id)
                        selectedDestination = .provider(providerID)
                    }
                },
                onDelete: { pendingDeleteCommunitySite = $0 }
            )
        } else if selectedDestination == .workbench {
            WorkbenchDashboardView(
                providers: store.providers,
                onSelectProvider: { selectedDestination = .provider($0) },
                onAddProvider: beginAddingProvider,
                onBatchCheckIn: { showsBatchCheckIn = true },
                batchCheckInProgress: store.batchCheckInProgress
            )
        } else if let provider = selectedProvider {
            ProviderDetailView(
                provider: provider,
                store: store,
                onEdit: { providerEditor = ProviderEditorRoute(provider: provider) },
                onDelete: { pendingDeleteProvider = provider }
            )
        } else {
            WorkbenchDashboardView(
                providers: store.providers,
                onSelectProvider: { selectedDestination = .provider($0) },
                onAddProvider: beginAddingProvider,
                onBatchCheckIn: { showsBatchCheckIn = true },
                batchCheckInProgress: store.batchCheckInProgress
            )
        }
    }

    private var selectedProvider: RelayProvider? {
        guard case let .provider(providerID) = selectedDestination else { return nil }
        return store.providers.first { $0.id == providerID }
    }

    private var isConfirmingProviderDeletion: Binding<Bool> {
        Binding(
            get: { pendingDeleteProvider != nil },
            set: { if !$0 { pendingDeleteProvider = nil } }
        )
    }

    private var isConfirmingCommunitySiteDeletion: Binding<Bool> {
        Binding(
            get: { pendingDeleteCommunitySite != nil },
            set: { if !$0 { pendingDeleteCommunitySite = nil } }
        )
    }

    private func beginAddingProvider() {
        providerEditor = ProviderEditorRoute(provider: nil)
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
        } catch {
            errorMessage = error.localizedDescription
            showsError = true
        }
    }
}

private struct HubBrandMark: View {
    let size: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
                .fill(HubTheme.brandGradient)

            RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
                .fill(.ultraThinMaterial.opacity(0.22))

            Text("iApi")
                .font(.custom("AvenirNext-HeavyItalic", size: size * 0.38, relativeTo: .title))
                .tracking(-size * 0.025)
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .overlay {
            RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
                .strokeBorder(.white.opacity(0.46), lineWidth: 1)
        }
        .shadow(color: HubTheme.accent.opacity(0.20), radius: 10, y: 5)
        .accessibilityHidden(true)
    }
}

private struct ProviderEditorRoute: Identifiable {
    var provider: RelayProvider?
    var id = UUID()
}

private enum SidebarDestination: Hashable {
    case workbench
    case communitySites
    case provider(UUID)
}

private struct CommunitySiteEditorRoute: Identifiable {
    var site: CommunitySite?
    var id = UUID()
}

private struct ProviderSidebarRow: View {
    let provider: RelayProvider

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(HubTheme.accent.opacity(0.09))
                    .frame(width: 38, height: 38)

                Image(systemName: "server.rack")
                    .modifier(HubTheme.scaledFont(size: 15, weight: .medium))
                    .foregroundStyle(HubTheme.accent)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(provider.name)
                    .modifier(HubTheme.scaledFont(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(URL(string: provider.baseURL)?.host ?? provider.baseURL)
                    .modifier(HubTheme.scaledFont(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Text("\(provider.accounts.reduce(0) { $0 + $1.keys.count })")
                .modifier(HubTheme.scaledFont(size: 10, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(.quaternary, in: Capsule())
                .accessibilityLabel("\(provider.accounts.reduce(0) { $0 + $1.keys.count }) 个 API Key")
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }
}
