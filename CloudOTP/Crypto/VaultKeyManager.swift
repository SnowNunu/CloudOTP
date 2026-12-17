import Foundation
import CryptoKit
import Combine

/// 主密码端到端加密 (E2EE) 与账号密钥加解密协调器
@MainActor
final class VaultKeyManager: ObservableObject {
    static let shared = VaultKeyManager()

    @Published private(set) var isMasterPasswordEnabled: Bool = false
    @Published private(set) var isVaultUnlocked: Bool = true
    @Published var cacheMasterKeyInKeychain: Bool {
        didSet {
            UserDefaults.standard.set(cacheMasterKeyInKeychain, forKey: Keys.cacheMasterKey)
            if !cacheMasterKeyInKeychain {
                KeychainService.shared.clearCachedMasterKey()
            } else if let activeMasterKey {
                KeychainService.shared.saveCachedMasterKey(activeMasterKey)
            }
        }
    }

    private enum Keys {
        static let masterSalt = "cloudotp.e2ee.master_salt_v1"
        static let masterVerifier = "cloudotp.e2ee.master_verifier_v1"
        static let masterIterations = "cloudotp.e2ee.master_iterations_v1"
        static let cacheMasterKey = "cloudotp.e2ee.cache_in_keychain_v1"
    }

    private static let verifierPlaintext = Data("CLOUDOTP_E2EE_CANARY_VERIFIED_V1".utf8)
    /// 应用内置跨设备非主密码模式传输混淆密钥（当用户未开启主密码但未共享 iCloud Keychain 时保证 CloudKit 同步记录本身仍非明文存储）
    private static let builtInCloudSyncKey = SymmetricKey(
        data: SHA256.hash(data: Data("com.cloudotp.authenticator.cloudkit.transport.v1".utf8))
    )

    private var activeMasterKey: SymmetricKey? {
        didSet {
            secretCache.removeAll()
        }
    }
    private let defaultKey: SymmetricKey
    private var secretCache: [UUID: (updatedAt: Date, secret: String)] = [:]

    private init() {
        self.defaultKey = KeychainService.shared.loadOrCreateDefaultKey()
        self.cacheMasterKeyInKeychain = UserDefaults.standard.object(forKey: Keys.cacheMasterKey) as? Bool ?? true
        reloadConfiguration()
    }

    /// 重新加载本机与 iCloud KVS 中的主密码元数据
    func reloadConfiguration() {
        // 尝试从 iCloud KVS 同步远端设备设置的主密码盐值与校验器
        let kvs = NSUbiquitousKeyValueStore.default
        if UserDefaults.standard.data(forKey: Keys.masterSalt) == nil,
           let cloudSalt = kvs.data(forKey: Keys.masterSalt),
           let cloudVerifier = kvs.data(forKey: Keys.masterVerifier) {
            UserDefaults.standard.set(cloudSalt, forKey: Keys.masterSalt)
            UserDefaults.standard.set(cloudVerifier, forKey: Keys.masterVerifier)
            let cloudIterations = Int(kvs.longLong(forKey: Keys.masterIterations))
            if cloudIterations > 0 {
                UserDefaults.standard.set(cloudIterations, forKey: Keys.masterIterations)
            }
        }

        if let salt = UserDefaults.standard.data(forKey: Keys.masterSalt),
           let verifier = UserDefaults.standard.data(forKey: Keys.masterVerifier),
           !salt.isEmpty, !verifier.isEmpty {
            isMasterPasswordEnabled = true

            // 检查本机 Keychain 是否缓存了有效的派生主密钥
            if cacheMasterKeyInKeychain,
               let cached = KeychainService.shared.loadCachedMasterKey(),
               verifyKey(cached, against: verifier) {
                activeMasterKey = cached
                isVaultUnlocked = true
            } else if let activeMasterKey, verifyKey(activeMasterKey, against: verifier) {
                isVaultUnlocked = true
            } else {
                activeMasterKey = nil
                isVaultUnlocked = false
            }
        } else {
            isMasterPasswordEnabled = false
            isVaultUnlocked = true
        }
    }

    /// 当同步到使用主密码加密的远端账号但本地尚未拉取到 KVS 元数据时的状态检测
    func detectRemoteEncryptedAccountsIfNeeded(_ accounts: [OTPAccount]) {
        if !isMasterPasswordEnabled,
           accounts.contains(where: { $0.encryptionMode == .masterPassword }) {
            NSUbiquitousKeyValueStore.default.synchronize()
            reloadConfiguration()
        }
    }

    // MARK: - Account Secret Seal / Open

