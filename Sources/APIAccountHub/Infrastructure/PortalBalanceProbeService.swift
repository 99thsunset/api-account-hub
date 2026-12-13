import Foundation
import WebKit

@MainActor
protocol PortalBalanceProbing {
    func fetchBalance(websiteURL: String, accountID: UUID, settings: PortalSyncSettings) async throws -> SyncedBalance
}
@MainActor
struct PortalBalanceProbeService: PortalBalanceProbing {
    func fetchBalance(websiteURL: String, accountID: UUID, settings: PortalSyncSettings) async throws -> SyncedBalance {
        let origin = try EndpointAddress.normalizedOrigin(websiteURL)
        guard let url = URL(string: websiteURL), let script = PortalCheckInService.bootstrap(for: origin) else {
            throw BalanceProbeError.sessionUnavailable
        }
        let session = PortalBrowserSession(accountID: accountID, origin: origin, script: script)
        defer { session.close() }
        do {
            try await session.load(url)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw BalanceProbeError.sessionUnavailable
        }
        try await Task.sleep(for: .seconds(1))
        try Task.checkCancellation()
        return try await PortalSyncService.fetchBalance(using: session.webView, websiteURL: websiteURL, settings: settings)
    }
}
