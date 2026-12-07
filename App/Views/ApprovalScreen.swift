import LocalAuthentication
import SwiftUI
import ShipkeyKit

// What the grant and deploy screens share: who is asking, how a decision gets signed, and what went wrong.
@MainActor
@Observable
final class ApprovalSession {
    let link: ApprovalLink
    let model: AppModel

    var deployment: DeploymentInfo?
    var working = false
    var problem: String?
    var offerBrowser = false
    var phase = SigningMark.Phase.still     // the mark's motion: asking for the signature, then how it ended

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
    var nativePasskey: Bool { model.isDemoGateway(link.host) || model.canUsePasskey(rpId: rpId) || (model.approverKey != nil && model.preferApproverKey) }

    func loadDeployment() async {
        deployment = try? await IssuerClient.deployment(origin: link.origin, transport: model.transport)
    }

    // Runs one decision: the issuer's challenge, the passkey, the issuer's answer.
    func decide<Answer>(_ decision: Decision = .approve, options: () async throws -> AssertionOptions, send: (AssertionCredential) async throws -> Answer) async -> Answer? {
        working = true
        problem = nil
        offerBrowser = false
        phase = .waiting
        defer { working = false }
        do {
            let asked = try await options()
            guard model.canSign(asked) else {
                offerBrowser = true
                phase = .still
                return nil
            }
            let credential = try await model.sign(asked, at: link.host)
            let answer = try await send(credential)
            phase = decision == .approve ? .done : .still
            model.remember(link, name: deployment?.name)
            Task { await model.refresh() }
            return answer
        } catch SignError.cancelled {
            phase = .failed
            return nil
        } catch SignError.notHere {
            offerBrowser = true
            phase = .still
            return nil
        } catch SignError.unavailable(let reason) {
            problem = String(localized: "The system could not use a passkey here.") + " " + reason
            offerBrowser = true
            phase = .failed
            return nil
        } catch {
            problem = describe(error)
            phase = .failed
            return nil
        }
    }
}

extension ApprovalSession {
    // What was decided here, for the gateway's chat.
    func record(_ grant: GrantRequest) {
        guard grant.status != "pending" else { return }
        let permissions = grant.manifest.map(Permissions.all) ?? []
        model.record(Activity(
            id: grant.id, api: link.api.absoluteString, kind: .grant, who: grant.env,
            title: Activity.summary(permissions), permissions: permissions, approved: grant.isGranted, at: .now
        ))
    }

    func record(_ deploy: DeployApproval) {
        guard !deploy.isPending else { return }
        model.record(Activity(
            id: deploy.id, api: link.api.absoluteString, kind: .deploy, who: deploy.rule,
            title: "\(deploy.repository) · \(String(deploy.sha.prefix(7)))", permissions: Permissions.of(deploy.cloudflare ?? []),
            approved: deploy.status == "approved" || deploy.status == "used", at: .now
        ))
    }
}

extension Activity {
    // "OpenAI, Workers and 2 more": what a request asks for, in a line.
    static func summary(_ permissions: [Permission]) -> String {
        let names = permissions.map(\.label).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if names.count <= 3 { return names.formatted(.list(type: .and)) }
        return String(localized: "\(names.prefix(2).joined(separator: ", ")) and \(names.count - 2) more")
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
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                // The brand on every request: the mark moves while the signature is asked for and when it is done.
                HStack(spacing: 8) {
                    SigningMark(phase: session.phase, size: 22, ring: false)
                    HStack(spacing: 0) {
                        Text(verbatim: "SHIPKEY · ")
                        Text(title)
                    }
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 4)
                // The gateway is already named behind the sheet; one that is not paired says so here.
                if !session.known { IssuerHeader(name: session.deployment?.name, host: session.link.host, known: false) }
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
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
                    .frame(width: 30, height: 30).background(Theme.raised, in: Circle())
            }
            .accessibilityLabel(Text("Close"))
            .padding(.trailing, Theme.margin).padding(.top, 12)
        }
        .sheet(isPresented: $browser) { SafariView(url: session.link.url).ignoresSafeArea() }
    }
}

// What an approval screen shows until the request has arrived.
struct Loading: View {
    var body: some View {
        ProgressView().tint(Theme.muted).frame(maxWidth: .infinity).padding(.top, 60)
    }
}

// Reject and Approve as the system draws them: glass on iOS 26 and later, bordered before.
struct DecisionButtons: View {
    let working: Bool
    let canApprove: Bool
    let decide: (Decision) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(role: .destructive) { decide(.reject) } label: {
                Text("Reject").frame(maxWidth: .infinity)
            }
            .nativeButton(prominent: false)
            .foregroundStyle(.red)
            .disabled(working)
            Button { decide(.approve) } label: {
                Group {
                    if working { ProgressView() } else { Label("Approve", systemImage: Biometry.symbol) }
                }
                .frame(maxWidth: .infinity)
            }
            .nativeButton(prominent: true)
            .tint(.green)
            .disabled(working || !canApprove)
        }
        .controlSize(.large)
        .buttonBorderShape(.capsule)
        .fontWeight(.semibold)
    }
}

extension View {
    @ViewBuilder
    func nativeButton(prominent: Bool) -> some View {
        if #available(iOS 26, *) {
            if prominent { self.buttonStyle(.glassProminent) } else { self.buttonStyle(.glass) }
        } else {
            if prominent { self.buttonStyle(.borderedProminent) } else { self.buttonStyle(.bordered) }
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