    /// 将明文 Base32 密钥写入 `OTPAccount`
    func applySecret(_ rawBase32: String, to account: OTPAccount) throws {
        let sanitized = Base32.sanitize(rawBase32)
        let secretData = Data(sanitized.utf8)

        if isMasterPasswordEnabled {
            guard let masterKey = activeMasterKey else {
                throw CryptoVault.VaultError.vaultLocked
            }
            account.encryptedSecret = try CryptoVault.seal(secretData, using: masterKey)
            account.cloudFallbackCipher = nil // 零知识模式：绝不保留任何二级同步密文
            account.encryptionMode = .masterPassword
        } else {
            account.encryptedSecret = try CryptoVault.seal(secretData, using: defaultKey)
            account.cloudFallbackCipher = try CryptoVault.seal(secretData, using: Self.builtInCloudSyncKey)
            account.encryptionMode = .keychainKey
        }
        account.updatedAt = Date()
        secretCache[account.accountID] = (account.updatedAt, sanitized)
    }

    /// 解密 `OTPAccount` 的 Base32 密钥（带内存缓存，避免滚动/刷新时重复 AES-GCM 解密）
    func decryptSecret(for account: OTPAccount) -> String? {
        if account.encryptionMode == .masterPassword && activeMasterKey == nil {
            return nil
        }
        if let cached = secretCache[account.accountID], cached.updatedAt == account.updatedAt {
            return cached.secret
        }

        let resolved: String?
        switch account.encryptionMode {
        case .masterPassword:
            if let masterKey = activeMasterKey,
               let cipher = account.encryptedSecret,
               let plain = try? CryptoVault.open(cipher, using: masterKey) {
                resolved = String(data: plain, encoding: .utf8)
            } else {
                resolved = nil
            }

        case .keychainKey:
            if let cipher = account.encryptedSecret,
               let plain = try? CryptoVault.open(cipher, using: defaultKey),
               let secret = String(data: plain, encoding: .utf8) {
                resolved = secret
            } else if let fallback = account.cloudFallbackCipher,
                      let plain = try? CryptoVault.open(fallback, using: Self.builtInCloudSyncKey),
                      let secret = String(data: plain, encoding: .utf8) {
                resolved = secret
            } else {
                resolved = nil
            }
        }

        if let resolved {
            secretCache[account.accountID] = (account.updatedAt, resolved)
        }
        return resolved
    }

    /// 将 `OTPAccount` 转换为包含解密后密钥的 `OTPAccountPayload`
    func makePayload(from account: OTPAccount) -> OTPAccountPayload? {
        guard let secret = decryptSecret(for: account) else { return nil }
        return OTPAccountPayload(
            id: account.accountID,
            issuer: account.issuer,
            accountName: account.accountName,
            secret: secret,
            otpType: account.otpType,
            algorithm: account.algorithm,
            digits: account.digits,
            period: account.period,
            counter: account.counter,
            folder: account.folder,
            iconName: account.iconName,
            accentHex: account.accentHex,
            notes: account.notes,
            isFavorite: account.isFavorite,
            sortOrder: account.sortOrder,
            createdAt: account.createdAt,
            updatedAt: account.updatedAt
        )
    }

    /// 由 `OTPAccountPayload` 构建加密后的 `OTPAccount`
    func makeAccount(from payload: OTPAccountPayload) throws -> OTPAccount {
        let account = OTPAccount(
            accountID: payload.id,
            issuer: payload.issuer,
            accountName: payload.accountName,
            otpType: payload.otpType,
            algorithm: payload.algorithm,
            digits: payload.digits,
            period: payload.period,
            counter: payload.counter,
            folder: payload.folder,
            iconName: payload.iconName,
            accentHex: payload.accentHex,
            notes: payload.notes,
            isFavorite: payload.isFavorite,
            sortOrder: payload.sortOrder,
            createdAt: payload.createdAt,
            updatedAt: payload.updatedAt
        )
        try applySecret(payload.secret, to: account)
        return account
    }

    // MARK: - Master Password Lifecycle

    /// 使用主密码解锁端到端加密保险箱
    @discardableResult
    func unlock(with password: String) -> Bool {
        guard let salt = UserDefaults.standard.data(forKey: Keys.masterSalt),
              let verifier = UserDefaults.standard.data(forKey: Keys.masterVerifier) else {
            return false
        }
        let iterations = max(
            10_000,
            UserDefaults.standard.integer(forKey: Keys.masterIterations) == 0
                ? CryptoVault.defaultPBKDF2Iterations
                : UserDefaults.standard.integer(forKey: Keys.masterIterations)
        )

        guard let candidateKey = try? CryptoVault.deriveKey(
            password: password,
            salt: salt,
            iterations: iterations
        ), verifyKey(candidateKey, against: verifier) else {
            return false
        }

        activeMasterKey = candidateKey
        isVaultUnlocked = true
        if cacheMasterKeyInKeychain {
            KeychainService.shared.saveCachedMasterKey(candidateKey)
        }
        return true
    }

