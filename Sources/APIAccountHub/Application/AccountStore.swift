import Combine
import Foundation
import WebKit

@MainActor
final class AccountStore: ObservableObject {
    @Published private(set) var providers: [RelayProvider] = []
    @Published private(set) var communitySites = CommunitySiteCatalog.sites
    @Published private(set) var communitySitesUpdatedAt: Date?
    @Published private(set) var isRefreshingCommunitySites = false
    @Published private(set) var communitySiteCatalogStatus: String?
    @Published private(set) var announcementFeeds: [SiteAnnouncementFeed] = []
    @Published private(set) var isRefreshingAnnouncements = false
    @Published private(set) var announcementCacheError: String?
    @Published private(set) var balanceProbeSettings = BalanceProbeSettings()
    @Published private(set) var probingBalanceAccountIDs: Set<UUID> = []
    @Published private(set) var connectionStates: [UUID: ConnectionState] = [:]
    @Published private(set) var loginPasswordAvailability: [UUID: CredentialAvailability] = [:]
    @Published private(set) var githubPasswordAvailability: [UUID: CredentialAvailability] = [:]
    @Published private(set) var githubTOTPAvailability: [UUID: CredentialAvailability] = [:]
    @Published private(set) var portalSessionCleanupFailures: [UUID: String] = [:]
    @Published private(set) var startupError: String?
    @Published private(set) var checkingInAccountIDs: Set<UUID> = []
    @Published private(set) var checkInErrors: [UUID: String] = [:]
    @Published private(set) var batchCheckInProgress: BatchCheckInProgress?
    @Published private(set) var bulkTestingKeyIDs: Set<UUID> = []

    private let metadataStore: any ProviderMetadataStore
    private let secretVault: any SecretVault
    private var probeTasks: [UUID: Task<Void, Never>] = [:]
    private let checkInService: any PortalCheckInPerforming
    private let balanceProbeService: any PortalBalanceProbing
    private let portalSessionRemover: any PortalSessionRemoving
    private let communitySiteCatalogService: CommunitySiteCatalogService
    private let announcementService: any PortalAnnouncementFetching
    private let announcementCache: SiteAnnouncementCache
    private var automaticAnnouncementTask: Task<Void, Never>?
    private var announcementRunID: UUID?
    private var lastAnnouncementAttemptAt: Date?
    private var checkInTasks: [UUID: Task<AccountCheckInResult, Error>] = [:]
    private var automaticCheckInTask: Task<Void, Never>?
    private var automaticBalanceProbeTask: Task<Void, Never>?
    private var balanceProbeTasks: [UUID: Task<SyncedBalance, Error>] = [:]
    private var synchronizingAccountIDs: Set<UUID> = []
    private var batchCheckInTask: Task<Void, Never>?
    private var checkInErrorDates: [UUID: Date] = [:]
    private var pendingAgentRouterOAuthAccountIDs = Set<UUID>()
    private var bulkProbeTask: Task<Void, Never>?
    private var bulkProbeRunID: UUID?
    private var dataGeneration = UUID()

    var firstPortalSessionCleanupFailure: PortalSessionCleanupFailure? {
        guard let accountID = portalSessionCleanupFailures.keys
            .sorted(by: { $0.uuidString < $1.uuidString })
            .first,
              let message = portalSessionCleanupFailures[accountID] else {
            return nil
        }
        return PortalSessionCleanupFailure(accountID: accountID, message: message)
    }

    init(
        metadataStore: any ProviderMetadataStore = MetadataRepository(),
        secretVault: any SecretVault = LocalSecretVault(),
        checkInService: (any PortalCheckInPerforming)? = nil,
        balanceProbeService: (any PortalBalanceProbing)? = nil,
        portalSessionRemover: (any PortalSessionRemoving)? = nil,
        communitySiteCatalogService: CommunitySiteCatalogService? = nil,
        announcementService: (any PortalAnnouncementFetching)? = nil,
        announcementCache: SiteAnnouncementCache? = nil
    ) {
        self.metadataStore = metadataStore
        self.secretVault = secretVault
        self.checkInService = checkInService ?? PortalCheckInService()
        self.balanceProbeService = balanceProbeService ?? PortalBalanceProbeService()
        self.portalSessionRemover = portalSessionRemover ?? WebKitPortalSessionRemover()
        self.communitySiteCatalogService = communitySiteCatalogService ?? CommunitySiteCatalogService()
        self.announcementService = announcementService ?? PortalAnnouncementService()
        self.announcementCache = announcementCache ?? SiteAnnouncementCache()
        reload()
    }

    func reload() {
        loadCachedCommunitySites()
        dataGeneration = UUID()
        announcementRunID = nil
        isRefreshingAnnouncements = false
        lastAnnouncementAttemptAt = nil
        announcementCacheError = nil
        batchCheckInTask?.cancel()
        batchCheckInTask = nil
        batchCheckInProgress = nil
        checkInTasks.values.forEach { $0.cancel() }
        checkInTasks.removeAll()
        checkingInAccountIDs = []
        probeTasks.values.forEach { $0.cancel() }
        bulkProbeTask?.cancel()
        bulkProbeRunID = nil
        bulkProbeTask = nil
        bulkTestingKeyIDs = []
        probeTasks.removeAll()
        connectionStates = [:]
        checkInErrors = [:]
        checkInErrorDates = [:]
        pendingAgentRouterOAuthAccountIDs = []
        balanceProbeTasks.values.forEach { $0.cancel() }
        balanceProbeTasks.removeAll()
        probingBalanceAccountIDs = []
        synchronizingAccountIDs = []

        do {
            try recoverPendingRestore()
            providers = try metadataStore.load()
            balanceProbeSettings = try metadataStore.loadBalanceProbeSettings()
            refreshLoginPasswordAvailability()
            startupError = nil
        } catch {
            providers = []
            balanceProbeSettings = BalanceProbeSettings()
            loginPasswordAvailability = [:]
            githubPasswordAvailability = [:]
            githubTOTPAvailability = [:]
            startupError = "无法读取本地账号数据。\(error.localizedDescription)"
        }
        announcementFeeds = announcementCache.load(for: providers)
    }

    var visibleAnnouncementFeeds: [SiteAnnouncementFeed] {
        announcementFeeds.filter { feed in providers.contains { feed.belongs(to: $0) } }
    }

    func startAutomaticAnnouncements() {
        guard automaticAnnouncementTask == nil else { return }
        automaticAnnouncementTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshAnnouncementsIfDue()
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
    }

    func refreshAnnouncementsIfDue(now: Date = .now) async {
        let hasNewSite = providers.contains { provider in
            provider.websiteURL != nil && !visibleAnnouncementFeeds.contains { $0.providerID == provider.id }
        }
        let intervalElapsed = lastAnnouncementAttemptAt.map { now.timeIntervalSince($0) >= 30 * 60 } ?? true
        guard hasNewSite || intervalElapsed else { return }
        await refreshAnnouncements()
    }

    func refreshAnnouncements() async {
        guard startupError == nil, !isRefreshingAnnouncements else { return }
        let runID = UUID()
        let generation = dataGeneration
        let candidates = providers.filter { $0.websiteURL != nil }
        announcementRunID = runID
        isRefreshingAnnouncements = true
        lastAnnouncementAttemptAt = .now
        announcementCacheError = nil
        announcementFeeds = visibleAnnouncementFeeds
        defer {
            if announcementRunID == runID {
                isRefreshingAnnouncements = false
                announcementRunID = nil
            }
        }

        for provider in candidates {
            guard !Task.isCancelled, dataGeneration == generation, announcementRunID == runID,
                  let websiteURL = provider.websiteURL else { return }
            var accounts: [UUID?] = provider.accounts.map { $0.id }
            if let cachedAccountID = announcementFeeds.first(where: { $0.providerID == provider.id })?.accountID,
               let index = accounts.firstIndex(where: { $0 == cachedAccountID }) {
                accounts.insert(accounts.remove(at: index), at: 0)
            }
            if accounts.isEmpty { accounts = [nil] }
            var reply = PortalAnnouncementReply(status: .failed, items: [], message: "公告读取失败，请稍后刷新。")
            var sourceAccountID: UUID?
            for accountID in accounts {
                sourceAccountID = accountID
                do {
                    reply = try await announcementService.fetch(websiteURL: websiteURL, accountID: accountID)
                } catch is CancellationError {
                    return
                } catch {
                    reply = PortalAnnouncementReply(
                        status: .failed, items: [], message: "公告读取失败，请检查网络或在账号网页登录后刷新。"
                    )
                }
                guard !Task.isCancelled, dataGeneration == generation, announcementRunID == runID else { return }
                if reply.status != .needsLogin { break }
            }
            guard let current = providers.first(where: { $0.id == provider.id }),
                  current.websiteURL == websiteURL,
                  sourceAccountID == nil || current.accounts.contains(where: { $0.id == sourceAccountID }) else { continue }
            var feed = announcementFeeds.first { $0.belongs(to: current) } ?? SiteAnnouncementFeed(
                providerID: provider.id, websiteURL: websiteURL, accountID: sourceAccountID,
                items: [], fetchedAt: nil, attemptedAt: .now, status: reply.status, message: reply.message
            )
            feed.attemptedAt = .now
            feed.status = reply.status
            feed.message = reply.message
            if reply.status == .succeeded {
                feed.items = reply.items
                feed.fetchedAt = .now
                feed.accountID = sourceAccountID
            }
            announcementFeeds.removeAll { $0.providerID == provider.id }
            announcementFeeds.append(feed)
        }
        guard !Task.isCancelled, dataGeneration == generation, announcementRunID == runID else { return }
        announcementFeeds = visibleAnnouncementFeeds
        do { try announcementCache.save(announcementFeeds) }
        catch { announcementCacheError = error.localizedDescription }
    }

