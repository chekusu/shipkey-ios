import Foundation

// A provider key the gateway can hold, as the provisioner's registry describes it.
public struct ProviderInfo: Codable, Hashable, Sendable, Identifiable {
    public let id: String               // "openai"
    public let name: String             // "OpenAI"
    public let secret: String           // the gateway secret it is written to
    public let console: String?         // where its owner creates a key by hand
    public let permissions: [String]?   // what a key made for the gateway is asked to allow
    public let automated: Bool?         // whether an agent can create it
}

// One line of the mapping: this item's field in the vault is that secret of the gateway.
public struct VaultItem: Codable, Hashable, Sendable, Identifiable {
    public var id: String { secret }
    public var item: String
    public var field: String
    public var secret: String
    public init(item: String, field: String = "credential", secret: String) {
        self.item = item
        self.field = field
        self.secret = secret
    }
}

public struct VaultSync: Codable, Hashable, Sendable {
    public struct Failure: Codable, Hashable, Sendable {
        public let secret: String
        public let reason: String
    }
    public let at: String?
    public let changed: [String]        // names of the secrets written; never a value
    public let failed: [Failure]
}

public struct VaultConnection: Codable, Hashable, Sendable {
    public let kind: String             // "1password" or "bitwarden"
    public let name: String             // the vault (1Password) or project (Bitwarden) the service account reads
    public let items: [VaultItem]
    public let canWrite: Bool?
    public let connectedAt: String?
    public let lastSync: VaultSync?
}

// A plan the owner signed: this provider's key, made like this, kept there, rotated that often.
public struct KeyPlan: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let provider: String
    public let keyName: String
    public let secret: String
    public let item: String
    public let rotateDays: Int?
    public let mode: String             // "agent": a browser agent creates the key; "manual": the owner pasted it
    public let status: String           // waiting (the agent needs the owner), creating, active, failed
    public let detail: String?
    public let handoff: String?         // while waiting: where the owner signs in for the agent
    public let lastRotatedAt: String?
    public let nextRotationAt: String?
}

public struct VaultState: Codable, Hashable, Sendable {
    public let configKey: String        // what the phone seals a token to
    public let providers: [ProviderInfo]
    public let vault: VaultConnection?
    public let plans: [KeyPlan]
}

public struct VaultRequest: Codable, Sendable {
    public let kind: String
    public let name: String
    public let items: [VaultItem]
    public let token: String?           // sealed as VAULT_TOKEN; nil keeps the token the provisioner has
    public init(kind: String, name: String, items: [VaultItem], token: String?) {
        self.kind = kind
        self.name = name
        self.items = items
        self.token = token
    }
}

public struct KeyPlanRequest: Codable, Sendable {
    public let provider: String
    public let keyName: String
    public let item: String
    public let rotateDays: Int?
    public let mode: String
    public let value: String?           // manual: the key the owner made, sealed as KEY_VALUE
    public init(provider: String, keyName: String, item: String, rotateDays: Int?, mode: String, value: String?) {
        self.provider = provider
        self.keyName = keyName
        self.item = item
        self.rotateDays = rotateDays
        self.mode = mode
        self.value = value
    }
}

// The provisioner's vault and key-plan endpoints (docs/design.md, "Password manager to gateway"). The client is a
// DeviceClient whose `api` is the provisioner: reading takes the device key's signature, every change an approver's
// assertion over exactly what is sent.
extension DeviceClient {
    public static let vaultTokenName = "VAULT_TOKEN"
    public static let keyValueName = "KEY_VALUE"

    public func vault() async throws -> VaultState {
        try await post("/app/vault", [String: String](), signed: true)
    }

    public func connectOptions(_ request: VaultRequest) async throws -> AssertionOptions {
        try await post("/vault/connect/options", request, signed: false)
    }

    public func connect(_ request: VaultRequest, credential: AssertionCredential) async throws -> VaultState {
        try await post("/vault/connect", Signed(request: request, credential: credential), signed: false)
    }

    public func disconnectOptions() async throws -> AssertionOptions {
        try await post("/vault/disconnect/options", [String: String](), signed: false)
    }

    public func disconnect(credential: AssertionCredential) async throws -> VaultState {
        try await post("/vault/disconnect", ["credential": credential], signed: false)
    }

    public func planOptions(_ request: KeyPlanRequest) async throws -> AssertionOptions {
        try await post("/keys/plans/options", request, signed: false)
    }

    public func plan(_ request: KeyPlanRequest, credential: AssertionCredential) async throws -> VaultState {
        try await post("/keys/plans", Signed(request: request, credential: credential), signed: false)
    }

    public func removePlanOptions(_ id: String) async throws -> AssertionOptions {
        try await post("/keys/plans/\(try segment(id))/remove/options", [String: String](), signed: false)
    }

    public func removePlan(_ id: String, credential: AssertionCredential) async throws -> VaultState {
        try await post("/keys/plans/\(try segment(id))/remove", ["credential": credential], signed: false)
    }

    // The request's own fields with the credential beside them, as the approval endpoints take them.
    private struct Signed<Request: Encodable>: Encodable {
        let request: Request
        let credential: AssertionCredential

        func encode(to encoder: Encoder) throws {
            try request.encode(to: encoder)
            var container = encoder.container(keyedBy: Key.self)
            try container.encode(credential, forKey: .credential)
        }
        enum Key: String, CodingKey { case credential }
    }
}
