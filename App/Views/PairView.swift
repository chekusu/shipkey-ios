import SwiftUI
import ShipkeyKit
import UIKit

// Pairing this phone with an issuer: the phone makes a key, an approver's signature names it, and from then on the
// issuer tells this phone what waits. A paired phone approves nothing by itself.
struct PairView: View {
    let link: ApprovalLink
    let model: AppModel
    @State private var deployment: DeploymentInfo?
    @State private var loaded = false
    @State private var working = false
    @State private var problem: String?
    @State private var browser: BrowserPage?
    @State private var fingerprint = ""
    @Environment(\.dismiss) private var dismiss

    private var name: String { UIDevice.current.name }
    private var already: Bool { model.pairedIssuer(link.api.absoluteString) != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                IssuerHeader(name: deployment?.name, host: link.host, known: model.demo || model.isKnown(link))
                Card {
                    Text("Pair this iPhone").font(.title3.weight(.semibold)).foregroundStyle(Theme.text)
                    Text("Once paired, this iPhone lists the requests that wait at this issuer and gets a notification when one arrives. It cannot approve by itself: every approval still takes your passkey or this iPhone's key.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                    Field("Name", name)
                    Field("Key fingerprint", fingerprint, mono: true)
                }
                if already { Notice(text: String(localized: "This iPhone is already paired with this issuer."), color: Theme.green) }
                if let problem { Notice(text: problem) }
            }
            .padding(16)
        }
        .background(Theme.background)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                Button { Task { await pair() } } label: {
                    if working { ProgressView().tint(.black) } else { Label(already ? String(localized: "Pair again") : String(localized: "Pair with passkey"), systemImage: Biometry.symbol) }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(working || !loaded)
            }
            .padding(16)
            .background(.ultraThinMaterial)
        }
        .navigationTitle("Pairing")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sheet(item: $browser, onDismiss: { Task { await check() } }) { page in SafariView(url: page.url).ignoresSafeArea() }
    }

    private func load() async {
        guard !loaded else { return }
        if let client = try? model.deviceClient(api: link.api) { fingerprint = PublicKeyFormat.fingerprint(spki: client.publicKey) }
        do {
            deployment = try await IssuerClient.deployment(origin: link.origin, transport: model.transport)
            loaded = true
        } catch {
            problem = describe(error)
        }
    }

    private func pair() async {
        working = true
        problem = nil
        defer { working = false }
        do {
            let client = try model.deviceClient(api: link.api)
            let options = try await client.pairOptions(name: name)
            guard model.canSign(options) else {
                // This build may not use the issuer's passkeys: its own page pairs this key, in the system browser.
                browser = client.pairPage(name: name).map(BrowserPage.init)
                return
            }
            let credential = try await model.sign(options, origin: deployment?.origin)
            _ = try await client.pair(name: name, credential: credential)
            finish()
        } catch SignError.cancelled {
        } catch SignError.unavailable(let reason) {
            problem = String(localized: "The system could not use a passkey here.") + " " + reason
        } catch {
            problem = describe(error)
        }
    }

    // After the issuer's page: paired if the inbox answers this device's key.
    private func check() async {
        guard let client = try? model.deviceClient(api: link.api) else { return }
        if (try? await client.inbox()) != nil { finish() }
    }

    private func finish() {
        model.didPair(link: link, deployment: deployment)
        dismiss()
    }
}

struct BrowserPage: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}
