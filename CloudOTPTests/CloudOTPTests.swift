import XCTest
@testable import CloudOTP

final class CloudOTPTests: XCTestCase {

    // MARK: - 1. Base32 Codec Tests

    func testBase32EncodeAndDecodeWithFormattingNoise() throws {
        let original = Data("12345678901234567890".utf8)
        let encoded = Base32.encode(original)
        XCTAssertEqual(encoded, "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ")

        let noisyInput = "gezd-gnbv gy3t qojq gezd gnbv gy3t qojq===="
        let decoded = try Base32.decode(noisyInput)
        XCTAssertEqual(decoded, original)
    }

    func testBase32RejectsInvalidCharacters() {
        XCTAssertThrowsError(try Base32.decode("INVALID890!@#"))
        XCTAssertThrowsError(try Base32.decode("   ===  "))
    }

    // MARK: - 2. IETF RFC 4226 (HOTP) & RFC 6238 (TOTP) Standard Test Vectors

    func testRFC4226OfficialHOTPVectors() throws {
        // RFC 4226 Appendix D: Secret = "12345678901234567890"
        let secret = Data("12345678901234567890".utf8)
        let expectedCodes = [
            "755224", "287082", "359152", "969429", "338314",
            "254676", "287922", "162583", "399871", "520489"
        ]

        for (counter, expected) in expectedCodes.enumerated() {
            let actual = OTPGenerator.generateHOTP(
                secretData: secret,
                counter: UInt64(counter),
                digits: 6,
                algorithm: .sha1
            )
            XCTAssertEqual(actual, expected, "HOTP mismatch at counter \(counter)")
        }
    }

    func testRFC6238OfficialTOTPVectors() {
        // RFC 6238 Appendix B test keys:
        // SHA1:   20 bytes "12345678901234567890"
        // SHA256: 32 bytes "12345678901234567890123456789012"
        // SHA512: 64 bytes "1234567890123456789012345678901234567890123456789012345678901234"
        let sha1Secret = Data("12345678901234567890".utf8)
        let sha256Secret = Data("12345678901234567890123456789012".utf8)
        let sha512Secret = Data("1234567890123456789012345678901234567890123456789012345678901234".utf8)

        let date59 = Date(timeIntervalSince1970: 59)
        XCTAssertEqual(
            OTPGenerator.generateTOTP(secretData: sha1Secret, date: date59, period: 30, digits: 8, algorithm: .sha1),
            "94287082"
        )
        XCTAssertEqual(
            OTPGenerator.generateTOTP(secretData: sha256Secret, date: date59, period: 30, digits: 8, algorithm: .sha256),
            "46119246"
        )
        XCTAssertEqual(
            OTPGenerator.generateTOTP(secretData: sha512Secret, date: date59, period: 30, digits: 8, algorithm: .sha512),
            "90693936"
        )

        let date1234567890 = Date(timeIntervalSince1970: 1_234_567_890)
        XCTAssertEqual(
            OTPGenerator.generateTOTP(secretData: sha1Secret, date: date1234567890, period: 30, digits: 8, algorithm: .sha1),
            "89005924"
        )
        XCTAssertEqual(
            OTPGenerator.generateTOTP(secretData: sha256Secret, date: date1234567890, period: 30, digits: 8, algorithm: .sha256),
            "91819424"
        )
        XCTAssertEqual(
            OTPGenerator.generateTOTP(secretData: sha512Secret, date: date1234567890, period: 30, digits: 8, algorithm: .sha512),
            "93441116"
        )
    }

    // MARK: - 3. AES-256-GCM Encrypted Backup Round-Trip Tests

    @MainActor
    func testEncryptedCloudOTPBackupRoundTripAndWrongPasswordRejection() throws {
        let sampleAccounts = [
            OTPAccountPayload(
                issuer: "GitHub",
                accountName: "alice@example.com",
                secret: "JBSWY3DPEHPK3PXP",
                otpType: .totp,
                algorithm: .sha1,
                digits: 6,
                period: 30,
                folder: "开发",
                isFavorite: true
            ),
            OTPAccountPayload(
                issuer: "Cloudflare",
                accountName: "sec@company.com",
                secret: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ",
                otpType: .hotp,
                algorithm: .sha256,
                digits: 8,
                counter: 42,
                folder: "工作"
            )
        ]

        let encryptedData = try CloudBackupService.shared.createEncryptedBackupData(
            accounts: sampleAccounts,
            password: "StrongBackupPassword!2026"
        )

        // 错误密码应当抛出解密失败
        XCTAssertThrowsError(
            try CloudBackupService.shared.decryptBackupData(encryptedData, password: "WrongPassword")
        )

        // 正确密码应当无损还原所有字段
        let restored = try CloudBackupService.shared.decryptBackupData(
            encryptedData,
            password: "StrongBackupPassword!2026"
        )
        XCTAssertEqual(restored.count, 2)
        XCTAssertEqual(restored[0].issuer, "GitHub")
        XCTAssertEqual(restored[0].secret, "JBSWY3DPEHPK3PXP")
        XCTAssertEqual(restored[0].folder, "开发")
        XCTAssertTrue(restored[0].isFavorite)
        XCTAssertEqual(restored[1].otpType, .hotp)
        XCTAssertEqual(restored[1].algorithm, .sha256)
        XCTAssertEqual(restored[1].digits, 8)
        XCTAssertEqual(restored[1].counter, 42)
    }

