import Foundation

/// `otpauth://` 与 Google Authenticator `otpauth-migration://` 编解码器
enum OTPURIParser {
    enum ParseError: LocalizedError, Equatable {
        case invalidURI
        case unsupportedScheme(String)
        case missingSecret
        case invalidSecret
        case malformedMigrationPayload

        var errorDescription: String? {
            switch self {
            case .invalidURI:
                return L10n.text("无效的二维码或 otpauth 链接", "Invalid QR code or otpauth URI")
            case .unsupportedScheme(let scheme):
                return L10n.text(
                    "不支持的协议头：“\(scheme)”（仅支持 otpauth:// 与 otpauth-migration://）",
                    "Unsupported URI scheme \"\(scheme)\" (only otpauth:// and otpauth-migration:// are supported)"
                )
            case .missingSecret:
                return L10n.text("链接中缺少 secret 密钥参数", "Missing 'secret' parameter in URI")
            case .invalidSecret:
                return L10n.text("链接中的 Base32 密钥格式无效", "Invalid Base32 secret format in URI")
            case .malformedMigrationPayload:
                return L10n.text("Google Authenticator 迁移数据包解析失败", "Failed to decode Google Authenticator migration payload")
            }
        }
    }

    /// 解析单条或批量 URI（自动识别 `otpauth://`、`otpauth-migration://` 或多行文本）
    static func parseAny(_ rawText: String) throws -> [OTPAccountPayload] {
        let lines = rawText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }

        guard !lines.isEmpty else {
            throw ParseError.invalidURI
        }

        var results: [OTPAccountPayload] = []
        for line in lines {
            if line.lowercased().hasPrefix("otpauth-migration://") {
                let migrated = try parseGoogleMigrationURI(line)
                results.append(contentsOf: migrated)
            } else if line.lowercased().hasPrefix("otpauth://") {
                results.append(try parseStandardURI(line))
            } else if lines.count == 1, Base32.isValid(line), line.count >= 16 {
                // 兼容直接粘贴纯 Base32 密钥的快捷场景
                results.append(
                    OTPAccountPayload(
                        issuer: L10n.text("快速导入账号", "Imported Account"),
                        accountName: "",
                        secret: line
                    )
                )
            }
        }

        guard !results.isEmpty else {
            throw ParseError.invalidURI
        }

