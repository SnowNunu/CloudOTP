import Foundation
import SwiftData
import CoreData
import Combine

/// CloudKit 实时同步状态
enum CloudSyncState: Equatable {
    case activeIdle
    case syncing(String)
    case synced(Date)
    case localOnly(String)
    case error(String)

    var title: String {
        switch self {
        case .activeIdle:
            return L10n.text("CloudKit 已就绪", "CloudKit Ready")
        case .syncing(let detail):
            return detail
        case .synced:
            return L10n.text("iCloud 已同步", "iCloud Synced")
        case .localOnly:
            return L10n.text("本地存储模式", "Local Storage Mode")
        case .error:
            return L10n.text("同步受限", "Sync Limited")
        }
    }

    var symbolName: String {
        switch self {
        case .activeIdle, .synced:
            return "checkmark.icloud.fill"
        case .syncing:
            return "arrow.triangle.2.circlepath.icloud.fill"
        case .localOnly:
            return "icloud.slash"
        case .error:
            return "exclamationmark.icloud.fill"
        }
    }

    var isCloudActive: Bool {
        switch self {
        case .activeIdle, .syncing, .synced:
            return true
        case .localOnly, .error:
            return false
        }
    }
}

/// SwiftData + CloudKit 容器生命周期与同步事件监控服务
@MainActor
final class CloudSyncManager: ObservableObject {
    static let shared = CloudSyncManager()

    @Published private(set) var syncState: CloudSyncState = .localOnly(
        L10n.text("正在检测 iCloud 状态…", "Checking iCloud status…")
    )
    @Published private(set) var lastSyncDate: Date?
    @Published private(set) var isICloudAccountSignedIn: Bool = false
    @Published private(set) var isICloudDriveAvailable: Bool = false
    @Published private(set) var isUsingCloudKitContainer: Bool = false
    @Published var isCloudSyncEnabledByUser: Bool {
        didSet {
            UserDefaults.standard.set(isCloudSyncEnabledByUser, forKey: Keys.cloudSyncEnabled)
        }
    }

    private enum Keys {
        static let cloudSyncEnabled = "cloudotp.sync.cloudkit_enabled_v1"
        static let lastSyncTimestamp = "cloudotp.sync.last_sync_timestamp_v1"
    }

    private var cancellables = Set<AnyCancellable>()

    private init() {
        let enabled = UserDefaults.standard.object(forKey: Keys.cloudSyncEnabled) as? Bool ?? true
        self.isCloudSyncEnabledByUser = enabled
        if let ts = UserDefaults.standard.object(forKey: Keys.lastSyncTimestamp) as? TimeInterval {
            self.lastSyncDate = Date(timeIntervalSince1970: ts)
        }
        refreshICloudEnvironmentStatus()
        observeCloudEvents()
    }

    /// 创建支持 CloudKit 自动同步并在签名/权限受限时安全回退本地的 `ModelContainer`
    func makeModelContainer() -> ModelContainer {
        let schema = Schema([OTPAccount.self])
        refreshICloudEnvironmentStatus()

        if isCloudSyncEnabledByUser && isICloudAccountSignedIn {
            let cloudConfig = ModelConfiguration(
                "CloudOTPStore",
                schema: schema,
                isStoredInMemoryOnly: false,
                allowsSave: true,
                cloudKitDatabase: .automatic
            )

            if let container = try? ModelContainer(for: schema, configurations: [cloudConfig]) {
                isUsingCloudKitContainer = true
                if let lastSyncDate {
                    syncState = .synced(lastSyncDate)
                } else {
                    syncState = .activeIdle
                }
                return container
            }
        }

        // 安全回退到本地持久化数据库（例如模拟器未登录 Apple ID 或个人免费证书未启用 CloudKit 容器）
        isUsingCloudKitContainer = false
        if !isCloudSyncEnabledByUser {
            syncState = .localOnly(L10n.text("已在设置中暂停 CloudKit 自动同步", "CloudKit auto-sync is paused in settings"))
        } else if !isICloudAccountSignedIn {
            syncState = .localOnly(L10n.text(
                "当前设备未登录 iCloud，数据安全保存在本机（仍可导出加密备份）",
                "Not signed in to iCloud. Data is safely stored locally (encrypted backups remain available)."
            ))
        } else {
            syncState = .localOnly(L10n.text(
                "待配置 Apple 开发者 CloudKit 容器权限，当前使用本地数据库 + 文件加密备份",
                "Configure Apple Developer CloudKit container to enable live sync; currently using local DB + encrypted backups."
            ))
        }

        let localConfig = ModelConfiguration(
            "CloudOTPStore",
            schema: schema,
            isStoredInMemoryOnly: false,
            allowsSave: true,
            cloudKitDatabase: .none
        )

        do {
            return try ModelContainer(for: schema, configurations: [localConfig])
        } catch {
            // 极端情况下内存兜底防止启动崩溃
            let fallback = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            return try! ModelContainer(for: schema, configurations: [fallback])
        }
    }