    func refreshCommunitySites() async {
        guard !isRefreshingCommunitySites else { return }
        isRefreshingCommunitySites = true
        communitySiteCatalogStatus = nil
        defer { isRefreshingCommunitySites = false }

        do {
            let snapshot = try await communitySiteCatalogService.refresh()
            communitySites = snapshot.sites
            communitySitesUpdatedAt = snapshot.updatedAt
            communitySiteCatalogStatus = "目录已更新。"
        } catch {
            loadCachedCommunitySites()
            communitySiteCatalogStatus = "目录更新失败，继续使用可用的本地目录。\(error.localizedDescription)"
        }
    }

    private func loadCachedCommunitySites() {
        guard let snapshot = communitySiteCatalogService.cachedSnapshot() else {
            communitySites = CommunitySiteCatalog.sites
            communitySitesUpdatedAt = nil
            return
        }
        communitySites = snapshot.sites
        communitySitesUpdatedAt = snapshot.updatedAt
    }

    @discardableResult
    func addProvider(name: String, baseURL: String, websiteURL: String?) throws -> UUID {
        try ensureWritable()
        let cleanName = try validatedName(name, field: "中转站名称")
        let cleanBaseURL = try EndpointAddress.normalizedBaseURL(baseURL)
        let cleanWebsiteURL = try requiredWebsiteURL(websiteURL)
        let provider = RelayProvider(
            name: cleanName,
            baseURL: cleanBaseURL,
            websiteURL: cleanWebsiteURL
        )

        try commit(providers + [provider])
        return provider.id
    }

    func createProvider(fromCommunitySiteID id: UUID) throws -> UUID {
        guard let site = communitySites.first(where: { $0.id == id }),
              let websiteURL = site.providerWebsiteURL else {
            throw AccountStoreError.communitySiteNotFound
        }
        return try addProvider(
            name: site.suggestedProviderName,
            baseURL: site.apiBaseURL,
            websiteURL: websiteURL
        )
    }

    func updateProvider(
        id: UUID,
        name: String,
        baseURL: String,
        websiteURL: String?
    ) throws {
        try ensureWritable()
        let cleanName = try validatedName(name, field: "中转站名称")
        let cleanBaseURL = try EndpointAddress.normalizedBaseURL(baseURL)
        let cleanWebsiteURL = try requiredWebsiteURL(websiteURL)
        guard let index = providers.firstIndex(where: { $0.id == id }) else {
            throw AccountStoreError.providerNotFound
        }

        let baseURLChanged = providers[index].baseURL != cleanBaseURL
        let websiteChanged = providers[index].websiteURL != cleanWebsiteURL
        var updatedProviders = providers
        updatedProviders[index].name = cleanName
        updatedProviders[index].baseURL = cleanBaseURL
        updatedProviders[index].websiteURL = cleanWebsiteURL
        try commit(updatedProviders)

        if websiteChanged {
            providers[index].accounts.forEach {
                checkInTasks[$0.id]?.cancel()
                balanceProbeTasks[$0.id]?.cancel()
            }
        }

        if baseURLChanged {
            updatedProviders[index].accounts
                .flatMap(\.keys)
                .forEach { cancelProbe(for: $0.id) }
        }
    }

    func updatePortalSyncSettings(providerID: UUID, settings: PortalSyncSettings) throws {
        try ensureWritable()
        var normalizedSettings = settings
        normalizedSettings.keysEndpoint = try EndpointAddress.normalizedPortalEndpoint(settings.keysEndpoint)
        normalizedSettings.balanceEndpoint = try EndpointAddress.normalizedPortalEndpoint(settings.balanceEndpoint)
        normalizedSettings.modelsEndpoint = try EndpointAddress.normalizedPortalEndpoint(settings.modelsEndpoint)
        guard let providerIndex = providers.firstIndex(where: { $0.id == providerID }) else {
            throw AccountStoreError.providerNotFound
        }

        var updatedProviders = providers
        updatedProviders[providerIndex].syncSettings = normalizedSettings
        try commit(updatedProviders)
    }

    func synchronizeFromPortal(
        providerID: UUID,
        accountID: UUID,
        using webView: WKWebView,
        capturedResponses: [CapturedPortalResponse] = []
    ) async throws -> PortalSyncReport {
        try ensureWritable()
        guard !probingBalanceAccountIDs.contains(accountID),
              !synchronizingAccountIDs.contains(accountID),
              !checkingInAccountIDs.contains(accountID) else { throw AccountCheckInError.alreadyRunning }
        let syncGeneration = dataGeneration
        guard let provider = providers.first(where: { $0.id == providerID }),
              provider.accounts.contains(where: { $0.id == accountID }) else {
            throw AccountStoreError.accountNotFound
        }
        guard let websiteURL = provider.websiteURL else {
            throw EndpointAddressError.missingWebsiteURL
        }

        synchronizingAccountIDs.insert(accountID)
        defer {
            if dataGeneration == syncGeneration {
                synchronizingAccountIDs.remove(accountID)
            }
        }

        let payload = try await PortalSyncService.fetch(
            using: webView,
            websiteURL: websiteURL,
            settings: provider.syncSettings ?? PortalSyncSettings(),
            capturedResponses: capturedResponses
        )
        guard syncGeneration == dataGeneration,
              providers.first(where: { $0.id == providerID })?.websiteURL == websiteURL else {
            throw AccountStoreError.dataChanged
        }
        guard payload.hasSuccessfulEndpoint else {
            throw PortalSyncError.allEndpointsFailed(payload.failures, payload.diagnosis)
        }

        let keyChanges = try applyPortalSync(payload, providerID: providerID, accountID: accountID)

        var completedItems: [String] = []
        if let keyChanges {
            completedItems.append(
                "API Key 新增 \(keyChanges.added)，改名 \(keyChanges.renamed)，官网未返回 \(keyChanges.missingFromPortal)"
            )
            if keyChanges.merged > 0 {
                completedItems.append("合并重复 Key \(keyChanges.merged) 条")
            }
        }
        if payload.balance != nil {
            completedItems.append("更新余额")
        }
        if let models = payload.models {
            completedItems.append("同步模型 \(models.count) 个")
        }
        return PortalSyncReport(
            message: completedItems.joined(separator: " · "),
            warnings: payload.failures,
            diagnosis: payload.diagnosis ?? PortalSyncDiagnosis(
                interfaceProfile: "尚未识别到标准平台接口",
                capabilities: []
            )
        )
    }

    func exportAllInformation() throws -> Data {
        try ensureWritable()
        return try AccountDataExport.allInformation(
            providers: providers,
            balanceProbeSettings: balanceProbeSettings,
            communitySites: communitySites,
            readSecret: secretVault.read
        )
    }

    func exportAPIKey(id: UUID) throws -> Data {
        try ensureWritable()
        for provider in providers {
            for account in provider.accounts {
                if let key = account.keys.first(where: { $0.id == id }) {
                    return try AccountDataExport.singleAPIKey(
                        provider: provider, account: account, key: key, secret: secret(for: id)
                    )
                }
            }
        }
        throw AccountStoreError.keyNotFound
    }

    func makeEncryptedBackup(password: String) async throws -> Data {
        try ensureWritable()
        var credentials: [BackupCredential] = []
        for account in credentialAccounts(in: providers) {
            if let value = try secretVault.read(account: account) {
                credentials.append(BackupCredential(account: account, value: value))
            }
        }
        let snapshot = AccountHubBackupSnapshot(
            version: 1,
            createdAt: .now,
            providers: providers,
            balanceProbeSettings: balanceProbeSettings,
            communitySites: communitySites,
            credentials: credentials
        )
        return try await Task.detached(priority: .userInitiated) {
            try BackupArchive.encrypt(snapshot, password: password)
        }.value
    }

    func previewEncryptedBackup(_ data: Data, password: String) async throws -> BackupSummary {
        let snapshot = try await Task.detached(priority: .userInitiated) {
            try BackupArchive.decrypt(data, password: password)
        }.value
        return BackupSummary(providers: snapshot.providers, communitySites: communitySites)
    }

