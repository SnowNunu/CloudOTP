import SwiftUI

/// 单账号或批量 Google Authenticator 迁移二维码展示面板
struct AccountQRShareSheet: View {
    @Environment(\.dismiss) private var dismiss

    struct QRPage: Identifiable {
        let id = UUID()
        let title: String
        let subtitle: String
        let uri: String
    }

    let sheetTitle: String
    let pages: [QRPage]

    @State private var currentPage = 0
    @State private var copiedURI = false

    init(singlePayload: OTPAccountPayload) {
        self.sheetTitle = L10n.text("账号迁移二维码", "Account Transfer QR")
        let uri = OTPURIParser.buildStandardURI(from: singlePayload)
        let title = singlePayload.issuer.isEmpty ? singlePayload.accountName : singlePayload.issuer
        self.pages = [
            QRPage(
                title: title.isEmpty ? L10n.text("2FA 账号", "2FA Account") : title,
                subtitle: singlePayload.accountName,
                uri: uri
            )
        ]
    }

    init(googleMigrationPayloads: [OTPAccountPayload]) {
        self.sheetTitle = L10n.text("Google Authenticator 转移码", "Google Authenticator Transfer QR")
        let chunkSize = 8
        var builtPages: [QRPage] = []
        let totalBatches = max(1, Int(ceil(Double(googleMigrationPayloads.count) / Double(chunkSize))))

        for (batchIndex, start) in stride(from: 0, to: googleMigrationPayloads.count, by: chunkSize).enumerated() {
            let end = min(start + chunkSize, googleMigrationPayloads.count)
            let slice = Array(googleMigrationPayloads[start..<end])
            if let uri = try? OTPURIParser.buildGoogleMigrationURI(from: slice) {
                builtPages.append(
                    QRPage(
                        title: L10n.text(
                            "第 \(batchIndex + 1) / \(totalBatches) 组迁移二维码",
                            "Transfer QR \(batchIndex + 1) of \(totalBatches)"
                        ),
                        subtitle: L10n.text(
                            "包含 \(slice.count) 个账号（使用另一台设备的扫码导入扫描）",
                            "Contains \(slice.count) account(s) — scan from another device"
                        ),
                        uri: uri
                    )
                )
            }
        }
        self.pages = builtPages
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .foregroundStyle(.orange)
                    Text("二维码包含完整的密钥种子，请勿在公共场合截屏或分享给他人。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.orange.opacity(0.12))
                )
                .padding(.horizontal)

                if pages.isEmpty {
                    ContentUnavailableView("暂无可导出的有效账号", systemImage: "qrcode")
                } else {
                    TabView(selection: $currentPage) {
                        ForEach(Array(pages.enumerated()), id: \.offset) { idx, page in
                            VStack(spacing: 16) {
                                Text(page.title)
                                    .font(.headline)
                                if !page.subtitle.isEmpty {
                                    Text(page.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                if let qrImage = QRCodeUtility.generateQRCode(from: page.uri, scale: 10) {
                                    Image(uiImage: qrImage)
                                        .interpolation(.none)
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: 240, height: 240)
                                        .padding(18)
                                        .background(
                                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                                .fill(.white)
                                                .shadow(color: .black.opacity(0.08), radius: 14, y: 6)
                                        )
                                }

                                Button {
                                    UIPasteboard.general.string = page.uri
                                    copiedURI = true
                                    Task { @MainActor in
                                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                                        copiedURI = false
                                    }
                                } label: {
                                    Label(
                                        copiedURI
                                            ? L10n.text("已复制迁移链接", "Copied Transfer URI")
                                            : L10n.text("复制原始链接", "Copy Raw URI"),
                                        systemImage: copiedURI ? "checkmark.circle.fill" : "doc.on.doc"
                                    )
                                    .font(.subheadline.weight(.medium))
                                }
                                .buttonStyle(.bordered)
                            }
                            .tag(idx)
                            .padding(.bottom, 28)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: pages.count > 1 ? .always : .never))
                }
            }
            .padding(.top, 12)
            .background(Color(.systemGroupedBackground))
            .navigationTitle(sheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
