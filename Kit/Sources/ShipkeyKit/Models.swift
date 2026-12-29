import Foundation

// The issuer's answers, as packages/issuer in the shipkey repository sends them. Fields the app does not show are
// left out; unknown fields are ignored, so a newer issuer still decodes.

// GET /.well-known/shipkey.json: what a deployment says about itself.
public struct DeploymentInfo: Codable, Hashable, Sendable {
    public let version: Int
    public let name: String
    public let rpId: String
    public let origin: String
    public let issuer: String
    public let api: String
    public let gatewayAudience: String?
    public let deployApprovals: Bool
    public let apps: [String]
    public let provisioner: String?     // where its provisioner answers, if it has one
    public let demo: Bool?              // a demo issuer: made-up requests, nothing issued
    public let kind: String?            // "node": a self-hosted node in the owner's tailnet; "workers" or nil: Cloudflare
    public let gateway: String?         // where its gateway answers, when it says
    public let pushRelay: String?       // the push relay its devices register with, or nil: pushes (if any) are direct

    public var isNode: Bool { kind == "node" }
}

public struct CloudflarePolicy: Codable, Hashable, Sendable {
    public let scope: String
    public let bucket: String?
    public let permissions: [String]
    public let workers: [String]?
    public let resources: [String: Unread]?

    // "account", "r2-bucket <name>", "worker <ids>": the words the approval page uses. A custom policy says what its
    // resources are, short: "account 01234567", "zone abcdef01", "all zones", not the whole resource name.
    public var scopeText: String {
        if scope == "worker", let workers { return "worker " + workers.map { String($0.prefix(8)) }.joined(separator: ", ") }
        if scope == "custom", let resources, !resources.isEmpty {
            return resources.keys.sorted().map(CloudflarePolicy.shortResource).joined(separator: ", ")
        }
        var text = scope
        if let bucket { text += " " + bucket }
        if let resources, !resources.isEmpty { text += " " + resources.keys.sorted().map(CloudflarePolicy.shortResource).joined(separator: ", ") }
        return text
    }

    // com.cloudflare.api.account.<id> → "account <8>", com.cloudflare.api.account.zone.<id> → "zone <8>",
    // com.cloudflare.edge.r2.bucket.<account>_<jurisdiction>_<name> → "bucket <name>"; a "*" for the id reads "all".
    static func shortResource(_ resource: String) -> String {
        let kinds: [(prefix: String, one: String, all: String)] = [
            ("com.cloudflare.api.account.zone.", "zone", "all zones"),
            ("com.cloudflare.api.account.", "account", "all accounts"),
            ("com.cloudflare.api.user.", "user", "all users"),
        ]
        for kind in kinds where resource.hasPrefix(kind.prefix) {
            let id = String(resource.dropFirst(kind.prefix.count))
            if id == "*" { return kind.all }
            if id.contains(".") { break }
            return kind.one + " " + id.prefix(8)
        }
        if resource.hasPrefix("com.cloudflare.edge.r2.bucket."), let name = resource.split(separator: "_").last {
            return "bucket " + name
        }
        return resource.count > 24 ? String(resource.prefix(12)) + "…" + String(resource.suffix(8)) : resource
    }
}

// A value the app only needs to know is there.
public struct Unread: Codable, Hashable, Sendable {
    public init() {}
    public init(from decoder: Decoder) throws {}
    public func encode(to encoder: Encoder) throws {}
}

public struct Manifest: Codable, Hashable, Sendable {
    public struct Read: Codable, Hashable, Sendable { public let keys: [String: [String]] }
    public struct Tailscale: Codable, Hashable, Sendable { public let tags: [String] }
    public struct JWT: Codable, Hashable, Sendable { public let audiences: [String] }
    public struct Gateway: Codable, Hashable, Sendable { public let providers: [String] }
    public struct Seal: Codable, Hashable, Sendable {
        public struct Key: Codable, Hashable, Sendable {
            public struct Previous: Codable, Hashable, Sendable { public let version: Int }
            public let name: String
            public let version: Int
            public let scope: String
            public let previous: [Previous]?
        }
        public let names: [String]?
        public let keys: [Key]?
    }