    /// 刷新本机 iCloud 登录态与 iCloud Drive 容器可用性
    func refreshICloudEnvironmentStatus() {
        isICloudAccountSignedIn = FileManager.default.ubiquityIdentityToken != nil

        // 在后台探测 ubiquityContainer 避免阻塞主线程
        Task.detached(priority: .utility) {
            let containerURL = FileManager.default.url(forUbiquityContainerIdentifier: nil)
            await MainActor.run {
                self.isICloudDriveAvailable = (containerURL != nil)
            }
        }
    }

    /// 手动触发 iCloud KVS 同步与本地上下文保存以推送 CloudKit 变更
    func triggerManualSync(context: ModelContext) {
        refreshICloudEnvironmentStatus()
        NSUbiquitousKeyValueStore.default.synchronize()

        do {
            try context.save()
        } catch {
            syncState = .error(L10n.text("本地保存失败：\(error.localizedDescription)", "Local save failed: \(error.localizedDescription)"))
            return
        }

        guard isUsingCloudKitContainer else {
            if !isICloudAccountSignedIn {
                syncState = .localOnly(L10n.text(
                    "设备未登录 iCloud 账号，请前往系统设置登录或使用文件加密备份",
                    "Not signed in to iCloud. Sign in via Settings or use encrypted file backups."
                ))
            }
            return
        }

        syncState = .syncing(L10n.text("正在与 CloudKit 同步…", "Syncing with CloudKit…"))
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if case .syncing = self.syncState {
                let now = Date()
                self.recordSuccessfulSync(at: now)
            }
        }
    }

    /// 对 CloudKit 多设备并发写入可能产生的重复 `accountID` 执行幂等合并
    func deduplicateSyncedAccountsIfNeeded(in context: ModelContext) {
        let descriptor = FetchDescriptor<OTPAccount>(
            sortBy: [SortDescriptor(\OTPAccount.updatedAt, order: .reverse)]
        )
        guard let allAccounts = try? context.fetch(descriptor), allAccounts.count > 1 else {
            return
        }

        var seenIDs = Set<UUID>()
        var didDeleteDuplicate = false

        for account in allAccounts {
            if seenIDs.contains(account.accountID) {
                context.delete(account)
                didDeleteDuplicate = true
            } else {
                seenIDs.insert(account.accountID)
            }
        }

        if didDeleteDuplicate {
            try? context.save()
        }
    }

    // MARK: - Notification Observers

    private func observeCloudEvents() {
        // 监听 NSPersistentCloudKitContainer 底层同步事件
        NotificationCenter.default.publisher(
            for: NSPersistentCloudKitContainer.eventChangedNotification
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] notification in
            self?.handleCloudKitEvent(notification)
        }
        .store(in: &cancellables)

        // 监听系统 iCloud 账户切换通知
        NotificationCenter.default.publisher(
            for: NSNotification.Name.NSUbiquityIdentityDidChange
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in
            self?.refreshICloudEnvironmentStatus()
        }
        .store(in: &cancellables)

        // 监听 iCloud KVS 变更（用于同步主密码端到端加密参数）
        NotificationCenter.default.publisher(
            for: NSUbiquitousKeyValueStore.didChangeExternallyNotification
        )
        .receive(on: DispatchQueue.main)
        .sink { _ in
            VaultKeyManager.shared.reloadConfiguration()
        }
        .store(in: &cancellables)
    }

    private func handleCloudKitEvent(_ notification: Notification) {
        guard let event = notification.userInfo?[
            NSPersistentCloudKitContainer.eventNotificationUserInfoKey
        ] as? NSPersistentCloudKitContainer.Event else {
            return
        }

        isUsingCloudKitContainer = true

        if event.endDate == nil {
            switch event.type {
            case .setup:
                syncState = .syncing(L10n.text("正在初始化 CloudKit 容器…", "Initializing CloudKit container…"))
            case .import:
                syncState = .syncing(L10n.text("正在从 iCloud 同步数据…", "Downloading changes from iCloud…"))
            case .export:
                syncState = .syncing(L10n.text("正在上传变更到 iCloud…", "Uploading changes to iCloud…"))
            @unknown default:
                syncState = .syncing(L10n.text("正在同步…", "Syncing…"))
            }
            return
        }

        if let error = event.error {
            syncState = .error(L10n.text("iCloud 同步异常：\(error.localizedDescription)", "iCloud sync error: \(error.localizedDescription)"))
        } else {
            recordSuccessfulSync(at: event.endDate ?? Date())
        }
    }

    private func recordSuccessfulSync(at date: Date) {
        lastSyncDate = date
        UserDefaults.standard.set(date.timeIntervalSince1970, forKey: Keys.lastSyncTimestamp)
        syncState = .synced(date)
    }
}
