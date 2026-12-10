import SwiftUI
import ShipkeyKit

// The first tab: the gateway as a group chat. The shipkey mark sits on top with the gateway's name under it; the agents
// that hold credentials from it are the members, each saying what it asks for and what was decided before. Nobody
// talks here: there is no agent behind the chat, only requests and decisions.
struct GatewayTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        ZStack(alignment: .top) {
            if let gateway = model.gateway {
                GatewayChat(issuer: gateway).id(gateway.api)
            } else {
                GatewayWelcome()
            }
            GatewayHeader()
            if model.gateway != nil { AgentSidebar() }
        }
        .background(Theme.background)
        .toolbar(.hidden, for: .navigationBar)
        // The agents' list takes the whole height: the tab bar steps aside while it is open.
        .toolbar(model.agentsOpen ? .hidden : .visible, for: .tabBar)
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
        case .done(let entry): "a-" + entry.id
        case .grant(let grant): "g-" + grant.id
        case .deploy(let deploy): "d-" + deploy.id
        case .product(let waiting): "p-" + waiting.id
        }
    }

    var waits: Bool {
        if case .done = self { return false }
        return true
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

    // Everything the gateway's chat shows, oldest first.
    @MainActor
    static func all(_ model: AppModel, at api: String) -> [FeedItem] {
        let inbox = model.inbox(api)
        let waiting = Set((inbox?.grants.map(\.id) ?? []) + (inbox?.deploys.map(\.id) ?? []))
        var items = model.activity(at: api).filter { !waiting.contains($0.id) }.map(FeedItem.done)
        items += (inbox?.grants ?? []).map(FeedItem.grant)
        items += (inbox?.deploys ?? []).map(FeedItem.deploy)
        items += model.productRequests(api).map(FeedItem.product)
        return items.sorted { $0.date < $1.date }
    }

    var date: Date {
        switch self {
        case .done(let entry): entry.at
        case .grant(let grant): Timestamp.date(grant.createdAt) ?? .now
        case .deploy(let deploy): Timestamp.date(deploy.createdAt) ?? .now
        case .product(let waiting): waiting.request.createdAt.flatMap(Timestamp.date) ?? .now
        }
    }
}

struct GatewayChat: View {
    let issuer: PairedIssuer
    @Environment(AppModel.self) private var model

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
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 16)
            }
            .defaultScrollAnchor(.bottom)
            .underHeader()
            .refreshable { await model.refresh() }
            // "N waiting for you" was tapped, here or on the Keys tab: the oldest request that waits comes into
            // view, under the header.
            .task(id: model.jumpToWaiting) {
                guard model.jumpToWaiting else { return }
                try? await Task.sleep(for: .milliseconds(150))
                if let first = items.first(where: \.waits) {
                    withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(first.id, anchor: UnitPoint(x: 0.5, y: 0.3)) }
                }
                model.jumpToWaiting = false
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

// A decision made before: what was asked, and one line for how it ended.
private struct HistoryMessage: View {
    let entry: Activity
    @Environment(AppModel.self) private var model

