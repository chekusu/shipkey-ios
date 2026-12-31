import Foundation
import ShipkeyKit

// The -demo launch argument: made-up requests from an issuer that does not exist. Nothing leaves the device.
enum Demo {
    static let host = "issuer.example.com"
    static let name = "Example keys"
    static let grantLink = "https://\(host)/#DEMO-0001"
    static let deployLink = "https://\(host)/deploy#ca-000000000000000000000001"

    // -demo-member and -demo-owner: a gateway of several people, seen by a member and by an owner of it.
    static let member = ProcessInfo.processInfo.arguments.contains("-demo-member")
    static let people = member || ProcessInfo.processInfo.arguments.contains("-demo-owner")

    static let paired = PairedIssuer(name: name, host: host, api: "https://\(host)", origin: "https://\(host)", rpId: host, pairedAt: .now)
    static let second = PairedIssuer(name: "Second keys", host: "keys.example.org", api: "https://keys.example.org", origin: "https://keys.example.org", rpId: "keys.example.org", pairedAt: .now)

    // -demo-paired: what was decided on this phone before, for the chat.
    static var activity: [Activity] {
        let api = "https://\(host)"
        let day: TimeInterval = 86_400
        return [
            Activity(id: "g-old-1", api: api, kind: .grant, who: "claude-8qdnakme", title: "STRIPE and DATABASE",
                     permissions: [Permission(icon: "key", symbol: true, label: "STRIPE", sub: "STRIPE_KEY"), Permission(icon: "key", symbol: true, label: "DATABASE", sub: "DATABASE_URL")],
                     approved: true, at: Date().addingTimeInterval(-day - 3_600),
                     why: "Run the billing tests against staging", from: "Tokyo, JP", code: "DEMO-0007",
                     subtitle: "Claude session · Known agent",
                     groups: [Activity.Group(title: "Reads keys · 1Password", symbol: "key",
                                             items: [Permission(icon: "key", symbol: true, label: "STRIPE", sub: "STRIPE_KEY"), Permission(icon: "key", symbol: true, label: "DATABASE", sub: "DATABASE_URL")])],
                     fields: [Activity.Line(label: "Account", value: "dev@example.com", mono: true),
                              Activity.Line(label: "Profile", value: "agent", mono: true),
                              Activity.Line(label: "Note", value: "Nightly build agent"),
                              Activity.Line(label: "From", value: "Tokyo, JP"),
                              Activity.Line(label: "Asked", value: "yesterday"),
                              Activity.Line(label: "Renews", value: "for 7 days")],
                     lasts: "12 hours"),
            Activity(id: "g-old-2", api: api, kind: .grant, who: "gemini-77b0e1", title: "Anthropic and OpenAI",
                     permissions: [Permissions.provider("anthropic"), Permissions.provider("openai")],
                     approved: false, at: Date().addingTimeInterval(-day + 1_800)),
            Activity(id: "g-old-3", api: api, kind: .grant, who: "codex-3f9a1c2e", title: "Workers",
                     permissions: [Permissions.cloudflare("Workers Scripts Write")],
                     approved: true, at: Date().addingTimeInterval(-5 * 3_600)),
            Activity(id: "ca-old-1", api: api, kind: .deploy, who: "site-production", title: "example/site · 7c41d0e",
                     permissions: [Permissions.cloudflare("Workers Scripts Write"), Permissions.cloudflare("Zone DNS Edit")],
                     approved: true, at: Date().addingTimeInterval(-3 * 3_600), from: "main", code: "7c41d0e",
                     subtitle: "example/site",
                     groups: [Activity.Group(title: "Cloudflare · example.com", symbol: "cloud",
                                             items: [Permissions.cloudflare("Workers Scripts Write"), Permissions.cloudflare("Zone DNS Edit")])],
                     fields: [Activity.Line(label: "Repository", value: "example/site", mono: true),
                              Activity.Line(label: "Branch", value: "refs/heads/main", mono: true),
                              Activity.Line(label: "Commit", value: "7c41d0e2b9a1", mono: true),
                              Activity.Line(label: "Workflow", value: ".github/workflows/deploy.yml", mono: true),
                              Activity.Line(label: "Run", value: "1019", mono: true),
                              Activity.Line(label: "Started by", value: "octocat")],
                     lasts: "10 minutes"),
        ]
    }

