import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// iCloud 同步状态、iCloud 云盘加密备份与多格式批量导入导出中心
struct ICloudBackupCenterView: View {
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var syncManager: CloudSyncManager
    @EnvironmentObject private var backupService: CloudBackupService
    @EnvironmentObject private var vaultManager: VaultKeyManager

    @Query(sort: \OTPAccount.issuer)
    private var rawAccounts: [OTPAccount]

    private var accounts: [OTPAccount] {
        rawAccounts.filter { !$0.isTrashed }
    }

    // 创建快照弹窗
    @State private var showCreateBackupAlert = false
    @State private var backupPassword = ""
    @State private var confirmBackupPassword = ""

    // 自动备份密码设置弹窗
    @State private var showAutoBackupSetupAlert = false
    @State private var autoBackupPasswordInput = ""

    // 恢复快照弹窗
    @State private var snapshotToRestore: BackupSnapshotItem?
    @State private var restorePassword = ""
    @State private var replaceExistingOnRestore = false

    // 文件导入与导出
    @State private var showFileImporter = false
    @State private var pendingEncryptedImportData: Data?
    @State private var pendingImportFormatLabel = ""
    @State private var importDecryptPassword = ""

    @State private var selectedExportFormat: TransferFormat = .cloudOTPEncrypted
    @State private var showExportPasswordSheet = false
    @State private var exportPassword = ""
    @State private var exportedDocument: ExportableDataDocument?
    @State private var exportedDefaultFileName = "CloudOTP-Export"
    @State private var exportedContentType: UTType = .cloudOTPBackup
    @State private var showFileExporter = false
    @State private var showGoogleMigrationQRSheet = false

    @State private var statusBannerMessage: String?
    @State private var errorAlertMessage: String?

    private var decryptedPayloads: [OTPAccountPayload] {
        accounts.compactMap { vaultManager.makePayload(from: $0) }
    }

