import SwiftUI

/// 常见服务商配色与图标智能识别目录
struct BrandStyle: Identifiable, Equatable {
    let id: String
    let name: String
    let hexColor: String
    let symbolName: String
    let keywords: [String]
}

enum BrandCatalog {
    static let presets: [BrandStyle] = [
        BrandStyle(id: "github", name: "GitHub", hexColor: "#24292F", symbolName: "chevron.left.forwardslash.chevron.right", keywords: ["github"]),
        BrandStyle(id: "google", name: "Google", hexColor: "#4285F4", symbolName: "globe", keywords: ["google", "gmail", "youtube"]),
        BrandStyle(id: "apple", name: "Apple", hexColor: "#1D1D1F", symbolName: "apple.logo", keywords: ["apple", "icloud"]),
        BrandStyle(id: "microsoft", name: "Microsoft", hexColor: "#0078D4", symbolName: "square.grid.2x2.fill", keywords: ["microsoft", "azure", "outlook", "live", "xbox"]),
        BrandStyle(id: "aws", name: "AWS", hexColor: "#FF9900", symbolName: "cloud.fill", keywords: ["aws", "amazon"]),
        BrandStyle(id: "cloudflare", name: "Cloudflare", hexColor: "#F38020", symbolName: "shield.lefthalf.filled", keywords: ["cloudflare"]),
        BrandStyle(id: "discord", name: "Discord", hexColor: "#5865F2", symbolName: "message.fill", keywords: ["discord"]),
        BrandStyle(id: "steam", name: "Steam", hexColor: "#1B2838", symbolName: "gamecontroller.fill", keywords: ["steam", "valve"]),
        BrandStyle(id: "openai", name: "OpenAI", hexColor: "#10A37F", symbolName: "sparkles", keywords: ["openai", "chatgpt"]),
        BrandStyle(id: "anthropic", name: "Anthropic", hexColor: "#D97757", symbolName: "brain.head.profile", keywords: ["anthropic", "claude"]),
        BrandStyle(id: "binance", name: "Binance", hexColor: "#F0B90B", symbolName: "bitcoinsign.circle.fill", keywords: ["binance", "coinbase", "okx", "bybit", "kraken"]),
        BrandStyle(id: "gitlab", name: "GitLab", hexColor: "#FC6D26", symbolName: "terminal.fill", keywords: ["gitlab", "bitbucket"]),
        BrandStyle(id: "slack", name: "Slack", hexColor: "#4A154B", symbolName: "number", keywords: ["slack"]),
        BrandStyle(id: "notion", name: "Notion", hexColor: "#2F3437", symbolName: "doc.text.fill", keywords: ["notion"]),
        BrandStyle(id: "stripe", name: "Stripe", hexColor: "#635BFF", symbolName: "creditcard.fill", keywords: ["stripe", "paypal"]),
        BrandStyle(id: "twitter", name: "X / Twitter", hexColor: "#1DA1F2", symbolName: "at", keywords: ["twitter", "x.com"]),
        BrandStyle(id: "telegram", name: "Telegram", hexColor: "#26A5E4", symbolName: "paperplane.fill", keywords: ["telegram"]),
        BrandStyle(id: "vercel", name: "Vercel", hexColor: "#111827", symbolName: "triangle.fill", keywords: ["vercel", "netlify", "supabase"]),
        BrandStyle(id: "dropbox", name: "Dropbox", hexColor: "#0061FF", symbolName: "shippingbox.fill", keywords: ["dropbox", "1password", "bitwarden"]),
        BrandStyle(id: "alibaba", name: "Alibaba Cloud", hexColor: "#FF6A00", symbolName: "server.rack", keywords: ["aliyun", "alibaba", "阿里云", "腾讯云", "tencent"])
    ]

    static let selectableColors: [String] = [
        "#3B6FF6", "#5865F2", "#10A37F", "#F38020",
        "#E11D48", "#8B5CF6", "#0EA5E9", "#F59E0B",
        "#14B8A6", "#6366F1", "#EC4899", "#334155"
    ]

    static let selectableSymbols: [String] = [
        "key.fill", "lock.shield.fill", "globe", "cloud.fill",
        "chevron.left.forwardslash.chevron.right", "terminal.fill",
        "creditcard.fill", "bitcoinsign.circle.fill", "gamecontroller.fill",
        "message.fill", "envelope.fill", "building.2.fill",
        "person.crop.circle.fill", "server.rack", "sparkles", "paperplane.fill"
    ]

    static var defaultFolders: [String] {
        L10n.isEnglish
            ? ["Personal", "Work", "Dev", "Finance", "Social", "Cloud"]
            : ["个人", "工作", "开发", "金融", "社交", "云服务"]
    }

    /// 根据服务商名称自动匹配推荐配色与图标
    static func match(for issuer: String, accountName: String = "") -> (hex: String, symbol: String) {
        let query = "\(issuer) \(accountName)".lowercased()
        if let hit = presets.first(where: { style in
            style.keywords.contains(where: { query.contains($0) })
        }) {
            return (hit.hexColor, hit.symbolName)
        }

        // 基于名称哈希稳定选取美观色彩
        let hash = abs(issuer.lowercased().hashValue)
        let color = selectableColors[hash % selectableColors.count]
        return (color, "key.fill")
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch cleaned.count {
        case 3:
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6:
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8:
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 59, 111, 246)
        }

        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: Double(a) / 255
        )
    }
}
