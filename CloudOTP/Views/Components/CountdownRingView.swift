import SwiftUI

/// 动态验证码圆环倒计时组件
struct CountdownRingView: View {
    let remainingSeconds: Double
    let progress: Double

    private var ringColor: Color {
        if remainingSeconds <= 5 {
            return .red
        } else if remainingSeconds <= 10 {
            return .orange
        } else {
            return .accentColor
        }
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(ringColor.opacity(0.16), lineWidth: 3.5)

            Circle()
                .trim(from: 0, to: CGFloat(max(0.01, min(1.0, progress))))
                .stroke(
                    ringColor,
                    style: StrokeStyle(lineWidth: 3.5, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))

            Text("\(Int(ceil(max(0, remainingSeconds))))")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(ringColor)
        }
        .frame(width: 34, height: 34)
        .accessibilityLabel("剩余 \(Int(ceil(remainingSeconds))) 秒")
    }
}

/// 顶部或底部轻提示横幅
struct ToastBannerView: View {
    let message: String
    let symbol: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
            Text(message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white)
                .lineLimit(2)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(
            Capsule(style: .continuous)
                .fill(Color.black.opacity(0.84))
                .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
        )
        .padding(.horizontal, 20)
    }
}
