import Foundation
import CryptoKit

/// 支持的导入导出文件格式
enum TransferFormat: String, CaseIterable, Identifiable {
    case cloudOTPEncrypted
    case twoFAS
    case otpauthList
    case googleMigrationURI

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cloudOTPEncrypted:
            return L10n.text("CloudOTP 加密备份 (.cloudotp)", "CloudOTP Encrypted Backup (.cloudotp)")
        case .twoFAS:
            return L10n.text("2FAS 兼容格式 (.2fas)", "2FAS Compatible Format (.2fas)")
        case .otpauthList:
            return L10n.text("标准 otpauth:// 链接列表 (.txt)", "Standard otpauth:// URI List (.txt)")
        case .googleMigrationURI:
            return L10n.text("Google Authenticator 迁移码", "Google Authenticator Migration URI")
        }
    }

    var subtitle: String {
        switch self {
        case .cloudOTPEncrypted:
            return L10n.text(
                "AES-256-GCM 密码加密，完整保留分组、排序、收藏与图标",
                "AES-256-GCM encrypted, preserving folders, order, favorites, and icons"
            )
        case .twoFAS:
            return L10n.text(
                "兼容 2FAS Authenticator v4 明文及密码加密备份",
                "Compatible with 2FAS Authenticator v4 plain and encrypted backups"
            )
        case .otpauthList:
            return L10n.text(
                "兼容 Ente Auth、Bitwarden、Raivo、1Password 等通用工具",
                "Compatible with Ente Auth, Bitwarden, Raivo, 1Password, and more"
            )
        case .googleMigrationURI:
            return L10n.text(
                "生成或识别 Google 身份验证器批量转移二维码",
                "Generate or import Google Authenticator batch transfer URIs"
            )
        }
    }

    var defaultFileExtension: String {
        switch self {
        case .cloudOTPEncrypted: return "cloudotp"
        case .twoFAS: return "2fas"
        case .otpauthList, .googleMigrationURI: return "txt"
        }
    }

    var requiresPasswordOnExport: Bool {
        self == .cloudOTPEncrypted
    }
}

/// 多格式导入结果摘要
struct ImportBatchResult {
    let detectedFormatName: String
    let payloads: [OTPAccountPayload]
}

/// 多格式批量导入与导出服务（支持 `.cloudotp`、`.2fas`、`otpauth://`、`otpauth-migration://`、通用 JSON）
enum MultiFormatImporterExporter {
    enum TransferError: LocalizedError {
        case passwordRequired(String)
        case invalid2FASPayload
        case emptyAccountList
        case unrecognizedFormat

        var errorDescription: String? {
            switch self {
            case .passwordRequired(let formatName):
                return L10n.text(
                    "该 \(formatName) 备份文件受密码保护，请输入解密密码",
                    "This \(formatName) backup is password-protected. Please enter the password."
                )
            case .invalid2FASPayload:
                return L10n.text("2FAS 备份数据损坏或解密密码错误", "Corrupted 2FAS backup or incorrect decryption password")
            case .emptyAccountList:
                return L10n.text("未在文件中找到可导入的 2FA 账号", "No importable 2FA accounts found in the file")
            case .unrecognizedFormat:
                return L10n.text(
                    "无法识别的文件格式（支持 .cloudotp、.2fas、otpauth:// 文本及 Google 迁移码）",
                    "Unrecognized file format (supports .cloudotp, .2fas, otpauth:// text, and Google migration URIs)"
                )
            }
        }
    }

    // MARK: - Unified Auto-Detect Import

    /// 自动嗅探文件格式并解析账号（若需要密码则抛出 `.passwordRequired`）
    @MainActor
    static func importFromData(_ data: Data, password: String? = nil) throws -> ImportBatchResult {
        // 1. 检测是否为 CloudOTP `.cloudotp` 加密备份
        if let probe = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let format = probe["format"] as? String,
               format == CloudOTPBackupFile.currentFormat {
                guard let password, !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw TransferError.passwordRequired("CloudOTP")
                }
                let payloads = try CloudBackupService.shared.decryptBackupData(data, password: password)
                guard !payloads.isEmpty else { throw TransferError.emptyAccountList }
                return ImportBatchResult(
                    detectedFormatName: L10n.text("CloudOTP 加密备份", "CloudOTP Encrypted Backup"),
                    payloads: payloads
                )
            }

