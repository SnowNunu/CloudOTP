import UIKit
import UniformTypeIdentifiers

/// 安全剪贴板工具（支持 30 秒自动过期清除与触觉反馈）
enum ClipboardHelper {
    static func copyOTPCode(_ rawCode: String, expireAfterSeconds: TimeInterval = 30) {
        let expirationDate = Date().addingTimeInterval(expireAfterSeconds)
        UIPasteboard.general.setItems(
            [[UTType.plainText.identifier: rawCode]],
            options: [
                .expirationDate: expirationDate,
                .localOnly: false // 允许通用剪贴板跨 Mac/iPhone 粘贴验证码！
            ]
        )

        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.success)
    }
}
