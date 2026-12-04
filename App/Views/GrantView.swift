import SwiftUI
import ShipkeyKit

// A request for a grant: which environment asks, what it would get, and the decision.
struct GrantView: View {
    let code: String
    @State private var session: ApprovalSession
    @State private var request: GrantRequest?
    @State private var done: GrantRequest?
    @State private var copied = false

    init(link: ApprovalLink, code: String, model: AppModel) {
        self.code = code
        _session = State(initialValue: ApprovalSession(link: link, model: model))
    }

    var body: some View {
        ApprovalScaffold(session: session, title: "Grant request", deciding: request != nil && done == nil && session.nativePasskey) {
            if let done {
                result(done)
            } else if let request {
                details(request)
            } else if session.problem == nil {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
            }
        } actions: {
            if let request {
                DecisionButtons(working: session.working, canApprove: request.manifestCurrent ?? false) { decision in
                    Task { await decide(decision, request) }
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        guard request == nil else { return }
        async let deployment: Void = session.loadDeployment()
        do { request = try await session.client.find(code: code) } catch { session.problem = describe(error) }
        await deployment
    }

    private func decide(_ decision: Decision, _ request: GrantRequest) async {
        done = await session.decide(
            options: { try await session.client.options(grant: request.id, decision, code: code) },
            send: { try await session.client.decide(grant: request.id, decision, code: code, credential: $0) }
        )
    }

    @ViewBuilder
    private func details(_ request: GrantRequest) -> some View {
        Card {
            HStack(alignment: .firstTextBaseline) {
                Text(request.env).font(.title2.weight(.semibold).monospaced()).foregroundStyle(Theme.text)
                Spacer()
                if request.enrolled == true { Badge(text: "Enrolled by code") }
                else if request.anonymous == true { Badge(text: "New environment", color: Theme.warn) }
                else { Badge(text: "Known environment") }
            }
            Field("Asked as", request.requestedEnv != request.env ? request.requestedEnv : nil, mono: true)
            Field("Profile", request.profile, mono: true)
            Field("Note", request.note)
            Field("From", request.requestedFrom)
            Field("Asked", when(request.createdAt))
            Field("Check code", code, mono: true)
        }
        Card {
            Text("What it gets").font(.headline).foregroundStyle(Theme.text)
            if let manifest = request.manifest {
                Text("Tokens last \(Int(manifest.tokenHours)) hours and renew by themselves for \(Int(manifest.renewDays)) days.")
                    .font(.callout).foregroundStyle(Theme.muted)
                ForEach(manifest.groups, id: \.self) { group in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(label(group)).font(.caption).foregroundStyle(Theme.muted)
                        Chips(items: group.items)
                    }
                }
            } else {
                Text("The issuer has no manifest for this request.").font(.callout).foregroundStyle(Theme.muted)
            }
        }
        if request.manifest != nil, request.manifestCurrent != true {
            Notice(text: String(localized: "The manifest changed after this was asked. It has to be asked again before it can be approved."), color: Theme.warn)
        }
    }

    private func label(_ group: Manifest.Group) -> String {
        switch group.kind {
        case .gateway: return String(localized: "Model gateway, as these providers")
        case .jwt: return String(localized: "Signed tokens for")
        case .cloudflare: return String(localized: "Cloudflare token") + " · " + (group.detail ?? "")
        case .tailscale: return String(localized: "Tailscale key with tags")
        case .seal: return String(localized: "Encryption keys")
        case .reads: return String(localized: "Reads keys of") + " " + (group.detail ?? "")
        }
    }

    @ViewBuilder
    private func result(_ done: GrantRequest) -> some View {
        Card {
            Label {
                Text(done.isGranted ? String(localized: "Approved") : String(localized: "Rejected")).font(.title3.weight(.semibold))
            } icon: {
                Image(systemName: done.isGranted ? "checkmark.circle.fill" : "xmark.circle.fill")
            }
            .foregroundStyle(done.isGranted ? Theme.green : Theme.danger)
            Text(done.isGranted ? String(localized: "\(done.env) can pick up its credentials now.") : String(localized: "\(done.env) gets nothing."))
                .font(.callout).foregroundStyle(Theme.muted)
        }
        if let key = done.envKeyValue {
            // Shown once: the issuer does not keep it, and neither does the app.
            Card {
                Text("This environment's key").font(.headline).foregroundStyle(Theme.text)
                Text("Shown this once. Store it in the environment as a network secret: the header x-cloud-env-key for \(session.link.host).")
                    .font(.callout).foregroundStyle(Theme.muted)
                Text(key).font(.footnote.monospaced()).foregroundStyle(Theme.green).textSelection(.enabled)
                Button {
                    // Off the pasteboard again after two minutes, and never synced to other devices.
                    UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: key]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                    copied = true
                } label: { Label(copied ? String(localized: "Copied") : String(localized: "Copy"), systemImage: copied ? "checkmark" : "doc.on.doc") }
                    .buttonStyle(QuietButtonStyle())
            }
        }
    }
}
