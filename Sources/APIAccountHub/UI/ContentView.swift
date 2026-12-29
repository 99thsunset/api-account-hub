import SwiftUI

struct ContentView: View {
    @ObservedObject var store: AccountStore
    @ObservedObject var updater: AppUpdater

    @State private var selectedDestination: SidebarDestination? = .workbench
    @State private var sidebarSearch = ""
    @FocusState private var sidebarFocus: SidebarDestination?
    @State private var workbench = WorkbenchSelection()
    @State private var drilldown: (id: UUID, filter: WorkbenchFilter)?
    @State private var providerEditor: ProviderEditorRoute?
    @State private var pendingDeleteProvider: RelayProvider?
    @State private var errorMessage: String?
    @State private var showsError = false
    @State private var showsBatchCheckIn = false
    @State private var isBatchBalanceProbeRunning = false
    @State private var batchBalanceProbeMessage: String?
    @State private var batchBalanceProbeError: String?

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detailContent
                .background { HubBackdrop() }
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
                }
                .buttonStyle(HubButtonStyle())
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
        .frame(minWidth: 800, minHeight: 420)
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
                    sidebarSearch = ""
                    selectedDestination = .provider(providerID)
                }
            }
        }
        .sheet(isPresented: $showsBatchCheckIn) {
            BatchCheckInSheet(store: store, initialAccountIDs: workbenchSelection)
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
        .alert("操作失败", isPresented: $showsError) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "请重试。")
        }
        .onChange(of: selectedDestination) { _, destination in
            if let drilldown, destination != .provider(drilldown.id) { self.drilldown = nil }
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
    }

    private var sidebar: some View {
        let filter = WorkbenchFilter(sidebarSearch)
        let providers = store.providers.filter(filter.matchesSite)
        return VStack(spacing: 0) {
            HStack(spacing: HubTheme.Layout.controlSpacing) {
                Text("Api")
                    .font(.system(size: 19, weight: .heavy)).italic()
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .background(HubTheme.orange.gradient, in: RoundedRectangle(cornerRadius: 10))
                Text("API 账号聚合")
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)

            HubSearchField(prompt: "查找中转站", text: $sidebarSearch, isPrimary: false)
                .onSubmit {
                    if let first = providers.first { selectedDestination = .provider(first.id) }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        navigationButton(.workbench) {
                            Label { Text("工作台") } icon: {
                                Image(systemName: "square.grid.2x2.fill")
                                    .font(.system(size: 22)).foregroundStyle(HubTheme.orange)
                            }
                        }
                        .keyboardShortcut("1", modifiers: .command)
                        navigationButton(.communitySites) {
                            Label { Text("公益站目录") } icon: {
                                Image(systemName: "heart.fill")
                                    .font(.system(size: 22)).foregroundStyle(HubTheme.orange)
                            }
                        }
                        .keyboardShortcut("2", modifiers: .command)
                        Text("中转站  \(providers.count)")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, 15)
                            .padding(.horizontal, 10)
                            .padding(.bottom, 4)
                        ForEach(providers) { provider in
                            navigationButton(.provider(provider.id)) {
                                ProviderSidebarRow(provider: provider)
                            }
                            .padding(.vertical, 5)
                        }
                        if providers.isEmpty {
                            Text(store.providers.isEmpty ? "尚未添加中转站" : "没有匹配的中转站")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                }
                .onChange(of: selectedDestination) { _, destination in
                    if let destination { proxy.scrollTo(destination) }
                }
                .onMoveCommand { direction in
                    guard let sidebarFocus, direction == .up || direction == .down else { return }
                    let destinations: [SidebarDestination] = [.workbench, .communitySites] + providers.map { .provider($0.id) }
                    guard let index = destinations.firstIndex(of: sidebarFocus) else { return }
                    let next = index + (direction == .up ? -1 : 1)
                    guard destinations.indices.contains(next) else { return }
                    self.sidebarFocus = destinations[next]
                    selectedDestination = destinations[next]
                }
            }

            Divider().padding(.horizontal, 12)
            HStack {
                SettingsLink {
                    Label { Text("设置与备份") } icon: {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 22)).foregroundStyle(HubTheme.orange)
                    }
                }
                .buttonStyle(.plain)
                Spacer(minLength: 4)
                Menu {
                    Button("检查更新…", systemImage: "arrow.clockwise", action: updater.checkForUpdates)
                    Button("导出全部信息…", systemImage: "square.and.arrow.up", action: exportAll)
                        .disabled(store.startupError != nil || (store.providers.isEmpty && store.communitySites.isEmpty))
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .hubIconMenu()
                .fixedSize()
                .help("检查更新与导出")
                .accessibilityLabel("检查更新与导出")
            }
            .padding(16)
        }
        .symbolRenderingMode(.hierarchical)
        .background(HubTheme.sidebar)
        .navigationSplitViewColumnWidth(min: 200, ideal: 232, max: 300)
    }

    private func navigationButton(
        _ destination: SidebarDestination,
        @ViewBuilder label: () -> some View
    ) -> some View {
        let active = selectedDestination == destination
        return Button {
            selectedDestination = destination
        } label: {
            label()
                .font(.system(size: 14, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? HubTheme.accent : Color.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, minHeight: HubTheme.Layout.sidebarRowHeight, alignment: .leading)
                .background(HubTheme.orange.opacity(active ? 0.12 : 0),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($sidebarFocus, equals: destination)
        .accessibilityAddTraits(active ? .isSelected : [])
        .id(destination)
    }

    private func exportAll() {
        perform {
            try DataExportPanel.save(
                name: "API账号聚合全部信息",
                message: "JSON 文件包含全部站点、公益站目录、账号、密码、API Key、GitHub 凭据和设置，凭据以明文保存。",
                makeData: store.exportAllInformation
            )
        }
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
                    .buttonStyle(HubButtonStyle())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if selectedDestination == .communitySites {
            CommunitySiteDirectoryView(
                sites: store.communitySites,
                updatedAt: store.communitySitesUpdatedAt,
                isRefreshing: store.isRefreshingCommunitySites,
                statusMessage: store.communitySiteCatalogStatus,
                onRefresh: {
                    Task { await store.refreshCommunitySites() }
                },
                onCreateProvider: { site in
                    perform {
                        let providerID = try store.createProvider(fromCommunitySiteID: site.id)
                        sidebarSearch = ""
                        selectedDestination = .provider(providerID)
                    }
                }
            )
        } else if let provider = selectedProvider {
            let filter = drilldown?.id == provider.id ? drilldown?.filter : nil
            ProviderDetailView(
                provider: provider,
                store: store,
                onEdit: { providerEditor = ProviderEditorRoute(provider: provider) },
                onDelete: { pendingDeleteProvider = provider },
                accountSearch: filter?.query ?? "",
                accountScope: filter?.scope ?? .all
            )
            .id(provider.id)
        } else {
            WorkbenchDashboardView(
                store: store,
                selection: $workbench,
                onSelectProvider: { id in
                    if workbench.section == .providers, let provider = store.providers.first(where: { $0.id == id }) {
                        let filter = WorkbenchFilter(workbench.queries[.providers, default: ""], scope: workbench.scope)
                        drilldown = (id, WorkbenchFilter(filter.matchesSite(provider) ? "" : filter.query, scope: filter.scope))
                    }
                    sidebarSearch = ""
                    selectedDestination = .provider(id)
                },
                onOpenCommunitySites: { selectedDestination = .communitySites },
                onAddProvider: beginAddingProvider,
                onBatchCheckIn: { showsBatchCheckIn = true },
                batchCheckInProgress: store.batchCheckInProgress,
                onBatchBalanceProbe: startBatchBalanceProbe,
                isBatchBalanceProbeRunning: isBatchBalanceProbeRunning,
                batchBalanceProbeMessage: batchBalanceProbeMessage,
                batchBalanceProbeError: batchBalanceProbeError
            )
        }
    }

    private var workbenchSelection: Set<UUID>? {
        guard workbench.section == .providers else { return nil }
        let filter = WorkbenchFilter(workbench.queries[.providers, default: ""], scope: workbench.scope)
        return filter.matchingAccountIDs(in: store.providers)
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

    private func beginAddingProvider() {
        providerEditor = ProviderEditorRoute(provider: nil)
    }

    private func startBatchBalanceProbe() {
        guard !isBatchBalanceProbeRunning, store.probingBalanceAccountIDs.isEmpty else { return }

        let accountCount = store.providers
            .filter { $0.websiteURL != nil }
            .reduce(0) { $0 + $1.accounts.count }
        guard accountCount > 0 else { return }

        isBatchBalanceProbeRunning = true
        batchBalanceProbeMessage = nil
        batchBalanceProbeError = nil

        Task { @MainActor in
            defer { isBatchBalanceProbeRunning = false }
            do {
                let failures = try await store.probeAllBalances()
                let successes = accountCount - failures.count
                if failures.isEmpty {
                    batchBalanceProbeMessage = "余额探测完成：成功读取 \(successes) 个账号。"
                } else {
                    batchBalanceProbeMessage = "余额探测完成：\(successes) 个成功，\(failures.count) 个失败。"
                    batchBalanceProbeError = failures.values.prefix(2).joined(separator: "；")
                }
            } catch {
                batchBalanceProbeError = error.localizedDescription
            }
        }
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

private struct ProviderEditorRoute: Identifiable {
    var provider: RelayProvider?
    var id = UUID()
}

private enum SidebarDestination: Hashable {
    case workbench
    case communitySites
    case provider(UUID)
}

private struct ProviderSidebarRow: View {
    let provider: RelayProvider

    var body: some View {
        HStack(spacing: HubTheme.Layout.controlSpacing) {
            Image(systemName: "server.rack").hubGlassIcon(size: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(provider.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(URL(string: provider.baseURL)?.host ?? provider.baseURL)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            Text(provider.accounts.count.formatted())
                .monospacedDigit()
                .font(.callout)
                .foregroundStyle(.secondary)
                .accessibilityLabel("\(provider.accounts.count) 个账号")
        }
        .contentShape(Rectangle())
        .help("\(provider.name) · \(provider.accounts.count) 个账号 · \(provider.accounts.flatMap(\.keys).count) 个 Key")
    }
}
