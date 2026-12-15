import Foundation
import LocalAuthentication
import SwiftUI

/// 自动锁定超时时间选项
enum AutoLockTimeout: Int, CaseIterable, Identifiable {
    case immediately = 0
    case fifteenSeconds = 15
    case oneMinute = 60
    case fiveMinutes = 300

    var id: Int { rawValue }

    var displayName: String {
        switch self {
        case .immediately: return L10n.text("切至后台立即锁定", "Immediately")
        case .fifteenSeconds: return L10n.text("离开 15 秒后", "After 15 Seconds")
        case .oneMinute: return L10n.text("离开 1 分钟后", "After 1 Minute")
        case .fiveMinutes: return L10n.text("离开 5 分钟后", "After 5 Minutes")
        }
    }
}

/// Face ID / Touch ID / 设备密码应用锁与后台防窥保护管理器
@MainActor
final class AppLockManager: ObservableObject {
    static let shared = AppLockManager()

    @Published var isBiometricLockEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isBiometricLockEnabled, forKey: Keys.biometricLockEnabled)
            if !isBiometricLockEnabled {
                isLocked = false
            }
        }
    }

    @Published var autoLockTimeout: AutoLockTimeout {
        didSet {
            UserDefaults.standard.set(autoLockTimeout.rawValue, forKey: Keys.autoLockTimeout)
        }
    }

    @Published var hideCodesByDefault: Bool {
        didSet {
            UserDefaults.standard.set(hideCodesByDefault, forKey: Keys.hideCodesByDefault)
        }
    }

    @Published var privacyBlurInAppSwitcher: Bool {
        didSet {
            UserDefaults.standard.set(privacyBlurInAppSwitcher, forKey: Keys.privacyBlurInSwitcher)
        }
    }

    @Published private(set) var isLocked: Bool = false
    @Published private(set) var isAuthenticating: Bool = false
    @Published private(set) var lastAuthError: String?

    private enum Keys {
        static let biometricLockEnabled = "cloudotp.security.biometric_enabled_v1"
        static let autoLockTimeout = "cloudotp.security.autolock_timeout_v1"
        static let hideCodesByDefault = "cloudotp.security.hide_codes_v1"
        static let privacyBlurInSwitcher = "cloudotp.security.privacy_blur_v1"
    }

    private var backgroundEnteredAt: Date?

    private init() {
        let enabled = UserDefaults.standard.bool(forKey: Keys.biometricLockEnabled)
        let rawTimeout = UserDefaults.standard.integer(forKey: Keys.autoLockTimeout)
        self.isBiometricLockEnabled = enabled
        self.autoLockTimeout = AutoLockTimeout(rawValue: rawTimeout) ?? .fifteenSeconds
        self.hideCodesByDefault = UserDefaults.standard.bool(forKey: Keys.hideCodesByDefault)
        self.privacyBlurInAppSwitcher = UserDefaults.standard.object(forKey: Keys.privacyBlurInSwitcher) as? Bool ?? true
        self.isLocked = enabled
    }

    /// 当前设备支持的生物识别类型名称与图标
    var biometryInfo: (name: String, symbol: String) {
        let context = LAContext()
        var error: NSError?
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)

        switch context.biometryType {
        case .faceID:
            return (L10n.text("面容 ID", "Face ID"), "faceid")
        case .touchID:
            return (L10n.text("触控 ID", "Touch ID"), "touchid")
        case .opticID:
            return ("Optic ID", "opticid")
        default:
            return (L10n.text("设备密码", "Passcode"), "lock.fill")
        }
    }

    /// 切换启用生物识别前先验证一次身份
    func toggleBiometricLock(enable: Bool) async -> Bool {
        if !enable {
            let verified = await authenticate(
                reason: L10n.text("验证身份以关闭应用锁", "Authenticate to disable App Lock")
            )
            if verified {
                isBiometricLockEnabled = false
            }
            return verified
        } else {
            let verified = await authenticate(
                reason: L10n.text("验证身份以开启 \(biometryInfo.name) 应用锁", "Authenticate to enable \(biometryInfo.name) App Lock")
            )
            if verified {
                isBiometricLockEnabled = true
                isLocked = false
            }
            return verified
        }
    }

    /// 执行生物识别或系统密码解锁
    @discardableResult
    func authenticate(reason: String? = nil) async -> Bool {
        let authReason = reason ?? L10n.text("解锁 CloudOTP 查看动态验证码", "Unlock CloudOTP to view verification codes")
        guard !isAuthenticating else { return false }
        isAuthenticating = true
        lastAuthError = nil
        defer { isAuthenticating = false }

        let context = LAContext()
        context.localizedFallbackTitle = L10n.text("使用设备密码", "Use Passcode")

        var authError: NSError?
        // 优先支持生物识别 + 系统密码回退，确保模拟器或未录入面容时也可验证测试
        let policy: LAPolicy = context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError)
            ? .deviceOwnerAuthentication
            : .deviceOwnerAuthenticationWithBiometrics

        guard context.canEvaluatePolicy(policy, error: &authError) else {
            // 在未设置密码的 iOS 模拟器上允许测试解锁并提示
            #if targetEnvironment(simulator)
            isLocked = false
            return true
            #else
            lastAuthError = authError?.localizedDescription ?? L10n.text("当前设备未设置面容 ID 或锁屏密码", "Biometrics or device passcode is not configured on this device")
            return false
            #endif
        }

        do {
            let success = try await context.evaluatePolicy(policy, localizedReason: authReason)
            if success {
                isLocked = false
                lastAuthError = nil
            }
            return success
        } catch {
            lastAuthError = L10n.text("验证未通过，请重试", "Authentication failed. Please try again.")
            return false
        }
    }

    /// 立即手动上锁
    func lockNow() {
        guard isBiometricLockEnabled else { return }
        isLocked = true
    }

    /// 处理 ScenePhase 生命周期切换
    func handleScenePhaseChange(_ phase: ScenePhase) {
        switch phase {
        case .background:
            backgroundEnteredAt = Date()
            if isBiometricLockEnabled && autoLockTimeout == .immediately {
                isLocked = true
            }
        case .active:
            if isBiometricLockEnabled, let enteredAt = backgroundEnteredAt {
                let elapsed = Date().timeIntervalSince(enteredAt)
                if elapsed >= Double(autoLockTimeout.rawValue) {
                    isLocked = true
                }
            }
            backgroundEnteredAt = nil
        case .inactive:
            break
        @unknown default:
            break
        }
    }
}
