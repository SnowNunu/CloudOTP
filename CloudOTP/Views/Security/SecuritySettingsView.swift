import SwiftUI
import SwiftData

/// 安全设置中心：Face ID / Touch ID 应用锁、防窥遮罩与主密码端到端加密 (E2EE)
struct SecuritySettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var lockManager: AppLockManager
    @EnvironmentObject private var vaultManager: VaultKeyManager
    @EnvironmentObject private var localizationManager: LocalizationManager

    @Query
    private var rawAccounts: [OTPAccount]

    private var accounts: [OTPAccount] {
        rawAccounts.filter { !$0.isTrashed }
    }

    @State private var showEnableMasterSheet = false
    @State private var showChangeMasterSheet = false
    @State private var showDisableMasterAlert = false

    @State private var currentMasterPassword = ""
    @State private var newMasterPassword = ""
    @State private var confirmMasterPassword = ""

    @State private var alertMessage: String?
    @State private var successBanner: String?

    var body: some View {
        NavigationStack {
            List {
                if let successBanner {
                    Section {
                        Label(successBanner, systemImage: "checkmark.shield.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.green)
                    }
                }

                languagePreferencesSection
                biometricAppLockSection
                privacyProtectionSection
                masterPasswordE2EESection
                aboutSection
            }
            .navigationTitle("安全与设置")
            .sheet(isPresented: $showEnableMasterSheet) {
                enableMasterPasswordSheet
            }
            .sheet(isPresented: $showChangeMasterSheet) {
                changeMasterPasswordSheet
            }
            .alert("关闭主密码端到端加密", isPresented: $showDisableMasterAlert) {
                SecureField("输入当前主密码确认", text: $currentMasterPassword)
                Button("验证并关闭", role: .destructive) {
                    disableMasterPassword()
                }
                Button("取消", role: .cancel) {
                    currentMasterPassword = ""
                }
            } message: {
                Text("关闭后，所有账号密钥将切换回系统 Keychain 对称密钥加密存储。")
            }
            .alert("安全提示", isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )) {
                Button("确定", role: .cancel) { alertMessage = nil }
            } message: {
                Text(alertMessage ?? "")
            }
        }
    }

    // MARK: - Sections

    private var languagePreferencesSection: some View {
        Section {
            Picker(selection: $localizationManager.selectedLanguage) {
                ForEach(AppLanguage.allCases) { lang in
                    Text(lang.displayName).tag(lang)
                }
            } label: {
                Label("界面语言", systemImage: "globe")
            }
        } header: {
            Text("语言偏好")
        }
    }

    private var biometricAppLockSection: some View {
        Section {
            Toggle(
                isOn: Binding(
                    get: { lockManager.isBiometricLockEnabled },
                    set: { newValue in
                        Task {
                            _ = await lockManager.toggleBiometricLock(enable: newValue)
                        }
                    }
                )
            ) {
                Label("启用\(lockManager.biometryInfo.name)应用锁", systemImage: lockManager.biometryInfo.symbol)
            }

            if lockManager.isBiometricLockEnabled {
                Picker("自动锁定时间", selection: $lockManager.autoLockTimeout) {
                    ForEach(AutoLockTimeout.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }

                Button {
                    lockManager.lockNow()
                } label: {
                    Label("立即锁定 CloudOTP", systemImage: "lock.fill")
                }
            }
        } header: {
            Text("生物识别与设备锁")
        } footer: {
            Text("开启后，每次打开或从后台切回应用时需通过\(lockManager.biometryInfo.name)或系统锁屏密码验证。")
        }
    }

    private var privacyProtectionSection: some View {
        Section {
            Toggle(isOn: $lockManager.privacyBlurInAppSwitcher) {
                Label("后台多任务切换界面防窥模糊", systemImage: "rectangle.portrait.slash")
            }

            Toggle(isOn: $lockManager.hideCodesByDefault) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("默认隐藏动态验证码 (••• •••)")
                    Text("点击对应卡片后临时显示 8 秒，防止公共场所肩窥")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("防窥与剪贴板隐私")
        } footer: {
            Text("复制验证码时，系统剪贴板会自动附加 30 秒过期销毁策略，防止后台恶意应用读取历史剪贴板。")
        }
    }

    private var masterPasswordE2EESection: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: vaultManager.isMasterPasswordEnabled ? "lock.icloud.fill" : "key.icloud")
                    .font(.title2)
                    .foregroundStyle(vaultManager.isMasterPasswordEnabled ? .green : Color.accentColor)

                VStack(alignment: .leading, spacing: 3) {
                    Text(
                        vaultManager.isMasterPasswordEnabled
                            ? L10n.text("主密码零知识加密已开启", "Zero-Knowledge Master Password Enabled")
                            : L10n.text("主密码零知识加密未开启", "Zero-Knowledge Master Password Off")
                    )
                    .font(.subheadline.weight(.semibold))
                    Text(
                        vaultManager.isMasterPasswordEnabled
                            ? L10n.text(
                                "所有同步至 CloudKit 的密钥均由你的主密码 PBKDF2 独立加密",
                                "All secrets synced to CloudKit are encrypted solely with your PBKDF2 master key"
                            )
                            : L10n.text(
                                "开启后，即使 Apple iCloud 云端也无法获知你的 2FA 密钥种子",
                                "When enabled, not even Apple iCloud can read your 2FA secret seeds"
                            )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)

            if vaultManager.isMasterPasswordEnabled {
                Toggle("在本机 Keychain 缓存解锁密钥", isOn: $vaultManager.cacheMasterKeyInKeychain)

                Button {
                    currentMasterPassword = ""
                    newMasterPassword = ""
                    confirmMasterPassword = ""
                    showChangeMasterSheet = true
                } label: {
                    Label("修改主密码", systemImage: "key.horizontal")
                }

                Button {
                    vaultManager.lockVaultRequireMasterPassword()
                } label: {
                    Label("清除本机缓存并要求重新输入主密码", systemImage: "lock.rotation")
                }

                Button(role: .destructive) {
                    currentMasterPassword = ""
                    showDisableMasterAlert = true
                } label: {
                    Label("关闭主密码加密", systemImage: "lock.open")
                }
            } else {
                Button {
                    newMasterPassword = ""
                    confirmMasterPassword = ""
                    showEnableMasterSheet = true
                } label: {
                    Label("设置主密码开启零知识端到端加密", systemImage: "shield.lefthalf.filled.badge.checkmark")
                        .fontWeight(.medium)
                }
            }
        } header: {
            Text("端到端主密码保险箱 (E2EE)")
        } footer: {
            Text("重要提示：主密码不存储在任何服务器。如遗忘主密码且未在已解锁设备上备份，已加密的密钥将无法找回。")
        }
    }

    private var aboutSection: some View {
        Section("关于 CloudOTP") {
            LabeledContent("应用版本", value: "1.0.0 (Build 1)")
            LabeledContent("支持算法", value: "TOTP (RFC 6238) / HOTP (RFC 4226)")
            LabeledContent("加密标准", value: "AES-256-GCM + PBKDF2-SHA256")
            LabeledContent("云同步引擎", value: L10n.text("CloudKit + iCloud Drive 双引擎", "CloudKit + iCloud Drive Dual Engine"))
        }
    }

    // MARK: - Master Password Sheets

    private var enableMasterPasswordSheet: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("设置主密码（建议 8 位以上）", text: $newMasterPassword)
                    SecureField("再次确认主密码", text: $confirmMasterPassword)
                } header: {
                    Text("设置端到端加密主密码")
                } footer: {
                    Text("开启后将立即对现有的 \(accounts.count) 个账号执行原子重加密，并通过 CloudKit 同步密文。")
                }
            }
            .navigationTitle("开启主密码加密")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showEnableMasterSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("启用加密") {
                        enableMasterPassword()
                    }
                    .fontWeight(.semibold)
                    .disabled(newMasterPassword.count < 6 || newMasterPassword != confirmMasterPassword)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var changeMasterPasswordSheet: some View {
        NavigationStack {
            Form {
                Section("验证旧主密码") {
                    SecureField("当前主密码", text: $currentMasterPassword)
                }
                Section("设置新主密码") {
                    SecureField("新主密码（至少 6 位）", text: $newMasterPassword)
                    SecureField("确认新主密码", text: $confirmMasterPassword)
                }
            }
            .navigationTitle("修改主密码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showChangeMasterSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认修改") {
                        updateMasterPassword()
                    }
                    .fontWeight(.semibold)
                    .disabled(currentMasterPassword.isEmpty || newMasterPassword.count < 6 || newMasterPassword != confirmMasterPassword)
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: - Logic

    private func enableMasterPassword() {
        do {
            try vaultManager.enableMasterPassword(newMasterPassword, accounts: accounts)
            try modelContext.save()
            newMasterPassword = ""
            confirmMasterPassword = ""
            showEnableMasterSheet = false
            showSuccess(L10n.text("已开启主密码零知识端到端加密", "Zero-knowledge master password E2EE enabled"))
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    private func updateMasterPassword() {
        do {
            try vaultManager.changeMasterPassword(
                currentPassword: currentMasterPassword,
                newPassword: newMasterPassword,
                accounts: accounts
            )
            try modelContext.save()
            currentMasterPassword = ""
            newMasterPassword = ""
            confirmMasterPassword = ""
            showChangeMasterSheet = false
            showSuccess(L10n.text("主密码已更新并完成全量密钥重加密", "Master password updated and all secrets re-encrypted"))
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    private func disableMasterPassword() {
        do {
            try vaultManager.disableMasterPassword(
                currentPassword: currentMasterPassword,
                accounts: accounts
            )
            try modelContext.save()
            currentMasterPassword = ""
            showSuccess(L10n.text("已关闭主密码加密模式", "Master password encryption disabled"))
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    private func showSuccess(_ text: String) {
        withAnimation {
            successBanner = text
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if successBanner == text {
                withAnimation {
                    successBanner = nil
                }
            }
        }
    }
}
