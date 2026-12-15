import SwiftUI
import Sparkle

@main
struct APIAccountHubApp: App {
    @StateObject private var accountStore = AccountStore()
    @StateObject private var updater = AppUpdater()

    var body: some Scene {
        WindowGroup {
            ContentView(store: accountStore, updater: updater)
                .frame(minWidth: 800, minHeight: 420)
                .task {
                    accountStore.startAutomaticCheckIns()
                    accountStore.startAutomaticBalanceProbes()
                    accountStore.startAutomaticAnnouncements()
                    await accountStore.refreshCommunitySites()
                }
        }
        .defaultSize(width: 1180, height: 800)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("检查更新…", action: updater.checkForUpdates)
            }
        }

        Settings {
            PreferencesView(store: accountStore, updater: updater)
        }
    }
}

@MainActor
final class AppUpdater: ObservableObject {
    @Published var automaticallyChecksForUpdates: Bool {
        didSet { controller.updater.automaticallyChecksForUpdates = automaticallyChecksForUpdates }
    }

    private let controller: SPUStandardUpdaterController

    init() {
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        automaticallyChecksForUpdates = controller.updater.automaticallyChecksForUpdates
    }

    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }
}