        return results
    }

    // MARK: - Standard otpauth:// URI

    /// 解析标准 `otpauth://totp/Issuer:Account?secret=...`
    static func parseStandardURI(_ uriString: String) throws -> OTPAccountPayload {
        let trimmed = uriString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased() else {
            throw ParseError.invalidURI
        }

        guard scheme == "otpauth" else {
            throw ParseError.unsupportedScheme(scheme)
        }

        let hostType = (components.host ?? "totp").lowercased()
        let otpType: OTPType = (hostType == "hotp") ? .hotp : .totp

        let queryItems = components.queryItems ?? []
        var params: [String: String] = [:]
        for item in queryItems {
            if let value = item.value {
                params[item.name.lowercased()] = value
            }
        }

        guard let rawSecret = params["secret"], !rawSecret.isEmpty else {
            throw ParseError.missingSecret
        }
        guard Base32.isValid(rawSecret) else {
            throw ParseError.invalidSecret
        }

        // 解析路径 Label: `/Issuer:Account` 或 `/Account`
        var rawLabel = components.percentEncodedPath
        if rawLabel.hasPrefix("/") {
            rawLabel.removeFirst()
        }
        let decodedLabel = rawLabel.removingPercentEncoding ?? rawLabel

        var labelIssuer = ""
        var accountName = decodedLabel

        if let colonRange = decodedLabel.range(of: ":") {
            labelIssuer = String(decodedLabel[..<colonRange.lowerBound]).trimmingCharacters(in: .whitespaces)
            accountName = String(decodedLabel[colonRange.upperBound...]).trimmingCharacters(in: .whitespaces)
        }

        let issuerParam = params["issuer"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let finalIssuer = !issuerParam.isEmpty ? issuerParam : labelIssuer

        let algorithm = OTPAlgorithm(caseInsensitive: params["algorithm"] ?? "SHA1")
        let digits = Int(params["digits"] ?? "6") ?? 6
        let period = Int(params["period"] ?? "30") ?? 30
        let counter = Int64(params["counter"] ?? "0") ?? 0
        let folder = params["group"] ?? params["folder"] ?? ""

        return OTPAccountPayload(
            issuer: finalIssuer,
            accountName: accountName,
            secret: rawSecret,
            otpType: otpType,
            algorithm: algorithm,
            digits: min(max(digits, 6), 8),
            period: max(period, 5),
            counter: max(counter, 0),
            folder: folder
        )
    }

    /// 将 `OTPAccountPayload` 编码为标准 `otpauth://` URI
    static func buildStandardURI(from payload: OTPAccountPayload) -> String {
        var components = URLComponents()
        components.scheme = "otpauth"
        components.host = payload.otpType.rawValue

        let label: String
        if !payload.issuer.isEmpty && !payload.accountName.isEmpty {
            label = "\(payload.issuer):\(payload.accountName)"
        } else if !payload.issuer.isEmpty {
            label = payload.issuer
        } else {
            label = payload.accountName.isEmpty ? "Account" : payload.accountName
        }

        var allowedPath = CharacterSet.urlPathAllowed
        allowedPath.remove(charactersIn: "/?&=")
        let encodedLabel = label.addingPercentEncoding(withAllowedCharacters: allowedPath) ?? label
        components.percentEncodedPath = "/\(encodedLabel)"

        var items: [URLQueryItem] = [
            URLQueryItem(name: "secret", value: Base32.sanitize(payload.secret))
        ]
        if !payload.issuer.isEmpty {
            items.append(URLQueryItem(name: "issuer", value: payload.issuer))
        }
        items.append(URLQueryItem(name: "algorithm", value: payload.algorithm.rawValue))
        items.append(URLQueryItem(name: "digits", value: String(payload.digits)))

        switch payload.otpType {
        case .totp:
            items.append(URLQueryItem(name: "period", value: String(payload.period)))
        case .hotp:
            items.append(URLQueryItem(name: "counter", value: String(payload.counter)))
        }

        components.queryItems = items
        return components.string ?? "otpauth://totp/\(encodedLabel)?secret=\(Base32.sanitize(payload.secret))"
    }

    // MARK: - Google Authenticator Migration (Protobuf Wire Format)

    /// 解析 `otpauth-migration://offline?data=<base64-protobuf>`
    static func parseGoogleMigrationURI(_ uriString: String) throws -> [OTPAccountPayload] {
        guard let components = URLComponents(string: uriString.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme?.lowercased() == "otpauth-migration",
              let rawDataParam = components.queryItems?.first(where: { $0.name == "data" })?.value else {
            throw ParseError.malformedMigrationPayload
        }

        // URL query 中 `+` 可能被解码为空格，需还原并补齐 Base64 padding
        var normalizedBase64 = rawDataParam
            .replacingOccurrences(of: " ", with: "+")
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")

        let remainder = normalizedBase64.count % 4
        if remainder > 0 {
            normalizedBase64.append(String(repeating: "=", count: 4 - remainder))
        }

        guard let protobufData = Data(base64Encoded: normalizedBase64), !protobufData.isEmpty else {
            throw ParseError.malformedMigrationPayload
        }

        return try decodeMigrationPayload(protobufData)
    }

    /// 将多条账号编码为 Google Authenticator 兼容的 `otpauth-migration://offline?data=...` URI
    static func buildGoogleMigrationURI(from payloads: [OTPAccountPayload]) throws -> String {
        var root = Data()
        for item in payloads {
            guard let secretBytes = try? Base32.decode(item.secret) else { continue }
            var entry = Data()

            // field 1: secret (bytes, wire type 2 -> tag 0x0A)
            ProtobufCodec.appendLengthDelimited(fieldNumber: 1, data: secretBytes, to: &entry)

            // field 2: name (string, wire type 2 -> tag 0x12)
            let nameLabel = !item.issuer.isEmpty && !item.accountName.isEmpty
                ? "\(item.issuer):\(item.accountName)"
                : (!item.accountName.isEmpty ? item.accountName : item.issuer)
            ProtobufCodec.appendLengthDelimited(fieldNumber: 2, data: Data(nameLabel.utf8), to: &entry)

            // field 3: issuer (string, wire type 2 -> tag 0x1A)
            if !item.issuer.isEmpty {
                ProtobufCodec.appendLengthDelimited(fieldNumber: 3, data: Data(item.issuer.utf8), to: &entry)
            }

            // field 4: algorithm (1=SHA1, 2=SHA256, 3=SHA512)
            let algoEnum: UInt64 = {
                switch item.algorithm {
                case .sha1: return 1
                case .sha256: return 2
                case .sha512: return 3
                }
            }()
            ProtobufCodec.appendVarintField(fieldNumber: 4, value: algoEnum, to: &entry)

            // field 5: digits (1=SIX, 2=EIGHT)
            let digitEnum: UInt64 = (item.digits == 8) ? 2 : 1
            ProtobufCodec.appendVarintField(fieldNumber: 5, value: digitEnum, to: &entry)

            // field 6: type (1=HOTP, 2=TOTP)
            let typeEnum: UInt64 = (item.otpType == .hotp) ? 1 : 2
            ProtobufCodec.appendVarintField(fieldNumber: 6, value: typeEnum, to: &entry)

            // field 7: counter (int64)
            if item.otpType == .hotp {
                ProtobufCodec.appendVarintField(fieldNumber: 7, value: UInt64(max(0, item.counter)), to: &entry)
            }

            // MigrationPayload field 1: OtpParameters
            ProtobufCodec.appendLengthDelimited(fieldNumber: 1, data: entry, to: &root)
        }

        // version = 1, batch_size = 1, batch_index = 0, batch_id = random
        ProtobufCodec.appendVarintField(fieldNumber: 2, value: 1, to: &root)
        ProtobufCodec.appendVarintField(fieldNumber: 3, value: 1, to: &root)
        ProtobufCodec.appendVarintField(fieldNumber: 4, value: 0, to: &root)
        ProtobufCodec.appendVarintField(fieldNumber: 5, value: UInt64(Int.random(in: 1000...999999)), to: &root)

        let base64 = root.base64EncodedString()
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+/=&")
        let encodedData = base64.addingPercentEncoding(withAllowedCharacters: allowed) ?? base64
        return "otpauth-migration://offline?data=\(encodedData)"
    }

    // MARK: - Protobuf Decoder Internals

    private static func decodeMigrationPayload(_ data: Data) throws -> [OTPAccountPayload] {
        var reader = ProtobufReader(data: data)
        var accounts: [OTPAccountPayload] = []

        while !reader.isAtEnd {
            let (fieldNumber, wireType) = try reader.readTag()
            if fieldNumber == 1 && wireType == 2 {
                let subData = try reader.readLengthDelimited()
                if let parsed = try decodeSingleOtpParameters(subData) {
                    accounts.append(parsed)
                }
            } else {
                try reader.skipField(wireType: wireType)
            }
        }

        guard !accounts.isEmpty else {
            throw ParseError.malformedMigrationPayload
        }
        return accounts
    }

    private static func decodeSingleOtpParameters(_ data: Data) throws -> OTPAccountPayload? {
        var reader = ProtobufReader(data: data)
        var secretBytes = Data()
        var rawName = ""
        var rawIssuer = ""
        var algoEnum: UInt64 = 1
        var digitEnum: UInt64 = 1
        var typeEnum: UInt64 = 2
        var counter: UInt64 = 0

        while !reader.isAtEnd {
            let (field, wireType) = try reader.readTag()
            switch (field, wireType) {
            case (1, 2):
                secretBytes = try reader.readLengthDelimited()
            case (2, 2):
                let strData = try reader.readLengthDelimited()
                rawName = String(data: strData, encoding: .utf8) ?? ""
            case (3, 2):
                let strData = try reader.readLengthDelimited()
                rawIssuer = String(data: strData, encoding: .utf8) ?? ""
            case (4, 0):
                algoEnum = try reader.readVarint()
            case (5, 0):
                digitEnum = try reader.readVarint()
            case (6, 0):
                typeEnum = try reader.readVarint()
            case (7, 0):
                counter = try reader.readVarint()
            default:
                try reader.skipField(wireType: wireType)
            }
        }

        guard !secretBytes.isEmpty else { return nil }
        let base32Secret = Base32.encode(secretBytes)

        var accountName = rawName
        var labelIssuer = ""
        if let colon = rawName.range(of: ":") {
            labelIssuer = String(rawName[..<colon.lowerBound]).trimmingCharacters(in: .whitespaces)
            accountName = String(rawName[colon.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        let finalIssuer = !rawIssuer.isEmpty ? rawIssuer : labelIssuer

        let algorithm: OTPAlgorithm = {
            switch algoEnum {
            case 2: return .sha256
            case 3: return .sha512
            default: return .sha1
            }
        }()

        let digits: Int = {
            switch digitEnum {
            case 2, 8: return 8
            case 7: return 7
            default: return 6
            }
        }()

        let otpType: OTPType = (typeEnum == 1) ? .hotp : .totp

        return OTPAccountPayload(
            issuer: finalIssuer,
            accountName: accountName,
            secret: base32Secret,
            otpType: otpType,
            algorithm: algorithm,
            digits: digits,
            period: 30,
            counter: Int64(bitPattern: counter) < 0 ? 0 : Int64(counter)
        )
    }
}

// MARK: - Lightweight Pure-Swift Protobuf Wire Reader & Writer

private struct ProtobufReader {
    let bytes: [UInt8]
    var offset: Int = 0

    init(data: Data) {
        self.bytes = Array(data)
    }

    var isAtEnd: Bool {
        offset >= bytes.count
    }

    mutating func readTag() throws -> (fieldNumber: Int, wireType: Int) {
        let raw = try readVarint()
        let wireType = Int(raw & 0x07)
        let fieldNumber = Int(raw >> 3)
        guard fieldNumber > 0 else {
            throw OTPURIParser.ParseError.malformedMigrationPayload
        }
        return (fieldNumber, wireType)
    }

    mutating func readVarint() throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while offset < bytes.count && shift < 64 {
            let byte = bytes[offset]
            offset += 1
            result |= UInt64(byte & 0x7F) << shift
            if (byte & 0x80) == 0 {
                return result
            }
            shift += 7
        }
        throw OTPURIParser.ParseError.malformedMigrationPayload
    }

    mutating func readLengthDelimited() throws -> Data {
        let length = Int(try readVarint())
        guard length >= 0, offset + length <= bytes.count else {
            throw OTPURIParser.ParseError.malformedMigrationPayload
        }
        let slice = Data(bytes[offset..<(offset + length)])
        offset += length
        return slice
    }

    mutating func skipField(wireType: Int) throws {
        switch wireType {
        case 0:
            _ = try readVarint()
        case 1:
            guard offset + 8 <= bytes.count else {
                throw OTPURIParser.ParseError.malformedMigrationPayload
            }
            offset += 8
        case 2:
            _ = try readLengthDelimited()
        case 5:
            guard offset + 4 <= bytes.count else {
                throw OTPURIParser.ParseError.malformedMigrationPayload
            }
            offset += 4
        default:
            throw OTPURIParser.ParseError.malformedMigrationPayload
        }
    }
}

private enum ProtobufCodec {
    static func appendVarint(_ value: UInt64, to data: inout Data) {
        var remaining = value
        while remaining >= 0x80 {
            data.append(UInt8((remaining & 0x7F) | 0x80))
            remaining >>= 7
        }
        data.append(UInt8(remaining))
    }

    static func appendVarintField(fieldNumber: Int, value: UInt64, to data: inout Data) {
        let tag = UInt64((fieldNumber << 3) | 0)
        appendVarint(tag, to: &data)
        appendVarint(value, to: &data)
    }

    static func appendLengthDelimited(fieldNumber: Int, data payload: Data, to output: inout Data) {
        let tag = UInt64((fieldNumber << 3) | 2)
        appendVarint(tag, to: &output)
        appendVarint(UInt64(payload.count), to: &output)
        output.append(payload)
    }
}
