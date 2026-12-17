import SwiftUI

/// 常见服务商配色与离线品牌图标目录
struct BrandStyle: Identifiable, Equatable {
    let id: String
    let name: String
    let hexColor: String
    let symbolName: String
    let assetName: String?
    let keywords: [String]
}

enum BrandCatalog {
    /// 前 12 项用于新增账号页的快捷填充芯片；其余按匹配精度排列
    static let presets: [BrandStyle] = [
        // 热门快捷入口（前 12）
        BrandStyle(id: "github", name: "GitHub", hexColor: "#24292F", symbolName: "chevron.left.forwardslash.chevron.right", assetName: "brand_github", keywords: ["github"]),
        BrandStyle(id: "google", name: "Google", hexColor: "#4285F4", symbolName: "globe", assetName: "brand_google", keywords: ["google", "谷歌"]),
        BrandStyle(id: "apple", name: "Apple", hexColor: "#1D1D1F", symbolName: "apple.logo", assetName: "brand_apple", keywords: ["apple", "苹果"]),
        BrandStyle(id: "microsoft", name: "Microsoft", hexColor: "#0078D4", symbolName: "square.grid.2x2.fill", assetName: "brand_microsoft", keywords: ["microsoft", "微软", "outlook", "hotmail", "live.com", "xbox", "office", "entra"]),
        BrandStyle(id: "aws", name: "AWS", hexColor: "#FF9900", symbolName: "cloud.fill", assetName: "brand_amazonaws", keywords: ["aws", "amazon", "亚马逊"]),
        BrandStyle(id: "cloudflare", name: "Cloudflare", hexColor: "#F38020", symbolName: "shield.lefthalf.filled", assetName: "brand_cloudflare", keywords: ["cloudflare"]),
        BrandStyle(id: "openai", name: "OpenAI", hexColor: "#10A37F", symbolName: "sparkles", assetName: "brand_openai", keywords: ["openai", "chatgpt"]),
        BrandStyle(id: "claude", name: "Claude", hexColor: "#D97757", symbolName: "brain.head.profile", assetName: "brand_claude", keywords: ["claude"]),
        BrandStyle(id: "discord", name: "Discord", hexColor: "#5865F2", symbolName: "message.fill", assetName: "brand_discord", keywords: ["discord"]),
        BrandStyle(id: "steam", name: "Steam", hexColor: "#1B2838", symbolName: "gamecontroller.fill", assetName: "brand_steam", keywords: ["steam", "valve"]),
        BrandStyle(id: "telegram", name: "Telegram", hexColor: "#26A5E4", symbolName: "paperplane.fill", assetName: "brand_telegram", keywords: ["telegram"]),
        BrandStyle(id: "alibabacloud", name: "阿里云", hexColor: "#FF6A00", symbolName: "server.rack", assetName: "brand_alibabacloud", keywords: ["aliyun", "alibabacloud", "alibaba", "阿里云", "阿里"]),

        // 细分大厂子服务（匹配时会优先于通用主品牌）
        BrandStyle(id: "gmail", name: "Gmail", hexColor: "#EA4335", symbolName: "envelope.fill", assetName: "brand_gmail", keywords: ["gmail"]),
        BrandStyle(id: "youtube", name: "YouTube", hexColor: "#FF0000", symbolName: "play.rectangle.fill", assetName: "brand_youtube", keywords: ["youtube"]),
        BrandStyle(id: "icloud", name: "iCloud", hexColor: "#3693F3", symbolName: "icloud.fill", assetName: "brand_icloud", keywords: ["icloud"]),
        BrandStyle(id: "azure", name: "Azure", hexColor: "#0078D4", symbolName: "cloud.fill", assetName: "brand_microsoftazure", keywords: ["azure"]),
        BrandStyle(id: "anthropic", name: "Anthropic", hexColor: "#191919", symbolName: "brain.head.profile", assetName: "brand_anthropic", keywords: ["anthropic"]),
        BrandStyle(id: "huggingface", name: "Hugging Face", hexColor: "#FFD21E", symbolName: "sparkles", assetName: "brand_huggingface", keywords: ["huggingface", "hugging face"]),

        // 开发与云服务
        BrandStyle(id: "gitlab", name: "GitLab", hexColor: "#FC6D26", symbolName: "terminal.fill", assetName: "brand_gitlab", keywords: ["gitlab"]),
        BrandStyle(id: "bitbucket", name: "Bitbucket", hexColor: "#0052CC", symbolName: "terminal.fill", assetName: "brand_bitbucket", keywords: ["bitbucket"]),
        BrandStyle(id: "vercel", name: "Vercel", hexColor: "#111827", symbolName: "triangle.fill", assetName: "brand_vercel", keywords: ["vercel"]),
        BrandStyle(id: "netlify", name: "Netlify", hexColor: "#00C7B7", symbolName: "globe", assetName: "brand_netlify", keywords: ["netlify"]),
        BrandStyle(id: "supabase", name: "Supabase", hexColor: "#3FCF8E", symbolName: "cylinder.fill", assetName: "brand_supabase", keywords: ["supabase"]),
        BrandStyle(id: "firebase", name: "Firebase", hexColor: "#DD2C00", symbolName: "flame.fill", assetName: "brand_firebase", keywords: ["firebase"]),
        BrandStyle(id: "digitalocean", name: "DigitalOcean", hexColor: "#0080FF", symbolName: "cloud.fill", assetName: "brand_digitalocean", keywords: ["digitalocean"]),
        BrandStyle(id: "heroku", name: "Heroku", hexColor: "#430098", symbolName: "server.rack", assetName: "brand_heroku", keywords: ["heroku"]),
        BrandStyle(id: "docker", name: "Docker", hexColor: "#2496ED", symbolName: "shippingbox.fill", assetName: "brand_docker", keywords: ["docker"]),
        BrandStyle(id: "npm", name: "npm", hexColor: "#CB3837", symbolName: "shippingbox.fill", assetName: "brand_npm", keywords: ["npmjs", "npm"]),
        BrandStyle(id: "pypi", name: "PyPI", hexColor: "#3775A9", symbolName: "shippingbox.fill", assetName: "brand_pypi", keywords: ["pypi"]),
        BrandStyle(id: "homebrew", name: "Homebrew", hexColor: "#FBB040", symbolName: "terminal.fill", assetName: "brand_homebrew", keywords: ["homebrew"]),
        BrandStyle(id: "figma", name: "Figma", hexColor: "#F24E1E", symbolName: "paintbrush.fill", assetName: "brand_figma", keywords: ["figma"]),
        BrandStyle(id: "linear", name: "Linear", hexColor: "#5E6AD2", symbolName: "checklist", assetName: "brand_linear", keywords: ["linear"]),
        BrandStyle(id: "jira", name: "Jira", hexColor: "#0052CC", symbolName: "checklist", assetName: "brand_jira", keywords: ["jira"]),
        BrandStyle(id: "atlassian", name: "Atlassian", hexColor: "#0052CC", symbolName: "building.2.fill", assetName: "brand_atlassian", keywords: ["atlassian", "confluence", "trello"]),
        BrandStyle(id: "sentry", name: "Sentry", hexColor: "#362D59", symbolName: "exclamationmark.shield.fill", assetName: "brand_sentry", keywords: ["sentry"]),
        BrandStyle(id: "tailscale", name: "Tailscale", hexColor: "#242424", symbolName: "network", assetName: "brand_tailscale", keywords: ["tailscale"]),
        BrandStyle(id: "synology", name: "Synology", hexColor: "#B5B5B6", symbolName: "server.rack", assetName: "brand_synology", keywords: ["synology", "群晖"]),
        BrandStyle(id: "vultr", name: "Vultr", hexColor: "#007BFC", symbolName: "server.rack", assetName: "brand_vultr", keywords: ["vultr"]),
        BrandStyle(id: "hetzner", name: "Hetzner", hexColor: "#D50C2D", symbolName: "server.rack", assetName: "brand_hetzner", keywords: ["hetzner"]),
        BrandStyle(id: "oracle", name: "Oracle", hexColor: "#F80000", symbolName: "server.rack", assetName: "brand_oracle", keywords: ["oracle", "甲骨文"]),
        BrandStyle(id: "namecheap", name: "Namecheap", hexColor: "#DE3723", symbolName: "globe", assetName: "brand_namecheap", keywords: ["namecheap"]),
        BrandStyle(id: "godaddy", name: "GoDaddy", hexColor: "#1BDBDB", symbolName: "globe", assetName: "brand_godaddy", keywords: ["godaddy"]),
        BrandStyle(id: "wordpress", name: "WordPress", hexColor: "#21759B", symbolName: "globe", assetName: "brand_wordpress", keywords: ["wordpress"]),
        BrandStyle(id: "shopify", name: "Shopify", hexColor: "#7AB55C", symbolName: "bag.fill", assetName: "brand_shopify", keywords: ["shopify"]),

        // 密码管理、效率与协作
        BrandStyle(id: "1password", name: "1Password", hexColor: "#0094F5", symbolName: "lock.shield.fill", assetName: "brand_1password", keywords: ["1password"]),
        BrandStyle(id: "bitwarden", name: "Bitwarden", hexColor: "#175DDC", symbolName: "lock.shield.fill", assetName: "brand_bitwarden", keywords: ["bitwarden", "vaultwarden"]),
        BrandStyle(id: "proton", name: "Proton", hexColor: "#6D4AFF", symbolName: "envelope.fill", assetName: "brand_proton", keywords: ["proton", "protonmail"]),
        BrandStyle(id: "dropbox", name: "Dropbox", hexColor: "#0061FF", symbolName: "shippingbox.fill", assetName: "brand_dropbox", keywords: ["dropbox"]),
        BrandStyle(id: "notion", name: "Notion", hexColor: "#2F3437", symbolName: "doc.text.fill", assetName: "brand_notion", keywords: ["notion"]),
        BrandStyle(id: "slack", name: "Slack", hexColor: "#4A154B", symbolName: "number", assetName: "brand_slack", keywords: ["slack"]),
        BrandStyle(id: "zoom", name: "Zoom", hexColor: "#0B5CFF", symbolName: "video.fill", assetName: "brand_zoom", keywords: ["zoom"]),

        // 社交、内容与游戏
        BrandStyle(id: "x", name: "X / Twitter", hexColor: "#000000", symbolName: "at", assetName: "brand_x", keywords: ["twitter", "x.com"]),
        BrandStyle(id: "whatsapp", name: "WhatsApp", hexColor: "#25D366", symbolName: "message.fill", assetName: "brand_whatsapp", keywords: ["whatsapp"]),
        BrandStyle(id: "signal", name: "Signal", hexColor: "#3A76F0", symbolName: "message.fill", assetName: "brand_signal", keywords: ["signal"]),
        BrandStyle(id: "reddit", name: "Reddit", hexColor: "#FF4500", symbolName: "bubble.left.fill", assetName: "brand_reddit", keywords: ["reddit"]),
        BrandStyle(id: "instagram", name: "Instagram", hexColor: "#E4405F", symbolName: "camera.fill", assetName: "brand_instagram", keywords: ["instagram"]),
        BrandStyle(id: "facebook", name: "Facebook", hexColor: "#0866FF", symbolName: "person.2.fill", assetName: "brand_facebook", keywords: ["facebook", "meta"]),
        BrandStyle(id: "tiktok", name: "TikTok", hexColor: "#000000", symbolName: "music.note", assetName: "brand_tiktok", keywords: ["tiktok", "抖音"]),
        BrandStyle(id: "linkedin", name: "LinkedIn", hexColor: "#0A66C2", symbolName: "briefcase.fill", assetName: "brand_linkedin", keywords: ["linkedin", "领英"]),
        BrandStyle(id: "twitch", name: "Twitch", hexColor: "#9146FF", symbolName: "play.tv.fill", assetName: "brand_twitch", keywords: ["twitch"]),
        BrandStyle(id: "spotify", name: "Spotify", hexColor: "#1DB954", symbolName: "music.note", assetName: "brand_spotify", keywords: ["spotify"]),
        BrandStyle(id: "epicgames", name: "Epic Games", hexColor: "#313131", symbolName: "gamecontroller.fill", assetName: "brand_epicgames", keywords: ["epic games", "epicgames"]),
        BrandStyle(id: "playstation", name: "PlayStation", hexColor: "#003791", symbolName: "gamecontroller.fill", assetName: "brand_playstation", keywords: ["playstation", "psn", "sony"]),
        BrandStyle(id: "nintendo", name: "Nintendo", hexColor: "#E60012", symbolName: "gamecontroller.fill", assetName: "brand_nintendo", keywords: ["nintendo", "任天堂"]),

        // 金融与加密资产
        BrandStyle(id: "binance", name: "Binance", hexColor: "#F0B90B", symbolName: "bitcoinsign.circle.fill", assetName: "brand_binance", keywords: ["binance", "币安"]),
        BrandStyle(id: "okx", name: "OKX", hexColor: "#111111", symbolName: "bitcoinsign.circle.fill", assetName: "brand_okx", keywords: ["okx", "欧易"]),
        BrandStyle(id: "coinbase", name: "Coinbase", hexColor: "#0052FF", symbolName: "bitcoinsign.circle.fill", assetName: "brand_coinbase", keywords: ["coinbase"]),
        BrandStyle(id: "stripe", name: "Stripe", hexColor: "#635BFF", symbolName: "creditcard.fill", assetName: "brand_stripe", keywords: ["stripe"]),
        BrandStyle(id: "paypal", name: "PayPal", hexColor: "#003087", symbolName: "creditcard.fill", assetName: "brand_paypal", keywords: ["paypal"]),
        BrandStyle(id: "wise", name: "Wise", hexColor: "#163300", symbolName: "creditcard.fill", assetName: "brand_wise", keywords: ["wise", "transferwise"]),

        // 常见国内服务
        BrandStyle(id: "alipay", name: "支付宝", hexColor: "#1677FF", symbolName: "creditcard.fill", assetName: "brand_alipay", keywords: ["alipay", "支付宝"]),
        BrandStyle(id: "taobao", name: "淘宝", hexColor: "#FF5000", symbolName: "bag.fill", assetName: "brand_taobao", keywords: ["taobao", "淘宝", "tmall", "天猫"]),
        BrandStyle(id: "wechat", name: "微信", hexColor: "#07C160", symbolName: "message.fill", assetName: "brand_wechat", keywords: ["wechat", "weixin", "微信"]),
        BrandStyle(id: "tencentqq", name: "QQ / 腾讯", hexColor: "#12B7F5", symbolName: "message.fill", assetName: "brand_tencentqq", keywords: ["qq.com", "tencent", "腾讯", "腾讯云"]),
        BrandStyle(id: "bilibili", name: "哔哩哔哩", hexColor: "#00A1D6", symbolName: "play.tv.fill", assetName: "brand_bilibili", keywords: ["bilibili", "哔哩哔哩", "b站"]),
        BrandStyle(id: "xiaomi", name: "小米", hexColor: "#FF6900", symbolName: "iphone", assetName: "brand_xiaomi", keywords: ["xiaomi", "小米", "mi.com"]),
        BrandStyle(id: "huawei", name: "华为", hexColor: "#CF0A2C", symbolName: "cloud.fill", assetName: "brand_huawei", keywords: ["huawei", "华为", "华为云"]),
        BrandStyle(id: "baidu", name: "百度", hexColor: "#2932E1", symbolName: "magnifyingglass", assetName: "brand_baidu", keywords: ["baidu", "百度"]),
        BrandStyle(id: "bytedance", name: "字节跳动", hexColor: "#3C8CFF", symbolName: "building.2.fill", assetName: "brand_bytedance", keywords: ["bytedance", "字节", "火山引擎", "volcengine", "飞书", "feishu"]),
        BrandStyle(id: "netease", name: "网易", hexColor: "#D43C33", symbolName: "envelope.fill", assetName: "brand_neteasecloudmusic", keywords: ["netease", "网易", "163.com", "126.com"])
    ]

