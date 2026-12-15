import SwiftUI
import AVFoundation
import PhotosUI

/// 真机实时二维码扫描器 + 相册选图识别 + 剪贴板链接粘贴一体化页面
struct CameraQRScannerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onDetectedPayloads: ([OTPAccountPayload]) -> Void

    @State private var isTorchOn = false
    @State private var cameraPermissionDenied = false
    @State private var isCameraAvailable = UIImagePickerController.isSourceTypeAvailable(.camera)
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var errorMessage: String?
    @State private var manualURIInput = ""
    @State private var showPasteSheet = false

    var body: some View {
        NavigationStack {
            ZStack {
                if isCameraAvailable && !cameraPermissionDenied {
                    QRScannerRepresentable(
                        isTorchOn: $isTorchOn,
                        onCodeScanned: { code in
                            handleScannedString(code)
                        },
                        onPermissionDenied: {
                            cameraPermissionDenied = true
                        }
                    )
                    .ignoresSafeArea()

                    scannerOverlay
                } else {
                    fallbackView
                }
            }
            .navigationTitle("扫描二维码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }

                ToolbarItemGroup(placement: .primaryAction) {
                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                        Label("相册识图", systemImage: "photo.on.rectangle")
                    }

                    if isCameraAvailable && !cameraPermissionDenied {
                        Button {
                            isTorchOn.toggle()
                        } label: {
                            Image(systemName: isTorchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                        }
                    }
                }
            }
            .onChange(of: selectedPhotoItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    await decodeSelectedPhoto(newItem)
                }
            }
            .alert("识别提示", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("确定", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
            .sheet(isPresented: $showPasteSheet) {
                pasteURISheet
            }
        }
    }

    private var scannerOverlay: some View {
        VStack {
            Spacer()

            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(.white.opacity(0.85), lineWidth: 3)
                    .frame(width: 250, height: 250)
                    .background(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .fill(.white.opacity(0.04))
                    )
            }

            Text("将 2FA 二维码或 Google 身份验证器转移码放入框内")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.top, 20)

            Spacer()

            HStack(spacing: 14) {
                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                    Label("相册二维码", systemImage: "photo")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .foregroundStyle(.white)

                Button {
                    showPasteSheet = true
                } label: {
                    Label("粘贴链接", systemImage: "doc.on.clipboard")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .foregroundStyle(.white)
            }
            .padding(.bottom, 36)
        }
    }

    private var fallbackView: some View {
        VStack(spacing: 22) {
            Image(systemName: cameraPermissionDenied ? "camera.metering.unknown" : "qrcode.viewfinder")
                .font(.system(size: 56))
                .foregroundStyle(Color.accentColor)

            Text(
                cameraPermissionDenied
                    ? L10n.text("未开启相机权限", "Camera Permission Denied")
                    : L10n.text("当前设备无可用物理相机", "No Physical Camera Available")
            )
            .font(.title3.weight(.semibold))

            Text(
                cameraPermissionDenied
                    ? L10n.text(
                        "请前往 iOS 系统设置开启相机权限，或直接从相册图片/链接导入二维码。",
                        "Enable Camera access in iOS Settings, or import QR codes directly from Photos or a URI."
                    )
                    : L10n.text(
                        "你仍可以直接从相册截图中识别二维码，或粘贴 otpauth:// 与 Google 迁移链接导入。",
                        "You can still detect QR codes from screenshots in Photos, or paste otpauth:// and Google migration URIs."
                    )
            )
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            VStack(spacing: 12) {
                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                    Label("从相册图片识别二维码", systemImage: "photo.badge.checkmark")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    if let clip = UIPasteboard.general.string, !clip.isEmpty {
                        manualURIInput = clip
                    }
                    showPasteSheet = true
                } label: {
                    Label("粘贴 otpauth:// 链接或迁移码", systemImage: "link.badge.plus")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                }
                .buttonStyle(.bordered)
            }
            .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
    }

    private var pasteURISheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $manualURIInput)
                        .frame(minHeight: 130)
                        .font(.system(.footnote, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                } header: {
                    Text("输入或粘贴链接")
                } footer: {
                    Text("支持单行或多行 otpauth://totp/...、otpauth-migration://offline?data=... 链接。")
                }

                Section {
                    Button("从系统剪贴板读取") {
                        if let str = UIPasteboard.general.string {
                            manualURIInput = str
                        }
                    }
                }
            }
            .navigationTitle("链接导入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showPasteSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("解析导入") {
                        do {
                            let payloads = try OTPURIParser.parseAny(manualURIInput)
                            showPasteSheet = false
                            onDetectedPayloads(payloads)
                            dismiss()
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                    .disabled(manualURIInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func handleScannedString(_ raw: String) {
        do {
            let payloads = try OTPURIParser.parseAny(raw)
            let generator = UINotificationFeedbackGenerator()
            generator.notificationOccurred(.success)
            onDetectedPayloads(payloads)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func decodeSelectedPhoto(_ item: PhotosPickerItem) async {
        defer { selectedPhotoItem = nil }
        guard let data = try? await item.loadTransferable(type: Data.self),
              let uiImage = UIImage(data: data) else {
            errorMessage = L10n.text("无法读取所选图片", "Unable to load the selected photo")
            return
        }

        let codes = QRCodeUtility.detectQRCodes(in: uiImage)
        guard !codes.isEmpty else {
            errorMessage = L10n.text("未在图片中检测到二维码，请确认截图清晰完整", "No QR code detected in the image. Please ensure the screenshot is clear.")
            return
        }

        var collected: [OTPAccountPayload] = []
        for code in codes {
            if let parsed = try? OTPURIParser.parseAny(code) {
                collected.append(contentsOf: parsed)
            }
        }

        guard !collected.isEmpty else {
            errorMessage = L10n.text("检测到二维码，但内容不是有效的 2FA otpauth 链接", "QR code detected, but it does not contain a valid 2FA otpauth URI")
            return
        }

        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.success)
        onDetectedPayloads(collected)
        dismiss()
    }
}

// MARK: - UIKit AVCaptureSession Wrapper

private struct QRScannerRepresentable: UIViewControllerRepresentable {
    @Binding var isTorchOn: Bool
    let onCodeScanned: (String) -> Void
    let onPermissionDenied: () -> Void

    func makeUIViewController(context: Context) -> ScannerViewController {
        let vc = ScannerViewController()
        vc.onCodeScanned = onCodeScanned
        vc.onPermissionDenied = onPermissionDenied
        return vc
    }

    func updateUIViewController(_ uiViewController: ScannerViewController, context: Context) {
        uiViewController.setTorch(enabled: isTorchOn)
    }
}

private final class ScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCodeScanned: ((String) -> Void)?
    var onPermissionDenied: (() -> Void)?

    private let captureSession = AVCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var didEmitResult = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        checkPermissionAndConfigure()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if captureSession.isRunning {
            captureSession.stopRunning()
        }
    }

    private func checkPermissionAndConfigure() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    if granted {
                        self?.configureSession()
                    } else {
                        self?.onPermissionDenied?()
                    }
                }
            }
        default:
            onPermissionDenied?()
        }
    }

    private func configureSession() {
        guard let videoDevice = AVCaptureDevice.default(for: .video),
              let videoInput = try? AVCaptureDeviceInput(device: videoDevice),
              captureSession.canAddInput(videoInput) else {
            onPermissionDenied?()
            return
        }

        captureSession.addInput(videoInput)

        let metadataOutput = AVCaptureMetadataOutput()
        guard captureSession.canAddOutput(metadataOutput) else { return }
        captureSession.addOutput(metadataOutput)
        metadataOutput.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
        if metadataOutput.availableMetadataObjectTypes.contains(.qr) {
            metadataOutput.metadataObjectTypes = [.qr]
        }

        let layer = AVCaptureVideoPreviewLayer(session: captureSession)
        layer.frame = view.bounds
        layer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(layer)
        previewLayer = layer

        let session = captureSession
        DispatchQueue.global(qos: .userInitiated).async {
            session.startRunning()
        }
    }

    func setTorch(enabled: Bool) {
        guard let device = AVCaptureDevice.default(for: .video),
              device.hasTorch else { return }
        try? device.lockForConfiguration()
        device.torchMode = enabled ? .on : .off
        device.unlockForConfiguration()
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard !didEmitResult,
              let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let value = readable.stringValue,
              !value.isEmpty else {
            return
        }

        didEmitResult = true
        captureSession.stopRunning()
        onCodeScanned?(value)
    }
}