    var body: some View {
        NavigationStack {
            List {
                if let statusBannerMessage {
                    Section {
                        Label(statusBannerMessage, systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.green)
                    }
                }

                cloudKitSyncSection
                iCloudDriveBackupSection
                snapshotsHistorySection
                multiFormatTransferSection
            }
            .navigationTitle("iCloud 同步与备份")
            .task {
                syncManager.refreshICloudEnvironmentStatus()
                await backupService.refreshSnapshots()
            }
            .refreshable {
                syncManager.refreshICloudEnvironmentStatus()
                await backupService.refreshSnapshots()
            }
            // 1. 创建新加密备份弹窗
            .alert("创建 AES-256-GCM 加密备份", isPresented: $showCreateBackupAlert) {
                SecureField("设置备份密码（至少 4 位）", text: $backupPassword)
                SecureField("再次确认备份密码", text: $confirmBackupPassword)
                Button("立即备份") {
                    Task { await performManualSnapshot() }
                }
                Button("取消", role: .cancel) {
                    backupPassword = ""
                    confirmBackupPassword = ""
                }
            } message: {
                Text("备份文件将使用 PBKDF2 (120,000 次迭代) + AES-256-GCM 加密，自动存入 iCloud 云盘与本机“文件”目录。请妥善记住该密码。")
            }
            // 2. 开启自动备份密码配置
            .alert("开启自动加密备份", isPresented: $showAutoBackupSetupAlert) {
                SecureField("设置自动备份加密密码", text: $autoBackupPasswordInput)
                Button("开启自动备份") {
                    let trimmed = autoBackupPasswordInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard trimmed.count >= 4 else {
                        errorAlertMessage = L10n.text("自动备份密码至少需要 4 个字符", "Auto-backup password must be at least 4 characters")
                        return
                    }
                    backupService.configureAutoBackup(password: trimmed)
                    autoBackupPasswordInput = ""
                    backupService.performAutoBackupIfEnabled(accounts: decryptedPayloads)
                    showBanner(L10n.text("已开启 iCloud 自动加密备份", "iCloud automatic encrypted backup enabled"))
                }
                Button("取消", role: .cancel) {
                    autoBackupPasswordInput = ""
                }
            } message: {
                Text("每次新增或修改 2FA 账号时，应用都会自动加密并轮转保留最近 10 份快照至 iCloud 云盘。")
            }
            // 3. 恢复历史快照弹窗
            .sheet(item: $snapshotToRestore) { snapshot in
                restoreSnapshotSheet(snapshot)
            }
            // 4. 导入受密码保护的外部文件弹窗
            .alert("输入备份解密密码", isPresented: Binding(
                get: { pendingEncryptedImportData != nil },
                set: { if !$0 { pendingEncryptedImportData = nil } }
            )) {
                SecureField("\(pendingImportFormatLabel) 备份密码", text: $importDecryptPassword)
                Button("解密并导入") {
                    if let data = pendingEncryptedImportData {
                        completeFileImport(data: data, password: importDecryptPassword)
                    }
                    pendingEncryptedImportData = nil
                    importDecryptPassword = ""
                }
                Button("取消", role: .cancel) {
                    pendingEncryptedImportData = nil
                    importDecryptPassword = ""
                }
            } message: {
                Text("检测到受密码保护的 \(pendingImportFormatLabel) 备份文件，请输入创建备份时设置的密码。")
            }
            // 5. 导出选项密码配置 Sheet
            .sheet(isPresented: $showExportPasswordSheet) {
                exportConfigurationSheet
            }
            // 6. Google Authenticator 转移二维码面板
            .sheet(isPresented: $showGoogleMigrationQRSheet) {
                AccountQRShareSheet(googleMigrationPayloads: decryptedPayloads)
            }
            // 7. 文件导入器 (.cloudotp, .2fas, .json, .txt)
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.cloudOTPBackup, .json, .plainText, .data],
                allowsMultipleSelection: false
            ) { result in
                handleImportedFileResult(result)
            }
            // 8. 文件导出器（可直接保存到 iCloud Drive 任意目录）
            .fileExporter(
                isPresented: $showFileExporter,
                document: exportedDocument,
                contentType: exportedContentType,
                defaultFilename: exportedDefaultFileName
            ) { result in
                switch result {
                case .success:
                    showBanner(L10n.text("文件已成功导出", "File exported successfully"))
                case .failure(let error):
                    errorAlertMessage = L10n.text("导出失败：\(error.localizedDescription)", "Export failed: \(error.localizedDescription)")
                }
            }
            .alert("操作提示", isPresented: Binding(
                get: { errorAlertMessage != nil },
                set: { if !$0 { errorAlertMessage = nil } }
            )) {
                Button("确定", role: .cancel) { errorAlertMessage = nil }
            } message: {
                Text(errorAlertMessage ?? "")
            }
        }
    }

    // MARK: - 1. CloudKit 实时同步卡片

    private var syncStatusTintColor: Color {
        switch syncManager.syncState {
        case .error:
            return .red
        case .synced:
            return .green
        case .activeIdle, .syncing:
            return .blue
        case .localOnly:
            return Color.accentColor
        }
    }

    private var cloudKitSyncSection: some View {
        Section {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(syncStatusTintColor.opacity(0.15))
                        .frame(width: 44, height: 44)
                    Image(systemName: syncManager.syncState.symbolName)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(syncStatusTintColor)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(syncManager.syncState.title)
                        .font(.headline)

                    switch syncManager.syncState {
                    case .error(let message):
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.red)
                    case .localOnly(let reason):
                        Text(reason)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    case .synced(let date):
                        Text(L10n.text(
                            "上次同步：\(date.formatted(date: .abbreviated, time: .standard))",
                            "Last synced: \(date.formatted(date: .abbreviated, time: .standard))"
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    case .activeIdle:
                        if let lastSync = syncManager.lastSyncDate {
                            Text(L10n.text(
                                "等待本轮云端拉取 · 上次成功：\(lastSync.formatted(date: .abbreviated, time: .standard))",
                                "Waiting for import · Last synced: \(lastSync.formatted(date: .abbreviated, time: .standard))"
                            ))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        } else {
                            Text(L10n.text(
                                "等待 CloudKit 完成首次云端拉取…",
                                "Waiting for initial CloudKit import…"
                            ))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    case .syncing:
                        Text(L10n.text(
                            "正在等待 CloudKit 返回结果…",
                            "Waiting for CloudKit response…"
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 4)

            LabeledContent("系统 iCloud 登录状态") {
                Label(
                    syncManager.isICloudAccountSignedIn
                        ? L10n.text("已登录", "Signed In")
                        : L10n.text("未登录", "Not Signed In"),
                    systemImage: syncManager.isICloudAccountSignedIn ? "checkmark.circle.fill" : "minus.circle"
                )
                .font(.subheadline)
                .foregroundStyle(syncManager.isICloudAccountSignedIn ? .green : .secondary)
            }

            LabeledContent("CloudKit 数据库通道") {
                Text(
                    syncManager.isUsingCloudKitContainer
                        ? L10n.text("私有库实时同步", "Private DB Live Sync")
                        : L10n.text("本地持久化库", "Local Persistent Store")
                )
                .font(.subheadline)
                .foregroundStyle(syncManager.isUsingCloudKitContainer ? .primary : .secondary)
            }

            if syncManager.isUsingCloudKitContainer {
                LabeledContent(L10n.text("CloudKit 容器", "CloudKit Container")) {
                    Text("\(CloudSyncManager.expectedCloudKitContainerID) (\(CloudSyncManager.buildCloudEnvironmentLabel))")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }

                LabeledContent(L10n.text("上次云端下载 (Import)", "Last Import")) {
                    Text(
                        syncManager.lastImportDate?.formatted(date: .abbreviated, time: .standard)
                            ?? L10n.text("尚未完成", "Not yet completed")
                    )
                    .font(.footnote)
                    .foregroundStyle(syncManager.lastImportDate != nil ? Color.secondary : Color.orange)
                }

                LabeledContent(L10n.text("上次云端上传 (Export)", "Last Export")) {
                    Text(
                        syncManager.lastExportDate?.formatted(date: .abbreviated, time: .standard)
                            ?? L10n.text("暂无记录", "None yet")
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
            }

            LabeledContent("密钥云端保护级别") {
                Text(
                    vaultManager.isMasterPasswordEnabled
                        ? L10n.text("主密码零知识 E2EE", "Zero-Knowledge E2EE")
                        : L10n.text("AES-256-GCM 加密", "AES-256-GCM Encrypted")
                )
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.accentColor)
            }

            Button {
                syncManager.triggerManualSync(context: modelContext)
                Task { await backupService.refreshSnapshots() }
            } label: {
                HStack {
                    Label("立即检查并同步 iCloud", systemImage: "arrow.triangle.2.circlepath")
                    Spacer()
                    if syncManager.isCheckingStatus {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
            }
            .disabled(syncManager.isCheckingStatus)
        } header: {
            Text("CloudKit 多端实时同步")
        } footer: {
            Text("在 Xcode Signing & Capabilities 中选择你的 Apple Developer Team 并勾选 iCloud (CloudKit + iCloud Documents) 后，所有 iPhone 与 iPad 将自动通过私有 CloudKit 数据库实时增量同步。")
        }
    }

    // MARK: - 2. iCloud Drive 加密备份区块

    private var iCloudDriveBackupSection: some View {
        Section {
            Button {
                guard !decryptedPayloads.isEmpty else {
                    errorAlertMessage = L10n.text(
                        "当前没有可备份的账号（或主密码保险箱尚未解锁）",
                        "No accounts available to back up (or the master password vault is locked)"
                    )
                    return
                }
                backupPassword = ""
                confirmBackupPassword = ""
                showCreateBackupAlert = true
            } label: {
                HStack {
                    Label("立即创建 iCloud 加密备份", systemImage: "icloud.and.arrow.up.fill")
                        .fontWeight(.medium)
                    Spacer()
                    if backupService.isPerformingBackup {
                        ProgressView()
                    }
                }
            }
            .disabled(backupService.isPerformingBackup)

            Toggle(
                isOn: Binding(
                    get: { backupService.autoBackupEnabled },
                    set: { newValue in
                        if newValue {
                            showAutoBackupSetupAlert = true
                        } else {
                            backupService.disableAutoBackup()
                        }
                    }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("账号变更时自动加密备份")
                    Text("自动保留最近 10 份快照至 iCloud 云盘与本机目录")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let lastBackup = backupService.lastBackupDate {
                LabeledContent("最近一次备份") {
                    Text(lastBackup.formatted(date: .abbreviated, time: .shortened))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("iCloud 云盘加密快照 (.cloudotp)")
        }
    }

    // MARK: - 3. 历史备份快照列表

    private var snapshotsHistorySection: some View {
        Section {
            if backupService.snapshots.isEmpty {
                Text("暂无备份快照，点击上方“立即创建 iCloud 加密备份”生成首份端到端加密快照。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                ForEach(backupService.snapshots) { item in
                    HStack(spacing: 12) {
                        Image(systemName: item.location == .iCloudDrive ? "icloud.fill" : "internaldrive.fill")
                            .font(.title3)
                            .foregroundStyle(item.location == .iCloudDrive ? Color.accentColor : .secondary)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(item.createdAt.formatted(date: .numeric, time: .standard))
                                    .font(.subheadline.weight(.medium))

                                Text(item.location.displayName)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(
                                        Capsule().fill(Color.accentColor.opacity(0.12))
                                    )
                                    .foregroundStyle(Color.accentColor)
                            }

                            HStack(spacing: 8) {
                                if let count = item.accountCount {
                                    Text("\(count) 个账号")
                                }
                                if let device = item.deviceName {
                                    Text("· \(device)")
                                }
                                if item.fileSize > 0 {
                                    Text("· \(ByteCountFormatter.string(fromByteCount: item.fileSize, countStyle: .file))")
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }

                        Spacer()

                        if item.isDownloaded {
                            ShareLink(item: item.fileURL) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.subheadline)
                            }
                            .buttonStyle(.borderless)
                        } else {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard item.isDownloaded else {
                            errorAlertMessage = BackupError.notDownloadedYet.localizedDescription
                            return
                        }
                        restorePassword = ""
                        replaceExistingOnRestore = false
                        snapshotToRestore = item
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            Task { await backupService.deleteSnapshot(item) }
                        } label: {
                            Label("删除", systemImage: "trash")
                        }

                        if item.isDownloaded {
                            Button {
                                restorePassword = ""
                                replaceExistingOnRestore = false
                                snapshotToRestore = item
                            } label: {
                                Label("恢复", systemImage: "arrow.counterclockwise")
                            }
                            .tint(.blue)
                        }
                    }
                }
            }
        } header: {
            Text("历史备份列表（点击快照可解密恢复）")
        }
    }

    // MARK: - 4. 多格式批量导入导出

    private var multiFormatTransferSection: some View {
        Section {
            Button {
                showFileImporter = true
            } label: {
                Label("从文件导入备份 (.cloudotp / .2fas / .txt)", systemImage: "square.and.arrow.down")
            }

            Button {
                guard !decryptedPayloads.isEmpty else {
                    errorAlertMessage = L10n.text("暂无可导出的账号", "No accounts available to export")
                    return
                }
                exportPassword = ""
                showExportPasswordSheet = true
            } label: {
                Label("导出到文件或保存到 iCloud Drive…", systemImage: "folder.badge.plus")
            }

            Button {
                guard !decryptedPayloads.isEmpty else {
                    errorAlertMessage = L10n.text("暂无可导出的账号", "No accounts available to export")
                    return
                }
                showGoogleMigrationQRSheet = true
            } label: {
                Label("生成 Google Authenticator 批量转移二维码", systemImage: "qrcode")
            }
        } header: {
            Text("跨平台导入与导出")
        } footer: {
            Text("支持直接导入 CloudOTP 加密备份、2FAS 备份（含加密 .2fas）、标准 otpauth:// 文本列表与 Google 身份验证器迁移文件。")
        }
    }

    // MARK: - Sheets

    private func restoreSnapshotSheet(_ snapshot: BackupSnapshotItem) -> some View {
        NavigationStack {
            Form {
                Section("快照详情") {
                    LabeledContent("文件名", value: snapshot.fileName)
                    LabeledContent("创建时间", value: snapshot.createdAt.formatted(date: .abbreviated, time: .standard))
                    if let count = snapshot.accountCount {
                        LabeledContent("包含账号数", value: L10n.text("\(count) 个", "\(count)"))
                    }
                    if let device = snapshot.deviceName {
                        LabeledContent("来源设备", value: device)
                    }
                }

                Section("解密验证") {
                    SecureField("输入该备份的加密密码", text: $restorePassword)
                }

                Section {
                    Toggle("覆盖当前所有本地账号", isOn: $replaceExistingOnRestore)
                } footer: {
                    Text(
                        replaceExistingOnRestore
                            ? L10n.text(
                                "警告：将清空现有账号并完全替换为该备份中的账号。",
                                "Warning: Existing accounts will be cleared and replaced by this backup."
                            )
                            : L10n.text(
                                "默认采用智能合并模式：仅导入不重复的新账号，不会删除现有数据。",
                                "Smart merge mode: only new non-duplicate accounts are added without deleting existing data."
                            )
                    )
                }
            }
            .navigationTitle("恢复加密备份")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { snapshotToRestore = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("解密恢复") {
                        performSnapshotRestore(snapshot)
                    }
                    .fontWeight(.semibold)
                    .disabled(restorePassword.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var exportConfigurationSheet: some View {
        NavigationStack {
            Form {
                Section("选择导出格式") {
                    ForEach(TransferFormat.allCases) { format in
                        Button {
                            selectedExportFormat = format
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: selectedExportFormat == format ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selectedExportFormat == format ? Color.accentColor : .secondary)
                                    .padding(.top, 2)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(format.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text(format.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                    }
                }

                if selectedExportFormat.requiresPasswordOnExport {
                    Section {
                        SecureField("设置导出文件加密密码（至少 4 位）", text: $exportPassword)
                    } header: {
                        Text("加密密码")
                    } footer: {
                        Text("采用 PBKDF2-HMAC-SHA256 + AES-256-GCM 加密，可安全存放于任意网盘或邮件。")
                    }
                } else {
                    Section {
                        Label("注意：所选格式包含未加密的原始密钥，仅建议在离线可信环境下迁移使用。", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .navigationTitle("导出 \(decryptedPayloads.count) 个账号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showExportPasswordSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("下一步") {
                        prepareFileExport()
                    }
                    .fontWeight(.semibold)
                    .disabled(selectedExportFormat.requiresPasswordOnExport && exportPassword.trimmingCharacters(in: .whitespaces).count < 4)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - Action Handlers

    private func performManualSnapshot() async {
        guard backupPassword == confirmBackupPassword else {
            errorAlertMessage = L10n.text("两次输入的备份密码不一致", "Backup passwords do not match")
            return
        }
        do {
            let item = try await backupService.createBackupSnapshot(
                accounts: decryptedPayloads,
                password: backupPassword,
                isAutomatic: false
            )
            backupPassword = ""
            confirmBackupPassword = ""
            showBanner(L10n.text(
                "加密备份已创建（保存至\(item.location.displayName)）",
                "Encrypted backup created (saved to \(item.location.displayName))"
            ))
        } catch {
            errorAlertMessage = error.localizedDescription
        }
    }

    private func performSnapshotRestore(_ snapshot: BackupSnapshotItem) {
        do {
            let data = try Data(contentsOf: snapshot.fileURL)
            let restoredPayloads = try backupService.decryptBackupData(data, password: restorePassword)
            applyImportedPayloads(
                restoredPayloads,
                replaceAll: replaceExistingOnRestore,
                sourceName: L10n.text("加密快照", "Encrypted Snapshot")
            )
            snapshotToRestore = nil
            restorePassword = ""
        } catch {
            errorAlertMessage = error.localizedDescription
        }
    }

    private func handleImportedFileResult(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            errorAlertMessage = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
            guard let data = try? Data(contentsOf: url) else {
                errorAlertMessage = L10n.text("无法读取所选文件数据", "Unable to read the selected file")
                return
            }
            completeFileImport(data: data, password: nil)
        }
    }

    private func completeFileImport(data: Data, password: String?) {
        do {
            let batch = try MultiFormatImporterExporter.importFromData(data, password: password)
            applyImportedPayloads(batch.payloads, replaceAll: false, sourceName: batch.detectedFormatName)
        } catch let MultiFormatImporterExporter.TransferError.passwordRequired(formatName) {
            pendingImportFormatLabel = formatName
            pendingEncryptedImportData = data
        } catch {
            errorAlertMessage = error.localizedDescription
        }
    }

    private func applyImportedPayloads(_ payloads: [OTPAccountPayload], replaceAll: Bool, sourceName: String) {
        if replaceAll {
            for existing in accounts {
                modelContext.delete(existing)
            }
        }

        let existingKeys = replaceAll
            ? Set<String>()
            : Set(decryptedPayloads.map(\.deduplicationKey))

        var added = 0
        var skipped = 0
        for item in payloads {
            if existingKeys.contains(item.deduplicationKey) {
                skipped += 1
                continue
            }
            if let model = try? vaultManager.makeAccount(from: item) {
                modelContext.insert(model)
                added += 1
            }
        }

        try? modelContext.save()
        if replaceAll {
            showBanner(L10n.text("已从\(sourceName)完整恢复 \(added) 个账号", "Restored \(added) account(s) from \(sourceName)"))
        } else if skipped > 0 {
            showBanner(L10n.text(
                "从\(sourceName)导入 \(added) 个账号（跳过 \(skipped) 个重复项）",
                "Imported \(added) account(s) from \(sourceName) (\(skipped) duplicate(s) skipped)"
            ))
        } else {
            showBanner(L10n.text("从\(sourceName)成功导入 \(added) 个账号", "Imported \(added) account(s) from \(sourceName)"))
        }
    }

    private func prepareFileExport() {
        do {
            let data = try MultiFormatImporterExporter.exportData(
                accounts: decryptedPayloads,
                format: selectedExportFormat,
                password: exportPassword
            )
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd-HHmm"
            exportedDefaultFileName = "CloudOTP-\(formatter.string(from: Date())).\(selectedExportFormat.defaultFileExtension)"
            exportedContentType = {
                switch selectedExportFormat {
                case .cloudOTPEncrypted: return .cloudOTPBackup
                case .twoFAS: return .json
                case .otpauthList, .googleMigrationURI: return .plainText
                }
            }()
            exportedDocument = ExportableDataDocument(data: data)
            showExportPasswordSheet = false

            // 稍作延迟以确保前一个 Sheet 收起后再拉起系统文件保存面板
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 350_000_000)
                showFileExporter = true
            }
        } catch {
            errorAlertMessage = error.localizedDescription
        }
    }

    private func showBanner(_ message: String) {
        withAnimation {
            statusBannerMessage = message
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if statusBannerMessage == message {
                withAnimation {
                    statusBannerMessage = nil
                }
            }
        }
    }
}
