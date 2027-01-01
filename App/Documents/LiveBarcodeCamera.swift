import AVFoundation
import SwiftUI
import Vision
import VisionKit

/// Camera frames stay in VisionKit. Only one decoded value leaves this cover.
@MainActor
struct LiveBarcodeCamera: View {
    let receive: (BarcodeReport.Code) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var session = BarcodeCameraSession()

    // As in the Bluetooth settings, the marker only changes the instructions.
    // Permission checks always apply to the app and its host.
    private static let hosted = FileManager.default.fileExists(atPath: Bundle.main.bundleURL
        .appendingPathComponent("LCAppInfo.plist").path)

    var body: some View {
        NavigationStack {
            Group {
                switch session.phase {
                case .inactive:
                    ProgressView(tr("正在检查相机", "Checking camera"))
                case .requesting:
                    VStack(spacing: 12) {
                        ProgressView(tr("等待相机授权", "Waiting for camera access"))
                        Text(tr("仅在本机识别一个码，不保存画面，不打开链接。",
                                "One code is read on this device. Frames aren’t saved and links stay closed."))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.center).padding()
                    .task {
                        do { try await Task.sleep(for: .seconds(15)) } catch { return }
                        guard !Task.isCancelled, scene == .active else { return }
                        session.permissionWaitElapsed(Self.access)
                    }
                case .scanning(let id):
                    if scene == .active {
                        LiveReader(isCurrent: { session.phase == .scanning(id) }) { outcome in
                            complete(id, outcome)
                        }
                        .id(id)
                        .privacySensitive()
                        .safeAreaInset(edge: .bottom, spacing: 0) { guidance }
                    }
                case .blocked(let problem):
                    recovery(problem)
                case .finished:
                    Color.clear
                }
            }
            .navigationTitle(tr("相机扫码", "Scan a code"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("取消", "Cancel"), action: cancel)
                        .accessibilityIdentifier("barcode-camera-cancel")
                }
            }
        }
        .accessibilityAction(.escape) { cancel() }
        .onAppear { refresh() }
        .onChange(of: scene) { _, phase in
            if phase == .active { refresh() }
            else { session.suspend() }
        }
        .onDisappear { session.suspend() }
    }

    private var guidance: some View {
        let full = tr("对准一个码，可双指缩放。识别后自动停止，不打开链接。",
                      "Point at one code. Pinch to zoom. Scanning stops after a match. Links stay closed.")
        let short = tr("双指缩放，扫到即停，不打开链接。", "Pinch to zoom. One code. Links stay closed.")
        return Text(textSize.isAccessibilitySize ? short : full)
            .font(.subheadline).multilineTextAlignment(.center)
            .frame(maxWidth: .infinity).padding().background(.regularMaterial)
            .accessibilityLabel(full)
            .allowsHitTesting(false)
    }

    private func recovery(_ problem: BarcodeCameraSession.Problem) -> some View {
        let message = explanation(problem)
        return ContentUnavailableView {
            Label(message.title, systemImage: "camera")
        } description: {
            Text(message.detail)
        } actions: {
            if problem == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
                Button(Self.hosted ? tr("打开宿主应用设置", "Open Host App Settings") : tr("打开设置", "Open Settings")) {
                    openURL(url)
                }
                .toolboxProminent().controlSize(.large)
                .accessibilityIdentifier("barcode-camera-settings")
            } else if problem == .unavailable || problem == .noDecision {
                Button(tr("重试", "Try Again")) { refresh(retry: true) }
                    .toolboxProminent().controlSize(.large)
                    .accessibilityIdentifier("barcode-camera-retry")
            }
            Button(action: cancel) {
                Text(tr("返回选择图片或 PDF", "Use an image or PDF")).frame(minHeight: 44)
            }
            .accessibilityIdentifier("barcode-camera-fallback")
        }
    }

    private func explanation(_ problem: BarcodeCameraSession.Problem) -> (title: String, detail: String) {
        switch problem {
        case .missingPurpose:
            return (tr("无法请求相机权限", "Can’t request camera access"),
                    tr("当前应用或宿主缺少相机用途说明，请改用图片或 PDF。",
                       "The app or host is missing its camera usage description. Use an image or PDF."))
        case .unsupported:
            return (tr("不支持实时扫码", "Live scanning isn’t supported"),
                    tr("此设备无法实时扫码，仍可识别图片或 PDF 中的码。",
                       "On this device you can still read codes from images or PDFs."))
        case .restricted:
            return (tr("相机访问受限", "Camera access is restricted"),
                    tr("请检查屏幕使用时间或设备管理限制。",
                       "Check Screen Time or device management restrictions."))
        case .denied:
            return (tr("未允许使用相机", "Camera access denied"),
                    Self.hosted ? tr("请在“设置 → 隐私与安全性 → 相机”中允许宿主应用使用相机，返回后自动重试。",
                                     "Allow the host app in Settings → Privacy & Security → Camera. Return to retry.")
                                : tr("请在“设置 → 隐私与安全性 → 相机”中允许访问，返回后自动重试。",
                                     "Allow access in Settings → Privacy & Security → Camera. Return to retry."))
        case .noDecision:
            return (tr("相机授权未完成", "Camera access wasn’t confirmed"),
                    tr("未收到系统授权结果，请重试或返回选择图片或 PDF。",
                       "No permission decision was received. Try again or use an image or PDF."))
        case .unavailable:
            return (tr("相机暂不可用", "Camera unavailable"),
                    tr("请检查相机是否受限或正被其他应用使用，稍后重试。",
                       "Check for camera restrictions or other apps using the camera, then try again."))
        }
    }

    private func cancel() {
        guard session.phase != .finished else { return }
        session.cancel()
        dismiss()
    }

    private func refresh(retry: Bool = false) {
        guard scene == .active, session.phase != .finished, session.activate(Self.access, retry: retry) else { return }
        AVCaptureDevice.requestAccess(for: .video) { _ in
            Task { @MainActor in session.permissionReturned(Self.access) }
        }
    }

    private func complete(_ id: Int, _ outcome: LiveReader.Outcome) {
        guard scene == .active, session.phase == .scanning(id) else { return }
        switch outcome {
        case .code(let code):
            guard session.finish(id) else { return }
            receive(code)
            dismiss()
        case .interrupted(let reason):
            _ = session.finish(id, failure: Self.failure(reason, access: Self.access))
        }
    }

    static func failure(_ reason: DataScannerViewController.ScanningUnavailable?,
                        access: BarcodeCameraSession.Access) -> BarcodeCameraSession.Problem {
        // A fresh denial has an actionable Settings path even if VisionKit
        // only reports a generic camera restriction.
        if case .blocked(let problem) = access, problem != .unavailable { return problem }
        if access == .needsPermission { return .noDecision }
        if reason == .unsupported { return .unsupported }
        // VisionKit can also report a camera restriction during a transient
        // interruption. If permission is still granted, keep Retry available.
        return .unavailable
    }

    fileprivate static var access: BarcodeCameraSession.Access {
        resolve(hasPurpose: PermissionPurpose.has("NSCameraUsageDescription"),
                supported: DataScannerViewController.isSupported,
                authorization: AVCaptureDevice.authorizationStatus(for: .video),
                available: DataScannerViewController.isAvailable)
    }

    // Keep the probes lazy. In particular, never request or check the camera
    // on a host without a usage description.
    static func resolve(hasPurpose: Bool, supported: @autoclosure () -> Bool,
                        authorization: @autoclosure () -> AVAuthorizationStatus,
                        available: @autoclosure () -> Bool) -> BarcodeCameraSession.Access {
        guard hasPurpose else { return .blocked(.missingPurpose) }
        guard supported() else { return .blocked(.unsupported) }
        switch authorization() {
        case .notDetermined: return .needsPermission
        case .restricted: return .blocked(.restricted)
        case .denied: return .blocked(.denied)
        case .authorized: return available() ? .ready : .blocked(.unavailable)
        @unknown default: return .blocked(.unavailable)
        }
    }
}

