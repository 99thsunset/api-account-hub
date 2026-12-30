import Foundation

enum AccountCheckInMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic
    case page
    case background

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: "自动选择"
        case .page: "网页点击"
        case .background: "后台接口"
        }
    }
}

struct AccountCheckInSettings: Codable, Equatable, Sendable {
    var isEnabled = false
    var mode: AccountCheckInMode = .automatic
    var hour = 9
    var minute = 0
    var pagePath = ""
    var buttonSelector = ""

    func validated() throws -> Self {
        guard (0...23).contains(hour), (0...59).contains(minute) else {
            throw AccountCheckInError.invalidSettings
        }
        var settings = self
        settings.pagePath = try EndpointAddress.normalizedPortalEndpoint(pagePath)
        guard URLComponents(string: settings.pagePath)?.query == nil else {
            throw AccountCheckInError.invalidSettings
        }
        settings.buttonSelector = buttonSelector.trimmingCharacters(in: .whitespacesAndNewlines)
        guard settings.buttonSelector.utf8.count <= 500 else {
            throw AccountCheckInError.invalidSettings
        }
        return settings
    }

    func isDue(record: AccountCheckInRecord?, now: Date, calendar: Calendar = .current) -> Bool {
        guard isEnabled,
              let scheduledAt = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: now),
              now >= scheduledAt else { return false }
        return record.map { !calendar.isDate($0.attemptedAt, inSameDayAs: now) } ?? true
    }
}

enum AccountCheckInStatus: String, Codable, Sendable {
    case succeeded
    case alreadyCompleted
    case needsLogin
    case needsVerification
    case needsGitHubCredentials
    case requiresRelogin
    case creditNotClaimed
    case notEnabled
    case balanceFull
    case unsupported
    case uncertain
    case failed

    var isSuccessful: Bool { self == .succeeded || self == .alreadyCompleted }

    var title: String {
        switch self {
        case .succeeded: "签到成功"
        case .alreadyCompleted: "今日已签到"
        case .needsLogin: "需要重新登录"
        case .needsVerification: "需要人工验证"
        case .needsGitHubCredentials: "需要 GitHub 凭据"
        case .requiresRelogin: "需要重新登录领取额度"
        case .creditNotClaimed: "额度未确认"
        case .notEnabled: "站点未开放签到"
        case .balanceFull: "余额已满"
        case .unsupported: "未识别签到方式"
        case .uncertain: "签到结果待确认"
        case .failed: "签到失败"
        }
    }

    var guidance: String {
        switch self {
        case .succeeded, .alreadyCompleted: "今日签到已完成。"
        case .needsLogin: "网页登录已失效或尚未登录。请打开此账号的网页登录，登录后重试签到。"
        case .needsVerification: "打开此账号的网页登录，完成 GitHub 授权、二次认证或人机验证后，再点一次签到。"
        case .needsGitHubCredentials: "GitHub 当前需要登录。请在此账号的网页登录中完成登录，或在账号资料中启用自动填写并保存 GitHub 凭据。"
        case .requiresRelogin: "AgentRouter 会在签到时退出站点并启动 GitHub 重新登录。遇到登录或验证页面时，请在此账号的网页登录中完成操作。"
        case .creditNotClaimed: "GitHub 登录已完成，AgentRouter 尚未确认今日额度。当天再次签到只核验领取状态。"
        case .notEnabled: "该站点已识别签到接口，但当前没有开放签到活动。"
        case .balanceFull: "当前余额已达到站点每日补足额度，暂时无需领取。使用部分额度后可手动重试签到。"
        case .unsupported: "没有识别到兼容的签到接口或页面按钮。可在签到设置中指定签到页面和按钮选择器。"
        case .uncertain: "请在官网核对今日签到状态。当天再次签到只核验结果。"
        case .failed: "未能完成签到，请检查网络和官网状态后手动重试。"
        }
    }

    func title(for issue: AccountCheckInIssue?) -> String {
        guard let issue else { return title }
        return self == .uncertain ? "待确认 · \(issue.title)" : issue.title
    }

    func guidance(for issue: AccountCheckInIssue?) -> String {
        guard let issue else { return guidance }
        return self == .uncertain ? "\(issue.guidance)当天再次签到只核验结果。" : issue.guidance
    }
}

// Keep the submission outcome independent from the reason a load or verification failed.
enum AccountCheckInIssue: String, Codable, LocalizedError, Sendable {
    case networkTimeout, networkFailure, browserInitialization, browserTerminated, pageLoadFailed
    case needsLogin, needsVerification

