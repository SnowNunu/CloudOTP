import Foundation
import CryptoKit
import CommonCrypto
import Security

/// 端到端加密信封（同时用于单条账号密钥加密与 `.cloudotp` 备份文件加密）
struct EncryptedEnvelope: Codable, Equatable {
    let version: Int
    let iterations: Int
    let salt: Data
    let nonce: Data
    let ciphertext: Data
    let tag: Data
}

/// Keychain 与 AES-256-GCM 密码学保险箱
enum CryptoVault {
    enum VaultError: LocalizedError {
        case keyDerivationFailed
        case encryptionFailed
        case decryptionFailed
        case invalidPassword
        case vaultLocked
        case corruptedPayload

        var errorDescription: String? {
            switch self {
            case .keyDerivationFailed:
                return L10n.text("密钥派生失败", "Key derivation failed")
            case .encryptionFailed:
                return L10n.text("AES-256-GCM 加密失败", "AES-256-GCM encryption failed")
            case .decryptionFailed, .invalidPassword:
                return L10n.text("密码错误或加密数据已损坏，无法解密", "Incorrect password or corrupted encrypted data")
            case .vaultLocked:
                return L10n.text("端到端加密保险箱已锁定，请先输入主密码解锁", "E2EE vault is locked. Please unlock with your master password first")
            case .corruptedPayload:
                return L10n.text("加密数据包格式无效", "Invalid encrypted payload format")
            }
        }
    }

    static let defaultPBKDF2Iterations = 120_000

    // MARK: - PBKDF2-HMAC-SHA256 Key Derivation

    /// 使用 PBKDF2-HMAC-SHA256 从主密码派生 256-bit 对称密钥
    static func deriveKey(
        password: String,
        salt: Data,
        iterations: Int = defaultPBKDF2Iterations,
        keyByteCount: Int = 32
    ) throws -> SymmetricKey {
        let passwordData = Data(password.utf8)
        var derivedBytes = [UInt8](repeating: 0, count: keyByteCount)

        let status = derivedBytes.withUnsafeMutableBytes { derivedPtr in
            salt.withUnsafeBytes { saltPtr in
                passwordData.withUnsafeBytes { passPtr in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passPtr.baseAddress?.assumingMemoryBound(to: Int8.self),
                        passwordData.count,
                        saltPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(max(1_000, iterations)),
                        derivedPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        keyByteCount
                    )
                }
            }
        }

        guard status == kCCSuccess else {
            throw VaultError.keyDerivationFailed
        }

        return SymmetricKey(data: Data(derivedBytes))
    }

    /// 生成安全随机字节（用于 Salt 或密钥）
    static func randomBytes(count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return Data(bytes)
    }

    // MARK: - AES-256-GCM Symmetric Encryption

    /// 使用对称密钥对原始 Data 进行 AES-256-GCM 认证加密（返回 combined = nonce + ciphertext + tag）
    static func seal(_ plaintext: Data, using key: SymmetricKey) throws -> Data {
        let sealedBox = try AES.GCM.seal(plaintext, using: key)
        guard let combined = sealedBox.combined else {
            throw VaultError.encryptionFailed
        }
        return combined
    }

    /// 使用对称密钥解密 combined AES-256-GCM 数据
    static func open(_ combinedData: Data, using key: SymmetricKey) throws -> Data {
        do {
            let sealedBox = try AES.GCM.SealedBox(combined: combinedData)
            return try AES.GCM.open(sealedBox, using: key)
        } catch {
            throw VaultError.decryptionFailed
        }
    }

    // MARK: - Password-Based Envelope Encryption (用于备份文件与跨端校验)

    /// 使用密码将任意明文数据加密为自包含的 `EncryptedEnvelope`
    static func encryptWithPassword(
        _ plaintext: Data,
        password: String,
        iterations: Int = defaultPBKDF2Iterations
    ) throws -> EncryptedEnvelope {
        let salt = randomBytes(count: 16)
        let key = try deriveKey(password: password, salt: salt, iterations: iterations)
        let nonceBytes = randomBytes(count: 12)
        let nonce = try AES.GCM.Nonce(data: nonceBytes)
        let sealed = try AES.GCM.seal(plaintext, using: key, nonce: nonce)

        return EncryptedEnvelope(
            version: 1,
            iterations: iterations,
            salt: salt,
            nonce: Data(sealed.nonce),
            ciphertext: sealed.ciphertext,
            tag: sealed.tag
        )
    }

    /// 使用密码解密 `EncryptedEnvelope`
    static func decryptWithPassword(
        _ envelope: EncryptedEnvelope,
        password: String
    ) throws -> Data {
        let key = try deriveKey(
            password: password,
            salt: envelope.salt,
            iterations: envelope.iterations
        )
        do {
            let nonce = try AES.GCM.Nonce(data: envelope.nonce)
            let box = try AES.GCM.SealedBox(
                nonce: nonce,
                ciphertext: envelope.ciphertext,
                tag: envelope.tag
            )
            return try AES.GCM.open(box, using: key)
        } catch {
            throw VaultError.invalidPassword
        }
    }
}

