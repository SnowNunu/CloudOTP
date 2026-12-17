import Foundation
import SwiftData
import CoreData
import CloudKit
import Combine
import os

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

    var isError: Bool {
        if case .error = self { return true }
        return false
    }
}

/// SwiftData + CloudKit 容器生命周期与同步事件监控服务
@MainActor
final class CloudSyncManager: ObservableObject {
    static let shared = CloudSyncManager()

    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.cloudotp.authenticator",
        category: "CloudSync"
    )

    static var expectedCloudKitContainerID: String {
        "iCloud.\(Bundle.main.bundleIdentifier ?? "com.cloudotp.authenticator")"
    }

    static var buildCloudEnvironmentLabel: String {
        #if DEBUG
        return "Development"
        #else
        return "Production"
        #endif
    }

    @Published private(set) var syncState: CloudSyncState = .localOnly(
        L10n.text("正在检测 iCloud 状态…", "Checking iCloud status…")
    )
    @Published private(set) var lastSyncDate: Date?
    @Published private(set) var lastImportDate: Date?
    @Published private(set) var lastExportDate: Date?
    @Published private(set) var hasCompletedImportThisSession: Bool = false
    @Published private(set) var lastSyncError: String?
    @Published private(set) var isCheckingStatus: Bool = false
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
        static let lastImportTimestamp = "cloudotp.sync.last_import_timestamp_v1"
        static let lastExportTimestamp = "cloudotp.sync.last_export_timestamp_v1"
    }

    private var cancellables = Set<AnyCancellable>()
    private var activeEvents: [UUID: NSPersistentCloudKitContainer.EventType] = [:]

    private init() {
        let enabled = UserDefaults.standard.object(forKey: Keys.cloudSyncEnabled) as? Bool ?? true
        self.isCloudSyncEnabledByUser = enabled
        if let ts = UserDefaults.standard.object(forKey: Keys.lastSyncTimestamp) as? TimeInterval {
            self.lastSyncDate = Date(timeIntervalSince1970: ts)
        }
        if let ts = UserDefaults.standard.object(forKey: Keys.lastImportTimestamp) as? TimeInterval {
            self.lastImportDate = Date(timeIntervalSince1970: ts)
        }
        if let ts = UserDefaults.standard.object(forKey: Keys.lastExportTimestamp) as? TimeInterval {
            self.lastExportDate = Date(timeIntervalSince1970: ts)
        }
        refreshICloudEnvironmentStatus()
        observeCloudEvents()
    }

    /// 创建支持 CloudKit 自动同步并在签名/权限受限时安全回退本地的 `ModelContainer`
    func makeModelContainer() -> ModelContainer {
        let schema = Schema([OTPAccount.self])
        refreshICloudEnvironmentStatus()
        var cloudInitFailureReason: String?

        if isCloudSyncEnabledByUser && isICloudAccountSignedIn {
            let cloudConfig = ModelConfiguration(
                "CloudOTPStore",
                schema: schema,
                isStoredInMemoryOnly: false,
                allowsSave: true,
                cloudKitDatabase: .automatic
            )

            do {
                let container = try ModelContainer(for: schema, configurations: [cloudConfig])
                isUsingCloudKitContainer = true
                // 启动时仅标记为已就绪，等待本轮真实 CloudKit import 完成后再切换为 .synced
                syncState = .activeIdle
                Self.logger.info(
                    "Initialized CloudKit ModelContainer: container=\(Self.expectedCloudKitContainerID, privacy: .public) env=\(Self.buildCloudEnvironmentLabel, privacy: .public) hasLastSync=\(self.lastSyncDate != nil)"
                )
                return container
            } catch {
                cloudInitFailureReason = error.localizedDescription
                let nsError = error as NSError
                Self.logger.error(
                    "Failed to initialize CloudKit ModelContainer: domain=\(nsError.domain, privacy: .public) code=\(nsError.code) desc=\(nsError.localizedDescription, privacy: .public) userInfo=\(String(describing: nsError.userInfo), privacy: .public)"
                )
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
        } else if let cloudInitFailureReason {
            syncState = .localOnly(L10n.text(
                "CloudKit 容器初始化失败，已回退本地库：\(cloudInitFailureReason)",
                "CloudKit container init failed; using local DB: \(cloudInitFailureReason)"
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
            let nsError = error as NSError
            Self.logger.fault(
                "Failed to initialize local ModelContainer, falling back to in-memory store: domain=\(nsError.domain, privacy: .public) code=\(nsError.code) desc=\(nsError.localizedDescription, privacy: .public)"
            )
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

    /// 保存本地变更、刷新 iCloud KVS 并检查 CloudKit 账户状态
    /// 注意：SwiftData / NSPersistentCloudKitContainer 不提供强制立即拉取的公开 API，
    /// 真实同步结果由 `eventChangedNotification` 回调驱动，此处不会伪造“已同步”状态。
    func triggerManualSync(context: ModelContext) {
        refreshICloudEnvironmentStatus()
        NSUbiquitousKeyValueStore.default.synchronize()

        if context.hasChanges {
            do {
                try context.save()
                Self.logger.info("Saved pending local ModelContext changes for CloudKit export.")
            } catch {
                let message = L10n.text(
                    "本地保存失败：\(error.localizedDescription)",
                    "Local save failed: \(error.localizedDescription)"
                )
                lastSyncError = error.localizedDescription
                syncState = .error(message)
                Self.logger.error("Local context save failed during manual sync: \(error.localizedDescription, privacy: .public)")
                return
            }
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

        isCheckingStatus = true
        Self.logger.info(
            "Checking CloudKit account status: container=\(Self.expectedCloudKitContainerID, privacy: .public) env=\(Self.buildCloudEnvironmentLabel, privacy: .public)"
        )

        Task { @MainActor in
            defer { self.isCheckingStatus = false }
            do {
                let status = try await CKContainer.default().accountStatus()
                Self.logger.info("CloudKit account status: \(status.rawValue)")
                switch status {
                case .available:
                    self.isICloudAccountSignedIn = true
                    if self.activeEvents.isEmpty && !self.syncState.isError {
                        if self.hasCompletedImportThisSession, let lastSync = self.lastSyncDate {
                            self.syncState = .synced(lastSync)
                        } else {
                            self.syncState = .activeIdle
                        }
                    }
                case .noAccount:
                    self.isICloudAccountSignedIn = false
                    self.syncState = .localOnly(L10n.text(
                        "设备未登录 iCloud 账号，请前往系统设置登录",
                        "Not signed in to iCloud. Please sign in via Settings."
                    ))
                case .restricted:
                    self.syncState = .error(L10n.text(
                        "iCloud 账户受限（可能被家长控制或 MDM 禁用）",
                        "iCloud account is restricted (parental controls or MDM)."
                    ))
                case .couldNotDetermine:
                    self.syncState = .error(L10n.text(
                        "无法确定 iCloud 账户状态，请检查网络与 Apple ID 登录状态",
                        "Could not determine iCloud account status. Check network and Apple ID."
                    ))
                case .temporarilyUnavailable:
                    self.syncState = .error(L10n.text(
                        "iCloud 服务暂时不可用，请稍后重试",
                        "iCloud is temporarily unavailable. Please try again later."
                    ))
                @unknown default:
                    self.syncState = .error(L10n.text(
                        "未知的 iCloud 账户状态（\(status.rawValue)）",
                        "Unknown iCloud account status (\(status.rawValue))."
                    ))
                }
            } catch {
                let nsError = error as NSError
                Self.logger.error(
                    "CloudKit accountStatus check failed: domain=\(nsError.domain, privacy: .public) code=\(nsError.code) desc=\(nsError.localizedDescription, privacy: .public)"
                )
                self.lastSyncError = nsError.localizedDescription
                self.syncState = .error(L10n.text(
                    "检查 CloudKit 状态失败：\(nsError.localizedDescription)",
                    "Failed to check CloudKit status: \(nsError.localizedDescription)"
                ))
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
        let labels = eventTypeLabels(event.type)

        if event.endDate == nil {
            activeEvents[event.identifier] = event.type
            Self.logger.info("CloudKit event started: id=\(event.identifier.uuidString, privacy: .public) type=\(labels.log, privacy: .public)")
            switch event.type {
            case .setup:
                syncState = .syncing(L10n.text("正在初始化 CloudKit 容器…", "Initializing CloudKit container…"))
            case .import:
                syncState = .syncing(L10n.text("正在从 iCloud 下载数据…", "Downloading changes from iCloud…"))
            case .export:
                syncState = .syncing(L10n.text("正在上传变更到 iCloud…", "Uploading changes to iCloud…"))
            @unknown default:
                syncState = .syncing(L10n.text("正在同步…", "Syncing…"))
            }
            return
        }

        activeEvents.removeValue(forKey: event.identifier)
        let endDate = event.endDate ?? Date()

        if let error = event.error {
            let nsError = error as NSError
            Self.logger.error(
                "CloudKit event failed: id=\(event.identifier.uuidString, privacy: .public) type=\(labels.log, privacy: .public) domain=\(nsError.domain, privacy: .public) code=\(nsError.code) desc=\(nsError.localizedDescription, privacy: .public) userInfo=\(String(describing: nsError.userInfo), privacy: .public)"
            )
            lastSyncError = nsError.localizedDescription
            syncState = .error(L10n.text(
                "iCloud \(labels.zh)异常：\(nsError.localizedDescription)",
                "iCloud \(labels.en) error: \(nsError.localizedDescription)"
            ))
            return
        }

        Self.logger.info(
            "CloudKit event succeeded: id=\(event.identifier.uuidString, privacy: .public) type=\(labels.log, privacy: .public) succeeded=\(event.succeeded)"
        )
        lastSyncError = nil

        switch event.type {
        case .setup:
            // setup 成功仅代表容器就绪，不代表已从云端拉取数据
            if activeEvents.isEmpty {
                if hasCompletedImportThisSession, let lastSync = lastSyncDate {
                    syncState = .synced(lastSync)
                } else {
                    syncState = .activeIdle
                }
            }
        case .import:
            hasCompletedImportThisSession = true
            lastImportDate = endDate
            UserDefaults.standard.set(endDate.timeIntervalSince1970, forKey: Keys.lastImportTimestamp)
            recordSuccessfulSync(at: endDate, updateState: activeEvents.isEmpty)
        case .export:
            lastExportDate = endDate
            UserDefaults.standard.set(endDate.timeIntervalSince1970, forKey: Keys.lastExportTimestamp)
            // 仅在本轮已完成至少一次 import 后才更新为“已同步”，避免新安装时被空 export 误报
            if hasCompletedImportThisSession {
                recordSuccessfulSync(at: endDate, updateState: activeEvents.isEmpty)
            } else if activeEvents.isEmpty {
                syncState = .activeIdle
            }
        @unknown default:
            if activeEvents.isEmpty {
                if hasCompletedImportThisSession, let lastSync = lastSyncDate {
                    syncState = .synced(lastSync)
                } else {
                    syncState = .activeIdle
                }
            }
        }
    }

    private func eventTypeLabels(_ type: NSPersistentCloudKitContainer.EventType) -> (log: String, zh: String, en: String) {
        switch type {
        case .setup:
            return ("setup", "初始化", "setup")
        case .import:
            return ("import", "下载", "import")
        case .export:
            return ("export", "上传", "export")
        @unknown default:
            return ("unknown", "同步", "sync")
        }
    }

    private func recordSuccessfulSync(at date: Date, updateState: Bool = true) {
        lastSyncDate = date
        UserDefaults.standard.set(date.timeIntervalSince1970, forKey: Keys.lastSyncTimestamp)
        if updateState {
            syncState = .synced(date)
        }
    }
}