    var canRetryLoad: Bool {
        self == .networkTimeout || self == .networkFailure || self == .browserTerminated
    }

    var title: String {
        switch self {
        case .networkTimeout: "网络超时"
        case .networkFailure: "网络连接失败"
        case .browserInitialization: "浏览器初始化失败"
        case .browserTerminated: "浏览器进程已中断"
        case .pageLoadFailed: "官网页面加载失败"
        case .needsLogin: "需要重新登录"
        case .needsVerification: "需要人工验证"
        }
    }

    var guidance: String {
        switch self {
        case .networkTimeout: "官网响应超时，请检查网络或稍后重试。"
        case .networkFailure: "无法连接官网，请检查网络和站点可用性。"
        case .browserInitialization: "无法启动内置浏览器或加载签到组件，请重启应用后重试。"
        case .browserTerminated: "官网页面进程已退出，请重新打开此账号的网页登录。"
        case .pageLoadFailed: "请检查官网地址及签到页面路径，并在网页登录中确认页面可用。"
        case .needsLogin: AccountCheckInStatus.needsLogin.guidance
        case .needsVerification: AccountCheckInStatus.needsVerification.guidance
        }
    }

    var errorDescription: String? { "\(title)。\(guidance)" }
}

struct AccountCheckInRecord: Codable, Equatable, Sendable {
    var attemptedAt: Date
    var completedAt: Date?
    var status: AccountCheckInStatus
    var issue: AccountCheckInIssue?

    func completedToday(now: Date = .now, calendar: Calendar = .current) -> Bool {
        completedAt.map { calendar.isDate($0, inSameDayAs: now) } ?? false
    }

    func requiresStatusCheck(now: Date = .now, calendar: Calendar = .current) -> Bool {
        (status == .uncertain || status == .creditNotClaimed) && calendar.isDate(attemptedAt, inSameDayAs: now)
    }
}

extension RelayProvider {
    var supportsAgentRouterCheckIn: Bool {
        guard let websiteURL, let host = URL(string: websiteURL)?.host?.lowercased() else { return false }
        return ["agentrouter.org", "ps.air-outer.com"].contains { host == $0 || host.hasSuffix(".\($0)") }
    }
}

struct AccountCheckInResult: Sendable {
    var status: AccountCheckInStatus
    var balance: SyncedBalance?
    var issue: AccountCheckInIssue?

    init(status: AccountCheckInStatus, balance: SyncedBalance? = nil, issue: AccountCheckInIssue? = nil) {
        self.status = status
        self.balance = balance
        self.issue = issue
    }
}

struct BatchCheckInItem: Identifiable, Equatable {
    enum State: Equatable {
        case pending
        case running
        case completed(AccountCheckInStatus)
        case failed(String)
        case skipped(String)

        var isFinished: Bool {
            switch self {
            case .pending, .running: false
            case .completed, .failed, .skipped: true
            }
        }
    }

    let providerID: UUID
    let providerName: String
    let accountID: UUID
    let accountName: String
    var state: State = .pending
    var issue: AccountCheckInIssue?

    var id: UUID { accountID }
}

struct BatchCheckInProgress: Identifiable, Equatable {
    let id = UUID()
    var items: [BatchCheckInItem]
    var isRunning = true
    var isCancelling = false

    var completedCount: Int { items.filter { $0.state.isFinished }.count }
    var successfulCount: Int {
        items.filter {
            if case let .completed(status) = $0.state { return status.isSuccessful }
            return false
        }.count
    }
}

enum AccountCheckInError: LocalizedError {
    case invalidSettings
    case alreadyRunning
    case sessionUnavailable
    case settingsChanged
    case batchAlreadyRunning
    case noBatchAccounts

    var errorDescription: String? {
        switch self {
        case .invalidSettings: "签到设置无效，请使用官网内的相对页面路径和有效的执行时间。"
        case .alreadyRunning: "此账号的官网任务正在执行，请等待本次任务完成。"
        case .sessionUnavailable: AccountCheckInIssue.browserInitialization.errorDescription
        case .settingsChanged: "站点或签到设置已变更，本次结果未写入，请检查官网签到状态。"
        case .batchAlreadyRunning: "已有批量签到任务，请查看当前任务进度。"
        case .noBatchAccounts: "没有可签到的账号，请先添加账号和官网地址。"
        }
    }
}
