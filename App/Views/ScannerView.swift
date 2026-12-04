import AVFoundation
import CoreImage
import PhotosUI
import SwiftUI
import ShipkeyKit

// Opening a request: the upper half looks for its QR code with the camera, the lower half takes it from a photo,
// the clipboard or the keyboard.
struct ScanSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var photo: PhotosPickerItem?

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            GeometryReader { space in
                VStack(spacing: Theme.gap) {
                    ScannerView { model.open($0) }
                        .frame(height: max(180, space.size.height * 0.5))
                        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).stroke(Theme.line))

                    // A QR code in a screenshot or a saved picture. The system picker hands over only the chosen
                    // photo: the app never asks for the library.
                    PhotosPicker(selection: $photo, matching: .images) {
                        Label("Read a QR code from a photo", systemImage: "photo")
                    }
                    .buttonStyle(QuietButtonStyle())
                    .onChange(of: photo) { _, item in
                        guard let item else { return }
                        photo = nil
                        Task { await read(item) }
                    }

                    HStack(spacing: 8) {
                        TextField("Approval link or check code", text: $typed)
                            .font(.callout.monospaced())
                            .foregroundStyle(Theme.text)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .submitLabel(.go)
                            .onSubmit(submit)
                        if typed.trimmingCharacters(in: .whitespaces).isEmpty {
                            // The system's paste button: the clipboard is read only when it is tapped.
                            PasteButton(payloadType: String.self) { strings in
                                if let first = strings.first { Task { @MainActor in model.open(first) } }
                            }
                            .labelStyle(.titleAndIcon)
                            .buttonBorderShape(.capsule)
                        } else {
                            Button(action: submit) {
                                Image(systemName: "arrow.right.circle.fill").font(.title2).foregroundStyle(Theme.green)
                            }
                            .accessibilityLabel(Text("Open"))
                        }
                    }
                    .padding(.leading, 16)
                    .padding(.trailing, 10)
                    .frame(minHeight: 52)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).stroke(Theme.line))

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Theme.margin)
                .padding(.top, 8)
            }
            .background(Theme.background)
            .navigationTitle("Scan a QR code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .alert("Shipkey", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.problem ?? "")
            }
        }
        .preferredColorScheme(.dark)
        .tint(Theme.green)
    }

    private func read(_ item: PhotosPickerItem) async {
        let texts: [String] = await {
            guard let data = try? await item.loadTransferable(type: Data.self), let image = CIImage(data: data) else { return [] }
            let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
            return (detector?.features(in: image) ?? []).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        }()
        if let link = texts.first(where: { ApprovalLink($0) != nil }) {
            model.open(link)
        } else {
            model.problem = String(localized: "No Shipkey approval link was found in that photo.")
        }
    }

    private func submit() {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        model.open(text)
        if model.problem == nil { typed = "" }
    }
}

// The camera, looking for a QR code that is a Shipkey approval link. Anything else in view is ignored.
struct ScannerView: View {
    let found: (String) -> Void
    @State private var access = AVCaptureDevice.authorizationStatus(for: .video)

    var body: some View {
        ZStack {
            Color.black
            switch access {
            case .authorized:
                if AVCaptureDevice.default(for: .video) != nil {
                    CameraPreview(found: found)
                    RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.green, lineWidth: 3).frame(width: 190, height: 190)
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
    }

    private func hint(_ text: LocalizedStringKey) -> some View {
        VStack {
            Spacer()
            Text(text).font(.footnote).foregroundStyle(.white).multilineTextAlignment(.center)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).padding(12)
        }
    }

    private func message(_ icon: String, _ text: LocalizedStringKey) -> some View {
        VStack(spacing: 14) {
            Image(systemName: icon).font(.largeTitle).foregroundStyle(Theme.muted)
            Text(text).font(.callout).foregroundStyle(Theme.text).multilineTextAlignment(.center)
        }
        .padding(28)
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
