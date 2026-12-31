import SwiftUI
import ShipkeyKit

// A request for a grant: which environment asks, what it would get, and the decision.
struct GrantView: View {
    let code: String
    @State private var session: ApprovalSession
    @State private var request: GrantRequest?
    @State private var done: GrantRequest?
    @State private var decided: Activity?     // a request decided on this iPhone before, opened again from its link
    @State private var copied = false

    init(link: ApprovalLink, code: String, model: AppModel) {
        self.code = code
        _session = State(initialValue: ApprovalSession(link: link, model: model))
    }

    var body: some View {
        ApprovalScaffold(session: session, title: "Grant request", deciding: (loading || (request != nil && done == nil)) && session.nativePasskey) {
            if let done {
                result(done)
            } else if let decided {
                ActivityDetails(entry: decided)
            } else if let request {
                details(request)
            } else if loading {
                skeleton
            }
        } actions: {
            if let request {
                DecisionButtons(working: session.working, canApprove: request.manifestCurrent ?? false, yes: yes(request)) { decision in
                    Task { await decide(decision, request) }
                }
            } else {
                DecisionButtons.waiting
            }
        }
        .skeletonFade(!loading)
        .task { await load() }
    }

    // Neither the request nor why there is none is here yet.
    private var loading: Bool { request == nil && done == nil && decided == nil && session.problem == nil }

