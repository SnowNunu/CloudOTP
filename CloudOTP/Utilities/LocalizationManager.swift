import Foundation
import SwiftUI

/// 应用语言选项（支持跟随系统或应用内实时切换中英文）
enum AppLanguage: String, CaseIterable, Identifiable {
    case system = "system"
    case zhHans = "zh-Hans"
    case english = "en"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system:
            return L10n.isEnglish ? "Follow System" : "跟随系统"
        case .zhHans:
            return "简体中文"
        case .english:
            return "English"
        }
    }
}

/// 全局多语言状态管理器
final class LocalizationManager: ObservableObject {
    static let shared = LocalizationManager()

    static let storageKey = "cloudotp.preferences.app_language_v1"

    @Published var selectedLanguage: AppLanguage {
        didSet {
            UserDefaults.standard.set(selectedLanguage.rawValue, forKey: Self.storageKey)
        }
    }

    private init() {
        let raw = UserDefaults.standard.string(forKey: Self.storageKey) ?? AppLanguage.system.rawValue
        self.selectedLanguage = AppLanguage(rawValue: raw) ?? .system
    }

    /// 解析当前生效的语言代码（`"en"` 或 `"zh-Hans"`）
    static var effectiveLanguageCode: String {
        let raw = UserDefaults.standard.string(forKey: storageKey) ?? AppLanguage.system.rawValue
        let choice = AppLanguage(rawValue: raw) ?? .system
        switch choice {
        case .english:
            return "en"
        case .zhHans:
            return "zh-Hans"
        case .system:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
            return preferred.hasPrefix("zh") ? "zh-Hans" : "en"
        }
    }

    /// 当前 SwiftUI 环境 Locale
    var activeLocale: Locale {
        Locale(identifier: Self.effectiveLanguageCode)
    }
}

/// 轻量级非视图层中英双语本地化工具
enum L10n {
    static var isEnglish: Bool {
        LocalizationManager.effectiveLanguageCode == "en"
    }

    /// 根据当前生效语言返回中英文文本（适用于 Error、动态 Toast、Model 计算属性等非 SwiftUI 字面量场景）
    static func text(_ zh: String, _ en: String) -> String {
        isEnglish ? en : zh
    }
}
