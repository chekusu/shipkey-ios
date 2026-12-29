import CryptoKit
import Foundation

public struct DeviceInfo: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let pairedBy: String?
    public let createdAt: String?
    public let lastSeenAt: String?
    public let push: Bool?
    public let current: Bool?
}

public struct InboxGrant: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let env: String
    public let note: String?
    public let why: String?
    public let account: String?
    public let title: String?
    public let spend: DeclaredSpend?
    public let code: String
    public let profile: String?
    public let enrolled: Bool?
    public let requestedFrom: String?
    public let createdAt: String?
    public let person: String?          // the member whose environment asks
    public let confirmedBy: String?     // the member confirmed it: it waits for an owner
    public let confirmedAt: String?

    public var confirmed: Bool { confirmedAt != nil || confirmedBy != nil }
}

public struct InboxDeploy: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let rule: String
    public let repository: String
    public let ref: String?
    public let sha: String
    public let workflow: String?
    public let runId: String?
    public let actor: String?
    public let createdAt: String?
    public let expiresAt: String?
}

// How a member's request ended, whoever decided: an owner decides on their own phone, so the member's would not know.
public struct DecidedGrant: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let env: String
    public let note: String?
    public let why: String?
    public let account: String?
    public let title: String?
    public let spend: DeclaredSpend?
    public let profile: String?
    public let capability: GrantRequest.Capability?
    public let requestedFrom: String?
    public let createdAt: String?
    public let outcome: String          // "approved", "rejected", or "lapsed": nobody answered in time
    public let decidedBy: String?
    public let decidedAt: String?

    public var approved: Bool { outcome == "approved" }
    public var lapsed: Bool { outcome == "lapsed" }
    // Whose passkey it was, by the name the issuer has for it.
    public var decider: String? {
        guard !lapsed, let decidedBy, !decidedBy.isEmpty else { return nil }
        return Self.name(decidedBy)
    }
    public static func name(_ approver: String) -> String {
        approver.hasPrefix("passkey:") ? String(approver.dropFirst(8)) : approver
    }
}

// What waits for the owner at one issuer, as a paired device sees it.
public struct Inbox: Codable, Hashable, Sendable {
    public let device: DeviceInfo
    public let pushConfigured: Bool?
    public let pushRelay: String?       // where this issuer wants a relay ticket instead of the APNs token
    public let grants: [InboxGrant]
    public let deploys: [InboxDeploy]
    public let devices: [DeviceInfo]
    public let role: String?            // "owner" or "member", from an issuer with members
    public let person: String?
    public let decided: [DecidedGrant]?     // a member's only: how their requests of the last days ended

    public var isMember: Bool { role == "member" }
    // What a member confirmed waits for an owner, not for them.
    public func waitsForMe(_ grant: InboxGrant) -> Bool { !(isMember && grant.confirmed) }
    public var waiting: Int { grants.filter(waitsForMe).count + deploys.count }
}

public struct PushRegistration: Sendable {
    public let token: String            // APNs device token, hex
    public let bundleId: String
    public let development: Bool
    public init(token: String, bundleId: String, development: Bool) {
        self.token = token
        self.bundleId = bundleId
        self.development = development
    }
}

public struct GrantList: Codable, Sendable {
    public let grants: [GrantRequest]
}

// An issuer's device endpoints (packages/issuer/README.md, "Paired devices"). Pairing and removing take an approver's
// assertion; the inbox takes the device key's signature over the request.
public struct DeviceClient: Sendable {
    public let api: URL
    private let transport: Transport
    private let signer: P256Signer
    private let now: @Sendable () -> Date

    public init(api: URL, signer: P256Signer, transport: Transport = URLSessionTransport(), now: @escaping @Sendable () -> Date = { Date() }) {
        self.api = api
        self.signer = signer
        self.transport = transport
        self.now = now
    }

    public var publicKey: Data { PublicKeyFormat.spki(x963: signer.publicKeyX963) }
    public var deviceId: String { PublicKeyFormat.deviceId(spki: publicKey) }