    func restoreEncryptedBackup(_ data: Data, password: String) async throws -> BackupSummary {
        try ensureWritable()
        let snapshot = try await Task.detached(priority: .userInitiated) {
            try BackupArchive.decrypt(data, password: password)
        }.value
        try Task.checkCancellation()
        try ensureWritable()

        let previousProviders = providers
        let previousAccounts = credentialAccounts(in: providers)
        let restoredAccounts = credentialAccounts(in: snapshot.providers)
        let affectedAccounts = Array(Set(previousAccounts).union(restoredAccounts)).sorted()
        let credentialSnapshots = try affectedAccounts.map { account in
            CredentialSnapshot(account: account, value: try secretVault.read(account: account))
        }
        let restoredCredentials = Dictionary(uniqueKeysWithValues: snapshot.credentials.map {
            ($0.account, $0.value)
        })

        let restoreState = BackupRestoreState(
            providers: previousProviders,
            balanceProbeSettings: balanceProbeSettings,
            communitySites: communitySites,
            credentials: credentialSnapshots.compactMap { snapshot in
                snapshot.value.map { BackupCredential(account: snapshot.account, value: $0) }
            },
            affectedAccounts: affectedAccounts
        )
        try metadataStore.prepareRestore(restoreState)

        dataGeneration = UUID()
        announcementRunID = nil
        isRefreshingAnnouncements = false
        lastAnnouncementAttemptAt = nil
        announcementFeeds = []
        batchCheckInTask?.cancel()
        batchCheckInTask = nil
        batchCheckInProgress = nil
        checkInTasks.values.forEach { $0.cancel() }
        checkInTasks.removeAll()
        checkingInAccountIDs = []
        synchronizingAccountIDs = []
        balanceProbeTasks.values.forEach { $0.cancel() }
        balanceProbeTasks.removeAll()
        probingBalanceAccountIDs = []
        probeTasks.values.forEach { $0.cancel() }
        probeTasks.removeAll()
        connectionStates = [:]
        bulkProbeTask?.cancel()
        bulkProbeTask = nil
        bulkProbeRunID = nil
        bulkTestingKeyIDs = []

        var metadataWasSaved = false
        do {
            for account in affectedAccounts {
                if let value = restoredCredentials[account] {
                    try secretVault.save(value, account: account)
                } else {
                    try secretVault.remove(account: account)
                }
            }
            try metadataStore.save(snapshot.providers)
            metadataWasSaved = true
            try metadataStore.saveBalanceProbeSettings(snapshot.balanceProbeSettings)
            try metadataStore.finishRestore()
        } catch {
            do {
                try restoreCredentialSnapshots(credentialSnapshots)
                if metadataWasSaved {
                    try metadataStore.save(previousProviders)
                    try metadataStore.saveBalanceProbeSettings(balanceProbeSettings)
                }
                try metadataStore.finishRestore()
            } catch {
                startupError = "恢复备份未完成，请点击重新载入以恢复本地资料。"
                throw AccountStoreError.rollbackFailed(error.localizedDescription)
            }
            throw error
        }

        let previousAccountIDs = Set(providers.flatMap(\.accounts).map(\.id))
        let restoredAccountIDs = Set(snapshot.providers.flatMap(\.accounts).map(\.id))
        checkInTasks.removeAll()
        probeTasks.removeAll()
        connectionStates = [:]
        checkInErrors = [:]
        checkInErrorDates = [:]
        pendingAgentRouterOAuthAccountIDs = []
        providers = snapshot.providers
        do { try announcementCache.save([]) }
        catch { announcementCacheError = error.localizedDescription }
        balanceProbeSettings = snapshot.balanceProbeSettings
        refreshLoginPasswordAvailability()
        for accountID in previousAccountIDs.union(restoredAccountIDs) {
            removePortalSession(accountID: accountID)
        }
        checkInErrors = [:]
        checkInErrorDates = [:]

        return BackupSummary(providers: snapshot.providers, communitySites: communitySites)
    }

    private func recoverPendingRestore() throws {
        guard let state = try metadataStore.pendingRestore() else { return }
        var credentials: [String: String] = [:]
        for credential in state.credentials {
            credentials[credential.account] = credential.value
        }
        let snapshots = state.affectedAccounts.map { account in
            CredentialSnapshot(account: account, value: credentials[account])
        }
        try restoreCredentialSnapshots(snapshots)
        try metadataStore.save(state.providers)
        try metadataStore.saveBalanceProbeSettings(state.balanceProbeSettings)
        try metadataStore.finishRestore()
    }

    private func credentialAccounts(in providers: [RelayProvider]) -> [String] {
        let accountIDs = providers.flatMap(\.accounts).flatMap { account in
            account.keys.map(\.keychainAccount) + [
                account.loginPasswordKeychainAccount,
                account.agentRouterGitHubPasswordVaultAccount,
                account.agentRouterGitHubTOTPVaultAccount
            ]
        }
        return Array(Set(accountIDs)).sorted()
    }

    func updateCheckInSettings(providerID: UUID, accountID: UUID, settings: AccountCheckInSettings) throws {
        try ensureWritable()
        let settings = try settings.validated()
        guard let providerIndex = providers.firstIndex(where: { $0.id == providerID }),
              let accountIndex = providers[providerIndex].accounts.firstIndex(where: { $0.id == accountID }) else {
            throw AccountStoreError.accountNotFound
        }
        var updatedProviders = providers
        updatedProviders[providerIndex].accounts[accountIndex].checkInSettings = settings
        try commit(updatedProviders)
        checkInTasks[accountID]?.cancel()
        checkInErrors[accountID] = nil
        checkInErrorDates[accountID] = nil
    }

    func updateBalanceProbeSettings(_ settings: BalanceProbeSettings) throws {
        try ensureWritable()
        let settings = try settings.validated()
        try metadataStore.saveBalanceProbeSettings(settings)
        balanceProbeSettings = settings
        if settings.isEnabled {
            Task { await runDueBalanceProbes() }
        }
    }

    func probeBalance(providerID: UUID, accountID: UUID) async throws -> SyncedBalance {
        try ensureWritable()
        guard !probingBalanceAccountIDs.contains(accountID),
              !synchronizingAccountIDs.contains(accountID),
              !checkingInAccountIDs.contains(accountID) else { throw AccountCheckInError.alreadyRunning }
        guard let provider = providers.first(where: { $0.id == providerID }),
              provider.accounts.contains(where: { $0.id == accountID }) else {
            throw AccountStoreError.accountNotFound
        }
        guard let websiteURL = provider.websiteURL else { throw EndpointAddressError.missingWebsiteURL }

        let generation = dataGeneration
        let attemptedAt = Date.now
        try saveBalanceProbeRecord(
            BalanceProbeRecord(attemptedAt: attemptedAt, status: .inProgress),
            providerID: providerID,
            accountID: accountID
        )
        probingBalanceAccountIDs.insert(accountID)
        let task = Task {
            try await balanceProbeService.fetchBalance(
                websiteURL: websiteURL,
                accountID: accountID,
                settings: provider.syncSettings ?? PortalSyncSettings()
            )
        }
        balanceProbeTasks[accountID] = task
        defer {
            if dataGeneration == generation {
                probingBalanceAccountIDs.remove(accountID)
                balanceProbeTasks[accountID] = nil
            }
        }

        do {
            let balance = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            try Task.checkCancellation()
            guard dataGeneration == generation,
                  let currentProvider = providers.first(where: { $0.id == providerID }),
                  currentProvider.websiteURL == websiteURL,
                  currentProvider.syncSettings == provider.syncSettings,
                  currentProvider.accounts.contains(where: { $0.id == accountID }) else {
                throw AccountStoreError.dataChanged
            }
            var updatedProviders = providers
            guard let providerIndex = updatedProviders.firstIndex(where: { $0.id == providerID }),
                  let accountIndex = updatedProviders[providerIndex].accounts.firstIndex(where: { $0.id == accountID }) else {
                throw AccountStoreError.accountNotFound
            }
            updatedProviders[providerIndex].accounts[accountIndex].balance = balance.value
            updatedProviders[providerIndex].accounts[accountIndex].balanceUnit = balance.unit
            updatedProviders[providerIndex].accounts[accountIndex].balanceProbeRecord = BalanceProbeRecord(
                attemptedAt: attemptedAt,
                status: .succeeded
            )
            try commit(updatedProviders)
            return balance
        } catch {
            if dataGeneration == generation,
               let currentProvider = providers.first(where: { $0.id == providerID }),
               currentProvider.websiteURL == websiteURL,
               currentProvider.syncSettings == provider.syncSettings,
               currentProvider.accounts.contains(where: { $0.id == accountID }) {
                try saveBalanceProbeRecord(
                    BalanceProbeRecord(
                        attemptedAt: attemptedAt,
                        status: .failed,
                        message: error.localizedDescription
                    ),
                    providerID: providerID,
                    accountID: accountID
                )
            }
            throw error
        }
    }

