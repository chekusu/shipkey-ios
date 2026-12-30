import SwiftUI
import ShipkeyKit

// The first tab: the gateway as a group chat. The shipkey mark sits on top with the gateway's name under it; the agents
// that hold credentials from it are the members, each saying what it asks for and what was decided before. Nobody
// talks here: there is no agent behind the chat, only requests and decisions.
struct GatewayTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack(alignment: .top) {
            if let gateway = model.gateway {
                GatewayChat(issuer: gateway).id(gateway.api)
                GatewayHeader()
                AgentSidebar()
            } else {
                GatewayWelcome()
            }
        }
        .background(model.gateway == nil ? Color.black : Theme.background)
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(model.gateway == nil || model.agentsOpen ? .hidden : .visible, for: .tabBar)
    }
}

// The top, as every Sandbank app draws it (the SDK's AssistantHeader): the mark on a round pane of glass, and tucked
// under it a capsule of glass with the gateway's name, which turns into a notice while something waits. A tap on the
// notice goes to what waits, in the chat; a tap on the name opens the gateways (which show each one's host: under the
// name it had no band behind it and the chat ran through it). The scanner is at the right, on glass too.
struct GatewayHeader: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let waiting = model.gatewayAPI.map(model.waiting(at:)) ?? 0
        VStack(spacing: 0) {
            Button(action: { tap(waiting) }) {
                // The name tucks under the mark, as one: the mark in front, over the top of the capsule.
                VStack(spacing: -4) {
                    SigningMark(size: 42, ring: false)
                        .frame(width: 60, height: 60)
                        .shipkeyGlass(in: Circle())
                        .overlay(alignment: .topTrailing) {
                            if waiting > 0 {
                                Circle().fill(Color.red).frame(width: 12, height: 12)
                                    .overlay(Circle().strokeBorder(Theme.background, lineWidth: 2))
                            }
                        }
                        .zIndex(1)
                    nameLabel(waiting)
                }
                .padding(.horizontal, 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(waiting > 0 ? Text("Shows what waits for you") : Text("Switches or disconnects gateways"))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 2)
        .padding(.bottom, 34)
        .overlay(alignment: .topLeading) {
            if model.gateway != nil && model.tab == .issuer {
                // While the chat shows one agent, the button wears its face: the list says which, and "Everything" undoes it.
                Button { withAnimation(.snappy(duration: 0.3)) { model.agentsOpen = true } } label: {
                    Group {
                        if let who = model.agentFilter {
                            AgentAvatar(name: who, size: 40, deploy: FeedItem.all(model, at: model.gatewayAPI ?? "").contains { $0.who == who && $0.isDeploy })
                        } else {
                            Image(systemName: "sidebar.left").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text)
                                .frame(width: 40, height: 40)
                                .shipkeyGlass(in: Circle(), interactive: true)
                        }
                    }
                    .contentTransition(.opacity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.agentFilter.map { Text("Agents, showing \($0) only") } ?? Text("Agents"))
                .padding(.leading, Theme.margin)
                .padding(.top, 12)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { model.scanning = true } label: {
                Image(systemName: "qrcode.viewfinder").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.green)
                    .frame(width: 40, height: 40)
                    .shipkeyGlass(in: Circle(), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Scan a QR code"))
            .padding(.trailing, Theme.margin)
            .padding(.top, 12)
        }
    }

    // The capsule under the mark (the SDK's AssistantNameLabel): the text colour on glass, one line, never wider than
    // 240 points. While something waits it says so in place of the name, with a small dot.
    private func nameLabel(_ waiting: Int) -> some View {
        WidthCap(240) {
            HStack(spacing: 6) {
                if waiting > 0 {
                    Circle().fill(Theme.warn).frame(width: 7, height: 7)
                    Text("\(waiting) waiting for you")
                } else if let gateway = model.gateway {
                    Text(gateway.name).lineLimit(1).truncationMode(.tail)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).opacity(0.6)
                } else {
                    Text("Pair a gateway")
                }
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
        }
        .shipkeyGlass(in: Capsule())
        .contentTransition(.opacity)
        .animation(.easeInOut(duration: 0.25), value: waiting)
    }

    private func tap(_ waiting: Int) {
        if waiting > 0 {
            model.tab = .issuer
            model.path = []
            model.agentFilter = nil
            model.jumpToWaiting = true
        } else if model.gateway != nil {
            model.gatewayMenu = true
        } else {
            model.scanning = true
        }
    }
}

// Its one view as wide as it wants, never wider than `width`: a frame with a maximum would stretch the capsule to it.
// From the Sandbank SDK's AssistantHeader.
private struct WidthCap: Layout {
    let width: CGFloat

    init(_ width: CGFloat) { self.width = width }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        return view.sizeThatFits(ProposedViewSize(width: min(proposal.width ?? width, width), height: proposal.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

// One line of the chat: a decision made before, or a request that waits.
enum FeedItem: Identifiable {
    case done(Activity)
    case grant(InboxGrant)
    case deploy(InboxDeploy)
    case product(WaitingProductRequest)

    var id: String {
        switch self {
        // One id for a request and for what was decided on it: the card changes where it stands.
        case .done(let entry): "r-" + entry.id
        case .grant(let grant): "r-" + grant.id
        case .deploy(let deploy): "r-" + deploy.id
        case .product(let waiting): "r-" + waiting.id
        }
    }

    // Whether it waits for this phone's person: not what a member confirmed, which an owner approves next.
    func waits(at inbox: Inbox?) -> Bool {
        switch self {
        case .done: false
        case .grant(let grant): inbox?.waitsForMe(grant) ?? true
        case .deploy, .product: true
        }
    }

    // Whose it is: the agent (environment) that asked, or the deploy rule. A product request names who asked for it.
    var who: String {
        switch self {
        case .done(let entry): entry.who
        case .grant(let grant): grant.env
        case .deploy(let deploy): deploy.rule
        case .product(let waiting): waiting.request.requestedBy ?? waiting.request.product
        }
    }

    // What it was for, in the agent's words. A deploy has none.
    var task: String? {
        switch self {
        case .done(let entry): entry.kind == .deploy ? nil : entry.summary.purpose
        case .grant(let grant): grant.summary.purpose
        case .deploy: nil
        case .product(let waiting): waiting.request.note
        }
    }

    var isDeploy: Bool {
        switch self {
        case .done(let entry): entry.kind == .deploy
        case .deploy: true
        default: false
        }
    }

    var approved: Bool {
        if case .done(let entry) = self { return entry.approved }
        return false
    }

    // Everything the gateway's chat shows, by when it was asked, oldest first: a decision does not move its card.
    @MainActor
    static func all(_ model: AppModel, at api: String) -> [FeedItem] {
        let inbox = model.inbox(api)
        let waiting = Set((inbox?.grants.map(\.id) ?? []) + (inbox?.deploys.map(\.id) ?? []) + model.productRequests(api).map(\.id))
        var items = model.activity(at: api).filter { !waiting.contains($0.id) }.map(FeedItem.done)
        items += (inbox?.grants ?? []).map(FeedItem.grant)
        items += (inbox?.deploys ?? []).map(FeedItem.deploy)
        items += model.productRequests(api).map(FeedItem.product)
        return items.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
    }

    var date: Date {
        switch self {
        case .done(let entry): entry.asked ?? entry.at
        case .grant(let grant): Timestamp.date(grant.createdAt) ?? .now
        case .deploy(let deploy): Timestamp.date(deploy.createdAt) ?? .now
        case .product(let waiting): waiting.request.createdAt.flatMap(Timestamp.date) ?? .now
        }
    }
}

struct GatewayChat: View {
    let issuer: PairedIssuer
    @Environment(AppModel.self) private var model

    private static let latest = "latest"    // the end of the chat, to scroll to

    // With an agent chosen on the left, only its requests and decisions.
    private var items: [FeedItem] {
        let all = FeedItem.all(model, at: issuer.api)
        guard let who = model.agentFilter else { return all }
        return all.filter { $0.who == who }
    }

    var body: some View {
        let items = items
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    Color.clear.frame(height: 128)
                    if items.isEmpty {
                        quiet
                    }
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index == 0 || !Calendar.current.isDate(items[index - 1].date, inSameDayAs: item.date) {
                            DaySeparator(date: item.date)
                        }
                        switch item {
                        case .done(let entry): HistoryMessage(entry: entry)
                        case .grant(let grant): PendingGrant(grant: grant, issuer: issuer)
                        case .deploy(let deploy): PendingDeploy(deploy: deploy, issuer: issuer)
                        case .product(let waiting): PendingProduct(waiting: waiting, issuer: issuer)
                        }
                    }
                    if let problem = model.inboxProblem(issuer.api) {
                        Notice(text: problem, color: Theme.warn)
                    } else if let note = pushNote {
                        Text(note).font(.caption).foregroundStyle(Theme.muted).frame(maxWidth: .infinity).multilineTextAlignment(.center)
                    }
                    Color.clear.frame(height: 4).id(Self.latest)
                }
                .padding(.horizontal, 14)
            }
            .defaultScrollAnchor(.bottom)
            .underHeader()
            .refreshable { await model.refresh() }
            // "N waiting for you" was tapped, here or on the Keys tab: the newest request that waits comes into
            // view, under the header.
            .task(id: model.jumpToWaiting) {
                guard model.jumpToWaiting else { return }
                try? await Task.sleep(for: .milliseconds(150))
                if let newest = items.last(where: { $0.waits(at: model.inbox(issuer.api)) }) {
                    withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(newest.id, anchor: UnitPoint(x: 0.5, y: 0.3)) }
                }
                model.jumpToWaiting = false
            }
            .onChange(of: model.jumpToLatest) {
                withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(Self.latest, anchor: .bottom) }
            }
            // A product request's link was opened: that request comes into view.
            .task(id: model.focusedProduct) {
                guard let id = model.focusedProduct else { return }
                try? await Task.sleep(for: .milliseconds(150))
                withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo("r-" + id, anchor: UnitPoint(x: 0.5, y: 0.3)) }
                model.focusedProduct = nil
            }
        }
    }

    private var quiet: some View {
        VStack(spacing: 6) {
            Image(systemName: "bubble.left.and.bubble.right").font(.title2).foregroundStyle(Theme.muted)
            Text("Nothing here yet").font(.callout.weight(.semibold)).foregroundStyle(Theme.text)
            Text("When an agent asks this gateway for credentials, it says so here and you approve in the chat.")
                .font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 120)
        .padding(.horizontal, 24)
    }

    // Why no notification comes, when none does.
    private var pushNote: LocalizedStringKey? {
        guard let inbox = model.inbox(issuer.api) else { return nil }
        if inbox.pushConfigured == false { return "This issuer has no push key, so it sends no notifications. Pull down to refresh." }
        if inbox.device.push != true { return "Notifications are off for this iPhone. Turn them on in Settings to be told when a request arrives." }
        return nil
    }
}

