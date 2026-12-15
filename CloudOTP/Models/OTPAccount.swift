import Foundation
import SwiftData

/// 账号密钥加密模式
enum SecretEncryptionMode: String, Codable {
    /// 默认保险箱加密（使用 iCloud Keychain 同步对称密钥加密，或兼容回退）
    case keychainKey = "keychain"
    /// 主密码零知识端到端加密（CloudKit 仅同步密文，主密钥由主密码 PBKDF2 派生）
    case masterPassword = "masterPassword"
}

/// SwiftData + CloudKit 完全兼容的 2FA 账号模型
/// 注意：遵循 CloudKit Schema 规范，所有属性均提供默认值且不使用 `@Attribute(.unique)`。
@Model
final class OTPAccount {
    var accountID: UUID = UUID()
    var issuer: String = ""
    var accountName: String = ""

    /// AES-256-GCM 加密后的 Base32 密钥密文（nonce + ciphertext + tag）
    var encryptedSecret: Data? = nil
    /// 仅在未启用主密码 E2EE 时作为跨设备无 iCloud Keychain 场景的安全回退或迁移字段；
    /// 一旦启用主密码端到端加密，该字段严格清空为 `""`，确保云端零明文！
    var cloudFallbackCipher: Data? = nil
    var encryptionModeRaw: String = SecretEncryptionMode.keychainKey.rawValue

    var otpTypeRaw: String = OTPType.totp.rawValue
    var algorithmRaw: String = OTPAlgorithm.sha1.rawValue
    var digits: Int = 6
    var period: Int = 30
    var counter: Int64 = 0

    var folder: String = ""
    var iconName: String = "key.fill"
    var accentHex: String = "#3B6FF6"
    var notes: String = ""

    var isFavorite: Bool = false
    var isTrashed: Bool = false
    var sortOrder: Int = 0

    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    init(
        accountID: UUID = UUID(),
        issuer: String,
        accountName: String,
        encryptedSecret: Data? = nil,
        cloudFallbackCipher: Data? = nil,
        encryptionMode: SecretEncryptionMode = .keychainKey,
        otpType: OTPType = .totp,
        algorithm: OTPAlgorithm = .sha1,
        digits: Int = 6,
        period: Int = 30,
        counter: Int64 = 0,
        folder: String = "",
        iconName: String? = nil,
        accentHex: String? = nil,
        notes: String = "",
        isFavorite: Bool = false,
        sortOrder: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        let matched = BrandCatalog.match(for: issuer, accountName: accountName)
        self.accountID = accountID
        self.issuer = issuer.trimmingCharacters(in: .whitespacesAndNewlines)
        self.accountName = accountName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.encryptedSecret = encryptedSecret
        self.cloudFallbackCipher = cloudFallbackCipher
        self.encryptionModeRaw = encryptionMode.rawValue
        self.otpTypeRaw = otpType.rawValue
        self.algorithmRaw = algorithm.rawValue
        self.digits = min(max(digits, 6), 8)
        self.period = max(period, 5)
        self.counter = max(counter, 0)
        self.folder = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        self.iconName = iconName ?? matched.symbol
        self.accentHex = accentHex ?? matched.hex
        self.notes = notes
        self.isFavorite = isFavorite
        self.isTrashed = false
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var otpType: OTPType {
        get { OTPType(rawValue: otpTypeRaw) ?? .totp }
        set { otpTypeRaw = newValue.rawValue }
    }

    var algorithm: OTPAlgorithm {
        get { OTPAlgorithm(caseInsensitive: algorithmRaw) }
        set { algorithmRaw = newValue.rawValue }
    }

    var encryptionMode: SecretEncryptionMode {
        get { SecretEncryptionMode(rawValue: encryptionModeRaw) ?? .keychainKey }
        set { encryptionModeRaw = newValue.rawValue }
    }

    /// 展示主标题（优先显示服务商，若为空则显示账户名）
    var displayTitle: String {
        if !issuer.isEmpty { return issuer }
        if !accountName.isEmpty { return accountName }
        return L10n.text("未命名账号", "Unnamed Account")
    }

    /// 展示副标题
    var displaySubtitle: String {
        if !issuer.isEmpty && !accountName.isEmpty {
            return accountName
        }
        return folder.isEmpty ? otpType.shortLabel : folder
    }

    /// 首字母缩略徽标
    var monogram: String {
        let source = displayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = source.first else { return "2F" }
        return String(first).uppercased()
    }
}

/// 纯值类型传输对象（用于备份、导入导出、二维码解析与跨线程加密传输）
struct OTPAccountPayload: Codable, Identifiable, Equatable {
    var id: UUID
    var issuer: String
    var accountName: String
    var secret: String // 标准清理后的 Base32 密钥
    var otpType: OTPType
    var algorithm: OTPAlgorithm
    var digits: Int
    var period: Int
    var counter: Int64
    var folder: String
    var iconName: String
    var accentHex: String
    var notes: String
    var isFavorite: Bool
    var sortOrder: Int
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        issuer: String,
        accountName: String,
        secret: String,
        otpType: OTPType = .totp,
        algorithm: OTPAlgorithm = .sha1,
        digits: Int = 6,
        period: Int = 30,
        counter: Int64 = 0,
        folder: String = "",
        iconName: String? = nil,
        accentHex: String? = nil,
        notes: String = "",
        isFavorite: Bool = false,
        sortOrder: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        let matched = BrandCatalog.match(for: issuer, accountName: accountName)
        self.id = id
        self.issuer = issuer.trimmingCharacters(in: .whitespacesAndNewlines)
        self.accountName = accountName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.secret = Base32.sanitize(secret)
        self.otpType = otpType
        self.algorithm = algorithm
        self.digits = min(max(digits, 6), 8)
        self.period = max(period, 5)
        self.counter = max(counter, 0)
        self.folder = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        self.iconName = iconName ?? matched.symbol
        self.accentHex = accentHex ?? matched.hex
        self.notes = notes
        self.isFavorite = isFavorite
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// 用于导入去重比对的指纹（基于服务商 + 账号名 + 标准化密钥 + 类型）
    var deduplicationKey: String {
        "\(issuer.lowercased())|\(accountName.lowercased())|\(Base32.sanitize(secret))|\(otpType.rawValue)"
    }
}