    // -demo-screen <name>: the demo opened on one screen, for screenshots of every screen without tapping to it.
    @MainActor
    static func open(_ screen: String, in model: AppModel) {
        let api = "https://\(host)"
        switch screen {
        case "grant": model.open(grantLink)
        case "spend": model.open("https://\(host)/#DEMO-0002")
        case "deploy": model.open(deployLink)
        // The link to a request this phone approved yesterday, opened again.
        case "decided": model.open("https://\(host)/#DEMO-0007")
        // One approved elsewhere: this phone kept nothing of it, so the issuer's word is all there is to show.
        case "decided-elsewhere": model.open("https://\(host)/#DEMO-0009")
        case "pair": model.open("\(api)/pair")
        case "issuer": model.path = [.issuer(api)]
        case "menu": model.gatewayMenu = true
        case "agents": model.agentsOpen = true
        case "agent": model.agentFilter = "claude-8qdnakme"
        case "record": model.presented = .activity(activity[0])
        case "scan": model.scanning = true
        case "keys": model.tab = .keys
        case "vault":
            model.tab = .keys
        case "key":
            model.tab = .keys
            model.keysPath = [.approverKey]
        default: break
        }
    }

    static func credential() -> AssertionCredential {
        AssertionCredential(credentialID: Data("demo".utf8), clientDataJSON: Data("{}".utf8), authenticatorData: Data(), signature: Data())
    }
}

// What was decided in the demo since it started: a decided request leaves the inbox, as at a real issuer.
final class DemoInbox: @unchecked Sendable {
    static let shared = DemoInbox()
    private let lock = NSLock()
    private var decided: Set<String> = []
    // When the demo's requests were asked: the same on every read, as at a real issuer.
    let grantAsked = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-140))
    let deployAsked = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-80))

    // The member has confirmed the spending request: from the start for the owner, who sees it only then.
    private var confirmed = !Demo.member
    func confirm() { lock.withLock { confirmed = true } }
    // The fields an issuer with members adds, for a request of the member's: in the inbox, and in the request itself.
    func inboxPeople(owner: Bool) -> String {
        guard Demo.people else { return "" }
        return #","person":"ben""# + (owner && lock.withLock { confirmed } ? #","confirmedBy":"passkey:Ben","confirmedAt":"\#(deployAsked)""# : "")
    }
    func approval(owner: Bool) -> String {
        guard Demo.people else { return "" }
        let by = owner && lock.withLock { confirmed } ? #""passkey:Ben","confirmedAt":"\#(deployAsked)""# : "null"
        return #","approval":{"person":"ben","needs":"\#(owner ? "owner" : "member")","confirmedBy":\#(by)}"#
    }

    func decide(_ kind: String) { lock.withLock { _ = decided.insert(kind) } }
    func waits(_ kind: String) -> Bool { lock.withLock { !decided.contains(kind) } }
}