    public func pairOptions(name: String) async throws -> AssertionOptions {
        try await post("/devices/pair/options", Pairing(publicKey: Base64URL.encode(publicKey), name: name, credential: nil), signed: false)
    }

    public func pair(name: String, credential: AssertionCredential) async throws -> DeviceInfo {
        let answer: Paired = try await post("/devices/pair", Pairing(publicKey: Base64URL.encode(publicKey), name: name, credential: credential), signed: false)
        return answer.device
    }

    // The page that pairs this device's key with a passkey in a browser, for an issuer whose passkeys this build may
    // not use natively. The fragment never leaves the browser.
    public func pairPage(name: String) -> URL? {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = name.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        return URL(string: "\(api.absoluteString)/pair#k=\(Base64URL.encode(publicKey))&n=\(encoded)")
    }

    // With a relay ticket the APNs token is not sent at all: the issuer gets only the ticket.
    public func inbox(push: PushRegistration? = nil, ticket: String? = nil) async throws -> Inbox {
        if let ticket {
            return try await post("/app/inbox", TicketRequest(pushTicket: ticket), signed: true)
        }
        return try await post("/app/inbox", InboxRequest(pushToken: push?.token, bundleId: push?.bundleId, pushEnvironment: push.map { $0.development ? "development" : "production" }), signed: true)
    }

    public func unpair() async throws {
        let _: Ignored = try await post("/app/unpair", [String: String](), signed: true)
    }

    public func removeOptions(device id: String) async throws -> AssertionOptions {
        try await post("/devices/\(try segment(id))/remove/options", [String: String](), signed: false)
    }

    public func remove(device id: String, credential: AssertionCredential) async throws {
        let _: Ignored = try await post("/devices/\(try segment(id))/remove", Credential(credential: credential), signed: false)
    }

    // What the device key signs for a request (the issuer checks the same string).
    public static func message(method: String, path: String, time: String, body: Data) -> Data {
        Data("shipkey-app:v1\n\(method)\n\(path)\n\(time)\n\(Base64URL.encode(Data(SHA256.hash(data: body))))".utf8)
    }

    private struct Pairing: Encodable { let publicKey: String; let name: String; let credential: AssertionCredential? }
    private struct Paired: Decodable { let device: DeviceInfo }
    private struct InboxRequest: Encodable { let pushToken: String?; let bundleId: String?; let pushEnvironment: String? }
    private struct TicketRequest: Encodable { let pushTicket: String }
    private struct Credential: Encodable { let credential: AssertionCredential }
    private struct Failure: Decodable { let error: String?; let message: String? }

    func segment(_ id: String) throws -> String {
        guard id.range(of: "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) != nil else { throw IssuerError.unreadable }
        return id
    }

    func post<Body: Encodable, Answer: Decodable>(_ path: String, _ body: Body, signed: Bool) async throws -> Answer {
        guard let url = URL(string: api.absoluteString + path) else { throw IssuerError.unreadable }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        let data = try JSONEncoder().encode(body)
        request.httpBody = data
        if signed {
            let time = String(Int64(now().timeIntervalSince1970 * 1000))
            let signedPath = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? url.path
            let signature = try signer.sign(Self.message(method: "POST", path: signedPath, time: time, body: data))
            request.setValue(deviceId, forHTTPHeaderField: "x-shipkey-device")
            request.setValue(time, forHTTPHeaderField: "x-shipkey-time")
            request.setValue(Base64URL.encode(signature), forHTTPHeaderField: "x-shipkey-signature")
        }
        let (answerData, response) = try await transport.send(request)
        guard (200..<300).contains(response.statusCode) else {
            let failure = try? JSONDecoder().decode(Failure.self, from: answerData)
            throw IssuerError.api(status: response.statusCode, code: failure?.error, message: failure?.message)
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: answerData) else { throw IssuerError.unreadable }
        return answer
    }
}

// An answer nobody reads.
public struct Ignored: Decodable, Sendable {
    public init(from decoder: Decoder) throws {}
}
