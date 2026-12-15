import SwiftUI
import SwiftData

/// 根视图：整合底部标签导航、外部 URL Scheme / 备份文件唤起导入及全局安全锁屏
struct RootContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext

    @EnvironmentObject private var lockManager: AppLockManager
    @EnvironmentObject private var vaultManager: VaultKeyManager
    @EnvironmentObject private var backupService: CloudBackupService
    @EnvironmentObject private var localizationManager: LocalizationManager

    @Query
    private var rawAccounts: [OTPAccount]

    private var accounts: [OTPAccount] {
        rawAccounts.filter { !$0.isTrashed }
    }

    @State private var selectedTab: Int = 0
    @State private var pendingExternalEncryptedData: Data?
    @State private var pendingExternalFormatName = ""
    @State private var externalPasswordInput = ""
    @State private var externalImportAlertMessage: String?

    private var needsInteractiveUnlock: Bool {
        lockManager.isLocked || (vaultManager.isMasterPasswordEnabled && !vaultManager.isVaultUnlocked)
    }

    var body: some View {
        ZStack {
            TabView(selection: $selectedTab) {
                AccountListView()
                    .tabItem {
                        Label("验证码", systemImage: "key.radiowaves.forward.fill")
                    }
                    .tag(0)

                ICloudBackupCenterView()
                    .tabItem {
                        Label("iCloud 备份", systemImage: "icloud.fill")
                    }
                    .tag(1)

                SecuritySettingsView()
                    .tabItem {
                        Label("安全与设置", systemImage: "lock.shield.fill")
                    }
                    .tag(2)
            }

            if needsInteractiveUnlock {
                LockOverlayView()
                    .transition(.opacity)
                    .zIndex(10)
            } else if scenePhase != .active && lockManager.privacyBlurInAppSwitcher {
                AppSwitcherPrivacyShield()
                    .transition(.opacity)
                    .zIndex(9)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: needsInteractiveUnlock)
        .onChange(of: scenePhase) { _, newPhase in
            lockManager.handleScenePhaseChange(newPhase)
        }
        .onOpenURL { incomingURL in
            handleIncomingURL(incomingURL)
        }
        .alert("解密外部备份文件", isPresented: Binding(
            get: { pendingExternalEncryptedData != nil },
            set: { if !$0 { pendingExternalEncryptedData = nil } }
        )) {
            SecureField("输入 \(pendingExternalFormatName) 备份密码", text: $externalPasswordInput)
            Button("解密导入") {
                if let data = pendingExternalEncryptedData {
                    importExternalFileData(data, password: externalPasswordInput)
                }
                pendingExternalEncryptedData = nil
                externalPasswordInput = ""
            }
            Button("取消", role: .cancel) {
                pendingExternalEncryptedData = nil
                externalPasswordInput = ""
            }
        } message: {
            Text("请输入该备份文件的加密密码以导入账号。")
        }
        .alert("导入通知", isPresented: Binding(
            get: { externalImportAlertMessage != nil },
            set: { if !$0 { externalImportAlertMessage = nil } }
        )) {
            Button("确定", role: .cancel) { externalImportAlertMessage = nil }
        } message: {
            Text(externalImportAlertMessage ?? "")
        }
    }

    // MARK: - Deep Link & `.cloudotp` File Open Handling

    private func handleIncomingURL(_ url: URL) {
        let scheme = url.scheme?.lowercased() ?? ""

        // 1. 处理 otpauth:// 或 otpauth-migration:// 深度链接唤起
        if scheme == "otpauth" || scheme == "otpauth-migration" {
            do {
                let payloads = try OTPURIParser.parseAny(url.absoluteString)
                let added = mergePayloads(payloads)
                selectedTab = 0
                externalImportAlertMessage = L10n.text(
                    "通过链接成功导入 \(added) 个 2FA 账号",
                    "Successfully imported \(added) 2FA account(s) from link"
                )
            } catch {
                externalImportAlertMessage = error.localizedDescription
            }
            return
        }

        // 2. 处理从系统“文件”App 或 AirDrop 打开的 .cloudotp / .2fas 文件
        if url.isFileURL {
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
            guard let data = try? Data(contentsOf: url) else {
                externalImportAlertMessage = L10n.text("无法读取外部备份文件", "Unable to read external backup file")
                return
            }
            importExternalFileData(data, password: nil)
        }
    }

    private func importExternalFileData(_ data: Data, password: String?) {
        do {
            let result = try MultiFormatImporterExporter.importFromData(data, password: password)
            let added = mergePayloads(result.payloads)
            selectedTab = 0
            externalImportAlertMessage = L10n.text(
                "已从\(result.detectedFormatName)导入 \(added) 个账号",
                "Imported \(added) account(s) from \(result.detectedFormatName)"
            )
        } catch let MultiFormatImporterExporter.TransferError.passwordRequired(fmt) {
            pendingExternalFormatName = fmt
            pendingExternalEncryptedData = data
        } catch {
            externalImportAlertMessage = error.localizedDescription
        }
    }

    private func mergePayloads(_ payloads: [OTPAccountPayload]) -> Int {
        let existingKeys = Set(
            accounts.compactMap { vaultManager.makePayload(from: $0)?.deduplicationKey }
        )
        var added = 0
        for item in payloads where !existingKeys.contains(item.deduplicationKey) {
            if let account = try? vaultManager.makeAccount(from: item) {
                modelContext.insert(account)
                added += 1
            }
        }
        try? modelContext.save()
        if added > 0 {
            let allPayloads = accounts.compactMap { vaultManager.makePayload(from: $0) }
            backupService.performAutoBackupIfEnabled(accounts: allPayloads)
        }
        return added
    }
}
