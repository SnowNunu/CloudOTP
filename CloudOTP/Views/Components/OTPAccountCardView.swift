import SwiftUI

/// 单张 2FA 验证码卡片（支持点击一键复制、隐私遮罩、即将过期下组码预览与 HOTP 步进）
struct OTPAccountCardView: View {
    let account: OTPAccount
    let decryptedSecret: String?
    let hideCodeByDefault: Bool
    let isCopiedRecently: Bool
    let onCopy: (String) -> Void
    let onIncrementHOTP: () -> Void
    let onEdit: () -> Void
    let onToggleFavorite: () -> Void
    let onShowQR: () -> Void
    let onDelete: () -> Void

    @State private var isRevealedTemporarily = false

    private static let alignedTimelineStart: Date = {
        Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
    }()

    private func makeSnapshot(at date: Date) -> OTPSnapshot? {
        guard let decryptedSecret else { return nil }
        return OTPGenerator.snapshot(
            base32Secret: decryptedSecret,
            type: account.otpType,
            algorithm: account.algorithm,
            digits: account.digits,
            period: account.period,
            counter: UInt64(max(0, account.counter)),
            at: date
        )
    }

    private var shouldMaskCode: Bool {
        hideCodeByDefault && !isRevealedTemporarily
    }

    private var maskedDisplay: String {
        account.digits == 8 ? "•••• ••••" : "••• •••"
    }

    var body: some View {
        let brandStyle = BrandCatalog.brandStyle(for: account.issuer, accountName: account.accountName)
        let accentColor = Color(hex: account.accentHex)

        Button {
            handleCardTap()
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                // 顶部：品牌图标 + 服务商名称 + 收藏星标 / 文件夹标签
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(accentColor.gradient)
                            .frame(width: 42, height: 42)

                        if let assetName = brandStyle?.assetName {
                            Image(assetName)
                                .renderingMode(.template)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 22, height: 22)
                                .foregroundStyle(.white)
                        } else {
                            Image(systemName: account.iconName)
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(account.displayTitle)
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            if account.isFavorite {
                                Image(systemName: "star.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.yellow)
                            }
                        }

                        Text(account.displaySubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    if !account.folder.isEmpty {
                        Text(account.folder)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(accentColor.opacity(0.12))
                            )
                    }
                }

                // 中下部：仅对 TOTP 验证码与倒计时区域启用每秒刷新，避免整张卡片和外层滚动列表重排
                if account.otpType == .totp, decryptedSecret != nil {
                    TimelineView(.periodic(from: Self.alignedTimelineStart, by: 1.0)) { context in
                        codeRow(snapshot: makeSnapshot(at: context.date), accentColor: accentColor)
                    }
                } else {
                    codeRow(snapshot: makeSnapshot(at: Date()), accentColor: accentColor)
                }
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(
                                isCopiedRecently ? Color.green.opacity(0.55) : Color.primary.opacity(0.05),
                                lineWidth: isCopiedRecently ? 1.5 : 1
                            )
                    )
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let snapshot = makeSnapshot(at: Date()) {
                Button {
                    onCopy(snapshot.code)
                } label: {
                    Label("复制当前验证码", systemImage: "doc.on.doc")
                }

                if let next = snapshot.nextCode, account.otpType == .totp {
                    Button {
                        onCopy(next)
                    } label: {
                        Label("复制下一组验证码", systemImage: "clock.arrow.circlepath")
                    }
                }
            }

            if hideCodeByDefault {
                Button {
                    withAnimation { isRevealedTemporarily.toggle() }
                } label: {
                    Label(
                        isRevealedTemporarily
                            ? L10n.text("隐藏验证码", "Hide Code")
                            : L10n.text("显示验证码", "Reveal Code"),
                        systemImage: isRevealedTemporarily ? "eye.slash" : "eye"
                    )
                }
            }

            Button {
                onToggleFavorite()
            } label: {
                Label(
                    account.isFavorite
                        ? L10n.text("取消收藏", "Remove Favorite")
                        : L10n.text("设为收藏", "Add to Favorites"),
                    systemImage: account.isFavorite ? "star.slash" : "star"
                )
            }

            Button {
                onEdit()
            } label: {
                Label("编辑账号信息", systemImage: "pencil")
            }

            Button {
                onShowQR()
            } label: {
                Label("展示迁移二维码", systemImage: "qrcode")
            }

            Divider()

            Button(role: .destructive) {
                onDelete()
            } label: {
                Label("删除账号", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func codeRow(snapshot: OTPSnapshot?, accentColor: Color) -> some View {
        HStack(alignment: .center) {
            if let snapshot {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(shouldMaskCode ? maskedDisplay : snapshot.formattedCode)
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(
                                isCopiedRecently
                                    ? Color.green
                                    : (snapshot.remainingSeconds <= 5 && account.otpType == .totp ? Color.red : Color.primary)
                            )

                        if isCopiedRecently {
                            Label("已复制", systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.green)
                        }
                    }

                    // 剩余不足 7 秒时展示下一周期预览验证码
                    if account.otpType == .totp,
                       !shouldMaskCode,
                       snapshot.remainingSeconds <= 7,
                       let nextFormatted = snapshot.formattedNextCode {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.right.circle.fill")
                                .font(.caption2)
                            Text("下一组 \(nextFormatted)")
                                .font(.caption.monospacedDigit())
                        }
                        .foregroundStyle(.secondary)
                    } else if account.otpType == .hotp {
                        Text("计数器 #\(account.counter)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Label("需输入主密码解锁密钥", systemImage: "lock.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.orange)
                    .padding(.vertical, 6)
            }

            Spacer()

            if let snapshot {
                switch account.otpType {
                case .totp:
                    CountdownRingView(
                        remainingSeconds: snapshot.remainingSeconds,
                        progress: snapshot.progress
                    )
                case .hotp:
                    Button {
                        onIncrementHOTP()
                    } label: {
                        Image(systemName: "arrow.clockwise.circle.fill")
                            .font(.system(size: 32))
                            .foregroundStyle(accentColor)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("生成下一个 HOTP 验证码")
                }
            }
        }
    }

    private func handleCardTap() {
        if hideCodeByDefault && !isRevealedTemporarily {
            withAnimation(.easeInOut(duration: 0.2)) {
                isRevealedTemporarily = true
            }
            // 8 秒后自动恢复遮罩
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                withAnimation(.easeInOut(duration: 0.2)) {
                    isRevealedTemporarily = false
                }
            }
            return
        }

        if let code = makeSnapshot(at: Date())?.code {
            onCopy(code)
        }
    }
}