    public let tokenHours: Double
    public let renewDays: Double
    public let read: Read?
    public let cloudflare: [CloudflarePolicy]?
    public let tailscale: Tailscale?
    public let jwt: JWT?
    public let gateway: Gateway?
    public let seal: Seal?

    // What the grant gives, one group per kind of credential, in the approval page's order.
    public struct Group: Hashable, Sendable {
        public enum Kind: Hashable, Sendable { case gateway, jwt, cloudflare, tailscale, seal, reads }
        public let kind: Kind
        public let detail: String?      // the Cloudflare scope, or the service whose keys are read
        public let items: [String]
    }

    public var groups: [Group] {
        var out: [Group] = []
        if let gateway { out.append(Group(kind: .gateway, detail: nil, items: gateway.providers)) }
        if let jwt { out.append(Group(kind: .jwt, detail: nil, items: jwt.audiences)) }
        for policy in cloudflare ?? [] { out.append(Group(kind: .cloudflare, detail: policy.scopeText, items: policy.permissions)) }
        if let tailscale { out.append(Group(kind: .tailscale, detail: nil, items: tailscale.tags)) }
        if let seal {
            // name@version, the versions still opened next to it, and whether each environment has its own.
            let keys = (seal.keys ?? []).map { key in
                "\(key.name)@\(key.version)" + (key.previous ?? []).map { " +@\($0.version)" }.joined() + (key.scope == "env" ? " · env" : "")
            }
            out.append(Group(kind: .seal, detail: nil, items: (seal.names ?? []) + keys))
        }
        for (service, keys) in (read?.keys ?? [:]).sorted(by: { $0.key < $1.key }) {
            out.append(Group(kind: .reads, detail: service, items: keys))
        }
        return out
    }
}

// A request for a grant, as POST {api}/approvals/find and the approve/reject endpoints answer.
public struct GrantRequest: Codable, Hashable, Sendable {
    public let id: String
    public let env: String
    public let profile: String?
    public let enrolled: Bool?
    public let anonymous: Bool?
    public let requestedEnv: String?
    public let status: String
    public let note: String?
    // Why the asking agent needs this, in its own words, and the account its environment belongs to (a label).
    public let why: String?
    public let account: String?
    // What the task is called and what it will spend, when the agent said so apart from its reason.
    public let title: String?
    public let spend: DeclaredSpend?
    public let requestedFrom: String?
    public let createdAt: String?
    public let expiresAt: String?
    public let manifest: Manifest?
    public let manifestCurrent: Bool?
    // A capability request (profile "cap:<name>"): what approving does, in the manifest's words. Its manifest often
    // gives no credential the app draws as a tile, so this is what says what was asked.
    public let capability: Capability?
    // Only from an issuer with members: whose request it is and who has to approve it.
    public let approval: ApprovalState?
    // Present once, in the answer to the approval that enrolled a new environment: the environment's own key.
    public let envKeyValue: String?

    public var isGranted: Bool { status == "approved" || status == "issued" }

    public struct Capability: Codable, Hashable, Sendable {
        public let name: String
        public let description: String?
        public let effect: String?      // what approving does, in plain words
        public let worst: String?       // the worst that can happen with it
        public let tier: String?        // green, yellow or red

        public init(name: String, description: String? = nil, effect: String? = nil, worst: String? = nil, tier: String? = nil) {
            self.name = name; self.description = description; self.effect = effect; self.worst = worst; self.tier = tier
        }

        // The line that says what it is: what approving does, else its description, else its name.
        public var summary: String {
            [effect, description].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? name
        }
    }
}

// Where a request stands between a member and the owners (the issuer's README, "Several people").
public struct ApprovalState: Codable, Hashable, Sendable {
    public let person: String?          // whose environment asks; nil: the owners', or nobody's yet
    public let needs: String?           // "member": its own person is enough. "owner": an owner has to approve
    public let confirmedBy: String?     // the member's passkey, once they confirmed
    public let confirmedAt: String?