private struct DaySeparator: View {
    let date: Date

    var body: some View {
        Group {
            if Calendar.current.isDateInToday(date) {
                Text("Today \(date.formatted(date: .omitted, time: .shortened))")
            } else if Calendar.current.isDateInYesterday(date) {
                Text("Yesterday")
            } else {
                Text(date.formatted(.dateTime.month(.abbreviated).day()))
            }
        }
        .font(.caption).foregroundStyle(Theme.muted)
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }
}

// An agent's message: its face, its name, and a card under it.
private struct Message<Content: View>: View {
    let who: String
    var deploy = false
    var session: String? = nil      // which of the sessions that share this environment
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            AgentAvatar(name: who, deploy: deploy)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(who).font(.caption.monospaced()).foregroundStyle(Theme.text.opacity(0.8)).lineLimit(1)
                    if deploy {
                        Text(verbatim: "·").foregroundStyle(Theme.muted)
                        Text("Deploy").font(.caption).foregroundStyle(Theme.muted)
                    } else if let title = AgentKind(name: who).title {
                        Text(verbatim: "· \(title)").font(.caption).foregroundStyle(Theme.muted)
                    }
                }
                .padding(.leading, 4)
                if let session { SessionTag(session: session).padding(.leading, 4) }
                VStack(alignment: .leading, spacing: 8) { content }
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .frame(maxWidth: 300, alignment: .leading)
                    .background(Color(white: 0.11), in: UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 18, bottomTrailingRadius: 18, topTrailingRadius: 18, style: .continuous))
                    .overlay(UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 18, bottomTrailingRadius: 18, topTrailingRadius: 18, style: .continuous).stroke(Theme.line))
            }
            Spacer(minLength: 0)
        }
    }
}