/// iOS Keychain 安全存储服务（支持本机主密码密钥缓存及 iCloud Keychain 同步默认密钥）
final class KeychainService {
    static let shared = KeychainService()

    private let serviceName = "com.cloudotp.authenticator.keychain"
    private let defaultDeviceKeyAccount = "default_vault_symmetric_key_v1"
    private let cachedMasterKeyAccount = "cached_master_key_v1"

    private init() {}

    /// 获取或生成默认保险箱密钥（优先使用可同步 Keychain，回退为本机 Keychain）
    func loadOrCreateDefaultKey() -> SymmetricKey {
        if let existing = readData(account: defaultDeviceKeyAccount, synchronizable: true) ??
            readData(account: defaultDeviceKeyAccount, synchronizable: false) {
            return SymmetricKey(data: existing)
        }

        let newKeyData = CryptoVault.randomBytes(count: 32)
        if !saveData(newKeyData, account: defaultDeviceKeyAccount, synchronizable: true) {
            _ = saveData(newKeyData, account: defaultDeviceKeyAccount, synchronizable: false)
        }
        return SymmetricKey(data: newKeyData)
    }

    /// 在本机 Keychain 缓存已解锁的主密码派生密钥（不跨端同步主密钥本身，确保零知识端到端安全）
    func saveCachedMasterKey(_ key: SymmetricKey) {
        let rawData = key.withUnsafeBytes { Data($0) }
        _ = saveData(rawData, account: cachedMasterKeyAccount, synchronizable: false)
    }

    func loadCachedMasterKey() -> SymmetricKey? {
        guard let data = readData(account: cachedMasterKeyAccount, synchronizable: false) else {
            return nil
        }
        return SymmetricKey(data: data)
    }

    func clearCachedMasterKey() {
        deleteData(account: cachedMasterKeyAccount, synchronizable: false)
    }

    // MARK: - Raw Keychain Operations

    @discardableResult
    private func saveData(_ data: Data, account: String, synchronizable: Bool) -> Bool {
        deleteData(account: account, synchronizable: synchronizable)

        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: synchronizable
                ? kSecAttrAccessibleAfterFirstUnlock
                : kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        if synchronizable {
            query[kSecAttrSynchronizable as String] = kCFBooleanTrue
        }

        let status = SecItemAdd(query as CFDictionary, nil)
        return status == errSecSuccess
    }

    private func readData(account: String, synchronizable: Bool) -> Data? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account,
            kSecReturnData as String: kCFBooleanTrue as Any,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        if synchronizable {
            query[kSecAttrSynchronizable as String] = kCFBooleanTrue
        }

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return data
    }

    private func deleteData(account: String, synchronizable: Bool) {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account
        ]
        if synchronizable {
            query[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        }
        SecItemDelete(query as CFDictionary)
    }
}