    func probeAllBalances() async throws -> [UUID: String] {
        try ensureWritable()
        let runGeneration = dataGeneration
        let candidates = providers.flatMap { provider in
            provider.accounts.compactMap { account -> (UUID, UUID)? in
                guard provider.websiteURL != nil else { return nil }
                return (provider.id, account.id)
            }
        }
        guard !candidates.isEmpty else { throw BalanceProbeError.noAccounts }
        var failures: [UUID: String] = [:]
        for (providerID, accountID) in candidates {
            try Task.checkCancellation()
            guard dataGeneration == runGeneration else { throw AccountStoreError.dataChanged }
            do {
                _ = try await probeBalance(providerID: providerID, accountID: accountID)
            } catch {
                failures[accountID] = error.localizedDescription
            }
        }
        return failures
    }

    @discardableResult
    func checkIn(
        providerID: UUID, accountID: UUID, retryUnconfirmed: Bool = false, using webView: WKWebView? = nil
    ) async throws -> AccountCheckInResult {
        try ensureWritable()
        let checkInGeneration = dataGeneration
        guard !checkingInAccountIDs.contains(accountID),
              !synchronizingAccountIDs.contains(accountID),
              !probingBalanceAccountIDs.contains(accountID) else { throw AccountCheckInError.alreadyRunning }
        guard let provider = providers.first(where: { $0.id == providerID }),
              let account = provider.accounts.first(where: { $0.id == accountID }),
              let websiteURL = provider.websiteURL else { throw AccountStoreError.accountNotFound }
        if account.checkInRecord?.completedToday() == true {
            return AccountCheckInResult(status: .alreadyCompleted)
        }
        let settings = try (account.checkInSettings ?? AccountCheckInSettings()).validated()
        let attemptedAt = Date.now
        let supportsAgentRouterGitHubLogin = provider.supportsAgentRouterCheckIn
        let verifyOnly = account.checkInRecord?.requiresStatusCheck(now: attemptedAt) == true
            && !(retryUnconfirmed && supportsAgentRouterGitHubLogin)
        let hasEnabledGitHubCredentials = account.agentRouterGitHubSettings?.isEnabled == true
        let githubCredentials: AgentRouterGitHubCredentials?
        if supportsAgentRouterGitHubLogin && !verifyOnly {
            let password: String?
            let totpSecret: String?
            if hasEnabledGitHubCredentials {
                password = try secretVault.read(account: account.agentRouterGitHubPasswordVaultAccount)
                totpSecret = try secretVault.read(account: account.agentRouterGitHubTOTPVaultAccount)
            } else {
                password = nil
                totpSecret = nil
            }
            githubCredentials = AgentRouterGitHubCredentials(
                username: hasEnabledGitHubCredentials ? account.agentRouterGitHubSettings?.username : nil,
                password: password,
                totpSecret: totpSecret,
                continueExistingOAuth: pendingAgentRouterOAuthAccountIDs.contains(accountID)
            )
        } else {
            githubCredentials = nil
        }
        // Persist the attempt before any write, so a crash cannot silently replay today's action.
        try saveCheckInRecord(
            AccountCheckInRecord(attemptedAt: attemptedAt, completedAt: account.checkInRecord?.completedAt, status: .uncertain),
            providerID: providerID, accountID: accountID
        )
        checkingInAccountIDs.insert(accountID)
        checkInErrors[accountID] = nil
        checkInErrorDates[accountID] = nil
        let task = Task {
            try await checkInService.perform(
                websiteURL: websiteURL,
                accountID: accountID,
                settings: settings,
                githubCredentials: githubCredentials,
                verifyOnly: verifyOnly,
                using: webView
            )
        }
        checkInTasks[accountID] = task
        defer {
            if dataGeneration == checkInGeneration {
                checkingInAccountIDs.remove(accountID)
                checkInTasks[accountID] = nil
            }
        }
        let result: AccountCheckInResult
        do {
            result = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            try Task.checkCancellation()
            guard !task.isCancelled else { throw CancellationError() }
        } catch {
            // Preserve the uncertain record when cancellation could follow a submitted action.
            let status: AccountCheckInStatus = verifyOnly || error is CancellationError ? .uncertain : .failed
            if dataGeneration == checkInGeneration {
                try saveCheckInRecord(
                    AccountCheckInRecord(attemptedAt: attemptedAt, completedAt: account.checkInRecord?.completedAt, status: status),
                    providerID: providerID, accountID: accountID
                )
            }
            throw error
        }
        guard let current = providers.first(where: { $0.id == providerID }), current.websiteURL == websiteURL,
              let currentAccount = current.accounts.first(where: { $0.id == accountID }),
              (currentAccount.checkInSettings ?? AccountCheckInSettings()) == settings,
              currentAccount.agentRouterGitHubSettings == account.agentRouterGitHubSettings else {
            throw AccountCheckInError.settingsChanged
        }
        try saveCheckInRecord(
            AccountCheckInRecord(
                attemptedAt: attemptedAt,
                completedAt: result.status.isSuccessful ? .now : currentAccount.checkInRecord?.completedAt,
                status: result.status, issue: result.issue
            ), providerID: providerID, accountID: accountID,
            balance: result.status.isSuccessful ? result.balance : nil
        )
        if webView != nil, githubCredentials != nil,
           result.status == .needsVerification || result.status == .needsGitHubCredentials {
            pendingAgentRouterOAuthAccountIDs.insert(accountID)
        } else {
            pendingAgentRouterOAuthAccountIDs.remove(accountID)
        }
        return result
    }

    func startAutomaticCheckIns() {
        guard automaticCheckInTask == nil else { return }
        automaticCheckInTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.runDueCheckIns()
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
    }

    func startAutomaticBalanceProbes() {
        guard automaticBalanceProbeTask == nil else { return }
        automaticBalanceProbeTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.runDueBalanceProbes()
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
    }

    func runDueBalanceProbes(now: Date = .now) async {
        guard startupError == nil,
              balanceProbeSettings.isEnabled,
              batchCheckInTask == nil,
              synchronizingAccountIDs.isEmpty,
              probingBalanceAccountIDs.isEmpty else { return }
        let runGeneration = dataGeneration
        let interval = balanceProbeSettings
        let candidates = providers.flatMap { provider in
            provider.accounts.compactMap { account -> (UUID, UUID)? in
                guard provider.websiteURL != nil,
                      interval.isDue(record: account.balanceProbeRecord, now: now),
                      !checkingInAccountIDs.contains(account.id),
                      !synchronizingAccountIDs.contains(account.id) else { return nil }
                return (provider.id, account.id)
            }
        }
        for (providerID, accountID) in candidates {
            guard !Task.isCancelled, dataGeneration == runGeneration, batchCheckInTask == nil,
                  balanceProbeSettings == interval else { return }
            do {
                _ = try await probeBalance(providerID: providerID, accountID: accountID)
            } catch {
                continue
            }
        }
    }

    func startBatchCheckIn(accountIDs: Set<UUID>, retryUnconfirmedAccountIDs: Set<UUID> = []) throws {
        try ensureWritable()
        guard batchCheckInTask == nil else { throw AccountCheckInError.batchAlreadyRunning }
        let items = providers.flatMap { provider in
            provider.accounts.filter { accountIDs.contains($0.id) }.map { account in
                BatchCheckInItem(
                    providerID: provider.id, providerName: provider.name,
                    accountID: account.id, accountName: account.name
                )
            }
        }
        guard !items.isEmpty else { throw AccountCheckInError.noBatchAccounts }

        let progress = BatchCheckInProgress(items: items)
        batchCheckInProgress = progress
        let runGeneration = dataGeneration
        batchCheckInTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if batchCheckInProgress?.id == progress.id {
                    for index in items.indices where batchCheckInProgress?.items[index].state == .pending {
                        batchCheckInProgress?.items[index].state = .skipped("任务已停止")
                    }
                    batchCheckInProgress?.isRunning = false
                    batchCheckInTask = nil
                }
            }

