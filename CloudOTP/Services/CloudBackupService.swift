import Foundation
import SwiftUI
import UniformTypeIdentifiers
import UIKit

extension UTType {
    static let cloudOTPBackup = UTType(exportedAs: "com.cloudotp.backup", conformingTo: .json)
}

/// `.cloudotp` 端到端加密备份文件结构
struct CloudOTPBackupFile: Codable {
    static let currentFormat = "com.cloudotp.encrypted-backup"
    static let currentSchemaVersion = 1

    let format: String
    let schemaVersion: Int
    let createdAt: Date
    let deviceName: String
    let accountCount: Int
    let envelope: EncryptedEnvelope
}

/// 备份快照列表项
struct BackupSnapshotItem: Identifiable, Equatable {
    enum Location: String {
        case iCloudDrive
        case localDocuments

        var displayName: String {
            switch self {
            case .iCloudDrive: return L10n.text("iCloud 云盘", "iCloud Drive")
            case .localDocuments: return L10n.text("本机备份", "On My Device")
            }
        }
    }

    let id: String
    let fileURL: URL
    let fileName: String
    let createdAt: Date
    let fileSize: Int64
    let accountCount: Int?
    let deviceName: String?
    let location: Location
    let isDownloaded: Bool
}

/// 用于 SwiftUI `.fileExporter` 的文档包装器
struct ExportableDataDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.cloudOTPBackup, .json, .plainText] }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// iCloud Drive + 本机加密备份与恢复引擎
@MainActor
final class CloudBackupService: ObservableObject {
    static let shared = CloudBackupService()

    @Published private(set) var snapshots: [BackupSnapshotItem] = []
    @Published private(set) var isPerformingBackup: Bool = false
    @Published var autoBackupEnabled: Bool {
        didSet {
            UserDefaults.standard.set(autoBackupEnabled, forKey: Keys.autoBackupEnabled)
        }
    }
    @Published private(set) var lastBackupDate: Date?

    private enum Keys {
        static let autoBackupEnabled = "cloudotp.backup.auto_enabled_v1"
        static let lastBackupTimestamp = "cloudotp.backup.last_timestamp_v1"
        static let autoBackupPasswordAccount = "auto_backup_password_v1"
    }

    private let maxAutoBackupSnapshots = 10

    private init() {
        self.autoBackupEnabled = UserDefaults.standard.bool(forKey: Keys.autoBackupEnabled)
        if let ts = UserDefaults.standard.object(forKey: Keys.lastBackupTimestamp) as? TimeInterval {
            self.lastBackupDate = Date(timeIntervalSince1970: ts)
        }
    }

    // MARK: - Encrypt & Decrypt Backup Data

    /// 生成经过 PBKDF2 + AES-256-GCM 加密的 `.cloudotp` 备份二进制数据
    func createEncryptedBackupData(
        accounts: [OTPAccountPayload],
        password: String
    ) throws -> Data {
        let trimmedPassword = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedPassword.count >= 4 else {
            throw BackupError.passwordTooShort
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]

        let plainPayloadData = try encoder.encode(accounts)
        let envelope = try CryptoVault.encryptWithPassword(plainPayloadData, password: trimmedPassword)

        let backupFile = CloudOTPBackupFile(
            format: CloudOTPBackupFile.currentFormat,
            schemaVersion: CloudOTPBackupFile.currentSchemaVersion,
            createdAt: Date(),
            deviceName: UIDevice.current.name,
            accountCount: accounts.count,
            envelope: envelope
        )

        let fileEncoder = JSONEncoder()
        fileEncoder.dateEncodingStrategy = .iso8601
        fileEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try fileEncoder.encode(backupFile)
    }

    /// 使用密码解密 `.cloudotp` 备份二进制数据，还原账号数组
    func decryptBackupData(_ data: Data, password: String) throws -> [OTPAccountPayload] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let backupFile: CloudOTPBackupFile
        do {
            backupFile = try decoder.decode(CloudOTPBackupFile.self, from: data)
        } catch {
            throw BackupError.invalidFileFormat
        }

        guard backupFile.format == CloudOTPBackupFile.currentFormat else {
            throw BackupError.invalidFileFormat
        }

        let decryptedData = try CryptoVault.decryptWithPassword(
            backupFile.envelope,
            password: password.trimmingCharacters(in: .whitespacesAndNewlines)
        )