    /// 手动锁定端到端保险箱（清除内存主密钥）
    func lockVaultRequireMasterPassword() {
        guard isMasterPasswordEnabled else { return }
        activeMasterKey = nil
        KeychainService.shared.clearCachedMasterKey()
        isVaultUnlocked = false
    }

    /// 首次启用主密码端到端加密并原子重加密所有现有账号
    func enableMasterPassword(_ password: String, accounts: [OTPAccount]) throws {
        // 先解密全部现有账号确保数据完整
        var plainPairs: [(OTPAccount, String)] = []
        for account in accounts {
            guard let secret = decryptSecret(for: account) else {
                throw CryptoVault.VaultError.decryptionFailed
            }
            plainPairs.append((account, secret))
        }

        let salt = CryptoVault.randomBytes(count: 16)
        let iterations = CryptoVault.defaultPBKDF2Iterations
        let newKey = try CryptoVault.deriveKey(password: password, salt: salt, iterations: iterations)
        let verifier = try CryptoVault.seal(Self.verifierPlaintext, using: newKey)

        // 重加密所有账号
        for (account, secret) in plainPairs {
            account.encryptedSecret = try CryptoVault.seal(Data(secret.utf8), using: newKey)
            account.cloudFallbackCipher = nil
            account.encryptionMode = .masterPassword
            account.updatedAt = Date()
        }

        persistMasterMetadata(salt: salt, verifier: verifier, iterations: iterations)
        activeMasterKey = newKey
        isMasterPasswordEnabled = true
        isVaultUnlocked = true
        if cacheMasterKeyInKeychain {
            KeychainService.shared.saveCachedMasterKey(newKey)
        }
    }

    /// 修改主密码并重加密全部账号
    func changeMasterPassword(currentPassword: String, newPassword: String, accounts: [OTPAccount]) throws {
        guard unlock(with: currentPassword) else {
            throw CryptoVault.VaultError.invalidPassword
        }
        try enableMasterPassword(newPassword, accounts: accounts)
    }

    /// 验证主密码后关闭主密码模式（切换回默认 Keychain 对称加密）
    func disableMasterPassword(currentPassword: String, accounts: [OTPAccount]) throws {
        guard unlock(with: currentPassword) else {
            throw CryptoVault.VaultError.invalidPassword
        }

        var plainPairs: [(OTPAccount, String)] = []
        for account in accounts {
            guard let secret = decryptSecret(for: account) else {
                throw CryptoVault.VaultError.decryptionFailed
            }
            plainPairs.append((account, secret))
        }

        for (account, secret) in plainPairs {
            let secretData = Data(secret.utf8)
            account.encryptedSecret = try CryptoVault.seal(secretData, using: defaultKey)
            account.cloudFallbackCipher = try CryptoVault.seal(secretData, using: Self.builtInCloudSyncKey)
            account.encryptionMode = .keychainKey
            account.updatedAt = Date()
        }

        clearMasterMetadata()
        activeMasterKey = nil
        KeychainService.shared.clearCachedMasterKey()
        isMasterPasswordEnabled = false
        isVaultUnlocked = true
    }

    // MARK: - Helpers

    private func verifyKey(_ key: SymmetricKey, against verifier: Data) -> Bool {
        guard let opened = try? CryptoVault.open(verifier, using: key) else {
            return false
        }
        return opened == Self.verifierPlaintext
    }

    private func persistMasterMetadata(salt: Data, verifier: Data, iterations: Int) {
        UserDefaults.standard.set(salt, forKey: Keys.masterSalt)
        UserDefaults.standard.set(verifier, forKey: Keys.masterVerifier)
        UserDefaults.standard.set(iterations, forKey: Keys.masterIterations)

        let kvs = NSUbiquitousKeyValueStore.default
        kvs.set(salt, forKey: Keys.masterSalt)
        kvs.set(verifier, forKey: Keys.masterVerifier)
        kvs.set(Int64(iterations), forKey: Keys.masterIterations)
        kvs.synchronize()
    }

    private func clearMasterMetadata() {
        UserDefaults.standard.removeObject(forKey: Keys.masterSalt)
        UserDefaults.standard.removeObject(forKey: Keys.masterVerifier)
        UserDefaults.standard.removeObject(forKey: Keys.masterIterations)

        let kvs = NSUbiquitousKeyValueStore.default
        kvs.removeObject(forKey: Keys.masterSalt)
        kvs.removeObject(forKey: Keys.masterVerifier)
        kvs.removeObject(forKey: Keys.masterIterations)
        kvs.synchronize()
    }
}
