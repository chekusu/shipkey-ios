import Foundation
import Observation
import ShipkeyKit
import SwiftUI
import UIKit
import UserNotifications

// An issuer this device has approved something on before.
struct KnownIssuer: Codable, Hashable, Identifiable {
    var id: String { api }
    let name: String
    let host: String
    let api: String
    var lastUsed: Date
}

// An issuer this device is paired with: it may list what waits there and is told by push.
struct PairedIssuer: Codable, Hashable, Identifiable {
    var id: String { api }
    let name: String
    let host: String
    let api: String
    let origin: String
    let rpId: String
    let pairedAt: Date
}

// The two halves of the app: the issuer (what waits, who holds credentials) and the keys (this phone's own, and
// the password manager behind the gateway).
enum HomeTab: Hashable {
    case issuer
    case keys
}

// Something that happened at a gateway, kept on this phone for the group chat: who asked, for what, and what the
// owner decided here. An issuer tells a member's phone how an owner decided (Inbox.decided), and that is kept here too;
// an owner's phone is told of no decision made elsewhere, except on a product request it saw waiting.
struct Activity: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case grant, deploy, product }
    let id: String              // the request's id
    let api: String             // the gateway it was at
    let kind: Kind
    let who: String             // the environment (an agent) or the deploy rule
    let title: String           // what it asked for, in a few words
    let permissions: [Permission]
    let approved: Bool
    let at: Date
    var asked: Date? = nil          // when it was asked for, which is its place in the chat (missing on older entries)
    // What the request said, kept so the decision can be read again later (missing on entries from before).
    var why: String? = nil
    var from: String? = nil         // where the agent asked from, or the deploy's branch
    var code: String? = nil         // a grant's check code, a deploy's commit
    // The rest of what the approval sheet showed, kept so the record reads like the sheet did (missing on older entries).
    var subtitle: String? = nil         // "Claude session · Known agent", or the deploy's repository
    var groups: [Group]? = nil          // what it gave, by where it comes from, as the sheet grouped it
    var fields: [Line]? = nil           // the sheet's details: account, profile, commit, workflow…
    var lasts: String? = nil            // how long its credentials last: "12 hours", "10 minutes"
    var worst: String? = nil            // a capability's worst case, as the request said it
    var tier: String? = nil             // a capability's tier: green, yellow or red
    var capability: String? = nil       // the capability's name, when the request was for one
    var task: String? = nil             // what the agent called its task, when it did
    var spend: DeclaredSpend? = nil     // what it said it would spend, when it said so apart from its reason
    // Decided elsewhere, as the issuer told a member's phone. Neither is set for what was decided on this phone.
    var by: String? = nil               // who decided
    var lapsed: Bool? = nil             // nobody did, in time
    // A product request: what its plan held, and why it failed after it was approved, if it did.
    var product: ProductRequest? = nil
    var failure: String? = nil

    // Which session asked, what for and what it costs. Read from what was kept, so older entries say it too.
    var summary: RequestSummary {
        RequestSummary(title: task, why: why, note: fields?.first { $0.label == "Note" }?.value ?? why,
                       capability: capability, gateway: groups?.contains { $0.symbol == Manifest.Group.gatewaySymbol } == true, spend: spend)
    }

    // A check code as it is compared: letters and digits only, upper case ("ab12-cd34" is "AB12CD34").
    static func normalized(_ code: String) -> String {
        String(code.uppercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    // Whether it was a capability request: its name says so, or (entries kept before the name was) its tier.
    var isCapability: Bool { capability != nil || tier != nil }

    struct Group: Codable, Hashable {
        let title: String
        let symbol: String
        let items: [Permission]
    }

    struct Line: Codable, Hashable {
        let label: String
        let value: String
        var mono = false
        var link: String? = nil
    }
}

enum Route: Hashable {
    case link(ApprovalLink)
    case issuer(String)         // a paired issuer, by its api
    case vault(String)          // a paired issuer's password manager, by the issuer's api
    case approverKey
    case activity(Activity)     // a decision already made, to read again
}

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    var tab = HomeTab.issuer
    var path: [Route] = []          // what is open on the issuer tab: a request, or one issuer of several
    var keysPath: [Route] = []      // what is open on the keys tab
    var presented: Route?           // a request, over the gateway's chat (most of the screen, not a page of its own)
    var gatewayMenu = false         // the sheet that switches and disconnects gateways
    var agentsOpen = false          // the agents' list, from the left of the gateway's chat
    var agentFilter: String?        // the chat shows only this agent's (or deploy rule's) requests and decisions
    var jumpToWaiting = false       // "N waiting for you" was tapped: the chat scrolls to what waits, then sets it back
    var jumpToLatest = 0            // counts taps on the Gateway tab while it shows: each brings the chat to its newest
    var focusedProduct: String?     // a product request's link was opened: the chat scrolls to it, then sets it back
    private(set) var activity: [Activity] = []
    private(set) var details: [String: GrantRequest] = [:]     // a waiting grant's request, by its check code
    // The gateway the chat shows: the one chosen last, else the first paired.
    var gatewayAPI: String? {
        get { paired.first { $0.api == chosenGateway }?.api ?? paired.first?.api }
        set { chosenGateway = newValue; agentFilter = nil; store.set(newValue, forKey: "gateway.current") }
    }
    private var chosenGateway: String?
    var gateway: PairedIssuer? { gatewayAPI.flatMap(pairedIssuer) }
    var scanning = false            // the sheet that opens a request: the camera, a photo, or its link
    var problem: String?
    private(set) var issuers: [KnownIssuer] = []
    private(set) var paired: [PairedIssuer] = []
    private(set) var inboxes: [String: Inbox] = [:]
    private(set) var inboxProblems: [String: String] = [:]
    private(set) var productInboxes: [String: [WaitingProductRequest]] = [:]   // by the gateway's api: its provisioner's waiting requests
    // By the gateway's api: the product requests seen waiting whose end is not known yet. Kept across launches, so one
    // decided on the provisioner's page while the app was closed is still followed up.
    private var openProducts: [String: [WaitingProductRequest]] = [:]
    private(set) var approverKey: KeychainKey?
    var pushToken: String?
    var pushProblem: String?
    // How each paired issuer takes this phone's notifications, as its inbox said: a push relay's URL, or "" for the
    // APNs token itself. Unknown until its first inbox answer, which is then made without the token.
    private var pushRoutes: [String: String] = [:]
    private var relayTickets: [String: String] = [:]   // "<relay>\n<token>" -> the relay's ticket for this phone
    private var refreshTask: Task<Void, Never>?
    var refreshing: Bool { refreshTask != nil }

    // -demo: the screens with made-up requests from an issuer that does not exist, for trying the app and for
    // screenshots. Nothing is sent anywhere and nothing is signed.
    let demo = ProcessInfo.processInfo.arguments.contains("-demo")

    // The one domain this build may use system passkeys for (Config/Shipkey.xcconfig). For any other issuer the
    // app signs with its own key if the issuer lists it, or opens the issuer's own page (docs/design.md).
    let passkeyDomain = (Bundle.main.object(forInfoDictionaryKey: "ShipkeyDomain") as? String ?? "").lowercased()

    // Whether approvals are signed with this phone's own key where an issuer accepts it.
    var preferApproverKey: Bool {
        didSet { store.set(preferApproverKey, forKey: "approver.prefer") }
    }

    // A demo gateway this build offers on its first screen (Config/Shipkey.xcconfig, SHIPKEY_DEMO): a host that runs
    // the shipkey demo issuer. Its requests are made up and it checks no signature, so the app asks for none there:
    // no passkey, no Face ID, and never this phone's own key. Empty in a build that offers no demo.
    let demoHost = (Bundle.main.object(forInfoDictionaryKey: "ShipkeyDemo") as? String ?? "").lowercased()

    func isDemoGateway(_ host: String?) -> Bool {
        guard let host = host?.lowercased(), !demoHost.isEmpty else { return false }
        return host == demoHost
    }

    // Options that say they are a demo's, from the demo host this build names and for that host only.
    private func isDemo(_ options: AssertionOptions) -> Bool {
        options.demo == true && isDemoGateway(options.publicKey.rpId)
    }

    private let store = UserDefaults.standard
    // Why a passkey sheet gave no signature, told to the issuer it was for (ShipkeyKit, SigningNotes).
    private let signingNotes = SigningNotes()
    @ObservationIgnored private lazy var passkeys = PasskeySigner(notes: signingNotes)
    private var deviceKey: P256Signer?

    private init() {
        preferApproverKey = store.object(forKey: "approver.prefer") as? Bool ?? true
        if demo {
            issuers = [KnownIssuer(name: Demo.name, host: Demo.host, api: "https://\(Demo.host)", lastUsed: .now)]
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("-demo-paired") { paired = [Demo.paired]; activity = Demo.activity }
            if arguments.contains("-demo-gateways") { paired = [Demo.paired, Demo.second]; activity = Demo.activity }
            if let at = arguments.firstIndex(of: "-demo-screen"), arguments.indices.contains(at + 1) { Demo.open(arguments[at + 1], in: self) }
            return
        }
        issuers = load("issuers.v1") ?? []
        paired = load("paired.v1") ?? []
        activity = load("activity.v1") ?? []
        openProducts = load("products.open.v1") ?? [:]
        chosenGateway = store.string(forKey: "gateway.current")
        approverKey = KeychainKey.load(.approver)
    }

    private func load<Value: Decodable>(_ key: String) -> Value? {
        store.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    private func save() {
        guard !demo else { return }
        if let data = try? JSONEncoder().encode(issuers) { store.set(data, forKey: "issuers.v1") }
        if let data = try? JSONEncoder().encode(paired) { store.set(data, forKey: "paired.v1") }
        if let data = try? JSONEncoder().encode(activity) { store.set(data, forKey: "activity.v1") }
        if let data = try? JSONEncoder().encode(openProducts) { store.set(data, forKey: "products.open.v1") }
    }

    var transport: Transport { demo ? DemoTransport() : NotingTransport(URLSessionTransport(), notes: signingNotes) }

    func client(for link: ApprovalLink) -> IssuerClient {
        IssuerClient(api: link.api, transport: transport)
    }

    // MARK: Opening links

    // A scanned, pasted, typed or opened link; or a bare check code for the issuer used last.
    func open(_ text: String) {
        // shipkey://open?link=<an approval link>: what an approval page offers in browsers that keep universal links
        // to themselves (Gmail's, for one). The link inside is read like any other.
        if let parts = URLComponents(string: text), parts.scheme?.lowercased() == "shipkey" {
            guard parts.host == "open", let inner = parts.queryItems?.first(where: { $0.name == "link" })?.value,
                  URLComponents(string: inner)?.scheme?.lowercased() == "https" else {
                problem = String(localized: "That is not a Shipkey approval link.")
                return
            }
            open(inner)
            return
        }
        // A provisioner's product request: it waits in the gateway's chat, which is where it is decided.
        if let link = ProductLink(text) {
            Task { await show(link) }
            return
        }
        if let link = ApprovalLink(text) {
            show(link)
            return
        }
        if let code = ApprovalLink.checkCode(text), let issuer = issuers.first ?? paired.first.map({ KnownIssuer(name: $0.name, host: $0.host, api: $0.api, lastUsed: .now) }),
           let api = URL(string: issuer.api), let origin = URL(string: "https://\(issuer.host)") {
            show(ApprovalLink(origin: origin, api: api, kind: .grant(code: code)))
            return
        }
        problem = String(localized: "That is not a Shipkey approval link.")
    }

    // A request is decided over the gateway's chat, on a sheet that leaves the chat in sight above it.
    func show(_ link: ApprovalLink) {
        let covered = scanning || gatewayMenu || presented != nil
        scanning = false
        gatewayMenu = false
        presented = nil
        tab = .issuer
        // One sheet at a time: the one that was up goes down first.
        if covered {
            Task {
                try? await Task.sleep(for: .milliseconds(650))
                presented = .link(link)
            }
        } else {
            presented = .link(link)
        }
    }

    // A product request's link: the chat of the gateway on that host, scrolled to the request. One this phone cannot
    // find waiting there (no gateway paired on that host, or decided already) opens on the provisioner's own page,
    // in Safari: a universal link the app opens itself is not handed back to it.
    func show(_ link: ProductLink) async {
        guard let gateway = paired.first(where: { $0.host.lowercased() == link.host }) else {
            await UIApplication.shared.open(link.url)
            return
        }
        scanning = false
        gatewayMenu = false
        presented = nil
        tab = .issuer
        path = []               // the chat itself, not a page pushed over it
        agentsOpen = false
        gatewayAPI = gateway.api
        if !productRequests(gateway.api).contains(where: { link.matches($0.code) }) { await refresh() }
        if let waiting = productRequests(gateway.api).first(where: { link.matches($0.code) }) {
            focusedProduct = waiting.id
        } else {
            await UIApplication.shared.open(link.url)
        }
    }

    // A decision, for the chat. A few hundred are kept.
    func record(_ entry: Activity) {
        activity.removeAll { $0.id == entry.id }
        activity.append(entry)
        // By when it was decided, not when it came in: one told of late does not push out a newer one.
        while activity.count > 300, let oldest = activity.indices.min(by: { activity[$0].at < activity[$1].at }) { activity.remove(at: oldest) }
        save()
    }

    // How a member's requests ended elsewhere. What this phone decided, or was told before, it has already.
    private func record(decided: [DecidedGrant], at api: String) {
        let known = Set(activity(at: api).map(\.id))
        for grant in decided.reversed() where !known.contains(grant.id) {
            let read = details.first { $0.value.id == grant.id }
            record(Activity(decided: grant, request: read?.value, code: read?.key, api: api))
        }
    }

    func activity(at api: String) -> [Activity] { activity.filter { $0.api == api } }

    // The grant decided on this phone that a check code belongs to, at a gateway: the newest, if it was asked again.
    func decision(code: String, at api: String) -> Activity? {
        let given = Activity.normalized(code)
        guard !given.isEmpty else { return nil }
        return activity.last { $0.kind == .grant && $0.api == api && $0.code.map(Activity.normalized) == given }
    }

    // A waiting grant's request, for what it asks to show as icons in the chat.
    func detail(of grant: InboxGrant, at issuer: PairedIssuer) async {
        guard details[grant.code] == nil, let link = link(for: grant, at: issuer) else { return }
        details[grant.code] = try? await client(for: link).find(code: grant.code)
    }

    func detail(_ code: String) -> GrantRequest? { details[code] }

    // The same for a waiting deploy: the list does not say what its token may do.
    private(set) var deployDetails: [String: DeployApproval] = [:]
    func detail(of deploy: InboxDeploy, at issuer: PairedIssuer) async {
        guard deployDetails[deploy.id] == nil, let link = link(for: deploy, at: issuer) else { return }
        deployDetails[deploy.id] = try? await client(for: link).deploy(id: deploy.id)
    }

    @MainActor private final class Pending {
        var left: Int
        init(_ left: Int) { self.left = left }
    }

    // Reads what the waiting cards show before they show, so a card has its icons from the start and is the same
    // before and after the decision. An issuer that takes longer than three seconds does not hold the list back: the
    // icons come in when they come, and what failed is asked again at the next refresh.
    private func readDetails(_ inbox: Inbox, at issuer: PairedIssuer) async {
        let pending = Pending(inbox.grants.count + inbox.deploys.count)
        for grant in inbox.grants { Task { await detail(of: grant, at: issuer); pending.left -= 1 } }
        for deploy in inbox.deploys { Task { await detail(of: deploy, at: issuer); pending.left -= 1 } }
        let deadline = Date().addingTimeInterval(3)
        while pending.left > 0, Date() < deadline { try? await Task.sleep(for: .milliseconds(50)) }
    }

    // MARK: The password manager behind a gateway

    private(set) var vaults: [String: VaultState] = [:]     // by the gateway's api, as last read or changed
    private var provisioners: [String: DeviceClient] = [:]

    // The gateway's provisioner, where it says it has one on its own host.
    func provisioner(_ api: String) async throws -> DeviceClient? {
        if let client = provisioners[api] { return client }
        guard let issuer = pairedIssuer(api), let origin = URL(string: issuer.origin) else { return nil }
        guard let address = try await IssuerClient.deployment(origin: origin, transport: transport)?.provisioner,
              let url = URL(string: address), url.scheme == "https", url.host == origin.host else { return nil }
        let client = try deviceClient(api: url)
        provisioners[api] = client
        return client
    }

    func loadVault(_ api: String) async throws -> VaultState? {
        guard let client = try await provisioner(api) else { return nil }
        let state = try await client.vault()
        vaults[api] = state
        return state
    }

    func setVault(_ api: String, _ state: VaultState?) { vaults[api] = state }

    func isKnown(_ link: ApprovalLink) -> Bool {
        let api = link.api.absoluteString
        return issuers.contains { $0.api == api } || paired.contains { $0.api == api }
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

    // MARK: Signing

    func canUsePasskey(rpId: String) -> Bool {
        demo || (!passkeyDomain.isEmpty && rpId.lowercased() == passkeyDomain)
    }

    private func approver(for options: AssertionOptions) -> KeychainKey? {
        guard preferApproverKey, let key = approverKey else { return nil }
        let id = Base64URL.encode(key.credentialID)
        return options.publicKey.allowCredentials.contains { $0.id == id } ? key : nil
    }

    // Whether this phone can sign what an issuer asks without leaving the app.
    func canSign(_ options: AssertionOptions) -> Bool {
        isDemo(options) || approver(for: options) != nil || canUsePasskey(rpId: options.publicKey.rpId)
    }

    // An approver's signature over the issuer's challenge: this phone's own key where the issuer lists it, else a
    // passkey from the system (iCloud Keychain, a password manager, a security key).
    //
    // `host` is the host the options came from. This phone's own key signs only for that host: the system ties a
    // passkey to its domain, and nothing does that for a key the app holds, so an issuer that answered with another
    // issuer's RP ID and challenge would otherwise get a signature the other one accepts.
    func sign(_ options: AssertionOptions, at host: String?) async throws -> AssertionCredential {
        if demo { return Demo.credential() }
        if isDemo(options) {
            // Nothing is signed for a demo gateway: a placeholder no real issuer would take.
            guard isDemoGateway(host) else { throw SignError.notHere }
            return Demo.credential()
        }
        if let key = approver(for: options) {
            // WebAuthn's own rule: the RP ID is the host asked, or a parent domain of it.
            let rpId = options.publicKey.rpId.lowercased()
            guard let host = host?.lowercased(), !rpId.isEmpty, host == rpId || host.hasSuffix("." + rpId) else { throw SignError.notHere }
            let origin = "https://\(host)"
            let unlocked = try await unlockedApprover(key)
            do {
                return try await Task.detached { try LocalAssertion.make(options: options, origin: origin, credentialID: unlocked.credentialID, signer: unlocked) }.value
            } catch KeychainKey.KeyError.cancelled {
                throw SignError.cancelled
            } catch KeychainKey.KeyError.unavailable(let reason) {
                throw SignError.unavailable(reason)
            }
        }
        guard canUsePasskey(rpId: options.publicKey.rpId) else { throw SignError.notHere }
        return try await passkeys.sign(options, for: host)
    }

    // MARK: This phone's approver key

    // The approver key, after Face ID: the app asks for it (FaceID.unlock) and the key signs with that context, so
    // the signature itself raises no prompt. Not on the simulator, whose key needs none.
    private func unlockedApprover(_ key: KeychainKey) async throws -> KeychainKey {
        #if targetEnvironment(simulator)
        return key
        #else
        let context = try await FaceID.unlock(reason: String(localized: "Sign this approval with this iPhone's key"))
        guard let unlocked = KeychainKey.load(.approver, context: context), unlocked.publicKeyX963 == key.publicKeyX963 else {
            throw SignError.biometry(String(localized: "This iPhone's key is gone. Make a new one under Keys and list it at the gateway again."))
        }
        return unlocked
        #endif
    }

    func createApproverKey() {
        do { approverKey = try KeychainKey.create(.approver) } catch { problem = String(localized: "This iPhone could not make a key.") }
    }

    func deleteApproverKey() {
        KeychainKey.delete(.approver)
        approverKey = nil
    }

    // MARK: Pairing and the inbox

    func signer() throws -> P256Signer {
        if let deviceKey { return deviceKey }
        let key: P256Signer = demo ? SoftwareSigner() : try KeychainKey.create(.device)
        deviceKey = key
        return key
    }

    func deviceClient(api: URL) throws -> DeviceClient {
        DeviceClient(api: api, signer: try signer(), transport: transport)
    }

    func pairedIssuer(_ api: String) -> PairedIssuer? { paired.first { $0.api == api } }

    func didPair(link: ApprovalLink, deployment: DeploymentInfo?) {
        let entry = PairedIssuer(
            name: deployment?.name ?? link.host, host: link.host, api: link.api.absoluteString,
            origin: deployment?.origin ?? link.origin.absoluteString, rpId: deployment?.rpId ?? link.host, pairedAt: .now
        )
        paired.removeAll { $0.api == entry.api }
        paired.insert(entry, at: 0)
        save()
        Task {
            await askForNotifications()
            await refresh()
        }
    }

    func didUnpair(_ api: String) {
        paired.removeAll { $0.api == api }
        pushRoutes[api] = nil
        inboxes[api] = nil
        inboxProblems[api] = nil
        productInboxes[api] = nil
        openProducts[api] = nil
        // A screen of this issuer left open in either tab would go on showing what the device may no longer read.
        path.removeAll { $0 == .issuer(api) || $0 == .vault(api) }
        if chosenGateway == api { chosenGateway = nil }
        keysPath.removeAll { $0 == .issuer(api) || $0 == .vault(api) }
        save()
    }

    // Tells the issuer this phone no longer wants its list or its notifications. Answers what went wrong, if anything.
    func unpair(_ api: String) async -> String? {
        guard let url = URL(string: api) else { return nil }
        do {
            try await deviceClient(api: url).unpair()
        } catch IssuerError.api(_, let code, _) where code == "device_unauthorized" {
            // Already removed on the issuer's side.
        } catch {
            // The issuer still has this device and would keep notifying it: stay paired so it can be tried again.
            return describe(error)
        }
        didUnpair(api)
        return nil
    }

    private var pushRegistration: PushRegistration? {
        guard let pushToken, let bundle = Bundle.main.bundleIdentifier else { return nil }
        #if DEBUG
        return PushRegistration(token: pushToken, bundleId: bundle, development: true)
        #else
        return PushRegistration(token: pushToken, bundleId: bundle, development: false)
        #endif
    }

    func askForNotifications() async {
        guard !demo else { return }
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        if granted { UIApplication.shared.registerForRemoteNotifications() }
    }

    // Reads every paired issuer's inbox, and tells each this phone's push token.
    // A caller that arrives while a pass runs waits for it and then runs its own: what it came with (a push token,
    // a tapped notification) may be newer than what that pass sent or read.
    func refresh() async {
        while let running = refreshTask { await running.value }
        guard !paired.isEmpty else { return }
        let task = Task {
            await readInboxes()
            refreshTask = nil
        }
        refreshTask = task
        await task.value
    }

    // A push relay's ticket for this phone's token (a self-hosted node's notifications go through one).
    private func relayTicket(_ relay: String) async -> String? {
        guard let push = pushRegistration, let client = PushRelayClient(relay: relay, transport: transport) else { return nil }
        let key = relay + "\n" + push.token
        if let ticket = relayTickets[key] { return ticket }
        do {
            let ticket = try await client.register(push)
            relayTickets[key] = ticket
            return ticket
        } catch {
            pushProblem = describe(error)
            return nil
        }
    }

    // One issuer's inbox, telling it how to notify this phone: the APNs token for an issuer that pushes itself, a
    // relay ticket (never the token) for one that names a relay.
    private func readInbox(_ client: DeviceClient, api: String) async throws -> Inbox {
        switch pushRoutes[api] {
        case .some(""):
            return try await client.inbox(push: pushRegistration)
        case .some(let relay):
            if let ticket = await relayTicket(relay) { return try await client.inbox(ticket: ticket) }
            return try await client.inbox()
        case .none:
            var inbox = try await client.inbox()
            pushRoutes[api] = inbox.pushRelay ?? ""
            if pushRegistration != nil { inbox = try await readInbox(client, api: api) }
            return inbox
        }
    }

    private func readInboxes() async {
        if !demo, pushToken == nil, await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .authorized {
            UIApplication.shared.registerForRemoteNotifications()
        }
        for issuer in paired {
            guard let api = URL(string: issuer.api) else { continue }
            do {
                let inbox = try await readInbox(try deviceClient(api: api), api: issuer.api)
                await readDetails(inbox, at: issuer)
                // What was decided turns into its record in the chat, and what is new comes in, without a jump. The
                // first answer just appears.
                withAnimation(inboxes[issuer.api] == nil ? nil : .snappy(duration: 0.3)) {
                    record(decided: inbox.decided ?? [], at: issuer.api)
                    inboxes[issuer.api] = inbox
                }
                inboxProblems[issuer.api] = nil
            } catch IssuerError.api(_, let code, _) where code == "device_unauthorized" {
                // Removed on the issuer's side: nothing here pretends otherwise.
                didUnpair(issuer.api)
            } catch {
                inboxProblems[issuer.api] = describe(error)
            }
        }
        // Product token requests wait at the gateway's provisioner, where it has one; one that cannot say keeps none.
        for issuer in paired {
            do {
                let client = try await provisioner(issuer.api)
                let requests = try await client?.productRequests().requests
                let ended = await endedElsewhere(since: requests ?? [], at: issuer.api, client)
                withAnimation(productInboxes[issuer.api] == nil ? nil : .snappy(duration: 0.3)) {
                    // Not over what this phone decided while it asked.
                    let known = Set(activity(at: issuer.api).map(\.id))
                    for entry in ended where !known.contains(entry.id) { record(entry) }
                    productInboxes[issuer.api] = requests
                }
            } catch {
                productInboxes[issuer.api] = nil
            }
        }
        let waiting = self.waiting
        if !demo { try? await UNUserNotificationCenter.current().setBadgeCount(waiting) }
    }

    // Product requests that waited here and no longer do, though this phone did not decide them: the provisioner's page
    // did, or nobody. The list only has what waits, so each is asked for by its check code; one whose answer does not
    // come is asked for again at the next refresh.
    private func endedElsewhere(since requests: [WaitingProductRequest], at api: String, _ client: DeviceClient?) async -> [Activity] {
        guard let client else { return [] }
        let waiting = Set(requests.map(\.id)), known = Set(activity(at: api).map(\.id))
        var ended: [Activity] = [], open = requests
        for gone in openProducts[api] ?? [] where !waiting.contains(gone.id) && !known.contains(gone.id) {
            do {
                let answer = try await client.productRequest(code: gone.code)
                if let entry = Activity(gone, answer: answer, api: api, here: false) { ended.append(entry) } else { open.append(gone) }
            } catch IssuerError.api(404, _, _) {
                // The provisioner no longer has it: there is nothing to ask for again.
            } catch {
                open.append(gone)
            }
        }
        // Unpaired while it asked: nothing of that gateway is kept.
        guard pairedIssuer(api) != nil else { return [] }
        if openProducts[api] ?? [] != open {
            openProducts[api] = open
            save()
        }
        return ended
    }

    func inbox(_ api: String) -> Inbox? { inboxes[api] }
    // Whether this phone's person is a member there, not an owner: as its inbox says, so not known of a gateway this
    // phone is not paired with.
    func isMember(_ api: String?) -> Bool { api.flatMap { inboxes[$0] }?.isMember ?? false }
    var waiting: Int { inboxes.values.reduce(0) { $0 + $1.waiting } + productInboxes.values.reduce(0) { $0 + $1.count } }
    func waiting(at api: String) -> Int { (inboxes[api]?.waiting ?? 0) + (productInboxes[api]?.count ?? 0) }
    func productRequests(_ api: String) -> [WaitingProductRequest] { productInboxes[api] ?? [] }

    // The demo's requests are made up: there is no page with more of them.
    func canApprove(_ waiting: WaitingProductRequest) -> Bool { demo || waiting.request.isWholeHere }

    // Approve or reject a product token request with a passkey, at the gateway's provisioner. Answers the request
    // as it stands after; the inboxes are read again behind it.
    func decideProduct(_ waiting: WaitingProductRequest, _ decision: Decision, at api: String) async throws -> ProductRequest {
        // Nothing is approved here that was not shown here: the provisioner's page shows the whole plan.
        guard decision == .reject || canApprove(waiting) else { throw SignError.notHere }
        guard let client = try await provisioner(api) else { throw IssuerError.notAnIssuer }
        let options = try await client.productOptions(decision, code: waiting.code)
        let credential = try await sign(options, at: client.api.host)
        let answer = try await client.decideProduct(decision, code: waiting.code, credential: credential)
        // Kept like any other decision: once the list no longer has it, its card stays in the chat as the record.
        if let entry = Activity(waiting, answer: answer, api: api, here: true) { record(entry) }
        // Not waited for: the card says how it ended first, then turns into the record.
        Task { await refresh() }
        return answer
    }
    func inboxProblem(_ api: String) -> String? { inboxProblems[api] }

    func link(for grant: InboxGrant, at issuer: PairedIssuer) -> ApprovalLink? {
        guard let api = URL(string: issuer.api), let origin = URL(string: "https://\(issuer.host)") else { return nil }
        return ApprovalLink(origin: origin, api: api, kind: .grant(code: grant.code))
    }

    func link(for deploy: InboxDeploy, at issuer: PairedIssuer) -> ApprovalLink? {
        guard let api = URL(string: issuer.api), let origin = URL(string: "https://\(issuer.host)") else { return nil }
        return ApprovalLink(origin: origin, api: api, kind: .deploy(id: deploy.id))
    }

    // A notification through a push relay names no request (the relay is told nothing about it): the newest of its
    // kind that waits is opened.
    func openPushed(kind: String) async {
        await refresh()
        var newest: (Date, ApprovalLink)?
        for issuer in paired {
            guard let inbox = inboxes[issuer.api] else { continue }
            let found: [(Date, ApprovalLink?)] = kind == "deploy"
                ? inbox.deploys.map { (Timestamp.date($0.createdAt) ?? .distantPast, link(for: $0, at: issuer)) }
                : inbox.grants.map { (Timestamp.date($0.createdAt) ?? .distantPast, link(for: $0, at: issuer)) }
            for case let (date, link?) in found where newest == nil || date > newest!.0 { newest = (date, link) }
        }
        if let newest { show(newest.1) }
    }

    // A self-hosted node's setup link: this phone's Secure Enclave key becomes one of the node's approvers (the
    // one-time code is the authority), then this phone pairs with the node, signing with that key.
    func setUpNode(_ link: ApprovalLink, code: String, deployment: DeploymentInfo?) async throws {
        if approverKey == nil { approverKey = try KeychainKey.create(.approver) }
        guard let key = approverKey else { throw SignError.notHere }
        preferApproverKey = true
        let name = UIDevice.current.name
        _ = try await NodeSetupClient(api: link.api, transport: transport)
            .addApprover(code: code, approver: ApproverEntry(credentialID: key.credentialID, spki: key.spki, name: name))
        let client = try deviceClient(api: link.api)
        let options = try await client.pairOptions(name: name)
        let credential = try await sign(options, at: link.host)
        _ = try await client.pair(name: name, credential: credential)
        didPair(link: link, deployment: deployment)
    }

    // A tapped notification names a request; the inbox says where it is and (for a grant) its check code.
    func openPushed(kind: String, id: String) async {
        await refresh()
        for issuer in paired {
            guard let inbox = inboxes[issuer.api] else { continue }
            if kind == "deploy", let deploy = inbox.deploys.first(where: { $0.id == id }), let link = link(for: deploy, at: issuer) {
                show(link)
                return
            }
            if kind == "grant", let grant = inbox.grants.first(where: { $0.id == id }), let link = link(for: grant, at: issuer) {
                show(link)
                return
            }
        }
        presented = nil
    }
}

extension Route: Identifiable {
    var id: Self { self }
}