            for (index, item) in items.enumerated() {
                guard !Task.isCancelled, dataGeneration == runGeneration,
                      batchCheckInProgress?.id == progress.id else { return }
                guard let provider = providers.first(where: { $0.id == item.providerID }),
                      provider.websiteURL != nil,
                      provider.accounts.contains(where: { $0.id == item.accountID }) else {
                    batchCheckInProgress?.items[index].state = .skipped("账号已删除或官网地址缺失")
                    continue
                }
                guard !checkingInAccountIDs.contains(item.accountID),
                      !synchronizingAccountIDs.contains(item.accountID),
                      !probingBalanceAccountIDs.contains(item.accountID) else {
                    batchCheckInProgress?.items[index].state = .skipped("账号正在执行官网任务")
                    continue
                }
                batchCheckInProgress?.items[index].state = .running
                do {
                    let result = try await checkIn(
                        providerID: item.providerID, accountID: item.accountID,
                        retryUnconfirmed: retryUnconfirmedAccountIDs.contains(item.accountID)
                    )
                    guard batchCheckInProgress?.id == progress.id else { return }
                    batchCheckInProgress?.items[index].issue = result.issue
                    batchCheckInProgress?.items[index].state = .completed(result.status)
                } catch is CancellationError {
                    guard batchCheckInProgress?.id == progress.id else { return }
                    batchCheckInProgress?.items[index].state = .completed(.uncertain)
                    if Task.isCancelled { return }
                } catch {
                    guard batchCheckInProgress?.id == progress.id else { return }
                    batchCheckInProgress?.items[index].state = .failed(error.localizedDescription)
                    checkInErrors[item.accountID] = error.localizedDescription
                    checkInErrorDates[item.accountID] = .now
                }
            }
        }
    }

    func cancelBatchCheckIn() {
        guard batchCheckInProgress?.isRunning == true else { return }
        batchCheckInProgress?.isCancelling = true
        batchCheckInTask?.cancel()
    }

    func runDueCheckIns(now: Date = .now, calendar: Calendar = .current) async {
        guard startupError == nil, batchCheckInTask == nil else { return }
        let runGeneration = dataGeneration
        let candidates = providers.flatMap { provider in
            provider.accounts.map { (provider.id, $0.id) }
        }
        for (providerID, accountID) in candidates {
            guard !Task.isCancelled, dataGeneration == runGeneration, batchCheckInTask == nil else { return }
            guard let provider = providers.first(where: { $0.id == providerID }), provider.websiteURL != nil,
                  let account = provider.accounts.first(where: { $0.id == accountID }),
                  account.checkInSettings?.isDue(record: account.checkInRecord, now: now, calendar: calendar) == true,
                  !checkingInAccountIDs.contains(accountID),
                  !synchronizingAccountIDs.contains(accountID),
                  !probingBalanceAccountIDs.contains(accountID),
                  checkInErrorDates[accountID].map({ !calendar.isDate($0, inSameDayAs: now) }) ?? true else { continue }
            do {
                try await checkIn(providerID: providerID, accountID: accountID)
            } catch {
                guard dataGeneration == runGeneration else { return }
                checkInErrors[accountID] = error.localizedDescription
                checkInErrorDates[accountID] = now
            }
        }
    }

    private func saveCheckInRecord(
        _ record: AccountCheckInRecord,
        providerID: UUID,
        accountID: UUID,
        balance: SyncedBalance? = nil
    ) throws {
        guard let providerIndex = providers.firstIndex(where: { $0.id == providerID }),
              let accountIndex = providers[providerIndex].accounts.firstIndex(where: { $0.id == accountID }) else {
            throw AccountStoreError.accountNotFound
        }
        var updatedProviders = providers
        updatedProviders[providerIndex].accounts[accountIndex].checkInRecord = record
        if let balance {
            updatedProviders[providerIndex].accounts[accountIndex].balance = balance.value
            updatedProviders[providerIndex].accounts[accountIndex].balanceUnit = balance.unit
        }
        try commit(updatedProviders)
    }

    private func saveBalanceProbeRecord(
        _ record: BalanceProbeRecord,
        providerID: UUID,
        accountID: UUID
    ) throws {
        guard let providerIndex = providers.firstIndex(where: { $0.id == providerID }),
              let accountIndex = providers[providerIndex].accounts.firstIndex(where: { $0.id == accountID }) else {
            throw AccountStoreError.accountNotFound
        }
        var updatedProviders = providers
        updatedProviders[providerIndex].accounts[accountIndex].balanceProbeRecord = record
        try commit(updatedProviders)
    }

    func applyPortalSync(
        _ payload: PortalSyncPayload,
        providerID: UUID,
        accountID: UUID
    ) throws -> PortalKeySyncChanges? {
        try ensureWritable()
        guard let providerIndex = providers.firstIndex(where: { $0.id == providerID }) else {
            throw AccountStoreError.providerNotFound
        }
        guard let accountIndex = providers[providerIndex].accounts.firstIndex(where: { $0.id == accountID }) else {
            throw AccountStoreError.accountNotFound
        }

        var updatedProviders = providers
        var account = updatedProviders[providerIndex].accounts[accountIndex]
        let previousKeyIDs = Set(account.keys.map(\.id))
        var credentialChanges: [CredentialChange] = []
        var credentialSnapshots: [CredentialSnapshot] = []
        var keyChanges: PortalKeySyncChanges?

        do {
            if let remoteKeys = payload.keys {
                keyChanges = try synchronizePortalKeys(
                    remoteKeys,
                    in: &account,
                    credentialChanges: &credentialChanges
                )
            }

            if let balance = payload.balance {
                account.balance = balance.value
                account.balanceUnit = balance.unit
            }
            if let models = payload.models {
                account.syncedModels = models
            }
            account.lastSyncedAt = .now
            updatedProviders[providerIndex].accounts[accountIndex] = account
            credentialSnapshots = try applyCredentialChanges(credentialChanges)
            try commit(updatedProviders)
        } catch {
            try restoreCredentialSnapshots(credentialSnapshots)
            throw error
        }
        for keyID in previousKeyIDs.subtracting(account.keys.map(\.id)) {
            cancelProbe(for: keyID)
        }
        return keyChanges
    }

    private func synchronizePortalKeys(
        _ remoteKeys: [RemoteAPIKey],
        in account: inout ProviderAccount,
        credentialChanges: inout [CredentialChange]
    ) throws -> PortalKeySyncChanges {
        var uniqueRemoteKeys: [RemoteAPIKey] = []
        var seenSecrets = Set<String>()
        for remoteKey in remoteKeys {
            let secret = RemoteAPIKey.normalizedSecret(
                remoteKey.secret,
                usesNewAPITokenFormat: remoteKey.usesNewAPITokenFormat
            )
            guard !secret.isEmpty,
                  seenSecrets.insert(secret).inserted else {
                continue
            }

            let cleanName = remoteKey.name.trimmingCharacters(in: .whitespacesAndNewlines)
            uniqueRemoteKeys.append(
                RemoteAPIKey(
                    name: cleanName.isEmpty ? "同步密钥" : cleanName,
                    secret: secret,
                    usesNewAPITokenFormat: remoteKey.usesNewAPITokenFormat
                )
            )
        }

        var storedSecrets: [UUID: String] = [:]
        for key in account.keys {
            storedSecrets[key.id] = try secretVault.read(account: key.keychainAccount)
        }

        var returnedKeyIDs = Set<UUID>()
        var duplicateKeyIDs = Set<UUID>()
        var added = 0
        var renamed = 0
        for remoteKey in uniqueRemoteKeys {
            let matchingIndexes = account.keys.indices.filter { index in
                let key = account.keys[index]
                guard !duplicateKeyIDs.contains(key.id), let secret = storedSecrets[key.id] else { return false }
                return RemoteAPIKey.normalizedSecret(
                    secret,
                    usesNewAPITokenFormat: remoteKey.usesNewAPITokenFormat
                ) == remoteKey.secret
            }
            if let index = matchingIndexes.first {
                let keyID = account.keys[index].id
                returnedKeyIDs.insert(keyID)
                if account.keys[index].name != remoteKey.name {
                    account.keys[index].name = remoteKey.name
                    renamed += 1
                }
                account.keys[index].portalSyncStatus = .synced
                if storedSecrets[keyID] != remoteKey.secret {
                    credentialChanges.append(CredentialChange(account: account.keys[index].keychainAccount, replacement: remoteKey.secret))
                }
                for duplicateIndex in matchingIndexes.dropFirst() {
                    let duplicate = account.keys[duplicateIndex]
                    duplicateKeyIDs.insert(duplicate.id)
                    credentialChanges.append(CredentialChange(account: duplicate.keychainAccount, replacement: nil))
                }
                continue
            }

            let key = APIKeyEntry(name: remoteKey.name, portalSyncStatus: .synced)
            credentialChanges.append(CredentialChange(account: key.keychainAccount, replacement: remoteKey.secret))
            account.keys.append(key)
            returnedKeyIDs.insert(key.id)
            added += 1
        }

        account.keys.removeAll { duplicateKeyIDs.contains($0.id) }
        var missingFromPortal = 0
        for index in account.keys.indices where account.keys[index].portalSyncStatus != .manual {
            if returnedKeyIDs.contains(account.keys[index].id) {
                account.keys[index].portalSyncStatus = .synced
            } else {
                if account.keys[index].portalSyncStatus != .missingFromPortal {
                    missingFromPortal += 1
                }
                account.keys[index].portalSyncStatus = .missingFromPortal
            }
        }

        return PortalKeySyncChanges(
            added: added,
            renamed: renamed,
            missingFromPortal: missingFromPortal,
            merged: duplicateKeyIDs.count
        )
    }

    @discardableResult
    func addAccount(
        providerID: UUID,
        name: String,
        loginUsername: String?,
        loginPassword: String?,
        autoLoginEnabled: Bool = false,
        agentRouterGitHubSettings: AgentRouterGitHubSettings? = nil,
        githubPassword: String? = nil,
        githubTOTPSecret: String? = nil
    ) throws -> UUID {
        try ensureWritable()
        let cleanName = try validatedName(name, field: "账号名称")
        let cleanUsername = cleanedOptionalValue(loginUsername)
        guard let providerIndex = providers.firstIndex(where: { $0.id == providerID }) else {
            throw AccountStoreError.providerNotFound
        }

        let settings = normalizedGitHubSettings(agentRouterGitHubSettings)
        let account = ProviderAccount(
            name: cleanName,
            loginUsername: cleanUsername,
            autoLoginEnabled: autoLoginEnabled,
            agentRouterGitHubSettings: settings
        )
        let password = loginPassword.flatMap { $0.isEmpty ? nil : $0 }
        let cleanGitHubPassword = githubPassword.flatMap { $0.isEmpty ? nil : $0 }
        let cleanTOTPSecret = try githubTOTPSecret.flatMap { value in
            value.isEmpty ? nil : try GitHubTOTP.normalizedSecret(value)
        }
        var secretChanges: [CredentialChange] = []
        if let password {
            secretChanges.append(CredentialChange(account: account.loginPasswordKeychainAccount, replacement: password))
        }
        if let cleanGitHubPassword {
            secretChanges.append(CredentialChange(account: account.agentRouterGitHubPasswordVaultAccount, replacement: cleanGitHubPassword))
        }
        if let cleanTOTPSecret {
            secretChanges.append(CredentialChange(account: account.agentRouterGitHubTOTPVaultAccount, replacement: cleanTOTPSecret))
        }
        let credentialSnapshots = try applyCredentialChanges(secretChanges)

        var updatedProviders = providers
        updatedProviders[providerIndex].accounts.append(account)
        do {
            try commit(updatedProviders)
            loginPasswordAvailability[account.id] = password == nil ? .empty : .saved
            githubPasswordAvailability[account.id] = cleanGitHubPassword == nil ? .empty : .saved
            githubTOTPAvailability[account.id] = cleanTOTPSecret == nil ? .empty : .saved
        } catch {
            try restoreCredentialSnapshots(credentialSnapshots)
            throw error
        }

        return account.id
    }

    func updateAccount(
        providerID: UUID,
        accountID: UUID,
        name: String,
        loginUsername: String?,
        loginPassword: String? = nil,
        clearLoginPassword: Bool = false,
        autoLoginEnabled: Bool? = nil,
        agentRouterGitHubSettings: AgentRouterGitHubSettings? = nil,
        githubPassword: String? = nil,
        githubTOTPSecret: String? = nil,
        clearGitHubPassword: Bool = false,
        clearGitHubTOTPSecret: Bool = false
    ) throws {
        try ensureWritable()
        let cleanName = try validatedName(name, field: "账号名称")
        let cleanUsername = cleanedOptionalValue(loginUsername)
        guard let providerIndex = providers.firstIndex(where: { $0.id == providerID }) else {
            throw AccountStoreError.providerNotFound
        }
        guard let accountIndex = providers[providerIndex].accounts.firstIndex(where: { $0.id == accountID }) else {
            throw AccountStoreError.accountNotFound
        }

        let account = providers[providerIndex].accounts[accountIndex]
        let settings = normalizedGitHubSettings(agentRouterGitHubSettings)
        let replacementPassword = loginPassword.flatMap { $0.isEmpty ? nil : $0 }
        let replacementGitHubPassword = githubPassword.flatMap { $0.isEmpty ? nil : $0 }
        let replacementTOTPSecret = try githubTOTPSecret.flatMap { value in
            value.isEmpty ? nil : try GitHubTOTP.normalizedSecret(value)
        }
        var secretChanges: [CredentialChange] = []
        if replacementPassword != nil || clearLoginPassword {
            secretChanges.append(
                CredentialChange(
                    account: account.loginPasswordKeychainAccount,
                    replacement: replacementPassword
                ))
        }
        if replacementGitHubPassword != nil || clearGitHubPassword {
            secretChanges.append(
                CredentialChange(
                    account: account.agentRouterGitHubPasswordVaultAccount,
                    replacement: replacementGitHubPassword
                ))
        }
        if replacementTOTPSecret != nil || clearGitHubTOTPSecret {
            secretChanges.append(
                CredentialChange(
                    account: account.agentRouterGitHubTOTPVaultAccount,
                    replacement: replacementTOTPSecret
                ))
        }
        let credentialSnapshots = try applyCredentialChanges(secretChanges)

        var updatedProviders = providers
        updatedProviders[providerIndex].accounts[accountIndex].name = cleanName
        updatedProviders[providerIndex].accounts[accountIndex].loginUsername = cleanUsername
        if let autoLoginEnabled {
            updatedProviders[providerIndex].accounts[accountIndex].autoLoginEnabled = autoLoginEnabled
        }
        if agentRouterGitHubSettings != nil {
            updatedProviders[providerIndex].accounts[accountIndex].agentRouterGitHubSettings = settings
        }

        do {
            try commit(updatedProviders)
            if replacementPassword != nil || clearLoginPassword {
                refreshLoginPasswordAvailability(for: updatedProviders[providerIndex].accounts[accountIndex])
            }
            if replacementGitHubPassword != nil || clearGitHubPassword {
                githubPasswordAvailability[accountID] = replacementGitHubPassword == nil ? .empty : .saved
            }
            if replacementTOTPSecret != nil || clearGitHubTOTPSecret {
                githubTOTPAvailability[accountID] = replacementTOTPSecret == nil ? .empty : .saved
            }
        } catch {
            try restoreCredentialSnapshots(credentialSnapshots)
            throw error
        }
    }

    func removeAccount(providerID: UUID, accountID: UUID) throws {
        try ensureWritable()
        guard let providerIndex = providers.firstIndex(where: { $0.id == providerID }) else {
            throw AccountStoreError.providerNotFound
        }
        guard let account = providers[providerIndex].accounts.first(where: { $0.id == accountID }) else {
            throw AccountStoreError.accountNotFound
        }

        let credentialAccounts = account.keys.map(\.keychainAccount)
            + [
                account.loginPasswordKeychainAccount,
                account.agentRouterGitHubPasswordVaultAccount,
                account.agentRouterGitHubTOTPVaultAccount
            ]
        let storedSecrets = try readStoredSecrets(for: credentialAccounts)
        var removedSecrets: [StoredSecret] = []

        do {
            for secret in storedSecrets {
                try secretVault.remove(account: secret.account)
                removedSecrets.append(secret)
            }
        } catch {
            try restore(removedSecrets)
            throw error
        }

        var updatedProviders = providers
        updatedProviders[providerIndex].accounts.removeAll { $0.id == accountID }
        do {
            try commit(updatedProviders)
        } catch {
            try restore(removedSecrets)
            throw error
        }

        loginPasswordAvailability[accountID] = nil
        githubPasswordAvailability[accountID] = nil
        githubTOTPAvailability[accountID] = nil
        pendingAgentRouterOAuthAccountIDs.remove(accountID)
        checkInTasks[accountID]?.cancel()
        balanceProbeTasks[accountID]?.cancel()
        checkInErrors[accountID] = nil
        account.keys.forEach { cancelProbe(for: $0.id) }
        removePortalSession(accountID: accountID)
    }

    func addKey(providerID: UUID, accountID: UUID, name: String, secret: String) throws {
        try ensureWritable()
        let cleanName = try validatedName(name, field: "密钥名称")
        guard !secret.isEmpty else {
            throw AccountStoreError.emptySecret
        }
        guard let providerIndex = providers.firstIndex(where: { $0.id == providerID }) else {
            throw AccountStoreError.providerNotFound
        }
        guard let accountIndex = providers[providerIndex].accounts.firstIndex(where: { $0.id == accountID }) else {
            throw AccountStoreError.accountNotFound
        }

        let key = APIKeyEntry(name: cleanName)
        try secretVault.save(secret, account: key.keychainAccount)

        var updatedProviders = providers
        updatedProviders[providerIndex].accounts[accountIndex].keys.append(key)

        do {
            try commit(updatedProviders)
        } catch {
            do {
                try secretVault.remove(account: key.keychainAccount)
            } catch {
                throw AccountStoreError.rollbackFailed(error.localizedDescription)
            }
            throw error
        }
    }

    func updateKey(
        providerID: UUID,
        accountID: UUID,
        keyID: UUID,
        name: String,
        isEnabled: Bool,
        replacementSecret: String?
    ) throws {
        try ensureWritable()
        let cleanName = try validatedName(name, field: "密钥名称")
        guard let providerIndex = providers.firstIndex(where: { $0.id == providerID }) else {
            throw AccountStoreError.providerNotFound
        }
        guard let accountIndex = providers[providerIndex].accounts.firstIndex(where: { $0.id == accountID }) else {
            throw AccountStoreError.accountNotFound
        }
        guard let keyIndex = providers[providerIndex].accounts[accountIndex].keys.firstIndex(where: { $0.id == keyID }) else {
            throw AccountStoreError.keyNotFound
        }

        let key = providers[providerIndex].accounts[accountIndex].keys[keyIndex]
        let replacement = replacementSecret.flatMap { $0.isEmpty ? nil : $0 }
        let previousSecret = replacement == nil
            ? nil
            : try secretVault.read(account: key.keychainAccount)
        if let replacement {
            try secretVault.save(replacement, account: key.keychainAccount)
        }

        var updatedProviders = providers
        updatedProviders[providerIndex].accounts[accountIndex].keys[keyIndex].name = cleanName
        updatedProviders[providerIndex].accounts[accountIndex].keys[keyIndex].isEnabled = isEnabled
        if cleanName != key.name || replacement != nil {
            updatedProviders[providerIndex].accounts[accountIndex].keys[keyIndex].portalSyncStatus = .manual
        }
        if replacement != nil {
            updatedProviders[providerIndex].accounts[accountIndex].keys[keyIndex].availableModels = []
            updatedProviders[providerIndex].accounts[accountIndex].keys[keyIndex].lastConnectionTest = nil
        }

        do {
            try commit(updatedProviders)
        } catch {
            if replacement != nil {
                do {
                    if let previousSecret {
                        try secretVault.save(previousSecret, account: key.keychainAccount)
                    } else {
                        try secretVault.remove(account: key.keychainAccount)
                    }
                } catch {
                    throw AccountStoreError.rollbackFailed(error.localizedDescription)
                }
            }
            throw error
        }

        cancelProbe(for: keyID)
    }

    func setKeyEnabled(
        providerID: UUID,
        accountID: UUID,
        keyID: UUID,
        isEnabled: Bool
    ) throws {
        try ensureWritable()
        guard let providerIndex = providers.firstIndex(where: { $0.id == providerID }) else {
            throw AccountStoreError.providerNotFound
        }
        guard let accountIndex = providers[providerIndex].accounts.firstIndex(where: { $0.id == accountID }) else {
            throw AccountStoreError.accountNotFound
        }
        guard let keyIndex = providers[providerIndex].accounts[accountIndex].keys.firstIndex(where: { $0.id == keyID }) else {
            throw AccountStoreError.keyNotFound
        }

        var updatedProviders = providers
        updatedProviders[providerIndex].accounts[accountIndex].keys[keyIndex].isEnabled = isEnabled
        try commit(updatedProviders)

        if !isEnabled {
            cancelProbe(for: keyID)
        }
    }

    func removeKey(providerID: UUID, accountID: UUID, keyID: UUID) throws {
        try ensureWritable()
        guard let providerIndex = providers.firstIndex(where: { $0.id == providerID }) else {
            throw AccountStoreError.providerNotFound
        }
        guard let accountIndex = providers[providerIndex].accounts.firstIndex(where: { $0.id == accountID }) else {
            throw AccountStoreError.accountNotFound
        }
        guard let key = providers[providerIndex].accounts[accountIndex].keys.first(where: { $0.id == keyID }) else {
            throw AccountStoreError.keyNotFound
        }

        let secret = try secretVault.read(account: key.keychainAccount)
        if secret != nil {
            try secretVault.remove(account: key.keychainAccount)
        }

        var updatedProviders = providers
        updatedProviders[providerIndex].accounts[accountIndex].keys.removeAll { $0.id == keyID }

        do {
            try commit(updatedProviders)
        } catch {
            if let secret {
                do {
                    try secretVault.save(secret, account: key.keychainAccount)
                } catch {
                    throw AccountStoreError.rollbackFailed(error.localizedDescription)
                }
            }
            throw error
        }

        cancelProbe(for: keyID)
    }

    func removeProvider(id: UUID) throws {
        try ensureWritable()
        guard let provider = providers.first(where: { $0.id == id }) else {
            throw AccountStoreError.providerNotFound
        }

        let credentialAccounts = provider.accounts.flatMap { account in
            account.keys.map(\.keychainAccount) + [
                account.loginPasswordKeychainAccount,
                account.agentRouterGitHubPasswordVaultAccount,
                account.agentRouterGitHubTOTPVaultAccount
            ]
        }
        let storedSecrets = try readStoredSecrets(for: credentialAccounts)
        var removedSecrets: [StoredSecret] = []

        do {
            for secret in storedSecrets {
                try secretVault.remove(account: secret.account)
                removedSecrets.append(secret)
            }
        } catch {
            try restore(removedSecrets)
            throw error
        }

        let updatedProviders = providers.filter { $0.id != id }
        do {
            try commit(updatedProviders)
        } catch {
            try restore(removedSecrets)
            throw error
        }

        provider.accounts.forEach { account in
            checkInTasks[account.id]?.cancel()
            balanceProbeTasks[account.id]?.cancel()
            checkInErrors[account.id] = nil
            loginPasswordAvailability[account.id] = nil
            githubPasswordAvailability[account.id] = nil
            githubTOTPAvailability[account.id] = nil
            pendingAgentRouterOAuthAccountIDs.remove(account.id)
            account.keys.forEach { cancelProbe(for: $0.id) }
            removePortalSession(accountID: account.id)
        }
    }

    func loginPassword(for accountID: UUID) throws -> String {
        guard let account = providers.lazy
            .flatMap(\.accounts)
            .first(where: { $0.id == accountID }) else {
            throw AccountStoreError.accountNotFound
        }

        guard let password = try secretVault.read(account: account.loginPasswordKeychainAccount) else {
            throw AccountStoreError.loginPasswordUnavailable
        }

        return password
    }

    func fillLoginCredentials(
        providerID: UUID,
        accountID: UUID,
        using webView: WKWebView
    ) async throws -> String {
        let credentials = try loginCredentials(
            providerID: providerID,
            accountID: accountID,
            using: webView
        )

        return try await PortalLoginAutofillService.fill(
            using: webView,
            websiteURL: credentials.websiteURL,
            username: credentials.username,
            password: credentials.password
        )
    }

    func automaticallyFillLoginCredentials(
        providerID: UUID,
        accountID: UUID,
        using webView: WKWebView
    ) async throws -> String? {
        let credentials = try loginCredentials(
            providerID: providerID,
            accountID: accountID,
            using: webView
        )

        return try await PortalLoginAutofillService.fillIfLoginForm(
            using: webView,
            websiteURL: credentials.websiteURL,
            username: credentials.username,
            password: credentials.password,
            autoSubmit: providers.first(where: { $0.id == providerID })?
                .accounts.first(where: { $0.id == accountID })?.autoLoginEnabled == true
        )
    }

    private func loginCredentials(
        providerID: UUID,
        accountID: UUID,
        using webView: WKWebView
    ) throws -> (websiteURL: String, username: String, password: String) {
        guard let provider = providers.first(where: { $0.id == providerID }),
              let account = provider.accounts.first(where: { $0.id == accountID }) else {
            throw AccountStoreError.accountNotFound
        }
        guard let username = account.loginUsername else {
            throw AccountStoreError.loginUsernameUnavailable
        }
        guard let websiteURL = provider.websiteURL else {
            throw EndpointAddressError.missingWebsiteURL
        }

        let websiteOrigin = try EndpointAddress.normalizedOrigin(websiteURL)
        guard let currentURL = webView.url?.absoluteString,
              (try? EndpointAddress.normalizedOrigin(currentURL)) == websiteOrigin else {
            throw AccountStoreError.wrongWebsiteOrigin
        }

        guard let password = try secretVault.read(account: account.loginPasswordKeychainAccount) else {
            throw AccountStoreError.loginPasswordUnavailable
        }

        return (websiteURL, username, password)
    }

    func retryPortalSessionCleanup(accountID: UUID) {
        guard portalSessionCleanupFailures[accountID] != nil else { return }
        portalSessionCleanupFailures[accountID] = nil
        removePortalSession(accountID: accountID)
    }

    func dismissPortalSessionCleanupFailure(accountID: UUID) {
        portalSessionCleanupFailures[accountID] = nil
    }

    func secret(for keyID: UUID) throws -> String {
        guard let key = providers.lazy
            .flatMap(\.accounts)
            .flatMap(\.keys)
            .first(where: { $0.id == keyID }) else {
            throw AccountStoreError.keyNotFound
        }

        guard let secret = try secretVault.read(account: key.keychainAccount) else {
            throw AccountStoreError.secretUnavailable
        }

        return secret
    }

    func test(provider: RelayProvider, key: APIKeyEntry) {
        _ = beginProbe(provider: provider, key: key)
    }

    func testSequentially(provider: RelayProvider, keys: [APIKeyEntry]) {
        guard bulkProbeTask == nil else { return }
        let enabledKeys = keys.filter(\.isEnabled)
        bulkTestingKeyIDs = Set(enabledKeys.map(\.id))
        guard !enabledKeys.isEmpty else { return }

        let runID = UUID()
        bulkProbeRunID = runID
        bulkProbeTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if bulkProbeRunID == runID {
                    bulkTestingKeyIDs = []
                    bulkProbeTask = nil
                    bulkProbeRunID = nil
                }
            }

            for key in enabledKeys {
                guard !Task.isCancelled,
                      let probeTask = beginProbe(provider: provider, key: key) else { return }
                await withTaskCancellationHandler {
                    await probeTask.value
                } onCancel: {
                    probeTask.cancel()
                }
            }
        }
    }

    private func beginProbe(provider: RelayProvider, key: APIKeyEntry) -> Task<Void, Never>? {
        guard key.isEnabled,
              let currentProvider = providers.first(where: { $0.id == provider.id }),
              currentProvider.baseURL == provider.baseURL,
              currentProvider.accounts.contains(where: { account in
                  account.keys.contains(where: { $0.id == key.id && $0.isEnabled })
              }) else { return nil }

        probeTasks[key.id]?.cancel()
        connectionStates[key.id] = .testing

        let baseURL = provider.baseURL
        let probeGeneration = dataGeneration
        let keychainAccount = key.keychainAccount
        let keyID = key.id
        let task = Task { [weak self] in
            guard let self else { return }
            let result: Result<EndpointProbeResult, Error>
            do {
                guard let secret = try secretVault.read(account: keychainAccount) else {
                    throw AccountStoreError.secretUnavailable
                }
                result = .success(try await EndpointProbe.checkAndFetchModels(baseURL: baseURL, apiKey: secret))
            } catch {
                result = .failure(error)
            }
            guard !Task.isCancelled, dataGeneration == probeGeneration else { return }
            let record: KeyConnectionTestRecord
            let models: [String]?
            switch result {
            case let .success(response):
                connectionStates[keyID] = .success(response.message)
                record = KeyConnectionTestRecord(testedAt: .now, succeeded: true)
                models = response.models
            case let .failure(error):
                connectionStates[keyID] = .failure(error.localizedDescription)
                record = KeyConnectionTestRecord(testedAt: .now, succeeded: false)
                models = nil
            }
            do {
                try storeProbeResult(record, models: models, providerID: provider.id, keyID: keyID)
            } catch {
                connectionStates[keyID] = .failure("测试已结束，但无法保存测试记录。\(error.localizedDescription)")
            }

            probeTasks[keyID] = nil
        }
        probeTasks[keyID] = task
        return task
    }

    private func validatedName(_ value: String, field: String) throws -> String {
        let cleanValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanValue.isEmpty else {
            throw AccountStoreError.emptyName(field)
        }
        return cleanValue
    }

    private func cleanedOptionalValue(_ value: String?) -> String? {
        guard let value else { return nil }
        let cleanedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleanedValue.isEmpty ? nil : cleanedValue
    }

    private func requiredWebsiteURL(_ value: String?) throws -> String {
        guard let websiteURL = try EndpointAddress.normalizedWebsiteURL(value) else {
            throw EndpointAddressError.missingWebsiteURL
        }
        return websiteURL
    }

    private func refreshLoginPasswordAvailability() {
        let accounts = providers.flatMap(\.accounts)
        loginPasswordAvailability = Dictionary(
            uniqueKeysWithValues: accounts.map { account in
                (account.id, credentialAvailability(account: account.loginPasswordKeychainAccount))
            })
        githubPasswordAvailability = Dictionary(
            uniqueKeysWithValues: accounts.map { account in
                (account.id, credentialAvailability(account: account.agentRouterGitHubPasswordVaultAccount))
            })
        githubTOTPAvailability = Dictionary(
            uniqueKeysWithValues: accounts.map { account in
                (account.id, credentialAvailability(account: account.agentRouterGitHubTOTPVaultAccount))
            })
    }

    private func refreshLoginPasswordAvailability(for account: ProviderAccount) {
        loginPasswordAvailability[account.id] = credentialAvailability(
            account: account.loginPasswordKeychainAccount
        )
    }

    private func credentialAvailability(account: String) -> CredentialAvailability {
        do {
            return try secretVault.read(account: account) == nil ? .empty : .saved
        } catch {
            return .unavailable
        }
    }

    private func normalizedGitHubSettings(
        _ settings: AgentRouterGitHubSettings?
    ) -> AgentRouterGitHubSettings? {
        guard let settings else { return nil }
        let username = cleanedOptionalValue(settings.username)
        guard settings.isEnabled || username != nil else { return nil }
        return AgentRouterGitHubSettings(isEnabled: settings.isEnabled, username: username)
    }

    private func applyCredentialChanges(_ changes: [CredentialChange]) throws -> [CredentialSnapshot] {
        let snapshots = try changes.map { change in
            CredentialSnapshot(
                account: change.account,
                value: try secretVault.read(account: change.account)
            )
        }

        do {
            for change in changes {
                if let replacement = change.replacement {
                    try secretVault.save(replacement, account: change.account)
                } else {
                    try secretVault.remove(account: change.account)
                }
            }
        } catch {
            try restoreCredentialSnapshots(snapshots)
            throw error
        }

        return snapshots
    }

    private func restoreCredentialSnapshots(_ snapshots: [CredentialSnapshot]) throws {
        var failures: [String] = []
        for snapshot in snapshots {
            do {
                if let value = snapshot.value {
                    try secretVault.save(value, account: snapshot.account)
                } else {
                    try secretVault.remove(account: snapshot.account)
                }
            } catch {
                failures.append(error.localizedDescription)
            }
        }
        if !failures.isEmpty {
            throw AccountStoreError.rollbackFailed(failures.joined(separator: "；"))
        }
    }

    private func ensureWritable() throws {
        if let startupError {
            throw AccountStoreError.storageUnavailable(startupError)
        }
    }

    private func commit(_ updatedProviders: [RelayProvider]) throws {
        try metadataStore.save(updatedProviders)
        providers = updatedProviders
    }

    private func readStoredSecrets(for accounts: [String]) throws -> [StoredSecret] {
        try accounts.compactMap { account in
            guard let secret = try secretVault.read(account: account) else {
                return nil
            }
            return StoredSecret(account: account, value: secret)
        }
    }

    private func restore(_ secrets: [StoredSecret]) throws {
        var failures: [String] = []
        for secret in secrets {
            do {
                try secretVault.save(secret.value, account: secret.account)
            } catch {
                failures.append(error.localizedDescription)
            }
        }

        if !failures.isEmpty {
            throw AccountStoreError.rollbackFailed(failures.joined(separator: "；"))
        }
    }

    private func cancelProbe(for keyID: UUID) {
        probeTasks[keyID]?.cancel()
        probeTasks[keyID] = nil
        connectionStates[keyID] = nil
    }

    private func storeProbeResult(
        _ record: KeyConnectionTestRecord,
        models: [String]?,
        providerID: UUID,
        keyID: UUID
    ) throws {
        guard let providerIndex = providers.firstIndex(where: { $0.id == providerID }),
              let accountIndex = providers[providerIndex].accounts.firstIndex(where: { account in
                  account.keys.contains(where: { $0.id == keyID })
              }),
              let keyIndex = providers[providerIndex].accounts[accountIndex].keys.firstIndex(where: { $0.id == keyID }) else {
            throw AccountStoreError.keyNotFound
        }

        var updatedProviders = providers
        if let models {
            updatedProviders[providerIndex].accounts[accountIndex].keys[keyIndex].availableModels = models
        }
        updatedProviders[providerIndex].accounts[accountIndex].keys[keyIndex].lastConnectionTest = record
        try commit(updatedProviders)
    }

    private func removePortalSession(accountID: UUID) {
        portalSessionRemover.remove(accountID: accountID) { [weak self] message in
            guard let message else { return }
            NSLog("Failed to remove the web session for account %@: %@", accountID.uuidString, message)
            Task { @MainActor [weak self] in
                self?.portalSessionCleanupFailures[accountID] = message
            }
        }
    }
}