// The small grey line on top of a card: what it is.
private struct Eyebrow: View {
    let text: Text
    var color = Theme.muted

    var body: some View { text.font(.caption).foregroundStyle(color) }
}

// What a request comes down to, in the order it is judged: the task, what it costs and where, then what it gives.
private struct RequestGlance: View {
    let summary: RequestSummary
    let gives: String
    let tier: String?
    let permissions: [Permission]
    let capability: Bool

    var body: some View {
        if let purpose = summary.purpose {
            Text(verbatim: purpose).font(.callout.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(3)
        } else {
            Text("No reason given").font(.callout.weight(.semibold)).foregroundStyle(Theme.warn)
        }
        if let spending = summary.spending { SpendLine(spending) }
        // A paid capability opens every paid route there is; the ones this task uses are above, the rest on the sheet.
        if summary.spending == nil || !capability {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let tier { TierDot(tier: tier) }
                Text(gives).font(.footnote).foregroundStyle(Theme.text.opacity(0.7)).lineLimit(2)
            }
            if !permissions.isEmpty { PermissionTiles(items: permissions, size: 30) }
        }
    }
}

// What a deploy card says, the same while it waits and once it is decided.
private struct DeployGlance: View {
    let repository: String
    let commit: String?
    let branch: String?
    let permissions: [Permission]