private struct LiveReader: UIViewControllerRepresentable {
    enum Outcome {
        case code(BarcodeReport.Code)
        case interrupted(DataScannerViewController.ScanningUnavailable?)
    }

    let isCurrent: () -> Bool
    let finish: (Outcome) -> Void

    func makeUIViewController(context: Context) -> Host {
        let host = Host()
        host.reader = self
        return host
    }

    func updateUIViewController(_ host: Host, context: Context) {
        // A consumed callback must not be re-armed by a SwiftUI refresh.
        if host.reader != nil { host.reader = self }
    }

    static func dismantleUIViewController(_ host: Host, coordinator: ()) {
        host.reader = nil
        host.stop()
    }

    /// Start only after UIKit attaches the cover to a window. Leave all
    /// gestures, highlighting and guidance on VisionKit's own view.
    final class Host: UIViewController, DataScannerViewControllerDelegate {
        var reader: LiveReader?
        private var scanner: DataScannerViewController?

        private var inForeground: Bool {
            guard let window = viewIfLoaded?.window else { return false }
            if let scene = window.windowScene { return scene.activationState == .foregroundActive }
            return UIApplication.shared.applicationState == .active
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard scanner == nil, let reader, reader.isCurrent() else { return }
            guard inForeground, LiveBarcodeCamera.access == .ready else {
                complete(.interrupted(nil))
                return
            }
            let scanner = DataScannerViewController(
                recognizedDataTypes: [.barcode()], qualityLevel: .balanced, recognizesMultipleItems: false,
                isHighFrameRateTrackingEnabled: false, isPinchToZoomEnabled: true,
                isGuidanceEnabled: true, isHighlightingEnabled: true)
            self.scanner = scanner
            addChild(scanner)
            scanner.view.frame = view.bounds
            scanner.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(scanner.view)
            scanner.didMove(toParent: self)
            scanner.delegate = self
            do { try scanner.startScanning() }
            catch { complete(.interrupted(error as? DataScannerViewController.ScanningUnavailable)) }
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            stop()
        }

        func stop() {
            guard let scanner else { return }
            self.scanner = nil
            scanner.delegate = nil
            scanner.stopScanning()
            scanner.willMove(toParent: nil)
            scanner.view.removeFromSuperview()
            scanner.removeFromParent()
        }

        private func complete(_ outcome: Outcome) {
            guard let reader else { return }
            self.reader = nil
            stop()
            if reader.isCurrent() { reader.finish(outcome) }
        }

        private func read(_ items: [RecognizedItem], from scanner: DataScannerViewController) {
            guard scanner === self.scanner, inForeground, reader?.isCurrent() == true else { return }
            for case .barcode(let item) in items {
                if let code = BarcodeReader.code(from: item.observation, liveText: item.payloadStringValue) {
                    complete(.code(code))
                    return
                }
            }
        }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem],
                         allItems: [RecognizedItem]) { read(items, from: scanner) }

        func dataScanner(_ scanner: DataScannerViewController, didUpdate items: [RecognizedItem],
                         allItems: [RecognizedItem]) { read(items, from: scanner) }

        func dataScanner(_ scanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            read([item], from: scanner)
        }

        func dataScanner(_ scanner: DataScannerViewController,
                         becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            if scanner === self.scanner { complete(.interrupted(error)) }
        }
    }
}