    // The request before it is here, in the layout of `details`: only the check code is known, from the link.
    private var skeleton: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            HStack(alignment: .center, spacing: 14) {
                SkeletonBlock(width: 56, height: 56, radius: 28)
                VStack(alignment: .leading, spacing: 4) {
                    SkeletonLine(.title2.monospaced().weight(.semibold))
                    SkeletonLine(.subheadline, share: 0.4)
                }
            }
            SkeletonLine(.body)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            HStack(spacing: 16) {
                SkeletonLine(.subheadline, share: 1).frame(width: 160)
                Text(code).font(.subheadline.monospaced()).foregroundStyle(Theme.muted)
            }
            VStack(alignment: .leading, spacing: 10) {
                SkeletonLine(.subheadline, share: 0.4)
                SkeletonTiles(size: 48, showSub: true).padding(.leading, 4)
            }
        }
        .skeleton()
    }

    // Approve; or, for a member whose request an owner has to approve, Confirm.
    private func yes(_ request: GrantRequest) -> Decision? {
        if session.needsOwner { return .confirm }
        return request.approval?.yes(member: session.member) ?? (request.approval == nil ? .approve : nil)
    }

    private func load() async {
        guard request == nil else { return }
        async let deployment: Void = session.loadDeployment()
        do {
            request = try await session.client.find(code: code)
        } catch IssuerError.api(_, let reason, _) where reason == "request_already_approved" || reason == "request_rejected" {
            // The issuer says only that it was decided. If it was decided here, show what this iPhone kept of it, as
            // the chat does; otherwise say why there is nothing to do.
            if let entry = session.model.decision(code: code, at: session.link.api.absoluteString) {
                decided = entry
            } else {
                session.fail(IssuerError.api(status: 410, code: reason, message: nil))
            }
        } catch {
            session.fail(error)
        }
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
        // Who asks and why, one line of where and how long, then what it would get as icons. The rest is folded away.
        let kind = AgentKind(name: request.env)
        let summary = request.summary
        let standing: String = request.enrolled == true ? String(localized: "Enrolled by code")
            : request.anonymous == true ? String(localized: "New agent") : String(localized: "Known agent")
        HStack(alignment: .center, spacing: 14) {
            AgentAvatar(name: request.env, size: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(request.env).font(.title2.monospaced().weight(.semibold)).foregroundStyle(Theme.text)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text(kind.title.map { String(localized: "\($0) session") + " · " + standing } ?? standing)
                    .font(.subheadline)
                    .foregroundStyle(request.anonymous == true ? Theme.warn : Theme.muted)
                if let session = summary.session { SessionTag(session: session) }
            }
            Spacer(minLength: 0)
        }
        if let title = request.title, !title.isEmpty {
            Text(verbatim: title).font(.title3.weight(.semibold)).foregroundStyle(Theme.text)
        }
        if let why = request.why, !why.isEmpty {
            Text("“\(why)”")
                .font(.body).foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .textSelection(.enabled)
        } else {
            Text("The agent gave no reason. Ask it in the session before approving.")
                .font(.callout).foregroundStyle(Theme.muted)
        }
        if let spending = summary.spending { SpendLine(spending, large: true) }
        if let approval = request.approval { ApprovalStep(approval: approval, member: session.member) }
        HStack(spacing: 16) {
            if let from = request.requestedFrom?.split(separator: ",").first {
                Label(String(from), systemImage: "mappin.and.ellipse")
            }
            if let manifest = request.manifest {
                Label(String(localized: "\(Int(manifest.tokenHours)) hours"), systemImage: "clock")
            }
            Text(code).font(.subheadline.monospaced())
        }
        .font(.subheadline).foregroundStyle(Theme.muted)
        .labelStyle(TightLabel())
        if let capability = request.capability {
            CapabilityEffect(effect: capability.summary, worst: capability.worst, tier: capability.tier)
        }
        if let manifest = request.manifest {
            ForEach(Array(Permissions.of(manifest).enumerated()), id: \.offset) { _, entry in
                VStack(alignment: .leading, spacing: 10) {
                    Label(entry.group.title, systemImage: entry.group.symbol)
                        .font(.subheadline).foregroundStyle(Theme.muted).labelStyle(TightLabel())
                        .lineLimit(1).truncationMode(.middle)
                    PermissionTiles(items: entry.items, size: 48, showSub: true)
                        .padding(.leading, 4)
                }
            }
        } else {
            Text("The issuer has no manifest for this request.").font(.callout).foregroundStyle(Theme.muted)
        }
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                Field("Account", request.account, mono: true)
                Field("Asked as", request.requestedEnv != request.env ? request.requestedEnv : nil, mono: true)
                Field("Capability", request.capability?.name, mono: true)
                Field("Profile", request.capability == nil ? request.profile : nil, mono: true)
                Field("Note", request.note)
                Field("From", request.requestedFrom)
                Field("Asked", when(request.createdAt))
                if let manifest = request.manifest {
                    Field("Renews", String(localized: "for \(Int(manifest.renewDays)) days"))
                }
            }
            .padding(.top, 8)
        } label: {
            Text("More details").font(.subheadline).foregroundStyle(Theme.muted)
        }
        .tint(Theme.muted)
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


    @ViewBuilder
    private func result(_ done: GrantRequest) -> some View {
        if session.decision == .confirm {
            // Confirmed: nothing is given yet, and the request waits on.
            if session.phase == .done {
                Text("You confirmed this. An owner approves next.")
                    .font(.callout).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 12)
            }
        } else if session.phase == .done {
            // Approved here: the lock above has just opened, and says so. What it means goes under it.
            Text("\(done.env) can pick up its credentials now.")
                .font(.callout).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 12)
        } else {
            outcome(done)
        }
        key(done)
    }

    private func outcome(_ done: GrantRequest) -> some View {
        Outcome(
            icon: done.isGranted ? "checkmark" : "xmark",
            mark: done.isGranted,
            color: done.isGranted ? Theme.green : Theme.danger,
            title: done.isGranted ? String(localized: "Approved") : String(localized: "Rejected"),
            detail: done.isGranted ? String(localized: "\(done.env) can pick up its credentials now.") : String(localized: "\(done.env) gets nothing.")
        )
    }

    @ViewBuilder
    private func key(_ done: GrantRequest) -> some View {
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

// How the approval sheet heads each group of what a grant gives; the record of a decision keeps the same heads.
extension Manifest.Group {
    var title: String {
        switch kind {
        case .gateway: return String(localized: "Model gateway")
        case .jwt: return String(localized: "Signed tokens for")
        case .cloudflare: return detail.map { "Cloudflare · " + $0 } ?? "Cloudflare"
        case .tailscale: return "Tailscale"
        case .seal: return String(localized: "Encryption keys")
        case .reads: return String(localized: "Reads keys") + (detail.map { " · " + $0 } ?? "")
        }
    }

    // Also how a kept record tells its gateway group from the others.
    static let gatewaySymbol = "sparkles"

    var symbol: String {
        switch kind {
        case .gateway: Self.gatewaySymbol
        case .jwt: "checkmark.seal"
        case .cloudflare: "cloud"
        case .tailscale: "network"
        case .seal: "lock"
        case .reads: "key"
        }
    }
}

// A capability, as the manifest describes it: its tier, what approving it does, and the worst case.
struct CapabilityEffect: View {
    let effect: String
    let worst: String?
    let tier: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let tier { TierDot(tier: tier) }
                Text(effect).font(.headline).foregroundStyle(Theme.text)
            }
            if let worst, !worst.isEmpty {
                Label { Text("Worst case: \(worst)") } icon: { Image(systemName: "exclamationmark.triangle") }
                    .font(.subheadline).foregroundStyle(Theme.warn).labelStyle(TightLabel())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// A capability's tier as a dot: green reads only, yellow writes within a limit, red cannot be undone.
struct TierDot: View {
    let tier: String

    var body: some View {
        Circle()
            .fill(tier == "green" ? Theme.green : tier == "yellow" ? Theme.warn : Theme.danger)
            .frame(width: 8, height: 8)
            .accessibilityLabel(tier == "green" ? Text("Low risk") : tier == "yellow" ? Text("Medium risk") : Text("High risk"))
    }
}
