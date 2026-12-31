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
    var problemIcon: String?            // a symbol that says what kind of problem: decided, expired, not found…
    var problemColor = Theme.danger
    var offerBrowser = false
    var decision = Decision.approve     // the one being signed, or signed last
    var needsOwner = false              // the issuer said so: this passkey is a member's, and an owner has to approve
    var phase = SigningMark.Phase.still     // the mark's motion: asking for the signature, then how it ended

    init(link: ApprovalLink, model: AppModel) {
        self.link = link
        self.model = model
    }

    var client: IssuerClient { model.client(for: link) }
    var member: Bool { needsOwner || model.isMember(link.api.absoluteString) }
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

    // What went wrong, said in the app's language with a symbol and color that fit it.
    func fail(_ error: Error) {
        problem = describe(error)
        (problemIcon, problemColor) = look(of: error)
    }

    func loadDeployment() async {
        deployment = try? await IssuerClient.deployment(origin: link.origin, transport: model.transport)
    }

    // Runs one decision: the issuer's challenge, the passkey, the issuer's answer.
    func decide<Answer>(_ decision: Decision = .approve, options: () async throws -> AssertionOptions, send: (AssertionCredential) async throws -> Answer) async -> Answer? {
        working = true
        self.decision = decision
        problem = nil
        problemIcon = nil
        problemColor = Theme.danger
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
            phase = decision == .reject ? .still : .done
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
        } catch SignError.biometry(let reason) {
            // Face ID said no: what to do is in the reason; the browser would not help.
            problem = reason
            phase = .failed
            return nil
        } catch SignError.unavailable(let reason) {
            problem = String(localized: "The system could not use a passkey here.") + " " + reason
            offerBrowser = true
            phase = .failed
            return nil
        } catch {
            if case IssuerError.api(_, "needs_owner", _) = error { needsOwner = true }
            fail(error)
            phase = .failed
            return nil
        }
    }
}

extension ApprovalSession {
    // What was decided here, for the gateway's chat.
    func record(_ grant: GrantRequest) {
        guard grant.status != "pending" else { return }
        let code: String? = { if case .grant(let code) = link.kind { return code } else { return nil } }()
        model.record(Activity(grant, code: code, api: link.api.absoluteString, approved: grant.isGranted, at: .now))
    }

    func record(_ deploy: DeployApproval) {
        guard !deploy.isPending else { return }
        var lines: [Activity.Line] = [Activity.Line(label: "Repository", value: deploy.repository, mono: true),
                                      Activity.Line(label: "Branch", value: deploy.ref, mono: true),
                                      Activity.Line(label: "Commit", value: String(deploy.sha.prefix(12)), mono: true, link: deploy.commitURL?.absoluteString)]
        if let previous = deploy.previousSha {
            lines.append(Activity.Line(label: "Changes", value: String(localized: "Since \(String(previous.prefix(7)))"), link: deploy.compareURL?.absoluteString))
        }
        if let workflow = deploy.workflow { lines.append(Activity.Line(label: "Workflow", value: workflow, mono: true)) }
        if let run = deploy.runId { lines.append(Activity.Line(label: "Run", value: run, mono: true, link: deploy.runURL?.absoluteString)) }
        if let actor = deploy.actor { lines.append(Activity.Line(label: "Started by", value: actor)) }
        if let asked = when(deploy.createdAt) { lines.append(Activity.Line(label: "Asked", value: asked)) }
        model.record(Activity(
            id: deploy.id, api: link.api.absoluteString, kind: .deploy, who: deploy.rule,
            title: "\(deploy.repository) · \(String(deploy.sha.prefix(7)))", permissions: Permissions.of(deploy.cloudflare ?? []),
            approved: deploy.status == "approved" || deploy.status == "used", at: .now,
            asked: deploy.createdAt.flatMap(Timestamp.date),
            from: deploy.ref.replacingOccurrences(of: "refs/heads/", with: ""), code: String(deploy.sha.prefix(7)),
            subtitle: deploy.repository,
            groups: (deploy.cloudflare ?? []).map { Activity.Group(title: "Cloudflare · " + $0.scopeText, symbol: "cloud", items: Permissions.of([$0])) },
            fields: lines,
            lasts: deploy.minutes.map { String(localized: "\(Int($0)) minutes") }
        ))
    }
}

