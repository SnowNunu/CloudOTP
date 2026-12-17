import SwiftUI
import SwiftData

/// 新建或编辑 2FA 账号表单（支持品牌快捷预设、实时验证码预览与高级参数配置）
struct AccountEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var vaultManager: VaultKeyManager

    let editingAccount: OTPAccount?
    let onSaved: () -> Void

    @State private var issuer: String = ""
    @State private var accountName: String = ""
    @State private var secret: String = ""
    @State private var showSecretPlaintext: Bool = false
    @State private var otpType: OTPType = .totp
    @State private var algorithm: OTPAlgorithm = .sha1
    @State private var digits: Int = 6
    @State private var period: Int = 30
    @State private var counter: Int64 = 0
    @State private var folder: String = ""
    @State private var iconName: String = "key.fill"
    @State private var accentHex: String = "#3B6FF6"
    @State private var notes: String = ""
    @State private var isFavorite: Bool = false
    @State private var hasCustomizedStyle: Bool = false
    @State private var errorMessage: String?

    init(editingAccount: OTPAccount? = nil, onSaved: @escaping () -> Void = {}) {
        self.editingAccount = editingAccount
        self.onSaved = onSaved
    }

    private var isValidSecret: Bool {
        Base32.isValid(secret)
    }

    private var previewCode: String? {
        guard isValidSecret else { return nil }
        return OTPGenerator.snapshot(
            base32Secret: secret,
            type: otpType,
            algorithm: algorithm,
            digits: digits,
            period: period,
            counter: UInt64(max(0, counter))
        )?.formattedCode
    }

    var body: some View {
        NavigationStack {
            Form {
                if editingAccount == nil {
                    brandQuickPresetsSection
                }

                Section("基本信息") {
                    TextField("服务商名称（如 GitHub、Google、AWS）", text: $issuer)
                        .onChange(of: issuer) { _, newValue in
                            guard !hasCustomizedStyle, editingAccount == nil else { return }
                            let matched = BrandCatalog.match(for: newValue, accountName: accountName)
                            accentHex = matched.hex
                            iconName = matched.symbol
                        }

                    TextField("账户标识（如 user@example.com）", text: $accountName)

                    HStack {
                        TextField("分组标签（选填，如 工作 / 个人）", text: $folder)
                        if !folder.isEmpty {
                            Button {
                                folder = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(BrandCatalog.defaultFolders, id: \.self) { tag in
                                Button {
                                    folder = (folder == tag) ? "" : tag
                                } label: {
                                    Text(tag)
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(
                                            Capsule()
                                                .fill(folder == tag ? Color.accentColor : Color(.tertiarySystemFill))
                                        )
                                        .foregroundStyle(folder == tag ? .white : .primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    Toggle("置顶收藏", isOn: $isFavorite)
                }

                Section {
                    HStack {
                        Group {
                            if showSecretPlaintext || editingAccount == nil {
                                TextField("Base32 密钥（A-Z, 2-7）", text: $secret)
                            } else {
                                SecureField("Base32 密钥（已加密保护）", text: $secret)
                            }
                        }
                        .font(.system(.subheadline, design: .monospaced))
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()

                        Button {
                            showSecretPlaintext.toggle()
                        } label: {
                            Image(systemName: showSecretPlaintext ? "eye.slash" : "eye")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    if let previewCode {
                        HStack {
                            Text("实时验证码预览")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(previewCode)
                                .font(.system(.headline, design: .rounded).monospacedDigit())
                                .foregroundStyle(Color.accentColor)
                        }
                    } else if !secret.isEmpty {
                        Text(
                            (try? Base32.decode(secret)) == nil
                                ? L10n.text("密钥需为有效的 Base32 字符（A-Z 与 2-7）", "Secret must contain valid Base32 characters (A–Z and 2–7)")
                                : ""
                        )
                        .font(.caption)
                        .foregroundStyle(.red)
                    }

                    if editingAccount == nil {
                        Button("生成随机测试密钥") {
                            secret = Base32.randomSecret()
                        }
                        .font(.footnote)
                    }
                } header: {
                    Text("安全密钥 (Secret)")
                } footer: {
                    Text(
                        vaultManager.isMasterPasswordEnabled
                            ? L10n.text(
                                "保存时将使用你的主密码派生密钥进行 AES-256-GCM 零知识加密。",
                                "Encrypted with your master password derived key using zero-knowledge AES-256-GCM."
                            )
                            : L10n.text(
                                "保存时将使用 Keychain 对称密钥进行 AES-256-GCM 加密存储。",
                                "Encrypted at rest with AES-256-GCM using a Keychain-protected symmetric key."
                            )
                    )
                }

                Section("图标与主题色") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(BrandCatalog.selectableColors, id: \.self) { hex in
                                Circle()
                                    .fill(Color(hex: hex))
                                    .frame(width: 28, height: 28)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(.white, lineWidth: accentHex == hex ? 3 : 0)
                                    )
                                    .shadow(color: accentHex == hex ? Color(hex: hex).opacity(0.5) : .clear, radius: 4)
                                    .onTapGesture {
                                        hasCustomizedStyle = true
                                        accentHex = hex
                                    }
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(BrandCatalog.selectableSymbols, id: \.self) { sym in
                                ZStack {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(iconName == sym ? Color(hex: accentHex) : Color(.tertiarySystemFill))
                                        .frame(width: 38, height: 38)
                                    Image(systemName: sym)
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(iconName == sym ? .white : .primary)
                                }
                                .onTapGesture {
                                    hasCustomizedStyle = true
                                    iconName = sym
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                DisclosureGroup("高级算法参数") {
                    Picker("验证类型", selection: $otpType) {
                        ForEach(OTPType.allCases) { type in
                            Text(type.displayName).tag(type)
                        }
                    }

                    Picker("哈希算法", selection: $algorithm) {
                        ForEach(OTPAlgorithm.allCases) { algo in
                            Text(algo.rawValue).tag(algo)
                        }
                    }

                    Picker("验证码位数", selection: $digits) {
                        Text("6 位").tag(6)
                        Text("7 位").tag(7)
                        Text("8 位").tag(8)
                    }

                    if otpType == .totp {
                        Picker("刷新周期", selection: $period) {
                            Text("15 秒").tag(15)
                            Text("30 秒 (标准)").tag(30)
                            Text("60 秒").tag(60)
                        }
                    } else {
                        Stepper("当前计数器：\(counter)", value: $counter, in: 0...999_999_999)
                    }

                    TextField("备注（选填）", text: $notes, axis: .vertical)
                        .lineLimit(2...4)
                }
            }
            .navigationTitle(
                editingAccount == nil
                    ? L10n.text("添加 2FA 账号", "Add 2FA Account")
                    : L10n.text("编辑账号", "Edit Account")
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        saveAccount()
                    }
                    .fontWeight(.semibold)
                    .disabled(!isValidSecret || (issuer.trimmingCharacters(in: .whitespaces).isEmpty && accountName.trimmingCharacters(in: .whitespaces).isEmpty))
                }
            }
            .onAppear {
                populateIfEditing()
            }
            .alert("保存失败", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("确定", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private var brandQuickPresetsSection: some View {
        Section("常见平台快捷填充") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(BrandCatalog.presets.prefix(12)) { brand in
                        Button {
                            issuer = brand.name
                            accentHex = brand.hexColor
                            iconName = brand.symbolName
                            hasCustomizedStyle = true
                        } label: {
                            HStack(spacing: 6) {
                                if let assetName = brand.assetName {
                                    Image(assetName)
                                        .renderingMode(.template)
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: 13, height: 13)
                                } else {
                                    Image(systemName: brand.symbolName)
                                        .font(.caption.weight(.semibold))
                                }
                                Text(brand.name)
                                    .font(.caption.weight(.medium))
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(
                                Capsule()
                                    .fill(Color(hex: brand.hexColor).opacity(0.14))
                            )
                            .foregroundStyle(Color(hex: brand.hexColor))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func populateIfEditing() {
        guard let account = editingAccount else { return }
        issuer = account.issuer
        accountName = account.accountName
        secret = vaultManager.decryptSecret(for: account) ?? ""
        otpType = account.otpType
        algorithm = account.algorithm
        digits = account.digits
        period = account.period
        counter = account.counter
        folder = account.folder
        iconName = account.iconName
        accentHex = account.accentHex
        notes = account.notes
        isFavorite = account.isFavorite
        hasCustomizedStyle = true
    }

    private func saveAccount() {
        do {
            if let account = editingAccount {
                account.issuer = issuer.trimmingCharacters(in: .whitespacesAndNewlines)
                account.accountName = accountName.trimmingCharacters(in: .whitespacesAndNewlines)
                account.otpType = otpType
                account.algorithm = algorithm
                account.digits = digits
                account.period = period
                account.counter = counter
                account.folder = folder.trimmingCharacters(in: .whitespacesAndNewlines)
                account.iconName = iconName
                account.accentHex = accentHex
                account.notes = notes
                account.isFavorite = isFavorite
                try vaultManager.applySecret(secret, to: account)
            } else {
                let newAccount = OTPAccount(
                    issuer: issuer,
                    accountName: accountName,
                    otpType: otpType,
                    algorithm: algorithm,
                    digits: digits,
                    period: period,
                    counter: counter,
                    folder: folder,
                    iconName: iconName,
                    accentHex: accentHex,
                    notes: notes,
                    isFavorite: isFavorite
                )
                try vaultManager.applySecret(secret, to: newAccount)
                modelContext.insert(newAccount)
            }

            try modelContext.save()
            onSaved()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