    var body: some View {
        Text("Deploy \(repository)").font(.callout.weight(.semibold)).foregroundStyle(Theme.text)
        Chips(items: [commit, branch].compactMap { $0 })
        if !permissions.isEmpty { PermissionTiles(items: permissions, size: 30) }
    }
}

// What a product request's card says, the same while it waits and once it is decided.
private struct ProductGlance: View {
    let request: ProductRequest

    var body: some View {
        Text(verbatim: request.product).font(.callout.weight(.semibold)).foregroundStyle(Theme.text)
        if let note = request.note, !note.isEmpty {
            Text(verbatim: note).font(.footnote).foregroundStyle(Theme.text.opacity(0.85))
        }
        ProductPlan(request: request)
    }
}

// What its plan holds: the price it pays, where the token goes, and what else it sets up.
struct ProductPlan: View {
    let request: ProductRequest

    var body: some View {
        if let domain = request.domain, let total = domain.total.flatMap(Double.init) {
            SpendLine(price: total, currency: domain.currency ?? "USD", place: Permission(icon: "globe", symbol: true, label: domain.name ?? ""))
        }
        Chips(items: lines)
    }

    // What the plan holds, short: where the token goes, which providers, for how long, and what else it sets up.
    private var lines: [String] {
        var out: [String] = []
        if let worker = request.worker { out.append(request.secretName.map { "\(worker) → \($0)" } ?? worker) }
        if let providers = request.providers, !providers.isEmpty { out.append(providers.joined(separator: ", ")) }
        if let days = request.days { out.append(String(localized: "\(days) days")) }
        if let audience = request.audience { out.append(audience) }
        if let app = request.apple?.name ?? request.apple?.bundleId { out.append("iOS · \(app)") }
        if let domain = request.domain?.name, request.domain?.total.flatMap(Double.init) == nil { out.append([domain, request.domain?.total.map { "\($0) \(request.domain?.currency ?? "")" }].compactMap { $0 }.joined(separator: " · ")) }
        if let email = request.email?.name { out.append("✉︎ \(email)") }
        out += request.other ?? []
        return out
    }
}

// A decision made before: what was asked, and one line for how it ended.
private struct HistoryMessage: View {
    let entry: Activity
    @Environment(AppModel.self) private var model

    var body: some View {
        let summary = entry.summary
        Message(who: entry.who, deploy: entry.kind == .deploy, session: entry.kind == .grant ? summary.session : nil) {
            Eyebrow(text: Text(entry.kindTitle))
            if entry.kind == .grant {
                RequestGlance(summary: summary, gives: entry.headline, tier: entry.tier, permissions: entry.permissions, capability: entry.isCapability)
            } else if let product = entry.product {
                ProductGlance(request: product)
            } else if let repository = entry.subtitle {
                DeployGlance(repository: repository, commit: entry.code, branch: entry.from, permissions: entry.permissions)
            } else {
                Text(entry.headline).font(.callout.weight(.semibold)).foregroundStyle(Theme.text)
                if !entry.permissions.isEmpty { PermissionTiles(items: entry.permissions, size: 30) }
            }
            Label {
                Text(entry.ending(.omitted))
            } icon: {
                Image(systemName: entry.endingSymbol)
            }
            .font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
        }
        .contentShape(Rectangle())
        .onTapGesture { model.presented = .activity(entry) }
    }
}

