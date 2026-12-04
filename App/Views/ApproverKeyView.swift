import CoreImage.CIFilterBuiltins
import SwiftUI
import ShipkeyKit
import UIKit

// This phone as an approver: a key made in the Secure Enclave that signs only after Face ID or Touch ID. An issuer
// accepts it once its owner adds the entry below to the issuer's approvers, which is a reviewed change of the
// issuer's configuration, never something the app can do by itself.
struct ApproverKeyView: View {
    @Environment(AppModel.self) private var model
    @State private var deleting = false
    @State private var copied = false

    private var entry: String? {
        guard let key = model.approverKey else { return nil }
        let name = UIDevice.current.name.replacingOccurrences(of: "\"", with: "'").replacingOccurrences(of: "\\", with: "")
        return #"{ "id": "\#(Base64URL.encode(key.credentialID))", "name": "\#(name)", "publicKey": "\#(Base64URL.encode(key.spki))" }"#
    }

    var body: some View {
        @Bindable var model = model
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                Card {
                    Hero(icon: "key.viewfinder", title: Text("This iPhone's key")) {
                        if model.approverKey != nil { Badge(text: "Active") }
                    }
                    Text("A key made inside this iPhone's Secure Enclave. It never leaves the phone, is never synced, and signs only after Face ID or Touch ID. An issuer that lists it accepts its signature like a passkey's, on any domain.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                    if model.approverKey == nil {
                        Button { model.createApproverKey() } label: { Label("Make a key on this iPhone", systemImage: Biometry.symbol) }
                            .buttonStyle(PrimaryButtonStyle())
                            .padding(.top, 2)
                    }
                }
                if let key = model.approverKey, let entry {
                    Block(title: "Add it to an issuer") {
                        Text("Add this entry to the issuer's approvers (APPROVERS in its configuration) and deploy. Until then the key approves nothing.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                        if let image = qr(entry) {
                            Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
                                .frame(maxWidth: 200).padding(10)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                        }
                        Text(entry).font(.caption.monospaced()).foregroundStyle(Theme.text).textSelection(.enabled)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Button {
                            UIPasteboard.general.string = entry
                            copied = true
                        } label: { Label(copied ? String(localized: "Copied") : String(localized: "Copy the entry"), systemImage: copied ? "checkmark" : "doc.on.doc") }
                            .buttonStyle(QuietButtonStyle(color: Theme.green))
                        Rule()
                        Field("Key fingerprint", PublicKeyFormat.fingerprint(spki: key.spki), mono: true, oneLine: true)
                    }
                    Card {
                        Toggle(isOn: $model.preferApproverKey) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Sign with this key").font(.callout.weight(.semibold)).foregroundStyle(Theme.text)
                                Text("Where an issuer lists it. Otherwise, and when this is off, your passkey is asked for.")
                                    .font(.caption).foregroundStyle(Theme.muted)
                            }
                        }
                        .tint(Theme.green)
                    }
                    Button("Delete this key", role: .destructive) { deleting = true }
                        .buttonStyle(QuietButtonStyle(color: Theme.danger))
                        .padding(.top, 6)
                }
            }
            .screen()
        }
        .background(Theme.background)
        .navigationTitle("Device key")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Delete this key?", isPresented: $deleting) {
            Button("Delete", role: .destructive) { model.deleteApproverKey() }
        } message: {
            Text("It cannot be brought back. Remove its entry from every issuer that lists it.")
        }
    }

    private func qr(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: image)
    }
}
