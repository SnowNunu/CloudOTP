import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

/// 二维码静态图像识别与高清二维码生成器
enum QRCodeUtility {
    /// 从图片中提取所有二维码字符串（结合 CoreImage 与 Vision 双引擎提高倾斜/截图识别率）
    static func detectQRCodes(in image: UIImage) -> [String] {
        var found: [String] = []

        // 1. CoreImage 高速识别
        if let ciImage = CIImage(image: image) {
            let context = CIContext()
            let detector = CIDetector(
                ofType: CIDetectorTypeQRCode,
                context: context,
                options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
            )
            let features = detector?.features(in: ciImage) ?? []
            for case let qrFeature as CIQRCodeFeature in features {
                if let message = qrFeature.messageString,
                   !message.isEmpty,
                   !found.contains(message) {
                    found.append(message)
                }
            }
        }

        if !found.isEmpty {
            return found
        }

        // 2. Vision 框架深度条码检测兜底
        guard let cgImage = image.cgImage else {
            return found
        }

        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform([request])

        for observation in request.results ?? [] {
            if let payload = observation.payloadStringValue,
               !payload.isEmpty,
               !found.contains(payload) {
                found.append(payload)
            }
        }

        return found
    }

    /// 将字符串渲染为高清无模糊二维码图片
    static func generateQRCode(from content: String, scale: CGFloat = 10) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(content.utf8)
        filter.correctionLevel = "M"

        guard let outputImage = filter.outputImage else {
            return nil
        }

        let transformed = outputImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext()
        guard let cgImage = context.createCGImage(transformed, from: transformed.extent) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}