    /// 按关键词长度降序索引，避免短关键词（如 `google` / `alibaba`）抢先命中更具体的子服务（如 `gmail` / `alipay`）
    private static let matchIndex: [(keyword: String, style: BrandStyle)] = {
        presets
            .flatMap { style in style.keywords.map { ($0.lowercased(), style) } }
            .sorted { $0.keyword.count > $1.keyword.count }
    }()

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

    /// 根据服务商与账号名匹配离线品牌样式（优先匹配 `issuer`，避免邮箱后缀如 `@gmail.com` 误覆盖实际服务商）
    static func brandStyle(for issuer: String, accountName: String = "") -> BrandStyle? {
        let trimmedIssuer = issuer.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !trimmedIssuer.isEmpty {
            if trimmedIssuer == "x" {
                return presets.first { $0.id == "x" }
            }
            if trimmedIssuer == "qq" {
                return presets.first { $0.id == "tencentqq" }
            }
            if let hit = matchIndex.first(where: { trimmedIssuer.contains($0.keyword) }) {
                return hit.style
            }
        }

        let trimmedAccount = accountName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !trimmedAccount.isEmpty {
            if let hit = matchIndex.first(where: { trimmedAccount.contains($0.keyword) }) {
                return hit.style
            }
        }

        return nil
    }

    /// 返回推荐配色、回退 SF Symbol 与离线品牌矢量图标名
    static func resolve(for issuer: String, accountName: String = "") -> (hex: String, symbol: String, assetName: String?) {
        if let style = brandStyle(for: issuer, accountName: accountName) {
            return (style.hexColor, style.symbolName, style.assetName)
        }

        let hash = abs(issuer.lowercased().hashValue)
        let color = selectableColors[hash % selectableColors.count]
        return (color, "key.fill", nil)
    }

    /// 根据服务商名称自动匹配推荐配色与图标
    static func match(for issuer: String, accountName: String = "") -> (hex: String, symbol: String) {
        let resolved = resolve(for: issuer, accountName: accountName)
        return (resolved.hex, resolved.symbol)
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
