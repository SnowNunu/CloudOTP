import SwiftUI
import SwiftData
import PhotosUI

/// 主页：动态验证码实时看板（自适应 iPhone 卡片流与 iPad 双列网格）
struct AccountListView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @EnvironmentObject private var vaultManager: VaultKeyManager
    @EnvironmentObject private var syncManager: CloudSyncManager
    @EnvironmentObject private var backupService: CloudBackupService
    @EnvironmentObject private var lockManager: AppLockManager

    @Query(sort: \OTPAccount.createdAt)
    private var rawAccounts: [OTPAccount]

    private var accounts: [OTPAccount] {
        rawAccounts
            .filter { !$0.isTrashed }
            .sorted { lhs, rhs in
                if lhs.isFavorite != rhs.isFavorite {
                    return lhs.isFavorite && !rhs.isFavorite
                }
                if lhs.sortOrder != rhs.sortOrder {
                    return lhs.sortOrder < rhs.sortOrder
                }
                return lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle) == .orderedAscending
            }
    }

    private enum CategoryFilter: Hashable {
        case all
        case favorites
        case folder(String)

        var displayLabel: String {
            switch self {
            case .all: return L10n.text("全部", "All")
            case .favorites: return L10n.text("收藏", "Favorites")
            case .folder(let name): return name
            }
        }
    }

    @State private var searchText: String = ""
    @State private var selectedFilter: CategoryFilter = .all
    @State private var copiedAccountID: UUID?
    @State private var toastMessage: String?

    @State private var showScannerSheet = false
    @State private var showCreateSheet = false
    @State private var editingAccount: OTPAccount?
    @State private var qrSharePayload: OTPAccountPayload?
    @State private var accountPendingDeletion: OTPAccount?
    @State private var showPhotoPicker = false
    @State private var selectedPhotoItem: PhotosPickerItem?

    private var allFolders: [CategoryFilter] {
        let distinct = Set(accounts.map(\.folder).filter { !$0.isEmpty }).sorted()
        return [.all, .favorites] + distinct.map { CategoryFilter.folder($0) }
    }

    private var filteredAccounts: [OTPAccount] {
        accounts.filter { account in
            let matchesFolder: Bool = {
                switch selectedFilter {
                case .all: return true
                case .favorites: return account.isFavorite
                case .folder(let folderName): return account.folder == folderName
                }
            }()

            guard matchesFolder else { return false }

            let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !query.isEmpty else { return true }

            return account.issuer.lowercased().contains(query) ||
                account.accountName.lowercased().contains(query) ||
                account.folder.lowercased().contains(query) ||
                account.notes.lowercased().contains(query)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                Group {
                    if accounts.isEmpty {
                        emptyStateView
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                syncStatusHeaderPill

                                if allFolders.count > 2 || accounts.contains(where: \.isFavorite) {
                                    folderFilterChips
                                }

                                if filteredAccounts.isEmpty {
                                    ContentUnavailableView.search(text: searchText)
                                        .padding(.top, 40)
                                } else {
                                    cardsGrid
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, 8)
                            .padding(.bottom, 90)
                        }
                    }
                }
                .background(Color(.systemGroupedBackground))

                if let toastMessage {
                    ToastBannerView(message: toastMessage, symbol: "checkmark.shield.fill")
                        .padding(.bottom, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .navigationTitle("验证码")
            .searchable(text: $searchText, prompt: "搜索服务商、账号或分组")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if lockManager.isBiometricLockEnabled {
                        Button {
                            lockManager.lockNow()
                        } label: {
                            Image(systemName: "lock.fill")
                        }
                        .accessibilityLabel("立即锁定应用")
                    }
                }

                ToolbarItem(placement: .primaryAction) {
                    addAccountMenu
                }
            }
            .sheet(isPresented: $showScannerSheet) {
                CameraQRScannerSheet { payloads in
                    importPayloads(payloads)
                }
            }
            .sheet(isPresented: $showCreateSheet) {
                AccountEditorView {
                    triggerAutoBackupAfterChange()
                }
            }
            .sheet(item: $editingAccount) { target in
                AccountEditorView(editingAccount: target) {
                    triggerAutoBackupAfterChange()
                }
            }
            .sheet(
                isPresented: Binding(
                    get: { qrSharePayload != nil },
                    set: { if !$0 { qrSharePayload = nil } }
                )
            ) {
                if let qrSharePayload {
                    AccountQRShareSheet(singlePayload: qrSharePayload)
                }
            }
            .confirmationDialog(
                "确认删除该 2FA 账号？",
                isPresented: Binding(
                    get: { accountPendingDeletion != nil },
                    set: { if !$0 { accountPendingDeletion = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("彻底删除账号", role: .destructive) {
                    if let target = accountPendingDeletion {
                        deleteAccount(target)
                    }
                    accountPendingDeletion = nil
                }
                Button("取消", role: .cancel) {
                    accountPendingDeletion = nil
                }
            } message: {
                if let target = accountPendingDeletion {
                    Text("删除“\(target.displayTitle)”后将同步从 iCloud 移除。建议确保已在对应网站关闭 2FA 或创建过加密备份。")
                }
            }
            .photosPicker(
                isPresented: $showPhotoPicker,
                selection: $selectedPhotoItem,
                matching: .images
            )
            .onChange(of: selectedPhotoItem) { _, newItem in
                guard let newItem else { return }
                Task { await importFromPhoto(newItem) }
            }
            .onAppear {
                vaultManager.detectRemoteEncryptedAccountsIfNeeded(accounts)
                syncManager.deduplicateSyncedAccountsIfNeeded(in: modelContext)
            }
        }
    }

    // MARK: - Subviews

    private var syncStatusHeaderPill: some View {
        HStack(spacing: 8) {
            Image(systemName: syncManager.syncState.symbolName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(
                    syncManager.syncState.isError
                        ? .red
                        : (syncManager.syncState.isCloudActive ? .green : .secondary)
                )

            Text(syncManager.syncState.title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            if vaultManager.isMasterPasswordEnabled {
                Label("端到端加密", systemImage: "key.icloud.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.accentColor.opacity(0.12)))
            }

            Text("共 \(accounts.count) 项")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var folderFilterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(allFolders, id: \.self) { tag in
                    let isSelected = (selectedFilter == tag)
                    Button {
                        withAnimation(.snappy(duration: 0.2)) {
                            selectedFilter = tag
                        }
                    } label: {
                        HStack(spacing: 4) {
                            if tag == .favorites {
                                Image(systemName: "star.fill")
                                    .font(.caption2)
                            }
                            Text(tag.displayLabel)
                                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isSelected ? Color.accentColor : Color(.secondarySystemGroupedBackground))
                        )
                        .foregroundStyle(isSelected ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var cardsGrid: some View {
        if horizontalSizeClass == .regular {
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)],
                spacing: 12
            ) {
                accountCards
            }
        } else {
            LazyVStack(spacing: 12) {
                accountCards
            }
        }
    }

    @ViewBuilder
    private var accountCards: some View {
        ForEach(filteredAccounts) { account in
            OTPAccountCardView(
                account: account,
                decryptedSecret: vaultManager.decryptSecret(for: account),
                hideCodeByDefault: lockManager.hideCodesByDefault,
                isCopiedRecently: copiedAccountID == account.accountID,
                onCopy: { code in
                    copyCode(code, for: account)
                },
                onIncrementHOTP: {
                    incrementHOTPCounter(for: account)
                },
                onEdit: {
                    editingAccount = account
                },
                onToggleFavorite: {
                    toggleFavorite(account)
                },
                onShowQR: {
                    if let payload = vaultManager.makePayload(from: account) {
                        qrSharePayload = payload
                    }
                },
                onDelete: {
                    accountPendingDeletion = account
                }
            )
        }
    }

    private var addAccountMenu: some View {
        Menu {
            Button {
                showScannerSheet = true
            } label: {
                Label("扫描二维码 / Google 转移码", systemImage: "qrcode.viewfinder")
            }

            Button {
                showPhotoPicker = true
            } label: {
                Label("从相册图片识别二维码", systemImage: "photo.on.rectangle")
            }

            Button {
                showCreateSheet = true
            } label: {
                Label("手动输入密钥添加", systemImage: "keyboard")
            }

            Button {
                pasteFromClipboard()
            } label: {
                Label("从剪贴板导入 otpauth 链接", systemImage: "doc.on.clipboard")
            }

            if accounts.isEmpty {
                Divider()
                Button {
                    insertSampleAccounts()
                } label: {
                    Label("添加演示账号快速体验", systemImage: "sparkles")
                }
            }
        } label: {
            Image(systemName: "plus.circle.fill")
                .font(.title3)
        }
        .accessibilityLabel("添加账号")
    }

    private var emptyStateView: some View {
        ScrollView {
            VStack(spacing: 22) {
                Spacer(minLength: 44)

                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.12))
                        .frame(width: 96, height: 96)
                    Image(systemName: "lock.icloud.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(Color.accentColor)
                }

                VStack(spacing: 8) {
                    Text("欢迎使用 CloudOTP")
                        .font(.title2.weight(.bold))

                    Text("支持 CloudKit 多端自动同步、iCloud 云盘 AES-256-GCM 加密备份，兼容 Google Authenticator 与 2FAS 导入。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }

                VStack(spacing: 12) {
                    Button {
                        showScannerSheet = true
                    } label: {
                        Label("扫描二维码添加", systemImage: "qrcode.viewfinder")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        showCreateSheet = true
                    } label: {
                        Label("手动输入密钥", systemImage: "key.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                    }
                    .buttonStyle(.bordered)

                    Button {
                        insertSampleAccounts()
                    } label: {
                        Label("一键添加演示账号体验", systemImage: "sparkles")
                            .font(.subheadline.weight(.medium))
                    }
                    .padding(.top, 6)
                }
                .padding(.horizontal, 36)
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Actions

    private func copyCode(_ code: String, for account: OTPAccount) {
        ClipboardHelper.copyOTPCode(code)
        withAnimation(.snappy) {
            copiedAccountID = account.accountID
            toastMessage = L10n.text(
                "已复制 \(account.displayTitle) 验证码 \(OTPGenerator.formatCode(code))（30 秒后自动清除）",
                "Copied \(account.displayTitle) code \(OTPGenerator.formatCode(code)) (auto-clears in 30s)"
            )
        }

        let targetID = account.accountID
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if copiedAccountID == targetID {
                withAnimation {
                    copiedAccountID = nil
                    toastMessage = nil
                }
            }
        }
    }

    private func incrementHOTPCounter(for account: OTPAccount) {
        account.counter += 1
        account.updatedAt = Date()
        try? modelContext.save()
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
        triggerAutoBackupAfterChange()
    }

    private func toggleFavorite(_ account: OTPAccount) {
        account.isFavorite.toggle()
        account.updatedAt = Date()
        try? modelContext.save()
    }

    private func deleteAccount(_ account: OTPAccount) {
        modelContext.delete(account)
        try? modelContext.save()
        triggerAutoBackupAfterChange()
    }

    private func pasteFromClipboard() {
        guard let clip = UIPasteboard.general.string, !clip.isEmpty else {
            showToast(L10n.text("剪贴板为空，请先复制 otpauth:// 链接", "Clipboard is empty. Copy an otpauth:// link first."))
            return
        }
        do {
            let payloads = try OTPURIParser.parseAny(clip)
            importPayloads(payloads)
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func importFromPhoto(_ item: PhotosPickerItem) async {
        defer { selectedPhotoItem = nil }
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else {
            showToast(L10n.text("无法读取图片", "Unable to read image"))
            return
        }

        let codes = QRCodeUtility.detectQRCodes(in: image)
        var imported: [OTPAccountPayload] = []
        for raw in codes {
            if let parsed = try? OTPURIParser.parseAny(raw) {
                imported.append(contentsOf: parsed)
            }
        }

        if imported.isEmpty {
            showToast(L10n.text("未在所选图片中识别到有效的 2FA 二维码", "No valid 2FA QR code found in the selected photo"))
        } else {
            importPayloads(imported)
        }
    }

    func importPayloads(_ payloads: [OTPAccountPayload]) {
        let existingKeys = Set(
            accounts.compactMap { vaultManager.makePayload(from: $0)?.deduplicationKey }
        )

        var addedCount = 0
        var skippedCount = 0

        for payload in payloads {
            if existingKeys.contains(payload.deduplicationKey) {
                skippedCount += 1
                continue
            }
            if let account = try? vaultManager.makeAccount(from: payload) {
                modelContext.insert(account)
                addedCount += 1
            }
        }

        try? modelContext.save()
        if addedCount > 0 {
            triggerAutoBackupAfterChange()
        }

        if skippedCount > 0 {
            showToast(L10n.text(
                "已导入 \(addedCount) 个账号（跳过 \(skippedCount) 个重复项）",
                "Imported \(addedCount) account(s) (\(skippedCount) duplicate(s) skipped)"
            ))
        } else {
            showToast(L10n.text(
                "成功导入 \(addedCount) 个 2FA 账号",
                "Successfully imported \(addedCount) 2FA account(s)"
            ))
        }
    }

    private func insertSampleAccounts() {
        let samples: [OTPAccountPayload] = [
            OTPAccountPayload(
                issuer: "GitHub",
                accountName: "dev@icloud.com",
                secret: "JBSWY3DPEHPK3PXP",
                folder: L10n.text("开发", "Dev"),
                isFavorite: true
            ),
            OTPAccountPayload(
                issuer: "Google",
                accountName: "personal@gmail.com",
                secret: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ",
                folder: L10n.text("个人", "Personal")
            ),
            OTPAccountPayload(
                issuer: "Cloudflare",
                accountName: "ops@company.io",
                secret: "MZXW6YTBOI======",
                algorithm: .sha256,
                folder: L10n.text("工作", "Work")
            ),
            OTPAccountPayload(
                issuer: "AWS",
                accountName: "root-prod-account",
                secret: "ORSXG5A=",
                digits: 6,
                period: 30,
                folder: L10n.text("云服务", "Cloud")
            )
        ]
        importPayloads(samples)
    }

    private func triggerAutoBackupAfterChange() {
        let payloads = accounts.compactMap { vaultManager.makePayload(from: $0) }
        backupService.performAutoBackupIfEnabled(accounts: payloads)
    }

    private func showToast(_ text: String) {
        withAnimation(.snappy) {
            toastMessage = text
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            if toastMessage == text {
                withAnimation {
                    toastMessage = nil
                }
            }
        }
    }
}
