import Foundation

struct BalanceProbeSettings: Codable, Equatable, Sendable {
    var isEnabled = false
    var intervalHours = 24

    static let intervalOptions = [6, 12, 24, 48, 72, 168]

    func validated() throws -> Self {
        guard (1...168).contains(intervalHours) else {
            throw BalanceProbeError.invalidSettings
        }
        return self
    }

    func isDue(record: BalanceProbeRecord?, now: Date) -> Bool {
        guard isEnabled else { return false }
        guard let record else { return true }
        let retryInterval: TimeInterval = switch record.status {
        case .inProgress: 300
        case .failed: min(TimeInterval(intervalHours * 3_600), 3_600)
        case .succeeded: TimeInterval(intervalHours * 3_600)
        }
        return now.timeIntervalSince(record.attemptedAt) >= retryInterval
    }
}

enum BalanceProbeStatus: String, Codable, Sendable {
    case inProgress
    case succeeded
    case failed
}

struct BalanceProbeRecord: Codable, Equatable, Sendable {
    var attemptedAt: Date
    var status: BalanceProbeStatus
    var message: String?
}

enum BalanceProbeError: LocalizedError {
    case invalidSettings
    case noAccounts
    case sessionUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidSettings:
            "余额探测周期无效，请设置为 1 至 168 小时。"
        case .noAccounts:
            "没有可探测的账号，请先添加账号并填写官网地址。"
        case .sessionUnavailable:
            "余额探测浏览器未能加载，请打开网页登录后重试。"
        }
    }
}