extension Activity {
    // A grant as its request said it, and how it ended.
    init(_ grant: GrantRequest, code: String?, api: String, approved: Bool, at: Date) {
        let permissions = grant.manifest.map(Permissions.all) ?? []
        let standing: String = grant.enrolled == true ? String(localized: "Enrolled by code")
            : grant.anonymous == true ? String(localized: "New agent") : String(localized: "Known agent")
        var lines: [Activity.Line] = []
        func add(_ label: String, _ value: String?, mono: Bool = false) {
            if let value, !value.isEmpty { lines.append(Activity.Line(label: label, value: value, mono: mono)) }
        }
        add("Account", grant.account, mono: true)
        add("Asked as", grant.requestedEnv != grant.env ? grant.requestedEnv : nil, mono: true)
        add("Capability", grant.capability?.name, mono: true)
        add("Profile", grant.capability == nil ? grant.profile : nil, mono: true)
        add("Note", grant.note)
        add("From", grant.requestedFrom)
        add("Asked", when(grant.createdAt))
        if let manifest = grant.manifest { add("Renews", String(localized: "for \(Int(manifest.renewDays)) days")) }
        self.init(
            id: grant.id, api: api, kind: .grant, who: grant.env,
            // A capability says what approving it does; its manifest may give nothing drawn as a tile.
            title: grant.capability?.summary ?? Activity.summary(permissions), permissions: permissions, approved: approved, at: at,
            asked: grant.createdAt.flatMap(Timestamp.date),
            why: grant.why ?? grant.note, from: grant.requestedFrom, code: code,
            subtitle: AgentKind(name: grant.env).title.map { String(localized: "\($0) session") + " · " + standing } ?? standing,
            groups: grant.manifest.map { manifest in
                Permissions.of(manifest).map { Activity.Group(title: $0.group.title, symbol: $0.group.symbol, items: $0.items) }
            },
            fields: lines,
            lasts: grant.capability == nil ? grant.manifest.map { String(localized: "\(Int($0.tokenHours)) hours") } : nil,
            worst: grant.capability?.worst.flatMap { $0.isEmpty ? nil : $0 },
            tier: grant.capability?.tier,
            capability: grant.capability?.name,
            task: grant.title,
            spend: grant.spend
        )
    }

    // One an owner decided, or nobody did, as the issuer lists it. With all the request said where this phone read it
    // while it waited; else what the list says.
    init(decided grant: DecidedGrant, request: GrantRequest?, code: String?, api: String) {
        let at = grant.decidedAt.flatMap(Timestamp.date) ?? .now
        if let request {
            self.init(request, code: code, api: api, approved: grant.approved, at: at)
        } else {
            let lines = [
                ("Account", grant.account, true), ("Capability", grant.capability?.name, true),
                ("Profile", grant.capability == nil ? grant.profile : nil, true), ("Note", grant.note, false),
                ("From", grant.requestedFrom, false), ("Asked", when(grant.createdAt), false),
            ].compactMap { label, value, mono in
                value.flatMap { $0.isEmpty ? nil : Activity.Line(label: label, value: $0, mono: mono) }
            }
            self.init(
                id: grant.id, api: api, kind: .grant, who: grant.env, title: grant.capability?.summary ?? "", permissions: [],
                approved: grant.approved, at: at, asked: grant.createdAt.flatMap(Timestamp.date),
                why: grant.why ?? grant.note, from: grant.requestedFrom,
                subtitle: AgentKind(name: grant.env).title.map { String(localized: "\($0) session") },
                fields: lines, worst: grant.capability?.worst.flatMap { $0.isEmpty ? nil : $0 }, tier: grant.capability?.tier,
                capability: grant.capability?.name, task: grant.title, spend: grant.spend
            )
        }
        by = grant.decider
        lapsed = grant.lapsed ? true : nil
    }

    // A product request as it was asked, and how the provisioner says it ended; nil while it still waits. `here` is
    // whether this phone decided it.
    init?(_ waiting: WaitingProductRequest, answer: ProductRequest, api: String, here: Bool) {
        guard let outcome = answer.outcome() else { return nil }
        let request = waiting.request
        self.init(
            id: waiting.id, api: api, kind: .product, who: request.requestedBy ?? request.product, title: request.product,
            permissions: [], approved: outcome == .approved || outcome == .failed,
            at: here ? .now : (outcome == .lapsed ? answer.expiresAt : answer.decidedAt).flatMap(Timestamp.date) ?? .now,
            asked: request.createdAt.flatMap(Timestamp.date), why: request.note, code: waiting.code,
            subtitle: String(localized: "Product token request"),
            fields: when(request.createdAt).map { [Activity.Line(label: "Asked", value: $0)] },
            product: request, failure: outcome == .failed ? answer.error ?? "" : nil
        )
        guard !here else { return }
        by = answer.decidedBy.map(DecidedGrant.name)
        lapsed = outcome == .lapsed ? true : nil
    }

