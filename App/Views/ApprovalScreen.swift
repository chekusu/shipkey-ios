import LocalAuthentication
import SwiftUI
import ShipkeyKit

// What the grant and deploy screens share: who is asking, how a decision gets signed, and what went wrong.
@MainActor
@Observable
final class ApprovalSession {
    let link: ApprovalLink
    private let model: AppModel

    var deployment: DeploymentInfo?
    var working = false
    var problem: String?
    var offerBrowser = false

    init(link: ApprovalLink, model: AppModel) {
        self.link = link
        self.model = model
    }

    var client: IssuerClient { model.client(for: link) }
    var known: Bool { model.demo || model.isKnown(link) }

    // The relying party the passkey must belong to: the issuer's own word for it if that is its host or a parent
    // of it, else its host.
    var rpId: String {
        if let claimed = deployment?.rpId.lowercased(), link.host == claimed || link.host.hasSuffix("." + claimed) { return claimed }
        return link.host
    }
    // Whether a decision can be signed in the app: a system passkey for this build's own issuer, or this phone's key
    // (which the issuer says only when asked for a challenge, so it is tried when there is one).
    var nativePasskey: Bool { model.canUsePasskey(rpId: rpId) || (model.approverKey != nil && model.preferApproverKey) }

    func loadDeployment() async {
        deployment = try? await IssuerClient.deployment(origin: link.origin, transport: model.transport)
    }

    // Runs one decision: the issuer's challenge, the passkey, the issuer's answer.
    func decide<Answer>(options: () async throws -> AssertionOptions, send: (AssertionCredential) async throws -> Answer) async -> Answer? {
        working = true
        problem = nil
        offerBrowser = false
        defer { working = false }
        do {
            let asked = try await options()
            guard model.canSign(asked) else {
                offerBrowser = true
                return nil
            }
            let credential = try await model.sign(asked, at: link.host)
            let answer = try await send(credential)
            model.remember(link, name: deployment?.name)
            Task { await model.refresh() }
            return answer
        } catch SignError.cancelled {
            return nil
        } catch SignError.notHere {
            offerBrowser = true
            return nil
        } catch SignError.unavailable(let reason) {
            problem = String(localized: "The system could not use a passkey here.") + " " + reason
            offerBrowser = true
            return nil
        } catch {
            problem = describe(error)
            return nil
        }
    }
}

func describe(_ error: Error) -> String {
    switch error {
    case IssuerError.api(let status, let code, let message):
        if status == 429 { return String(localized: "Too many attempts. Wait a minute and try again.") }
        return message ?? code ?? "HTTP \(status)"
    case IssuerError.unreadable, IssuerError.notAnIssuer:
        return String(localized: "This address did not answer like a Shipkey issuer.")
    default:
        return error.localizedDescription
    }
}

// The frame of an approval screen: issuer on top, the request in the middle, the decision pinned to the bottom.
struct ApprovalScaffold<Content: View, Actions: View>: View {
    let session: ApprovalSession
    let title: LocalizedStringKey
    let deciding: Bool          // whether there is a decision to make: the buttons are shown
    @ViewBuilder var content: Content
    @ViewBuilder var actions: Actions
    @State private var browser = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                IssuerHeader(name: session.deployment?.name, host: session.link.host, known: session.known)
                content
                if let problem = session.problem { Notice(text: problem) }
            }
            .screen()
        }
        .background(Theme.background)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            let browserOffered = session.offerBrowser || !session.nativePasskey
            if deciding || browserOffered {
                ActionBar {
                    if deciding { actions }
                    if browserOffered {
                        Button { browser = true } label: { Label("Continue on the issuer's page", systemImage: "safari") }
                            .buttonStyle(QuietButtonStyle(color: Theme.cyan))
                        Text("This build can only use system passkeys for its own issuer. Other issuers are approved on their own page, or with this iPhone's key once they list it.")
                            .font(.caption).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                            .padding(.horizontal, 8)
                    }
                }
            }
        }
        .navigationTitle(title)
        .toolbar(.hidden, for: .tabBar)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $browser) { SafariView(url: session.link.url).ignoresSafeArea() }
    }
}

// What an approval screen shows until the request has arrived.
struct Loading: View {
    var body: some View {
        ProgressView().tint(Theme.muted).frame(maxWidth: .infinity).padding(.top, 60)
    }
}

struct DecisionButtons: View {
    let working: Bool
    let canApprove: Bool
    let decide: (Decision) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button { decide(.reject) } label: { Text("Reject") }
                .buttonStyle(QuietButtonStyle(color: Theme.danger))
                .disabled(working)
                .frame(maxWidth: 132)
            Button { decide(.approve) } label: {
                if working { ProgressView().tint(.black) } else { Label("Approve", systemImage: Biometry.symbol) }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(working || !canApprove)
        }
    }
}

/// The symbol for the way this device confirms a passkey: Touch ID, Optic ID, or Face ID.
enum Biometry {
    static let symbol: String = {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
        switch context.biometryType {
        case .touchID: return "touchid"
        case .opticID: return "opticid"
        default: return "faceid"
        }
    }()
}
