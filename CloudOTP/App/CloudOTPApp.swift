import SwiftUI
import SwiftData

@main
struct CloudOTPApp: App {
    @StateObject private var syncManager = CloudSyncManager.shared
    @StateObject private var vaultManager = VaultKeyManager.shared
    @StateObject private var backupService = CloudBackupService.shared
    @StateObject private var lockManager = AppLockManager.shared
    @StateObject private var localizationManager = LocalizationManager.shared

    private let modelContainer: ModelContainer

    init() {
        self.modelContainer = CloudSyncManager.shared.makeModelContainer()
    }

    var body: some Scene {
        WindowGroup {
            RootContentView()
                .environmentObject(syncManager)
                .environmentObject(vaultManager)
                .environmentObject(backupService)
                .environmentObject(lockManager)
                .environmentObject(localizationManager)
                .environment(\.locale, localizationManager.activeLocale)
        }
        .modelContainer(modelContainer)
    }
}