    var kindTitle: String {
        switch kind {
        case .deploy: String(localized: "Deploy")
        case .product: String(localized: "Product token request")
        case .grant: isCapability ? String(localized: "Capability") : String(localized: "Credentials")
        }
    }

    // How it ended, by whom and when.
    func ending(_ date: Date.FormatStyle.DateStyle) -> LocalizedStringKey {
        let time = at.formatted(date: date, time: .shortened)
        if lapsed == true { return "Nobody answered · \(time)" }
        if failure != nil { return "Approved, but it failed · \(time)" }
        if let by { return approved ? "\(by) approved · \(time)" : "\(by) rejected · \(time)" }
        return approved ? "You approved · \(time)" : "You rejected · \(time)"
    }
    var endingSymbol: String { lapsed == true ? "clock.fill" : failure != nil ? "exclamationmark.triangle.fill" : approved ? "checkmark.circle.fill" : "xmark.circle.fill" }
    var endingColor: Color { lapsed == true ? Theme.muted : failure != nil ? Theme.danger : approved ? Theme.green : Theme.danger }

    // The line a decision shows, in today's language: a grant's is made again from what it gave.
    // A capability's line is what approving it does, kept as the title. An entry kept with no title (a capability
    // approved before the app read what it does) names the capability from its profile, so the card is never empty.
    var headline: String {
        if kind == .grant && !isCapability && !permissions.isEmpty { return Activity.summary(permissions) }
        if !title.trimmingCharacters(in: .whitespaces).isEmpty { return title }
        if let profile = fields?.first(where: { $0.label == "Profile" })?.value, profile.hasPrefix("cap:") {
            return String(localized: "Capability \(String(profile.dropFirst(4)))")
        }
        return kind == .deploy ? String(localized: "Deploy") : String(localized: "Credentials")
    }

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
        // A link opened after its request was decided or lapsed: say which, in the app's language, so an old link
        // does not read like a broken one.
        switch code {
        case "request_already_approved":
            return String(localized: "This request was already approved. There is nothing left to do here.")
        case "request_rejected":
            return String(localized: "This request was rejected. If the agent still needs it, it has to ask again.")
        case "request_lapsed":
            return String(localized: "This request waited too long without an answer and expired. Ask the agent for a new link.")
        case "check_code_unknown":
            return String(localized: "No waiting request has this check code. Check it against the one the agent shows.")
        case "needs_owner":
            return String(localized: "Confirm it, and it goes to an owner for approval.")
        case "not_yours":
            return String(localized: "This environment is not yours. Its own person or an owner decides.")
        default:
            return message ?? code ?? "HTTP \(status)"
        }
    case SignError.biometry(let reason):
        return reason
    case IssuerError.unreadable, IssuerError.notAnIssuer:
        return String(localized: "This address did not answer like a Shipkey issuer.")
    default:
        return error.localizedDescription
    }
}

// The symbol and color of an error: a request already decided or lapsed is not a failure, so it does not look like one.
func look(of error: Error) -> (String?, Color) {
    guard case IssuerError.api(let status, let code, _) = error else { return (nil, Theme.danger) }
    switch code {
    case "request_already_approved": return ("checkmark.seal.fill", Theme.green)
    case "request_rejected": return ("xmark.seal.fill", Theme.muted)
    case "request_lapsed": return ("clock.badge.xmark", Theme.warn)
    case "check_code_unknown": return ("questionmark.circle.fill", Theme.warn)
    case "needs_owner": return ("person.badge.key.fill", Theme.warn)
    default: return (status == 429 ? "hourglass" : nil, status == 429 ? Theme.warn : Theme.danger)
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
    @State private var unlocked = true     // the lock has opened: what was decided shows under it
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // From the moment a signature is asked for, the request gives way to the lock, as on a card in the chat: the
        // key probes it while the passkey is asked for, turns it once the issuer took the signature, or will not turn.
        let signing = session.phase != .still
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                // The gateway is already named behind the sheet; one that is not paired says so here.
                if !session.known && !signing { IssuerHeader(name: session.deployment?.name, host: session.link.host, known: false) }
                if signing { SigningStage(phase: session.phase, decision: session.decision) }
                if !signing || (session.phase == .done && unlocked) {
                    content.transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                if let problem = session.problem {
                    Notice(text: problem, color: session.problemColor, icon: session.problemIcon)
                        .padding(.top, signing ? 0 : 24)
                }
            }
            .padding(.top, 2)
            .screen()
        }
        .background(Theme.background)
        .navigationTitle(title)
        .onChange(of: session.phase) { _, phase in
            unlocked = phase != .done
            Task {
                switch phase {
                case .done:
                    // What was decided comes up once the key has turned and the ring has gone out.
                    try? await Task.sleep(for: .seconds(1.6))
                    withAnimation(.easeOut(duration: 0.35)) { unlocked = true }
                case .failed:
                    // The key comes back out; then the request is there again to decide.
                    try? await Task.sleep(for: .seconds(1.5))
                    if session.phase == .failed { withAnimation(.easeOut(duration: 0.25)) { session.phase = .still } }
                default:
                    break
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            let browserOffered = session.offerBrowser || !session.nativePasskey
            if (deciding && !signing) || browserOffered {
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
        // Close sits in a row of its own above the request, so a card that starts at the top is not under it.
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
                        .frame(width: 30, height: 30).background(Theme.raised, in: Circle())
                }
                .accessibilityLabel(Text("Close"))
            }
            .padding(.trailing, Theme.margin).padding(.top, 12).padding(.bottom, 4)
        }
        .sheet(isPresented: $browser) { SafariView(url: session.link.url).ignoresSafeArea() }
    }
}