    // MARK: - 4. otpauth://, Google Authenticator Migration Protobuf & QR Image Tests

    func testStandardOTPAuthURIAndQRCodeDetectionRoundTrip() throws {
        let uri = "otpauth://totp/GitHub:octocat%40github.com?secret=JBSWY3DPEHPK3PXP&issuer=GitHub&algorithm=SHA256&digits=6&period=30"
        let parsed = try OTPURIParser.parseStandardURI(uri)

        XCTAssertEqual(parsed.issuer, "GitHub")
        XCTAssertEqual(parsed.accountName, "octocat@github.com")
        XCTAssertEqual(parsed.secret, "JBSWY3DPEHPK3PXP")
        XCTAssertEqual(parsed.algorithm, .sha256)

        let rebuilt = OTPURIParser.buildStandardURI(from: parsed)
        let qrImage = try XCTUnwrap(QRCodeUtility.generateQRCode(from: rebuilt))
        let detectedStrings = QRCodeUtility.detectQRCodes(in: qrImage)
        XCTAssertEqual(detectedStrings.first, rebuilt)
    }

    func testGoogleAuthenticatorMigrationProtobufRoundTrip() throws {
        let originals = [
            OTPAccountPayload(
                issuer: "Google",
                accountName: "user@gmail.com",
                secret: "JBSWY3DPEHPK3PXP",
                otpType: .totp,
                algorithm: .sha1,
                digits: 6
            ),
            OTPAccountPayload(
                issuer: "Steam",
                accountName: "gamer",
                secret: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ",
                otpType: .hotp,
                algorithm: .sha256,
                digits: 8,
                counter: 19
            )
        ]

        let migrationURI = try OTPURIParser.buildGoogleMigrationURI(from: originals)
        XCTAssertTrue(migrationURI.hasPrefix("otpauth-migration://offline?data="))

        let decoded = try OTPURIParser.parseAny(migrationURI)
        XCTAssertEqual(decoded.count, 2)
        XCTAssertEqual(decoded[0].issuer, "Google")
        XCTAssertEqual(decoded[0].accountName, "user@gmail.com")
        XCTAssertEqual(decoded[0].secret, "JBSWY3DPEHPK3PXP")

        XCTAssertEqual(decoded[1].issuer, "Steam")
        XCTAssertEqual(decoded[1].otpType, .hotp)
        XCTAssertEqual(decoded[1].algorithm, .sha256)
        XCTAssertEqual(decoded[1].digits, 8)
        XCTAssertEqual(decoded[1].counter, 19)
    }

    // MARK: - 5. 2FAS Format Import & Export Round-Trip

    @MainActor
    func testTwoFASExportAndAutoDetectImport() throws {
        let accounts = [
            OTPAccountPayload(
                issuer: "OpenAI",
                accountName: "team@openai.com",
                secret: "JBSWY3DPEHPK3PXP",
                folder: "工作"
            )
        ]

        let exported2FAS = try MultiFormatImporterExporter.exportData(
            accounts: accounts,
            format: .twoFAS
        )
        let imported = try MultiFormatImporterExporter.importFromData(exported2FAS)

        XCTAssertTrue(["2FAS 备份", "2FAS Backup"].contains(imported.detectedFormatName))
        XCTAssertEqual(imported.payloads.count, 1)
        XCTAssertEqual(imported.payloads[0].issuer, "OpenAI")
        XCTAssertEqual(imported.payloads[0].accountName, "team@openai.com")
        XCTAssertEqual(imported.payloads[0].secret, "JBSWY3DPEHPK3PXP")
        XCTAssertEqual(imported.payloads[0].folder, "工作")
    }

    // MARK: - 6. Bilingual Localization (zh-Hans & en) Tests

    func testBilingualLocalizationBundlesAndSwitching() throws {
        let previous = LocalizationManager.shared.selectedLanguage
        defer { LocalizationManager.shared.selectedLanguage = previous }

        // 验证编译产物中包含 en 与 zh-Hans 语言包
        let enBundlePath = try XCTUnwrap(Bundle.main.path(forResource: "en", ofType: "lproj"))
        let zhBundlePath = try XCTUnwrap(Bundle.main.path(forResource: "zh-Hans", ofType: "lproj"))
        let enBundle = try XCTUnwrap(Bundle(path: enBundlePath))
        let zhBundle = try XCTUnwrap(Bundle(path: zhBundlePath))

        XCTAssertEqual(enBundle.localizedString(forKey: "安全与设置", value: nil, table: nil), "Security & Settings")
        XCTAssertEqual(enBundle.localizedString(forKey: "扫描二维码", value: nil, table: nil), "Scan QR Code")
        XCTAssertEqual(zhBundle.localizedString(forKey: "安全与设置", value: nil, table: nil), "安全与设置")

        // 验证应用内实时切换中英文逻辑
        LocalizationManager.shared.selectedLanguage = .english
        XCTAssertTrue(L10n.isEnglish)
        XCTAssertEqual(OTPType.totp.displayName, "Time-based (TOTP)")
        XCTAssertEqual(CloudSyncState.activeIdle.title, "CloudKit Ready")

        LocalizationManager.shared.selectedLanguage = .zhHans
        XCTAssertFalse(L10n.isEnglish)
        XCTAssertEqual(OTPType.totp.displayName, "基于时间 (TOTP)")
        XCTAssertEqual(CloudSyncState.activeIdle.title, "CloudKit 已就绪")
    }
}
