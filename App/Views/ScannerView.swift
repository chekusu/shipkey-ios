import AVFoundation
import SwiftUI
import ShipkeyKit

// The camera, looking for a QR code that is a Shipkey approval link. Anything else in view is ignored.
struct ScannerView: View {
    let done: (String?) -> Void
    @State private var access = AVCaptureDevice.authorizationStatus(for: .video)

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch access {
            case .authorized:
                if AVCaptureDevice.default(for: .video) != nil {
                    CameraPreview { done($0) }.ignoresSafeArea()
                    RoundedRectangle(cornerRadius: 24).stroke(Theme.green, lineWidth: 3).frame(width: 250, height: 250)
                    hint("Point the camera at the QR code on the approval page or in the terminal.")
                } else {
                    message("camera", "This device has no camera. Paste or type the approval link instead.")
                }
            case .notDetermined:
                ProgressView().tint(.white).task { access = await AVCaptureDevice.requestAccess(for: .video) ? .authorized : .denied }
            default:
                message("video.slash", "Shipkey may not use the camera. Allow it in Settings, or paste the approval link instead.")
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { done(nil) } label: {
                Image(systemName: "xmark").font(.headline).foregroundStyle(.white).padding(12).background(.ultraThinMaterial, in: Circle())
            }
            .padding(16)
            .accessibilityLabel(Text("Close"))
        }
    }

    private func hint(_ text: LocalizedStringKey) -> some View {
        VStack {
            Spacer()
            Text(text).font(.callout).foregroundStyle(.white).multilineTextAlignment(.center)
                .padding(14).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14)).padding(24)
        }
    }

    private func message(_ icon: String, _ text: LocalizedStringKey) -> some View {
        VStack(spacing: 16) {
            Image(systemName: icon).font(.largeTitle).foregroundStyle(Theme.muted)
            Text(text).font(.callout).foregroundStyle(Theme.text).multilineTextAlignment(.center)
        }
        .padding(32)
    }
}

private struct CameraPreview: UIViewRepresentable {
    let found: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.layer.session = context.coordinator.session
        view.layer.videoGravity = .resizeAspectFill
        context.coordinator.start()
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}

    static func dismantleUIView(_ view: PreviewView, coordinator: Coordinator) { coordinator.stop() }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        override var layer: AVCaptureVideoPreviewLayer { super.layer as! AVCaptureVideoPreviewLayer }
    }

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        let session = AVCaptureSession()
        private let found: (String) -> Void
        private let queue = DispatchQueue(label: "shipkey.scanner")
        private var reported = false

        init(found: @escaping (String) -> Void) {
            self.found = found
        }

        func start() {
            queue.async { [self] in
                guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else { return }
                let output = AVCaptureMetadataOutput()
                guard session.canAddOutput(output) else { return }
                session.addInput(input)
                session.addOutput(output)
                output.setMetadataObjectsDelegate(self, queue: .main)
                output.metadataObjectTypes = [.qr]
                session.startRunning()
            }
        }

        func stop() {
            queue.async { [session] in session.stopRunning() }
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            guard !reported else { return }
            for case let code as AVMetadataMachineReadableCodeObject in objects {
                // Only a link this app understands ends the scan; other codes in view do nothing.
                guard let text = code.stringValue, ApprovalLink(text) != nil else { continue }
                reported = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                found(text)
                return
            }
        }
    }
}
