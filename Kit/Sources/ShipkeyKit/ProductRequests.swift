import Foundation

// A product token request on the provisioner (packages/provisioner in the shipkey repository): someone asked for a
// product's gateway token, and possibly more (an App Store record, a domain, a brand mail), in one plan the owner
// approves with a passkey. The app lists the waiting ones and decides them through the endpoints the page uses.
public struct ProductRequest: Codable, Hashable, Sendable, Identifiable {
    public struct Apple: Codable, Hashable, Sendable { public let bundleId: String?; public let name: String? }
    public struct Domain: Codable, Hashable, Sendable { public let name: String?; public let total: String?; public let currency: String? }
    public struct Email: Codable, Hashable, Sendable { public let name: String?; public let domain: String? }

    public let id: String
    public let status: String
    public let product: String
    public let worker: String?
    public let secretName: String?
    public let providers: [String]?
    public let days: Int?
    public var audience: String? = nil
    public let note: String?
    public let requestedBy: String?
    public let createdAt: String?
    public let expiresAt: String?
    public var decidedAt: String? = nil
    public var decidedBy: String? = nil
    public let error: String?
    public let apple: Apple?
    public let domain: Domain?
    public let email: Email?
    // The parts of the plan this app has no words for (backend, deploy, and any a newer provisioner adds), by name.
    public var other: [String]? = nil

    // Whether the app shows everything an approval would do: only for a plan that is a token and nothing more. The
    // other blocks are shown in short (an iOS app, a domain, email) or not at all, so those are approved on the
    // provisioner's page.
    public var isWholeHere: Bool { apple == nil && domain == nil && email == nil && (other ?? []).isEmpty }

    fileprivate static func knows(_ field: String) -> Bool { CodingKeys(stringValue: field) != nil }

    // How it ended, or nil while it waits. "failed" was approved, but its token could not be put in place.
    public enum Outcome: String, Hashable, Sendable { case approved, failed, rejected, lapsed }
    public func outcome(now: Date = Date()) -> Outcome? {
        if let outcome = Outcome(rawValue: status) { return outcome }
        // The provisioner marks what nobody answered only at its next scheduled run.
        guard status == "pending", let until = expiresAt.flatMap(Timestamp.date), until <= now else { return nil }
        return .lapsed
    }
}

public struct WaitingProductRequest: Codable, Hashable, Sendable, Identifiable {
    public var id: String { request.id }
    public let code: String
    public let approveUrl: String?
    public let request: ProductRequest
}

extension WaitingProductRequest {
    private struct Field: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    // Notes which of the request's fields the app does not know, instead of dropping them unseen.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let fields = try values.nestedContainer(keyedBy: Field.self, forKey: .request)
        var request = try values.decode(ProductRequest.self, forKey: .request)
        let unknown = try fields.allKeys.filter { try !ProductRequest.knows($0.stringValue) && !fields.decodeNil(forKey: $0) }
        request.other = (request.other ?? []) + unknown.map(\.stringValue).sorted()
        self.init(code: try values.decode(String.self, forKey: .code), approveUrl: try values.decodeIfPresent(String.self, forKey: .approveUrl), request: request)
    }
}

public struct ProductRequests: Codable, Sendable {
    public let requests: [WaitingProductRequest]
}

public struct ProductRequestAnswer: Codable, Sendable {
    public let request: ProductRequest
}

// The provisioner's endpoints for them. The client is a DeviceClient whose `api` is the provisioner: the list takes
// the device key's signature, a decision an approver's assertion over the challenge made for that request's plan.
extension DeviceClient {
    public func productRequests() async throws -> ProductRequests {
        try await post("/app/requests", [String: String](), signed: true)
    }

    public func productRequest(code: String) async throws -> ProductRequest {
        let answer: ProductRequestAnswer = try await post("/approvals/find", ["code": code], signed: false)
        return answer.request
    }

    public func productOptions(_ decision: Decision, code: String) async throws -> AssertionOptions {
        try await post("/actions/options", ["action": decision.rawValue, "code": code], signed: false)
    }

    public func decideProduct(_ decision: Decision, code: String, credential: AssertionCredential) async throws -> ProductRequest {
        let answer: ProductRequestAnswer = try await post("/actions/act", ProductDecision(action: decision.rawValue, code: code, credential: credential), signed: false)
        return answer.request
    }

    private struct ProductDecision: Encodable { let action: String; let code: String; let credential: AssertionCredential }
}