struct DemoTransport: Transport {
    // -demo-slow: every answer takes 8 seconds, to see what a screen shows until then.
    private let slow = ProcessInfo.processInfo.arguments.contains("-demo-slow")

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await Task.sleep(for: slow ? .seconds(8) : .milliseconds(350))
        let path = request.url?.path ?? ""
        let now = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-140))
        let options = #"{"publicKey":{"challenge":"ZGVtbw","rpId":"\#(Demo.host)","timeout":120000,"userVerification":"required","allowCredentials":[]}}"#
        let manifest = #"{"version":1,"tokenHours":12,"renewDays":30,"read":{"keys":{"web":["STRIPE_KEY","DATABASE_URL"]}},"cloudflare":[{"scope":"account","permissions":["Workers Scripts Write","D1 Write"]}],"gateway":{"providers":["anthropic","openai"]},"seal":{"names":["browser"]}}"#
        func grant(_ status: String, _ extra: String = "") -> String {
            #"{"id":"g-demo","env":"claude-8qdnakme","profile":"agent","enrolled":false,"anonymous":false,"requestedEnv":"claude-8qdnakme","status":"\#(status)","note":"Nightly build agent","why":"Deploy web to Cloudflare","account":"dev@example.com","requestedFrom":"Tokyo, JP","createdAt":"\#(DemoInbox.shared.grantAsked)","manifest":\#(manifest),"manifestCurrent":true\#(DemoInbox.shared.approval(owner: false))\#(extra)}"#
        }
        func deploy(_ status: String) -> String {
            #"{"id":"ca-000000000000000000000001","status":"\#(status)","rule":"site-production","ruleCurrent":true,"repository":"example/site","ref":"refs/heads/main","sha":"3f9a1c20b7d84e6f9a0b1c2d3e4f5a6b7c8d9e0f","previousSha":"a1b2c3d4e5f60718293a4b5c6d7e8f9012345678","workflow":".github/workflows/deploy.yml","runId":"1024","actor":"octocat","createdAt":"\#(DemoInbox.shared.deployAsked)","minutes":30,"cloudflare":[{"scope":"worker","workers":["00000000aaaa"],"permissions":["Workers Scripts Write"]}]}"#
        }
        // A request decided before: the issuer says only that, as it does for any check code that is not waiting.
        if path == "/approvals/find", let sent = request.httpBody.flatMap({ String(data: $0, encoding: .utf8) }), sent.contains("DEMO-0007") || sent.contains("DEMO-0009") {
            let failure = #"{"error":"request_already_approved","message":"This request was already approved. There is nothing left to do here."}"#
            return (Data(failure.utf8), HTTPURLResponse(url: request.url!, statusCode: 410, httpVersion: nil, headerFields: nil)!)
        }
        // A paid capability: a request that spends, with the amounts and services only in its reason.
        let paid = #""profile":"cap:spend.paid","note":"claude session 1a2B3c4D","why":"Render test: 6 shots on RunPod against fal. About $5, at most $8","account":"dev@example.com","requestedFrom":"Tokyo, JP","createdAt":"\#(DemoInbox.shared.grantAsked)""#
        func spend(_ status: String) -> String {
            #"{"id":"g-spend","env":"claude-8qdnakme","enrolled":false,"anonymous":false,"requestedEnv":"claude-8qdnakme","status":"\#(status)",\#(paid),"capability":{"name":"spend.paid","effect":"Spends money: media and GPU services, once, for 12 hours","worst":"spends more than the request says","tier":"red"},"manifest":{"version":1,"tokenHours":12,"renewDays":0,"gateway":{"providers":["fal","fal-queue","ark","elevenlabs","fish","runpod","browseruse","openai","xai","gemini"]}},"manifestCurrent":true\#(DemoInbox.shared.approval(owner: true))}"#
        }
        let body: String
        switch path {
        case "/.well-known/shipkey.json":
            body = #"{"version":1,"name":"\#(Demo.name)","rpId":"\#(Demo.host)","origin":"https://\#(Demo.host)","issuer":"https://\#(Demo.host)","api":"https://\#(Demo.host)","gatewayAudience":null,"deployApprovals":true,"apps":[],"provisioner":"https://\#(Demo.host)/provision"}"#
        case "/approvals/find": body = request.httpBody.map { String(decoding: $0, as: UTF8.self).contains("DEMO-0002") } == true ? spend("pending") : grant("pending")
        case "/grants/g-spend/approve":
            DemoInbox.shared.decide("spend")
            body = spend("issued")
        case "/grants/g-spend/confirm":
            DemoInbox.shared.confirm()
            body = spend("pending")
        case "/grants/g-spend/reject":
            DemoInbox.shared.decide("spend")
            body = spend("rejected")
        case let p where p.hasSuffix("/options"): body = options
        case let p where p.hasPrefix("/provision/"): body = DemoVault.shared.answer(path: p, body: request.httpBody, now: now)
        case "/devices/pair": body = #"{"device":{"id":"dv-00000000000000000000","name":"iPhone","pairedBy":"owner","createdAt":"\#(now)","lastSeenAt":null,"push":false}}"#
        case "/app/inbox":
            let paidGrant = DemoInbox.shared.waits("spend") ? #"{"id":"g-spend","env":"claude-8qdnakme","code":"DEMO-0002","enrolled":false,\#(paid)\#(DemoInbox.shared.inboxPeople(owner: true))}"# : ""
            let grants = DemoInbox.shared.waits("grant") ? #"{"id":"g-demo","env":"claude-8qdnakme","note":"Nightly build agent","why":"Deploy web to Cloudflare","code":"DEMO-0001","profile":"agent","enrolled":false,"requestedFrom":"Tokyo, JP","createdAt":"\#(DemoInbox.shared.grantAsked)"\#(DemoInbox.shared.inboxPeople(owner: false))}"# : ""
            let role = Demo.people ? #","role":"\#(Demo.member ? "member" : "owner")","person":"\#(Demo.member ? "ben" : "ann")""# : ""
            // How an owner decided what a member asked for, and one nobody answered.
            let ago = { (hours: Double) in ISO8601DateFormatter().string(from: Date().addingTimeInterval(-hours * 3_600)) }
            let decided = Demo.member ? #","decided":[{"id":"g-told-1","env":"claude-8qdnakme","why":"Send the December newsletter to subscribers","profile":"cap:email.send","capability":{"name":"email.send","effect":"Sends email from the company's address","worst":"Mail goes out in the company's name","tier":"red"},"requestedFrom":"Tokyo, JP","createdAt":"\#(ago(2.4))","outcome":"approved","decidedBy":"passkey:Ann","decidedAt":"\#(ago(2.2))"},{"id":"g-told-2","env":"codex-3f9a1c2e","why":"Point the domain at the new host","profile":"cap:dns.write","capability":{"name":"dns.write","effect":"Changes DNS records","worst":"The site stops resolving","tier":"red"},"createdAt":"\#(ago(2))","outcome":"rejected","decidedBy":"passkey:Ann","decidedAt":"\#(ago(1.8))"},{"id":"g-told-3","env":"codex-3f9a1c2e","why":"Load test the staging site","profile":"agent","createdAt":"\#(ago(27))","outcome":"lapsed","decidedBy":"timeout","decidedAt":"\#(ago(3))"}]"# : ""
            let deploys = !Demo.member && DemoInbox.shared.waits("deploy") ? #"{"id":"ca-000000000000000000000001","rule":"site-production","repository":"example/site","ref":"refs/heads/main","sha":"3f9a1c20b7d84e6f9a0b1c2d3e4f5a6b7c8d9e0f","workflow":".github/workflows/deploy.yml","runId":"1024","actor":"octocat","createdAt":"\#(DemoInbox.shared.deployAsked)","expiresAt":null}"# : ""
            body = #"{"device":{"id":"dv-00000000000000000000","name":"iPhone","pairedBy":"owner","createdAt":"\#(now)","lastSeenAt":"\#(now)","push":true,"current":true},"pushConfigured":true,"grants":[\#([paidGrant, grants].filter { !$0.isEmpty }.joined(separator: ","))],"deploys":[\#(deploys)],"devices":[{"id":"dv-00000000000000000000","name":"iPhone","pairedBy":"owner","createdAt":"\#(now)","lastSeenAt":"\#(now)","push":true,"current":true},{"id":"dv-11111111111111111111","name":"Old iPhone","pairedBy":"owner","createdAt":"\#(now)","lastSeenAt":"\#(now)","push":false,"current":false}]\#(role)\#(decided)}"#
        case "/admin/list":
            body = #"{"grants":[{"id":"g-1","env":"claude-8qdnakme","status":"issued","expiresAt":"\#(now)"},{"id":"g-2","env":"codex-3f9a1c2e","status":"issued","expiresAt":"\#(now)"},{"id":"g-3","env":"laptop","status":"issued","expiresAt":"\#(now)"}]}"#
        case let p where p.hasSuffix("/revoke") || p.hasSuffix("/remove") || p == "/app/unpair": body = "{}"
        case "/grants/g-demo/approve":
            DemoInbox.shared.decide("grant")
            body = grant("issued")
        case "/grants/g-demo/reject":
            DemoInbox.shared.decide("grant")
            body = grant("rejected")
        case let p where p.hasSuffix("/approve"):
            DemoInbox.shared.decide("deploy")
            body = deploy("approved")
        case let p where p.hasSuffix("/reject"):
            DemoInbox.shared.decide("deploy")
            body = deploy("rejected")
        default: body = deploy("pending")
        }
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

