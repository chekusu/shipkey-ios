import Foundation
import Observation
import ShipkeyKit

// An issuer this device has approved something on before.
struct KnownIssuer: Codable, Hashable, Identifiable {
    var id: String { api }
    let name: String
    let host: String
    let api: String
    var lastUsed: Date
}

@MainActor
@Observable
final class AppModel {
    var path: [ApprovalLink] = []
    var problem: String?
    private(set) var issuers: [KnownIssuer] = []

    // -demo: the screens with made-up requests from an issuer that does not exist, for trying the app and for
    // screenshots. Nothing is sent anywhere and nothing is signed.
    let demo = ProcessInfo.processInfo.arguments.contains("-demo")

    // The one domain this build may use system passkeys for (Config/Shipkey.xcconfig). For any other issuer the
    // app opens the issuer's own approval page instead (docs/design.md, "Passkeys and domains").
    let passkeyDomain = (Bundle.main.object(forInfoDictionaryKey: "ShipkeyDomain") as? String ?? "").lowercased()

    private let store = UserDefaults.standard
    private let storeKey = "issuers.v1"

    init() {
        if let data = store.data(forKey: storeKey), let saved = try? JSONDecoder().decode([KnownIssuer].self, from: data) {
            issuers = saved
        }
        if demo { issuers = [KnownIssuer(name: Demo.name, host: Demo.host, api: "https://\(Demo.host)", lastUsed: .now)] }
    }

    var transport: Transport { demo ? DemoTransport() : URLSessionTransport() }

    func client(for link: ApprovalLink) -> IssuerClient {
        IssuerClient(api: link.api, transport: transport)
    }

    // A scanned, pasted, typed or opened link; or a bare check code for the issuer used last.
    func open(_ text: String) {
        if let link = ApprovalLink(text) { return show(link) }
        if let code = ApprovalLink.checkCode(text), let issuer = issuers.first,
           let api = URL(string: issuer.api), let origin = URL(string: "https://\(issuer.host)") {
            return show(ApprovalLink(origin: origin, api: api, kind: .grant(code: code)))
        }
        problem = String(localized: "That is not a Shipkey approval link.")
    }

    private func show(_ link: ApprovalLink) {
        if case .pair = link.kind {
            problem = String(localized: "Pairing this device with an issuer is not in this version yet.")
            return
        }
        path = [link]
    }

    func isKnown(_ link: ApprovalLink) -> Bool {
        issuers.contains { $0.api == link.api.absoluteString }
    }

    func canUsePasskey(rpId: String) -> Bool {
        demo || (!passkeyDomain.isEmpty && rpId.lowercased() == passkeyDomain)
    }

    // Kept once a passkey decision went through: that is what makes an issuer one of the owner's.
    func remember(_ link: ApprovalLink, name: String?) {
        guard !demo else { return }
        issuers.removeAll { $0.api == link.api.absoluteString }
        issuers.insert(KnownIssuer(name: name ?? link.host, host: link.host, api: link.api.absoluteString, lastUsed: .now), at: 0)
        save()
    }

    func forget(_ issuer: KnownIssuer) {
        issuers.removeAll { $0.id == issuer.id }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(issuers) { store.set(data, forKey: storeKey) }
    }
}
