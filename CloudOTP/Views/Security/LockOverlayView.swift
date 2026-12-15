import SwiftUI

/// 应用锁屏遮罩层（整合 Face ID / Touch ID 解锁、主密码 E2EE 解锁及后台多任务防窥模糊）
struct LockOverlayView: View {
    @EnvironmentObject private var lockManager: AppLockManager
    @EnvironmentObject private var vaultManager: VaultKeyManager

    @State private var masterPasswordInput = ""
    @State private var masterUnlockError = false

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()

            VStack(spacing: 24) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.14))
                        .frame(width: 88, height: 88)
                    Image(systemName: lockManager.isLocked ? lockManager.biometryInfo.symbol : "key.icloud.fill")
                        .font(.system(size: 38, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }

                if lockManager.isLocked {
                    biometricUnlockCard
                } else if vaultManager.isMasterPasswordEnabled && !vaultManager.isVaultUnlocked {
                    masterPasswordUnlockCard
                }
            }
            .padding(28)
            .frame(maxWidth: 400)
        }
    }

    private var biometricUnlockCard: some View {
        VStack(spacing: 16) {
            Text("CloudOTP 已锁定")
                .font(.title2.weight(.bold))

            Text("请验证身份以查看动态双因素验证码")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            if let err = lockManager.lastAuthError {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Button {
                Task { await lockManager.authenticate() }
            } label: {
                Label("使用\(lockManager.biometryInfo.name)解锁", systemImage: lockManager.biometryInfo.symbol)
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
            }
            .buttonStyle(.borderedProminent)
            .disabled(lockManager.isAuthenticating)
            .padding(.top, 6)
        }
        .task {
            // 首次展现锁屏时自动唤起 Face ID / Touch ID
            await lockManager.authenticate()
        }
    }

    private var masterPasswordUnlockCard: some View {
        VStack(spacing: 16) {
            Text("解锁端到端加密保险箱")
                .font(.title3.weight(.bold))

            Text("你的 2FA 密钥受零知识主密码保护，请输入主密码以解密")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            SecureField("输入主密码", text: $masterPasswordInput)
                .textFieldStyle(.roundedBorder)
                .submitLabel(.go)
                .onSubmit {
                    attemptMasterUnlock()
                }

            if masterUnlockError {
                Text("主密码不正确，请重试")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Button {
                attemptMasterUnlock()
            } label: {
                Label("解密并解锁", systemImage: "lock.open.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .disabled(masterPasswordInput.isEmpty)
        }
    }

    private func attemptMasterUnlock() {
        if vaultManager.unlock(with: masterPasswordInput) {
            masterPasswordInput = ""
            masterUnlockError = false
        } else {
            masterUnlockError = true
            let generator = UINotificationFeedbackGenerator()
            generator.notificationOccurred(.error)
        }
    }
}

/// 后台切换多任务卡片时的隐私保护遮罩
struct AppSwitcherPrivacyShield: View {
    var body: some View {
        ZStack {
            Rectangle()
                .fill(.regularMaterial)
                .ignoresSafeArea()

            VStack(spacing: 14) {
                Image(systemName: "lock.icloud.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(Color.accentColor)
                Text("CloudOTP")
                    .font(.title3.weight(.bold))
                Text("安全防窥保护中")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