    var body: some View {
        Message(who: entry.who, deploy: entry.kind == .deploy) {
            Eyebrow(text: entry.kind == .deploy ? Text("Deploy") : entry.isCapability ? Text("Capability") : Text("Credentials"))
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let tier = entry.tier { TierDot(tier: tier) }
                Text(entry.headline).font(.callout.weight(.semibold)).foregroundStyle(Theme.text)
            }
            if !entry.permissions.isEmpty { PermissionTiles(items: entry.permissions, size: 30) }
            // Why it was asked, as the card said while it waited.
            if entry.kind == .grant, let why = entry.why, !why.isEmpty {
                Text("“\(why)”").font(.footnote).foregroundStyle(Theme.text.opacity(0.7)).lineLimit(2)
            }
            Label {
                Text(entry.approved ? "You approved · \(entry.at.formatted(date: .omitted, time: .shortened))" : "You rejected · \(entry.at.formatted(date: .omitted, time: .shortened))")
            } icon: {
                Image(systemName: entry.approved ? "checkmark.circle.fill" : "xmark.circle.fill")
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
        Message(who: grant.env) {
            Eyebrow(text: Text("Waiting for you · \(Timestamp.date(grant.createdAt)?.formatted(.relative(presentation: .named)) ?? "")"), color: Theme.warn)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let tier = request?.capability?.tier { TierDot(tier: tier) }
                Text(request?.capability?.summary ?? (permissions.isEmpty ? String(localized: "Asks for credentials") : Activity.summary(permissions)))
                    .font(.callout.weight(.semibold)).foregroundStyle(Theme.text)
            }
            if !permissions.isEmpty { PermissionTiles(items: permissions, size: 32) }
            if let why = grant.why ?? grant.note, !why.isEmpty {
                Text("“\(why)”").font(.footnote).foregroundStyle(Theme.text.opacity(0.7)).lineLimit(2)
            }
            if let link = model.link(for: grant, at: issuer) {
                // A new environment's approval answers with its key, once: that is shown on the whole request, so
                // approving one opens it rather than deciding here.
                let enrolls = request?.anonymous == true || request?.enrolled == true
                InlineDecision(link: link, canApprove: request?.manifestCurrent ?? false, approveInFull: enrolls) { session, decision in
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
            Text("Deploy \(deploy.repository)").font(.callout.weight(.semibold)).foregroundStyle(Theme.text)
            Chips(items: [String(deploy.sha.prefix(7))] + (deploy.ref.map { [$0.replacingOccurrences(of: "refs/heads/", with: "")] } ?? []))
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

    private var request: ProductRequest { waiting.request }

    var body: some View {
        Message(who: request.requestedBy ?? request.product) {
            Eyebrow(text: Text("Product token request · \(request.createdAt.flatMap(Timestamp.date)?.formatted(.relative(presentation: .named)) ?? "")"), color: Theme.warn)
            Text(verbatim: request.product).font(.callout.weight(.semibold)).foregroundStyle(Theme.text)
            if let note = request.note, !note.isEmpty {
                Text(verbatim: note).font(.footnote).foregroundStyle(Theme.text.opacity(0.85))
            }
            Chips(items: lines)
            if let problem { Text(problem).font(.caption).foregroundStyle(Theme.danger) }
            HStack(spacing: 8) {
                if phase == .still {
                    Button { Task { await run(.reject) } } label: { Text("Reject") }
                        .buttonStyle(CapsuleButtonStyle())
                    Button { Task { await run(.approve) } } label: { Label("Approve", systemImage: Biometry.symbol) }
                        .buttonStyle(CapsuleButtonStyle(primary: true))
                } else {
                    SigningMark(phase: phase, size: 26)
                    Text(phase == .done ? "Approved" : phase == .failed ? "Not signed" : "Waiting for your signature")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(phase == .done ? Theme.green : phase == .failed ? Theme.danger : Theme.muted)
                }
            }
            .padding(.top, 2)
        }
    }

    // What the plan holds, short: where the token goes, which providers, for how long, and what else it sets up.
    private var lines: [String] {
        var out: [String] = []
        if let worker = request.worker { out.append(request.secretName.map { "\(worker) → \($0)" } ?? worker) }
        if let providers = request.providers, !providers.isEmpty { out.append(providers.joined(separator: ", ")) }
        if let days = request.days { out.append(String(localized: "\(days) days")) }
        if let app = request.apple?.name ?? request.apple?.bundleId { out.append("iOS · \(app)") }
        if let domain = request.domain?.name { out.append([domain, request.domain?.total.map { "\($0) \(request.domain?.currency ?? "")" }].compactMap { $0 }.joined(separator: " · ")) }
        if let email = request.email?.name { out.append("✉︎ \(email)") }
        return out
    }

    private func run(_ decision: Decision) async {
        problem = nil
        phase = .waiting
        do {
            _ = try await model.decideProduct(waiting, decision, at: issuer.api)
            phase = .done
        } catch SignError.notHere {
            phase = .still
            if let link = waiting.approveUrl.flatMap(URL.init(string:)) { openURL(link) }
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
    var approveInFull = false        // Approve opens the whole request instead (it has something to show after)
    let decide: (ApprovalSession, Decision) async -> Bool
    @Environment(AppModel.self) private var model
    @State private var session: ApprovalSession?

    var body: some View {
        let session = session ?? ApprovalSession(link: link, model: model)
        HStack(spacing: 8) {
            if session.phase == .still {
                Button { Task { await run(session, .reject) } } label: { Text("Reject") }
                    .buttonStyle(CapsuleButtonStyle())
                Button { Task { await run(session, .approve) } } label: { Label("Approve", systemImage: Biometry.symbol) }
                    .buttonStyle(CapsuleButtonStyle(primary: true))
                    .disabled(!canApprove)
            } else {
                SigningMark(phase: session.phase, size: 26)
                Text(session.phase == .done ? "Approved" : session.phase == .failed ? "Not signed" : "Waiting for your signature")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(session.phase == .done ? Theme.green : session.phase == .failed ? Theme.danger : Theme.muted)
            }
        }
        .padding(.top, 2)
        .onAppear { if self.session == nil { self.session = session } }
    }

    private func run(_ session: ApprovalSession, _ decision: Decision) async {
        guard session.nativePasskey, !(approveInFull && decision == .approve) else {
            model.show(link)
            return
        }
        let ok = await decide(session, decision)
        if !ok {
            if session.offerBrowser || session.problem != nil { model.show(link) }
            try? await Task.sleep(for: .seconds(1))
            session.phase = .still
        }
    }
}

// A short capsule on a card: the way out first, the primary last.
struct CapsuleButtonStyle: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 15)
            .frame(height: 34)
            .foregroundStyle(primary ? Color.black : Theme.text)
            .background(primary ? Theme.green : Color.white.opacity(0.1), in: Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}

// Not paired yet: one thing to do, and the two ways to do it.
struct GatewayWelcome: View {
    @Environment(AppModel.self) private var model

    private var canPairHere: Bool {
        !model.passkeyDomain.isEmpty && (model.passkeyDomain != "issuer.example.com" || model.demo)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                Color.clear.frame(height: 110)
                Card {
                    Hero(icon: "bell.badge.fill", title: Text("Get told when something waits"))
                    Text("Pair this iPhone with your gateway: agents' requests show up here as a chat, and a notification tells you. Approving still takes your passkey.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                    if canPairHere {
                        Button { model.open("https://\(model.demo ? Demo.host : model.passkeyDomain)/pair") } label: {
                            Label("Pair this iPhone", systemImage: "link")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        Button { model.scanning = true } label: { Label("Scan a QR code", systemImage: "qrcode.viewfinder") }
                            .buttonStyle(QuietButtonStyle())
                    } else {
                        Button { model.scanning = true } label: { Label("Scan a QR code", systemImage: "qrcode.viewfinder") }
                            .buttonStyle(PrimaryButtonStyle())
                    }
                }
                if !model.demo && !model.demoHost.isEmpty {
                    Card {
                        Hero(icon: "play.circle.fill", title: Text("No gateway yet?"))
                        Text("Pair with a demo gateway to see what the app does. Its requests are made up: nothing is sent to anyone's agents and nothing is signed.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                        Button { model.open("https://\(model.demoHost)/pair") } label: { Label("Try the demo gateway", systemImage: "play.fill") }
                            .buttonStyle(QuietButtonStyle())
                    }
                }
                if model.demo {
                    Block(title: "Try it", spacing: 10) {
                        Button { model.open(Demo.grantLink) } label: {
                            Row(icon: "key.horizontal.fill", title: Text("An agent asks for credentials"), chevron: true)
                        }
                        Rule()
                        Button { model.open(Demo.deployLink) } label: {
                            Row(icon: "shippingbox.fill", title: Text("A deploy waits for a yes"), chevron: true)
                        }
                    }
                    .buttonStyle(RowButtonStyle())
                }
                Text("Shipkey is open source. It keeps no account and no keys: a decision is signed by your passkey and checked by your own issuer.")
                    .font(.caption).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
            }
            .screen()
        }
        .underHeader()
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
