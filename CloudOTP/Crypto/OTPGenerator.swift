import Foundation
import CryptoKit

/// OTP 类型：基于时间 (TOTP) 或基于计数器 (HOTP)
enum OTPType: String, Codable, CaseIterable, Identifiable {
    case totp
    case hotp

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .totp: return L10n.text("基于时间 (TOTP)", "Time-based (TOTP)")
        case .hotp: return L10n.text("基于计数 (HOTP)", "Counter-based (HOTP)")
        }
    }

    var shortLabel: String {
        rawValue.uppercased()
    }
}

/// HMAC 哈希算法（兼容 RFC 6238 SHA1 / SHA256 / SHA512）
enum OTPAlgorithm: String, Codable, CaseIterable, Identifiable {
    case sha1 = "SHA1"
    case sha256 = "SHA256"
    case sha512 = "SHA512"

    var id: String { rawValue }

    init(caseInsensitive raw: String) {
        switch raw.uppercased().replacingOccurrences(of: "-", with: "") {
        case "SHA256": self = .sha256
        case "SHA512": self = .sha512
        default: self = .sha1
        }
    }
}

/// 动态验证码状态快照
struct OTPSnapshot: Equatable {
    let code: String
    let formattedCode: String
    let nextCode: String?
    let formattedNextCode: String?
    let remainingSeconds: Double
    let progress: Double // 1.0 -> 0.0
    let period: Int
}

/// RFC 4226 (HOTP) 与 RFC 6238 (TOTP) 验证码生成器
enum OTPGenerator {
    /// 生成指定计数器对应的 HOTP 验证码
    static func generateHOTP(
        secretData: Data,
        counter: UInt64,
        digits: Int = 6,
        algorithm: OTPAlgorithm = .sha1
    ) -> String {
        let clampedDigits = min(max(digits, 6), 8)
        var bigEndianCounter = counter.bigEndian
        let counterData = Data(bytes: &bigEndianCounter, count: MemoryLayout<UInt64>.size)

        let hmacBytes: [UInt8]
        let key = SymmetricKey(data: secretData)

        switch algorithm {
        case .sha1:
            let mac = HMAC<Insecure.SHA1>.authenticationCode(for: counterData, using: key)
            hmacBytes = Array(mac)
        case .sha256:
            let mac = HMAC<SHA256>.authenticationCode(for: counterData, using: key)
            hmacBytes = Array(mac)
        case .sha512:
            let mac = HMAC<SHA512>.authenticationCode(for: counterData, using: key)
            hmacBytes = Array(mac)
        }

        // Dynamic Truncation (RFC 4226 Section 5.3)
        let offset = Int(hmacBytes[hmacBytes.count - 1] & 0x0F)
        let truncatedHash: UInt32 =
            (UInt32(hmacBytes[offset] & 0x7F) << 24) |
            (UInt32(hmacBytes[offset + 1]) << 16) |
            (UInt32(hmacBytes[offset + 2]) << 8) |
            UInt32(hmacBytes[offset + 3])

        let modulus = UInt32(pow10(clampedDigits))
        let pinValue = truncatedHash % modulus
        return String(format: "%0*u", clampedDigits, pinValue)
    }

    /// 使用 Base32 密钥生成 HOTP 验证码
    static func generateHOTP(
        base32Secret: String,
        counter: UInt64,
        digits: Int = 6,
        algorithm: OTPAlgorithm = .sha1
    ) throws -> String {
        let secretData = try Base32.decode(base32Secret)
        return generateHOTP(secretData: secretData, counter: counter, digits: digits, algorithm: algorithm)
    }

    /// 生成指定时间点的 TOTP 验证码
    static func generateTOTP(
        secretData: Data,
        date: Date = Date(),
        period: Int = 30,
        digits: Int = 6,
        algorithm: OTPAlgorithm = .sha1
    ) -> String {
        let validPeriod = max(period, 5)
        let counter = UInt64(max(0, Int64(date.timeIntervalSince1970))) / UInt64(validPeriod)
        return generateHOTP(secretData: secretData, counter: counter, digits: digits, algorithm: algorithm)
    }

    /// 使用 Base32 密钥生成 TOTP 验证码
    static func generateTOTP(
        base32Secret: String,
        date: Date = Date(),
        period: Int = 30,
        digits: Int = 6,
        algorithm: OTPAlgorithm = .sha1
    ) throws -> String {
        let secretData = try Base32.decode(base32Secret)
        return generateTOTP(secretData: secretData, date: date, period: period, digits: digits, algorithm: algorithm)
    }

    /// 计算完整的动态快照（当前码、下一周期预览码、剩余秒数、进度条比例）
    static func snapshot(
        base32Secret: String,
        type: OTPType,
        algorithm: OTPAlgorithm,
        digits: Int,
        period: Int,
        counter: UInt64,
        at date: Date = Date()
    ) -> OTPSnapshot? {
        guard let secretData = try? Base32.decode(base32Secret) else {
            return nil
        }

        switch type {
        case .hotp:
            let current = generateHOTP(
                secretData: secretData,
                counter: counter,
                digits: digits,
                algorithm: algorithm
            )
            return OTPSnapshot(
                code: current,
                formattedCode: formatCode(current),
                nextCode: nil,
                formattedNextCode: nil,
                remainingSeconds: 0,
                progress: 1.0,
                period: period
            )

        case .totp:
            let validPeriod = Double(max(period, 5))
            let timestamp = max(0, date.timeIntervalSince1970)
            let timeSlot = UInt64(timestamp / validPeriod)
            let elapsed = timestamp.truncatingRemainder(dividingBy: validPeriod)
            let remaining = validPeriod - elapsed
            let progress = max(0, min(1, remaining / validPeriod))

            let current = generateHOTP(
                secretData: secretData,
                counter: timeSlot,
                digits: digits,
                algorithm: algorithm
            )
            let next = generateHOTP(
                secretData: secretData,
                counter: timeSlot + 1,
                digits: digits,
                algorithm: algorithm
            )

            return OTPSnapshot(
                code: current,
                formattedCode: formatCode(current),
                nextCode: next,
                formattedNextCode: formatCode(next),
                remainingSeconds: remaining,
                progress: progress,
                period: Int(validPeriod)
            )
        }
    }

    /// 将数字验证码格式化为易读分段（如 123 456、123 4567、1234 5678）
    static func formatCode(_ code: String) -> String {
        guard code.count >= 6 else { return code }
        let splitIndex: String.Index
        if code.count == 8 {
            splitIndex = code.index(code.startIndex, offsetBy: 4)
        } else {
            splitIndex = code.index(code.startIndex, offsetBy: 3)
        }
        return "\(code[..<splitIndex]) \(code[splitIndex...])"
    }

    private static func pow10(_ exponent: Int) -> Int {
        var result = 1
        for _ in 0..<exponent {
            result *= 10
        }
        return result
    }
}