// The demo's provisioner: a vault that connects and plans that appear, in memory.
final class DemoVault: @unchecked Sendable {
    static let shared = DemoVault()
    private let lock = NSLock()
    private var vault: String?
    private var plans: [String] = []
    // -demo-vault: the demo starts with a vault connected and two plans, as after the setup.
    private var connected = ProcessInfo.processInfo.arguments.contains("-demo-vault")

    private var productDecision: String?
    private let productAsked = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-50))
    private func product(_ status: String) -> String {
        #"{"id":"pr-demo","status":"\#(status)","product":"example-app","worker":"example-app","secretName":"GATEWAY_TOKEN","providers":["anthropic","openai"],"days":365,"note":"A new product: its gateway token, iOS app and domain","requestedBy":"claude-8qdnakme","createdAt":"\#(productAsked)","apple":{"bundleId":"com.example.app","name":"Example"},"domain":{"name":"example.com","total":"10.00","currency":"USD"},"email":{"name":"Example"}}"#
    }

    func answer(path: String, body: Data?, now: String) -> String {
        lock.withLock {
            if connected {
                connected = false
                vault = #"{"kind":"1password","name":"Gateway","items":[{"item":"OpenAI key","field":"credential","secret":"OPENAI_API_KEY"},{"item":"Anthropic key","field":"credential","secret":"ANTHROPIC_API_KEY"}],"canWrite":true,"connectedAt":"\#(now)","lastSync":{"at":"\#(now)","changed":["OPENAI_API_KEY"],"failed":[]}}"#
                plans = [
                    #"{"id":"kp-1","provider":"openai","keyName":"shipkey-gateway","secret":"OPENAI_API_KEY","item":"OpenAI key","rotateDays":90,"mode":"agent","status":"waiting","detail":null,"handoff":"https://\#(Demo.host)/handoff","lastRotatedAt":null,"nextRotationAt":null}"#,
                    #"{"id":"kp-2","provider":"anthropic","keyName":"shipkey-gateway","secret":"ANTHROPIC_API_KEY","item":"Anthropic key","rotateDays":null,"mode":"manual","status":"active","detail":null,"handoff":null,"lastRotatedAt":null,"nextRotationAt":null}"#,
                ]
            }
            let sent = (try? JSONSerialization.jsonObject(with: body ?? Data())) as? [String: Any] ?? [:]
            switch path {
            // -demo-product: a product token request waits, too.
            case "/provision/app/requests":
                let waits = productDecision == nil && ProcessInfo.processInfo.arguments.contains("-demo-product")
                return #"{"requests":[\#(waits ? #"{"code":"DEMO-0003","approveUrl":null,"request":\#(product("pending"))}"# : "")]}"#
            case "/provision/actions/act":
                productDecision = sent["action"] as? String == "approve" ? "approved" : "rejected"
                return #"{"request":\#(product(productDecision ?? "pending"))}"#
            case "/provision/vault/connect":
                let items = (try? JSONSerialization.data(withJSONObject: sent["items"] ?? [])).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
                let name = (sent["name"] as? String ?? "Gateway").replacingOccurrences(of: "\"", with: "")
                vault = #"{"kind":"\#(sent["kind"] as? String ?? "1password")","name":"\#(name)","items":\#(items),"canWrite":true,"connectedAt":"\#(now)","lastSync":{"at":"\#(now)","changed":["OPENAI_API_KEY"],"failed":[]}}"#
            case "/provision/vault/disconnect":
                vault = nil
                plans = []
            case "/provision/keys/plans":
                let agent = sent["mode"] as? String == "agent"
                let provider = sent["provider"] as? String ?? "openai"
                let days = (sent["rotateDays"] as? Int).map(String.init) ?? "null"
                let handoff = agent ? "\"https://\(Demo.host)/handoff\"" : "null"
                plans.append(#"{"id":"kp-\#(plans.count + 1)","provider":"\#(provider)","keyName":"shipkey-gateway","secret":"\#(provider.uppercased())_API_KEY","item":"\#(provider)","rotateDays":\#(days),"mode":"\#(agent ? "agent" : "manual")","status":"\#(agent ? "waiting" : "active")","detail":null,"handoff":\#(handoff),"lastRotatedAt":null,"nextRotationAt":null}"#)
            case let p where p.hasSuffix("/remove"):
                let id = p.split(separator: "/").dropLast().last.map(String.init) ?? ""
                plans.removeAll { $0.contains(#""id":"\#(id)""#) }
            default: break
            }
            let providers = #"[{"id":"openai","name":"OpenAI","secret":"OPENAI_API_KEY","console":"https://provider.example.com/keys","permissions":["Model capabilities: write"],"automated":true},{"id":"anthropic","name":"Anthropic","secret":"ANTHROPIC_API_KEY","console":"https://other.example.com/keys","permissions":[],"automated":false}]"#
            return #"{"configKey":"0zHxZM_2vfskUhZgUnjHj6BD1Ew7Rg36jlKYK5XbOAw","providers":\#(providers),"vault":\#(vault ?? "null"),"plans":[\#(plans.joined(separator: ","))]}"#
        }
    }
}