        return try decoder.decode([OTPAccountPayload].self, from: decryptedData)
    }

    // MARK: - Save & List Snapshots (iCloud Drive + Local Documents)

    /// 立即创建一份加密备份快照（优先写入 iCloud Drive 容器，并同步保留一份本机快照）
    @discardableResult
    func createBackupSnapshot(
        accounts: [OTPAccountPayload],
        password: String,
        isAutomatic: Bool = false
    ) async throws -> BackupSnapshotItem {
        isPerformingBackup = true
        defer { isPerformingBackup = false }

        let data = try createEncryptedBackupData(accounts: accounts, password: password)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let prefix = isAutomatic ? "CloudOTP-Auto" : "CloudOTP-Backup"
        let fileName = "\(prefix)-\(formatter.string(from: Date())).cloudotp"

        // 1. 尝试写入 iCloud Drive Ubiquity Container
        let cloudDir = await resolveICloudBackupDirectory()
        var primaryURL: URL?
        var primaryLocation: BackupSnapshotItem.Location = .localDocuments

        if let cloudDir {
            let targetURL = cloudDir.appendingPathComponent(fileName)
            try? data.write(to: targetURL, options: .atomic)
            if FileManager.default.fileExists(atPath: targetURL.path) {
                primaryURL = targetURL
                primaryLocation = .iCloudDrive
            }
        }

        // 2. 同时写入本机 Documents/Backups（可在系统“文件”App 中随时访问）
        let localDir = try resolveLocalBackupDirectory()
        let localURL = localDir.appendingPathComponent(fileName)
        try data.write(to: localURL, options: .atomic)

        if primaryURL == nil {
            primaryURL = localURL
            primaryLocation = .localDocuments
        }

        let now = Date()
        lastBackupDate = now
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Keys.lastBackupTimestamp)

        if isAutomatic {
            await pruneAutomaticSnapshotsIfNeeded()
        }

        await refreshSnapshots()

        let finalURL = primaryURL ?? localURL
        return BackupSnapshotItem(
            id: finalURL.path,
            fileURL: finalURL,
            fileName: fileName,
            createdAt: now,
            fileSize: Int64(data.count),
            accountCount: accounts.count,
            deviceName: UIDevice.current.name,
            location: primaryLocation,
            isDownloaded: true
        )
    }

    /// 刷新 iCloud Drive 与本机目录中的所有备份快照
    func refreshSnapshots() async {
        let cloudDir = await resolveICloudBackupDirectory()
        let localDir = try? resolveLocalBackupDirectory()

        var collected: [BackupSnapshotItem] = []
        var seenFileNames = Set<String>()

        if let cloudDir {
            let cloudItems = scanDirectory(cloudDir, location: .iCloudDrive)
            for item in cloudItems {
                collected.append(item)
                seenFileNames.insert(item.fileName)
            }
        }

        if let localDir {
            let localItems = scanDirectory(localDir, location: .localDocuments)
            for item in localItems where !seenFileNames.contains(item.fileName) {
                collected.append(item)
            }
        }

        collected.sort { $0.createdAt > $1.createdAt }
        snapshots = collected
    }

    /// 删除指定备份快照（同时清理本机同名副本）
    func deleteSnapshot(_ item: BackupSnapshotItem) async {
        try? FileManager.default.removeItem(at: item.fileURL)
        if let localDir = try? resolveLocalBackupDirectory() {
            let mirrorURL = localDir.appendingPathComponent(item.fileName)
            try? FileManager.default.removeItem(at: mirrorURL)
        }
        await refreshSnapshots()
    }

    // MARK: - Auto Backup Password Management (Keychain)

    func configureAutoBackup(password: String) {
        saveAutoBackupPasswordToKeychain(password)
        autoBackupEnabled = true
    }

    func disableAutoBackup() {
        deleteAutoBackupPasswordFromKeychain()
        autoBackupEnabled = false
    }

    /// 当账号变更时触发静默自动加密备份
    func performAutoBackupIfEnabled(accounts: [OTPAccountPayload]) {
        guard autoBackupEnabled,
              !accounts.isEmpty,
              let password = loadAutoBackupPasswordFromKeychain(),
              !password.isEmpty else {
            return
        }

        Task {
            _ = try? await createBackupSnapshot(
                accounts: accounts,
                password: password,
                isAutomatic: true
            )
        }
    }

    // MARK: - Directory & Metadata Helpers

    private func resolveICloudBackupDirectory() async -> URL? {
        await Task.detached(priority: .utility) {
            guard let containerURL = FileManager.default.url(forUbiquityContainerIdentifier: nil) else {
                return nil
            }
            let backupDir = containerURL
                .appendingPathComponent("Documents", isDirectory: true)
                .appendingPathComponent("Backups", isDirectory: true)
            try? FileManager.default.createDirectory(at: backupDir, withIntermediateDirectories: true)
            return backupDir
        }.value
    }

    private func resolveLocalBackupDirectory() throws -> URL {
        let docs = try FileManager.default.url(
            for: .documentDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let backupDir = docs.appendingPathComponent("Backups", isDirectory: true)
        try FileManager.default.createDirectory(at: backupDir, withIntermediateDirectories: true)
        return backupDir
    }

    private func scanDirectory(_ directory: URL, location: BackupSnapshotItem.Location) -> [BackupSnapshotItem] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [
                .creationDateKey,
                .contentModificationDateKey,
                .fileSizeKey,
                .ubiquitousItemDownloadingStatusKey
            ],
            options: []
        ) else {
            return []
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var results: [BackupSnapshotItem] = []

        for url in urls {
            let lastComponent = url.lastPathComponent

            // 处理尚未下载到本地的 iCloud `.icloud` 占位文件并自动请求下载
            if lastComponent.hasPrefix(".") && lastComponent.hasSuffix(".icloud") {
                try? fm.startDownloadingUbiquitousItem(at: url)
                let cleanName = String(lastComponent.dropFirst().dropLast(".icloud".count))
                guard cleanName.hasSuffix(".cloudotp") else { continue }
                let attrs = try? url.resourceValues(forKeys: [.contentModificationDateKey])
                results.append(
                    BackupSnapshotItem(
                        id: url.path,
                        fileURL: url,
                        fileName: cleanName,
                        createdAt: attrs?.contentModificationDate ?? Date(),
                        fileSize: 0,
                        accountCount: nil,
                        deviceName: nil,
                        location: location,
                        isDownloaded: false
                    )
                )
                continue
            }

            guard url.pathExtension.lowercased() == "cloudotp" else { continue }

            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            var createdAt = values?.contentModificationDate ?? Date()
            let fileSize = Int64(values?.fileSize ?? 0)
            var count: Int?
            var deviceName: String?

            if let data = try? Data(contentsOf: url),
               let header = try? decoder.decode(CloudOTPBackupFile.self, from: data) {
                createdAt = header.createdAt
                count = header.accountCount
                deviceName = header.deviceName
            }

            results.append(
                BackupSnapshotItem(
                    id: url.path,
                    fileURL: url,
                    fileName: lastComponent,
                    createdAt: createdAt,
                    fileSize: fileSize,
                    accountCount: count,
                    deviceName: deviceName,
                    location: location,
                    isDownloaded: true
                )
            )
        }

        return results
    }

    private func pruneAutomaticSnapshotsIfNeeded() async {
        await refreshSnapshots()
        let autoItems = snapshots.filter { $0.fileName.hasPrefix("CloudOTP-Auto-") }
        guard autoItems.count > maxAutoBackupSnapshots else { return }
        for oldItem in autoItems.dropFirst(maxAutoBackupSnapshots) {
            await deleteSnapshot(oldItem)
        }
    }

    // MARK: - Keychain Storage for Auto Backup Password

    private let keychainService = "com.cloudotp.authenticator.autobackup"

    private func saveAutoBackupPasswordToKeychain(_ password: String) {
        deleteAutoBackupPasswordFromKeychain()
        let data = Data(password.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: Keys.autoBackupPasswordAccount,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    private func loadAutoBackupPasswordFromKeychain() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: Keys.autoBackupPasswordAccount,
            kSecReturnData as String: kCFBooleanTrue as Any,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private func deleteAutoBackupPasswordFromKeychain() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: Keys.autoBackupPasswordAccount
        ]
        SecItemDelete(query as CFDictionary)
    }
}

enum BackupError: LocalizedError {
    case passwordTooShort
    case invalidFileFormat
    case notDownloadedYet

    var errorDescription: String? {
        switch self {
        case .passwordTooShort:
            return L10n.text("备份加密密码至少需要 4 个字符", "Backup password must be at least 4 characters")
        case .invalidFileFormat:
            return L10n.text("无法识别的备份文件格式", "Unrecognized backup file format")
        case .notDownloadedYet:
            return L10n.text("该备份正在从 iCloud 云盘下载，请稍候重试", "This backup is downloading from iCloud Drive. Please try again shortly.")
        }
    }
}
