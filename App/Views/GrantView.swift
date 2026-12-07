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
                Loading()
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
            decision,
            options: { try await session.client.options(grant: request.id, decision, code: code) },
            send: { try await session.client.decide(grant: request.id, decision, code: code, credential: $0) }
        )
        if let done { session.record(done) }
    }

    @ViewBuilder
    private func details(_ request: GrantRequest) -> some View {
        // Who asks, why, and what it would get, as icons, first: the rest is below for whoever wants to check.
        Card {
            HStack(alignment: .center, spacing: 14) {
                AgentAvatar(name: request.env, size: 46)
                VStack(alignment: .leading, spacing: 5) {
                    Text(request.env).font(.title3.monospaced().weight(.semibold)).foregroundStyle(Theme.text)
                        .lineLimit(2).minimumScaleFactor(0.8)
                    Group {
                        if request.enrolled == true { Badge(text: "Enrolled by code") }
                        else if request.anonymous == true { Badge(text: "New environment", color: Theme.warn) }
                        else { Badge(text: "Known environment") }
                    }
                    .font(.footnote)
                }
                Spacer(minLength: 0)
            }
            Rule()
            why(request.why)
            Rule()
            if let manifest = request.manifest {
                ForEach(Array(Permissions.of(manifest).enumerated()), id: \.offset) { _, entry in
                    Stacked(label: Text(label(entry.group))) { PermissionTiles(items: entry.items, size: 40, showSub: entry.items.contains { $0.sub != nil }) }
                }
                Label {
                    Text("Tokens last \(Int(manifest.tokenHours)) hours and renew by themselves for \(Int(manifest.renewDays)) days.")
                } icon: {
                    Image(systemName: "clock")
                }
                .font(.footnote).foregroundStyle(Theme.muted)
            } else {
                Text("The issuer has no manifest for this request.").font(.callout).foregroundStyle(Theme.muted)
            }
        }
        Block(title: "Details") {
            Field("Account", request.account, mono: true)
            Field("Asked as", request.requestedEnv != request.env ? request.requestedEnv : nil, mono: true)
            Field("Profile", request.profile, mono: true)
            Field("Note", request.note)
            Field("From", request.requestedFrom)
            Field("Asked", when(request.createdAt))
            Field("Check code", code, mono: true)
        }
        if request.manifest != nil, request.manifestCurrent != true {
            Notice(text: String(localized: "The manifest changed after this was asked. It has to be asked again before it can be approved."), color: Theme.warn)
        }
    }

    // What the agent says first: why it asks, in its own words, or that it gave no reason.
    @ViewBuilder
    private func why(_ text: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Why").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            if let text, !text.isEmpty {
                Text(text)
                    .font(.body).foregroundStyle(Theme.text)
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) { Rectangle().fill(Theme.green).frame(width: 3) }
                    .textSelection(.enabled)
            } else {
                Text("The agent gave no reason. Ask it in the session before approving.")
                    .font(.callout).foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func label(_ group: Manifest.Group) -> String {
        switch group.kind {
        case .gateway: return String(localized: "Model gateway")
        case .jwt: return String(localized: "Signed tokens for")
        case .cloudflare: return "Cloudflare · " + (group.detail ?? "")
        case .tailscale: return "Tailscale"
        case .seal: return String(localized: "Encryption keys")
        case .reads: return String(localized: "Reads keys of") + " " + (group.detail ?? "")
        }
    }

    @ViewBuilder
    private func result(_ done: GrantRequest) -> some View {
        Outcome(
            icon: done.isGranted ? "checkmark" : "xmark",
            mark: done.isGranted,
            color: done.isGranted ? Theme.green : Theme.danger,
            title: done.isGranted ? String(localized: "Approved") : String(localized: "Rejected"),
            detail: done.isGranted ? String(localized: "\(done.env) can pick up its credentials now.") : String(localized: "\(done.env) gets nothing.")
        )
        if let key = done.envKeyValue {
            // Shown once: the issuer does not keep it, and neither does the app.
            Block(title: "This environment's key") {
                Text("Shown this once. Store it in the environment as a network secret: the header x-cloud-env-key for \(session.link.host).")
                    .font(.footnote).foregroundStyle(Theme.muted)
                Text(key).font(.footnote.monospaced()).foregroundStyle(Theme.green).textSelection(.enabled)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Button {
                    // Off the pasteboard again after two minutes, and never synced to other devices.
                    UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: key]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                    copied = true
                } label: { Label(copied ? String(localized: "Copied") : String(localized: "Copy"), systemImage: copied ? "checkmark" : "doc.on.doc") }
                    .buttonStyle(QuietButtonStyle(color: Theme.green))
            }
        }
    }
}
