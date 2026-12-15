import Foundation

/// RFC 4648 Base32 编解码器（兼容空格、连字符、大小写混排及无填充等号格式）
enum Base32 {
    enum DecodeError: LocalizedError, Equatable {
        case emptyInput
        case invalidCharacter(Character)

        var errorDescription: String? {
            switch self {
            case .emptyInput:
                return L10n.text("密钥不能为空", "Secret key cannot be empty")
            case .invalidCharacter(let char):
                return L10n.text(
                    "密钥包含无效的 Base32 字符：“\(char)”（仅允许 A-Z 和 2-7）",
                    "Invalid Base32 character \"\(char)\" (only A–Z and 2–7 are allowed)"
                )
            }
        }
    }

    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")

    private static let lookupTable: [Character: UInt8] = {
        var map: [Character: UInt8] = [:]
        for (index, char) in alphabet.enumerated() {
            map[char] = UInt8(index)
            map[Character(char.lowercased())] = UInt8(index)
        }
        return map
    }()

    /// 清理用户输入（移除空格、连字符、换行与末尾 `=` 填充并转为大写）
    static func sanitize(_ raw: String) -> String {
        raw.filter { !$0.isWhitespace && $0 != "-" }
            .trimmingCharacters(in: CharacterSet(charactersIn: "="))
            .uppercased()
    }

    /// 校验字符串是否为合法非空 Base32 编码
    static func isValid(_ raw: String) -> Bool {
        (try? decode(raw)) != nil
    }

    /// 将 Base32 字符串解码为原始字节数据
    static func decode(_ raw: String) throws -> Data {
        let cleaned = sanitize(raw)
        guard !cleaned.isEmpty else {
            throw DecodeError.emptyInput
        }

        var buffer: UInt64 = 0
        var bitsLeft = 0
        var output = Data(capacity: (cleaned.count * 5) / 8)

        for char in cleaned {
            guard let quintet = lookupTable[char] else {
                throw DecodeError.invalidCharacter(char)
            }
            buffer = (buffer << 5) | UInt64(quintet)
            bitsLeft += 5

            if bitsLeft >= 8 {
                bitsLeft -= 8
                let byte = UInt8((buffer >> UInt64(bitsLeft)) & 0xFF)
                output.append(byte)
            }
        }

        guard !output.isEmpty else {
            throw DecodeError.emptyInput
        }

        return output
    }

    /// 将原始字节数据编码为标准无空格 Base32 字符串
    static func encode(_ data: Data, padded: Bool = false) -> String {
        guard !data.isEmpty else { return "" }

        var result = ""
        result.reserveCapacity(((data.count + 4) / 5) * 8)

        var buffer: UInt64 = 0
        var bitsLeft = 0

        for byte in data {
            buffer = (buffer << 8) | UInt64(byte)
            bitsLeft += 8

            while bitsLeft >= 5 {
                bitsLeft -= 5
                let index = Int((buffer >> UInt64(bitsLeft)) & 0x1F)
                result.append(alphabet[index])
            }
        }

        if bitsLeft > 0 {
            let index = Int((buffer << UInt64(5 - bitsLeft)) & 0x1F)
            result.append(alphabet[index])
        }

        if padded {
            while result.count % 8 != 0 {
                result.append("=")
            }
        }

        return result
    }

    /// 生成指定字节长度的密码学随机 Base32 密钥（默认 20 字节 = 160 bit）
    static func randomSecret(byteCount: Int = 20) -> String {
        var bytes = [UInt8](repeating: 0, count: max(10, byteCount))
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return encode(Data(bytes))
    }
}