// A grant that waits: what it asks for as icons, and the decision right in the chat. A tap on the card opens the
// whole request.
private struct PendingGrant: View {
    let grant: InboxGrant
    let issuer: PairedIssuer
    @Environment(AppModel.self) private var model

    var body: some View {
        let request = model.detail(grant.code)
        let permissions = request?.manifest.map(Permissions.all) ?? []
        let summary = request?.summary ?? grant.summary
        let member = model.isMember(issuer.api)
        // The list is read again after a confirmation and the request is not, so the list says whether it was confirmed.
        let approval = request?.approval.map {
            ApprovalState(person: $0.person ?? grant.person, needs: $0.needs, confirmedBy: grant.confirmedBy ?? $0.confirmedBy, confirmedAt: grant.confirmedAt ?? $0.confirmedAt)
        }
        let asked = Timestamp.date(grant.createdAt)?.formatted(.relative(presentation: .named)) ?? ""
        let theirs = member && grant.confirmed
        let yes: Decision? = approval.map { $0.yes(member: member) } ?? .approve
        Message(who: grant.env, session: summary.session) {
            Eyebrow(text: theirs ? Text("Waiting for an owner · \(asked)") : yes == .confirm ? Text("Waiting for you to confirm · \(asked)") : Text("Waiting for you · \(asked)"), color: theirs ? Theme.muted : Theme.warn)
            RequestGlance(
                summary: summary,
                gives: request?.capability?.summary ?? (permissions.isEmpty ? String(localized: "Asks for credentials") : Activity.summary(permissions)),
                tier: request?.capability?.tier, permissions: permissions, capability: request?.capability != nil
            )
            if let approval { ApprovalStep(approval: approval, member: member) }
            if let link = model.link(for: grant, at: issuer) {
                // A new environment's approval answers with its key, once: that is shown on the whole request, so
                // approving one opens it rather than deciding here.
                let enrolls = request?.anonymous == true || request?.enrolled == true
                InlineDecision(link: link, canApprove: request?.manifestCurrent ?? false, yes: yes, approveInFull: enrolls) { session, decision in
                    guard let request else { return false }
                    let answer = await session.decide(
                        decision,
                        options: { try await session.client.options(grant: request.id, decision, code: grant.code) },
                        send: { try await session.client.decide(grant: request.id, decision, code: grant.code, credential: $0) }
                    )
                    if let answer { session.record(answer) }
                    return answer != nil
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if let link = model.link(for: grant, at: issuer) { model.show(link) } }
    }
}

private struct PendingDeploy: View {
    let deploy: InboxDeploy
    let issuer: PairedIssuer
    @Environment(AppModel.self) private var model

    var body: some View {
        Message(who: deploy.rule, deploy: true) {
            Eyebrow(text: Text("Waiting for you · \(Timestamp.date(deploy.createdAt)?.formatted(.relative(presentation: .named)) ?? "")"), color: Theme.warn)
            DeployGlance(repository: deploy.repository, commit: String(deploy.sha.prefix(7)),
                         branch: deploy.ref?.replacingOccurrences(of: "refs/heads/", with: ""),
                         permissions: Permissions.of(model.deployDetails[deploy.id]?.cloudflare ?? []))
            if let link = model.link(for: deploy, at: issuer) {
                InlineDecision(link: link, canApprove: true) { session, decision in
                    let answer = await session.decide(
                        decision,
                        options: { try await session.client.options(deploy: deploy.id, decision) },
                        send: { try await session.client.decide(deploy: deploy.id, decision, credential: $0) }
                    )
                    if let answer { session.record(answer) }
                    return answer != nil
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if let link = model.link(for: deploy, at: issuer) { model.show(link) } }
    }
}

// A product token request: who asked, for which product, what the plan holds, and Reject and Approve. Decided with
// a passkey at the gateway's provisioner; where this phone cannot sign, Approve opens the provisioner's page.
private struct PendingProduct: View {
    let waiting: WaitingProductRequest
    let issuer: PairedIssuer
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var phase: SigningMark.Phase = .still
    @State private var problem: String?
    @State private var rejected = false

    private var request: ProductRequest { waiting.request }
    private var page: URL? { waiting.approveUrl.flatMap(URL.init(string:)) }

    var body: some View {
        Message(who: request.requestedBy ?? request.product) {
            Eyebrow(text: Text("Product token request · \(request.createdAt.flatMap(Timestamp.date)?.formatted(.relative(presentation: .named)) ?? "")"), color: Theme.warn)
            ProductGlance(request: request)
            if !model.canApprove(waiting) {
                Text("Only part of this plan is shown here. Approve opens the page with all of it.").font(.caption).foregroundStyle(Theme.muted)
            }
            if let problem { Text(problem).font(.caption).foregroundStyle(Theme.danger) }
            HStack(spacing: 8) {
                if phase == .still && !rejected {
                    Button { Task { await run(.reject) } } label: { Text("Reject") }
                        .buttonStyle(CapsuleButtonStyle())
                    Button { Task { await run(.approve) } } label: { Label("Approve", systemImage: Biometry.symbol) }
                        .buttonStyle(CapsuleButtonStyle(primary: true))
                        .disabled(!model.canApprove(waiting) && page == nil)
                } else {
                    DecisionStatus(phase: phase, rejected: rejected)
                }
            }
            .frame(minHeight: CapsuleButtonStyle.height)
            .padding(.top, 2)
        }
    }

    private func run(_ decision: Decision) async {
        problem = nil
        phase = .waiting
        do {
            let answer = try await model.decideProduct(waiting, decision, at: issuer.api)
            // Approved, but the provisioner could not carry it out: the record says so too.
            if answer.outcome() == .failed { problem = answer.error }
            if decision == .reject { rejected = true } else { phase = .done }
        } catch SignError.notHere {
            phase = .still
            if let page { openURL(page) }
        } catch {
            phase = .failed
            problem = describe(error)
            try? await Task.sleep(for: .seconds(1))
            phase = .still
        }
    }
}

// Reject and Approve on a card, short capsules. While the signature is asked for, the mark takes their place and
// moves; once it went through, it unlocks. Where this phone cannot sign, Approve opens the request instead.
private struct InlineDecision: View {
    let link: ApprovalLink
    let canApprove: Bool
    var yes: Decision? = .approve    // Confirm for a member whose request an owner approves; nil once they have
    var approveInFull = false        // Approve opens the whole request instead (it has something to show after)
    let decide: (ApprovalSession, Decision) async -> Bool
    @Environment(AppModel.self) private var model
    @State private var session: ApprovalSession?
    @State private var rejected = false

    var body: some View {
        let session = session ?? ApprovalSession(link: link, model: model)
        HStack(spacing: 8) {
            if session.phase == .still && !rejected {
                Button { Task { await run(session, .reject) } } label: { Text("Reject") }
                    .buttonStyle(CapsuleButtonStyle())
                if let yes {
                    Button { Task { await run(session, yes) } } label: { Label(yes == .confirm ? "Confirm" : "Approve", systemImage: Biometry.symbol) }
                        .buttonStyle(CapsuleButtonStyle(primary: true))
                        .disabled(!canApprove)
                }
            } else {
                DecisionStatus(phase: session.phase, rejected: rejected, decision: session.decision)
            }
        }
        .frame(minHeight: CapsuleButtonStyle.height)
        .padding(.top, 2)
        .onAppear { if self.session == nil { self.session = session } }
    }

    private func run(_ session: ApprovalSession, _ decision: Decision) async {
        guard session.nativePasskey, !(approveInFull && decision == .approve) else {
            model.show(link)
            return
        }
        let ok = await decide(session, decision)
        if ok {
            rejected = decision == .reject
            // The card stays, now waiting for an owner: once that has shown, it can still be rejected.
            if decision == .confirm {
                try? await Task.sleep(for: .seconds(2))
                session.phase = .still
            }
        } else {
            if session.offerBrowser || session.problem != nil { model.show(link) }
            try? await Task.sleep(for: .seconds(1))
            session.phase = .still
        }
    }
}

// What stands where the buttons were, as tall as they are so the chat keeps still: the signature asked for, then how
// it ended, until the card becomes the record of it.
private struct DecisionStatus: View {
    let phase: SigningMark.Phase
    let rejected: Bool
    var decision = Decision.approve

    var body: some View {
        if rejected {
            Label("Rejected", systemImage: "xmark.circle.fill")
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.danger)
        } else {
            SigningMark(phase: phase, size: 26)
            Text(phase == .done ? (decision == .confirm ? "Confirmed" : "Approved") : phase == .failed ? "Not signed" : "Waiting for your signature")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(phase == .done ? Theme.green : phase == .failed ? Theme.danger : Theme.muted)
        }
    }
}

// A short capsule on a card: the way out first, the primary last.
struct CapsuleButtonStyle: ButtonStyle {
    static let height: CGFloat = 34
    var primary = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .fixedSize()        // else "Approve" is cut to "…" in Chinese
            .padding(.horizontal, 15)
            .frame(height: Self.height)
            .foregroundStyle(primary ? Color.black : Theme.text)
            .background(primary ? Theme.green : Color.white.opacity(0.1), in: Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}

// The gateways, from the bottom: a tap switches (when there is more than one), the icon at the end disconnects.
struct GatewayMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var disconnecting: PairedIssuer?
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.paired) { issuer in
                        HStack(spacing: 12) {
                            SigningMark(size: 30, ring: false).frame(width: 36, height: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(issuer.name).font(.body.weight(.medium)).foregroundStyle(Theme.text)
                                Text(issuer.host).font(.caption.monospaced()).foregroundStyle(Theme.muted)
                            }
                            Spacer(minLength: 8)
                            if model.paired.count > 1, issuer.api == model.gatewayAPI {
                                Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Theme.green)
                                    .accessibilityLabel(Text("Shown"))
                            }
                            Button { disconnecting = issuer } label: {
                                Image(systemName: "rectangle.portrait.and.arrow.right")
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger)
                                    .frame(width: 34, height: 34)
                                    .background(Theme.danger.opacity(0.14), in: Circle())
                            }
                            .buttonStyle(.borderless)
                            .disabled(working)
                            .accessibilityLabel(Text("Disconnect \(issuer.name)"))
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            guard model.paired.count > 1 else { return }
                            model.gatewayAPI = issuer.api
                            dismiss()
                        }
                    }
                } footer: {
                    Text(model.paired.count > 1
                         ? "Tap a gateway to show it. The icon at the end disconnects this iPhone from it."
                         : "The icon at the end disconnects this iPhone from the gateway. To add another, scan its QR code.")
                }
                Section {
                    Button {
                        dismiss()
                        model.scanning = true
                    } label: { Label("Pair another gateway", systemImage: "qrcode.viewfinder") }
                }
                let unpaired = model.issuers.filter { known in !model.paired.contains { $0.api == known.api } }
                if !unpaired.isEmpty {
                    Section("Used before") {
                        ForEach(unpaired) { issuer in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(issuer.name).foregroundStyle(Theme.text)
                                    Text(issuer.host).font(.caption.monospaced()).foregroundStyle(Theme.muted)
                                }
                                Spacer()
                                Button("Pair") {
                                    dismiss()
                                    model.open("\(issuer.api)/pair")
                                }
                                .buttonStyle(PillButtonStyle())
                            }
                            .swipeActions { Button("Forget", role: .destructive) { model.forget(issuer) } }
                        }
                    }
                }
                if let problem { Section { Text(problem).foregroundStyle(Theme.danger) } }
            }
            .scrollContentBackground(.hidden)
            .background(Color(white: 0.11))
            .navigationTitle(model.paired.count > 1 ? "Gateways" : "Gateway")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .alert("Disconnect this gateway?", isPresented: Binding(get: { disconnecting != nil }, set: { if !$0 { disconnecting = nil } }), presenting: disconnecting) { issuer in
                Button("Disconnect", role: .destructive) {
                    Task {
                        working = true
                        problem = await model.unpair(issuer.api)
                        working = false
                        if problem == nil, model.paired.isEmpty { dismiss() }
                    }
                }
            } message: { _ in
                Text("This iPhone will no longer list what waits there or get its notifications. Approval links keep working.")
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color(white: 0.11))
        .preferredColorScheme(.dark)
    }
}