            // 2. 检测是否为 2FAS `.2fas` 备份格式（含 `services` 或 `servicesEncrypted`）
            if probe["services"] != nil || probe["servicesEncrypted"] != nil || probe["schemaVersion"] != nil {
                let payloads = try parse2FASData(data, password: password)
                guard !payloads.isEmpty else { throw TransferError.emptyAccountList }
                return ImportBatchResult(
                    detectedFormatName: L10n.text("2FAS 备份", "2FAS Backup"),
                    payloads: payloads
                )
            }
        }

        // 3. 检测是否为纯 JSON `[OTPAccountPayload]`
        let jsonDecoder = JSONDecoder()
        jsonDecoder.dateDecodingStrategy = .iso8601
        if let directPayloads = try? jsonDecoder.decode([OTPAccountPayload].self, from: data),
           !directPayloads.isEmpty {
            return ImportBatchResult(
                detectedFormatName: L10n.text("JSON 账号列表", "JSON Account List"),
                payloads: directPayloads
            )
        }

        // 4. 检测文本格式（`otpauth://` 或 `otpauth-migration://` 列表）
        if let text = String(data: data, encoding: .utf8) {
            if let payloads = try? OTPURIParser.parseAny(text), !payloads.isEmpty {
                let isGoogle = text.lowercased().contains("otpauth-migration://")
                return ImportBatchResult(
                    detectedFormatName: isGoogle
                        ? L10n.text("Google Authenticator 迁移数据", "Google Authenticator Migration")
                        : L10n.text("otpauth:// 链接列表", "otpauth:// URI List"),
                    payloads: payloads
                )
            }
        }

        throw TransferError.unrecognizedFormat
    }

    // MARK: - Unified Export

    @MainActor
    static func exportData(
        accounts: [OTPAccountPayload],
        format: TransferFormat,
        password: String = ""
    ) throws -> Data {
        guard !accounts.isEmpty else {
            throw TransferError.emptyAccountList
        }

        switch format {
        case .cloudOTPEncrypted:
            return try CloudBackupService.shared.createEncryptedBackupData(
                accounts: accounts,
                password: password
            )

        case .twoFAS:
            return try export2FASData(accounts: accounts)

        case .otpauthList:
            let lines = accounts.map { OTPURIParser.buildStandardURI(from: $0) }
            return Data(lines.joined(separator: "\n").utf8)

        case .googleMigrationURI:
            // Google 迁移二维码单码建议每批不超过 10 个账号，批量导出为多行 URI
            let chunkSize = 10
            var uris: [String] = []
            for start in stride(from: 0, to: accounts.count, by: chunkSize) {
                let end = min(start + chunkSize, accounts.count)
                let slice = Array(accounts[start..<end])
                uris.append(try OTPURIParser.buildGoogleMigrationURI(from: slice))
            }
            return Data(uris.joined(separator: "\n").utf8)
        }
    }

    // MARK: - 2FAS v4 Import & Export Support

    private struct TwoFASRoot: Codable {
        var services: [TwoFASService]?
        var servicesEncrypted: String?
        var groups: [TwoFASGroup]?
        var schemaVersion: Int
        var appOrigin: String?
    }

    private struct TwoFASGroup: Codable {
        var id: String
        var name: String
    }

    private struct TwoFASService: Codable {
        var name: String
        var secret: String
        var updatedAt: Int64?
        var otp: TwoFASOTP
        var groupId: String?
    }

    private struct TwoFASOTP: Codable {
        var label: String?
        var account: String?
        var issuer: String?
        var digits: Int?
        var period: Int?
        var algorithm: String?
        var counter: Int64?
        var tokenType: String?
    }

    private static func parse2FASData(_ data: Data, password: String?) throws -> [OTPAccountPayload] {
        let root = try JSONDecoder().decode(TwoFASRoot.self, from: data)
        var groupMap: [String: String] = [:]
        for group in root.groups ?? [] {
            groupMap[group.id] = group.name
        }

        let services: [TwoFASService]
        if let encrypted = root.servicesEncrypted, !encrypted.isEmpty {
            guard let password, !password.isEmpty else {
                throw TransferError.passwordRequired("2FAS")
            }
            // 2FAS 加密格式: base64(ciphertext + tag) : base64(salt) : base64(nonce)
            // 使用 PBKDF2-HMAC-SHA256, 10,000 次迭代, 256-bit AES-GCM
            let parts = encrypted.split(separator: ":").map(String.init)
            guard parts.count == 3,
                  let cipherAndTag = Data(base64Encoded: parts[0]),
                  let salt = Data(base64Encoded: parts[1]),
                  let nonceData = Data(base64Encoded: parts[2]),
                  cipherAndTag.count > 16 else {
                throw TransferError.invalid2FASPayload
            }

            let key = try CryptoVault.deriveKey(password: password, salt: salt, iterations: 10_000)
            let ciphertext = cipherAndTag.prefix(cipherAndTag.count - 16)
            let tag = cipherAndTag.suffix(16)

            do {
                let nonce = try AES.GCM.Nonce(data: nonceData)
                let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
                let decryptedServicesJSON = try AES.GCM.open(box, using: key)
                services = try JSONDecoder().decode([TwoFASService].self, from: decryptedServicesJSON)
            } catch {
                throw TransferError.invalid2FASPayload
            }
        } else if let plainServices = root.services {
            services = plainServices
        } else {
            throw TransferError.invalid2FASPayload
        }

        return services.compactMap { svc -> OTPAccountPayload? in
            guard Base32.isValid(svc.secret) else { return nil }
            let issuer = (svc.otp.issuer?.isEmpty == false) ? svc.otp.issuer! : svc.name
            let accountName = svc.otp.account ?? svc.otp.label ?? ""
            let otpType: OTPType = (svc.otp.tokenType?.uppercased() == "HOTP") ? .hotp : .totp
            let algorithm = OTPAlgorithm(caseInsensitive: svc.otp.algorithm ?? "SHA1")
            let folder = svc.groupId.flatMap { groupMap[$0] } ?? ""

            return OTPAccountPayload(
                issuer: issuer,
                accountName: accountName,
                secret: svc.secret,
                otpType: otpType,
                algorithm: algorithm,
                digits: svc.otp.digits ?? 6,
                period: svc.otp.period ?? 30,
                counter: svc.otp.counter ?? 0,
                folder: folder
            )
        }
    }

    private static func export2FASData(accounts: [OTPAccountPayload]) throws -> Data {
        var folderToGroupID: [String: String] = [:]
        var groups: [TwoFASGroup] = []

        for item in accounts where !item.folder.isEmpty {
            if folderToGroupID[item.folder] == nil {
                let gid = UUID().uuidString.lowercased()
                folderToGroupID[item.folder] = gid
                groups.append(TwoFASGroup(id: gid, name: item.folder))
            }
        }

        let services = accounts.map { item -> TwoFASService in
            let issuerName = item.issuer.isEmpty ? "Account" : item.issuer
            return TwoFASService(
                name: issuerName,
                secret: Base32.sanitize(item.secret),
                updatedAt: Int64(item.updatedAt.timeIntervalSince1970 * 1000),
                otp: TwoFASOTP(
                    label: item.accountName.isEmpty ? issuerName : "\(issuerName):\(item.accountName)",
                    account: item.accountName,
                    issuer: item.issuer,
                    digits: item.digits,
                    period: item.period,
                    algorithm: item.algorithm.rawValue,
                    counter: item.counter,
                    tokenType: item.otpType.rawValue.uppercased()
                ),
                groupId: item.folder.isEmpty ? nil : folderToGroupID[item.folder]
            )
        }

        let root = TwoFASRoot(
            services: services,
            servicesEncrypted: nil,
            groups: groups.isEmpty ? nil : groups,
            schemaVersion: 4,
            appOrigin: "cloudotp-ios"
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(root)
    }
}
