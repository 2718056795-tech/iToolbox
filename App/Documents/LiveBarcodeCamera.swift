import AVFoundation
import SwiftUI
import Vision
import VisionKit

/// Camera frames stay in VisionKit. Only one decoded value leaves this cover.
struct LiveBarcodeCamera: View {
    let receive: (BarcodeReport.Code) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @Environment(\.openURL) private var openURL
    @State private var state = Access.checking
    @State private var finished = false

    private enum Access { case checking, unsupported, denied, unavailable, ready }

    var body: some View {
        NavigationStack {
            Group {
                switch state {
                case .checking:
                    ProgressView()
                case .ready:
                    if scene == .active && !finished {
                        LiveReader { code in
                            guard !finished, scene == .active else { return }
                            guard let code else { state = .unavailable; return }
                            finished = true
                            receive(code)
                            dismiss()
                        }
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            Text(tr("对准一个二维码或条码。识别后自动停止，不会打开链接。",
                                    "Point at one QR code or barcode. Scanning stops after a match. Links stay closed."))
                                .font(.subheadline).multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity).padding().background(.regularMaterial)
                        }
                    }
                case .unsupported, .denied, .unavailable:
                    ContentUnavailableView {
                        Label(tr("相机暂不可用", "Camera unavailable"), systemImage: "camera")
                    } description: {
                        Text(reason)
                    } actions: {
                        if state == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
                            Button(tr("打开设置", "Open Settings")) { openURL(url) }
                        } else if state == .unavailable {
                            Button(tr("重试", "Try Again")) { refresh() }
                        }
                        Button(tr("返回选择图片或 PDF", "Use an image or PDF"), action: cancel)
                            .accessibilityIdentifier("barcode-camera-fallback")
                    }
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
        .task {
            guard PermissionPurpose.has("NSCameraUsageDescription"), DataScannerViewController.isSupported
            else { state = .unsupported; return }
            if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .video)
            }
            if !Task.isCancelled && !finished { refresh() }
        }
        .onChange(of: scene) { _, phase in
            if phase == .active && !finished && state != .checking && state != .unsupported { refresh() }
        }
    }

    private func cancel() {
        finished = true
        dismiss()
    }

    private func refresh() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: state = DataScannerViewController.isAvailable ? .ready : .unavailable
        case .denied: state = .denied
        default: state = .unsupported
        }
    }

    private var reason: String {
        switch state {
        case .denied:
            return tr("请在系统设置中允许相机访问，或返回选择图片或 PDF。",
                      "Allow camera access in Settings, or use an image or PDF.")
        case .unsupported:
            return tr("当前设备或容器不支持实时扫码，或相机访问受限。",
                      "Live scanning is unavailable on this device or host, or camera access is restricted.")
        default:
            return tr("相机可能正在使用中，请稍后重试。", "The camera may be in use. Try again shortly.")
        }
    }
}

private struct LiveReader: UIViewControllerRepresentable {
    let finish: (BarcodeReport.Code?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode()], qualityLevel: .balanced, recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false, isPinchToZoomEnabled: true,
            isGuidanceEnabled: true, isHighlightingEnabled: true)
        let coordinator = context.coordinator
        scanner.delegate = coordinator
        Task { @MainActor [weak scanner] in
            guard let scanner, coordinator.finish != nil else { return }
            do { try scanner.startScanning() }
            catch { coordinator.complete(scanner, code: nil) }
        }
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        // A consumed callback must not be re-armed by a SwiftUI refresh.
        if context.coordinator.finish != nil { context.coordinator.finish = finish }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        coordinator.finish = nil
        scanner.delegate = nil
        scanner.stopScanning()
    }

    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var finish: ((BarcodeReport.Code?) -> Void)?
        init(_ finish: @escaping (BarcodeReport.Code?) -> Void) { self.finish = finish }

        func complete(_ scanner: DataScannerViewController, code: BarcodeReport.Code?) {
            guard let finish else { return }
            self.finish = nil
            scanner.delegate = nil
            scanner.stopScanning()
            finish(code)
        }

        private func read(_ items: [RecognizedItem], from scanner: DataScannerViewController) {
            for case .barcode(let item) in items {
                let observation = item.observation
                if let code = BarcodeReport.Code(format: BarcodeReader.name(observation.symbology),
                                                 text: item.payloadStringValue, data: observation.payloadData) {
                    complete(scanner, code: code)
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
            complete(scanner, code: nil)
        }
    }
}