private struct StoredSecret {
    var account: String
    var value: String
}

private struct CredentialChange {
    var account: String
    var replacement: String?
}

private struct CredentialSnapshot {
    var account: String
    var value: String?
}

struct PortalSessionCleanupFailure: Identifiable, Equatable {
    var accountID: UUID
    var message: String

    var id: UUID { accountID }
}

enum AccountStoreError: LocalizedError {
    case emptyName(String)
    case emptySecret
    case providerNotFound
    case accountNotFound
    case keyNotFound
    case communitySiteNotFound
    case loginUsernameUnavailable
    case wrongWebsiteOrigin
    case secretUnavailable
    case loginPasswordUnavailable
    case storageUnavailable(String)
    case rollbackFailed(String)
    case dataChanged

    var errorDescription: String? {
        switch self {
        case let .emptyName(field):
            return "请填写\(field)。"
        case .emptySecret:
            return "请填写 API Key。"
        case .providerNotFound:
            return "找不到该中转站，请刷新后重试。"
        case .accountNotFound:
            return "找不到该账号，请刷新后重试。"
        case .keyNotFound:
            return "找不到该 API Key，请刷新后重试。"
        case .communitySiteNotFound:
            return "找不到该公益站记录，请刷新后重试。"
        case .loginUsernameUnavailable:
            return "请先在账号资料中填写登录账号。"
        case .wrongWebsiteOrigin:
            return "当前页面与登记的官网来源不同，已阻止填入凭据。"
        case .secretUnavailable:
            return "本机凭据库中没有找到这条 API Key，请编辑密钥并重新保存。"
        case .loginPasswordUnavailable:
            return "本机凭据库中没有找到该账号的登录密码。"
        case let .storageUnavailable(message):
            return "本地数据暂不可写入。\(message)"
        case let .rollbackFailed(message):
            return "保存失败，且恢复凭据时发生错误。\(message)"
        case .dataChanged:
            return "本地资料已重新载入或恢复，本次旧会话的结果已过期，请重新打开网页登录。"
        }
    }
}