    public init(person: String?, needs: String?, confirmedBy: String? = nil, confirmedAt: String? = nil) {
        self.person = person; self.needs = needs; self.confirmedBy = confirmedBy; self.confirmedAt = confirmedAt
    }

    public var confirmed: Bool { confirmedAt != nil || confirmedBy != nil }

    // What this phone's person may say yes with. A member approves what is theirs alone to approve, confirms what an
    // owner has to approve, and has nothing left to say once that is done. An owner approves. The issuer decides
    // either way: this only chooses the button.
    public func yes(member: Bool) -> Decision? {
        guard member, needs == "owner" else { return .approve }
        return confirmed ? nil : .confirm
    }
}

// A deploy waiting for a yes, as POST {api}/ci/approvals/<id> answers.
public struct DeployApproval: Codable, Hashable, Sendable {
    public let id: String
    public let status: String
    public let rule: String
    public let ruleCurrent: Bool?
    public let repository: String
    public let ref: String
    public let sha: String
    public let previousSha: String?
    public let workflow: String?
    public let runId: String?
    public let actor: String?
    public let createdAt: String?
    public let expiresAt: String?
    public let minutes: Double?
    public let cloudflare: [CloudflarePolicy]?

    public var isPending: Bool { status == "pending" }

    // Links go to github.com only, built from the repository and commit GitHub's OIDC token named.
    private var repositoryURL: String? {
        repository.range(of: "^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", options: .regularExpression) != nil ? "https://github.com/" + repository : nil
    }
    private func hex(_ text: String?) -> String? {
        guard let text, text.range(of: "^[0-9a-f]{7,64}$", options: .regularExpression) != nil else { return nil }
        return text
    }
    public var commitURL: URL? {
        guard let repo = repositoryURL, let sha = hex(sha) else { return nil }
        return URL(string: "\(repo)/commit/\(sha)")
    }
    // Two dots: the deployed tree against the asked one, so a rollback shows what it removes.
    public var compareURL: URL? {
        guard let repo = repositoryURL, let sha = hex(sha), let previous = hex(previousSha) else { return nil }
        return URL(string: "\(repo)/compare/\(previous)..\(sha)")
    }
    public var runURL: URL? {
        guard let repo = repositoryURL, let runId, runId.range(of: "^[0-9]+$", options: .regularExpression) != nil else { return nil }
        return URL(string: "\(repo)/actions/runs/\(runId)")
    }
}

// What to sign: the answer of an ".../options" endpoint.
public struct AssertionOptions: Codable, Hashable, Sendable {
    public struct PublicKey: Codable, Hashable, Sendable {
        public struct Credential: Codable, Hashable, Sendable {
            public let type: String
            public let id: String
            public let transports: [String]?
        }
        public let challenge: String
        public let rpId: String
        public let timeout: Double?
        public let userVerification: String?
        public let allowCredentials: [Credential]
    }
    public let publicKey: PublicKey
    // Set by a demo issuer (packages/demo in the shipkey repository): its requests are made up and it checks no
    // signature. The app honours it only for the one demo host its build names.
    public let demo: Bool?
}

// A passkey's answer, in the shape the approval page posts.
public struct AssertionCredential: Codable, Hashable, Sendable {
    public struct Response: Codable, Hashable, Sendable {
        public let clientDataJSON: String
        public let authenticatorData: String
        public let signature: String
    }
    public let id: String
    public let rawId: String
    public let type: String
    public let response: Response

    public init(credentialID: Data, clientDataJSON: Data, authenticatorData: Data, signature: Data) {
        id = Base64URL.encode(credentialID)
        rawId = id
        type = "public-key"
        response = Response(clientDataJSON: Base64URL.encode(clientDataJSON), authenticatorData: Base64URL.encode(authenticatorData), signature: Base64URL.encode(signature))
    }
}

public enum Timestamp {
    // The issuer writes ISO 8601 with milliseconds.
    public static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        let precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return precise.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
}