// The lock, large, in the middle of an approval sheet while a decision is signed, and what it is doing under it.
struct SigningStage: View {
    let phase: SigningMark.Phase
    var decision = Decision.approve

    var body: some View {
        VStack(spacing: 18) {
            SigningMark(phase: phase, size: 96)
            Group {
                switch phase {
                case .done: Text(decision == .confirm ? "Confirmed" : "Approved").foregroundStyle(Theme.green)
                case .failed: Text("Not signed").foregroundStyle(Theme.danger)
                default: Text("Waiting for your signature").foregroundStyle(Theme.muted)
                }
            }
            .font(.headline)
            .contentTransition(.opacity)
            .animation(.easeOut(duration: 0.25), value: phase)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 36)
        .padding(.bottom, 12)
        .accessibilityElement(children: .combine)
    }
}

// Between a member and the owners: who has said yes, and who is next. Nothing where one person decides alone.
struct ApprovalStep: View {
    let approval: ApprovalState
    let member: Bool            // this phone's person is one: the request is their own

    var body: some View {
        if approval.needs == "owner", member || approval.person != nil {
            Label { text } icon: { Image(systemName: approval.confirmed ? "person.fill.checkmark" : "person.badge.key.fill") }
                .font(.footnote).foregroundStyle(approval.confirmed ? Theme.green : Theme.warn)
                .labelStyle(TightLabel())
        } else if !member, let person = approval.person {
            Label { Text(verbatim: person) } icon: { Image(systemName: "person.fill") }
                .font(.footnote).foregroundStyle(Theme.muted).labelStyle(TightLabel())
        }
    }

    private var text: Text {
        if member { return Text(approval.confirmed ? "You confirmed this. An owner approves next." : "Confirm it, and it goes to an owner for approval.") }
        let person = approval.person ?? ""
        return approval.confirmed ? Text("\(person) confirmed this. It needs your approval.") : Text("\(person) has not confirmed this yet.")
    }
}

// Reject and Approve as the system draws them: glass on iOS 26 and later, bordered before.
struct DecisionButtons: View {
    let working: Bool
    let canApprove: Bool
    var arrived = true                  // false until the request is here: neither button can be pressed before that
    var yes: Decision? = .approve       // what this person may say yes with; nil: they have, and an owner is next
    let decide: (Decision) -> Void

    // The buttons in their place while the request is still coming: there is nothing to decide yet.
    static var waiting: DecisionButtons { DecisionButtons(working: false, canApprove: false, arrived: false) { _ in } }

    var body: some View {
        HStack(spacing: 12) {
            Button(role: .destructive) { decide(.reject) } label: {
                Text("Reject").frame(maxWidth: .infinity)
            }
            .nativeButton(prominent: false)
            .foregroundStyle(.red)
            .disabled(working || !arrived)
            .opacity(arrived ? 1 : 0.4)        // its red does not dim by itself
            if let yes {
                Button { decide(yes) } label: {
                    Group {
                        if working { ProgressView() } else { Label(yes == .confirm ? "Confirm" : "Approve", systemImage: Biometry.symbol) }
                    }
                    .frame(maxWidth: .infinity)
                }
                .nativeButton(prominent: true)
                .tint(.green)
                .disabled(working || !arrived || !canApprove)
            }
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
