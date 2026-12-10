import Foundation

// A self-hosted shipkey node (packages/node in the shipkey repository): the issuer and the gateway on the owner's own
// machine, reachable only inside the owner's Tailscale tailnet.
//
// Two things differ for the app:
//   - Becoming an approver. `shipkey-node invite` prints a one-time link (https://<node>/node/setup#<CODE>). The app
//     sends this iPhone's Secure Enclave key with the code to POST /node/approvers, and the node adds it to its
//     approvers. The code is the authority: only someone at the node can make one, it is good once, for 30 minutes.
//   - Notifications. The node holds no push key of this app, so the app registers its APNs token with the push relay
//     the node names, gets an opaque ticket and hands the node the ticket instead of the token.

public struct ApproverEntry: Codable, Hashable, Sendable {
    public let id: String           // the credential id, base64url
    public let name: String
    public let publicKey: String    // SPKI, base64url

    public init(id: String, name: String, publicKey: String) {
        self.id = id
        self.name = name
        self.publicKey = publicKey
    }

    // This phone's Secure Enclave key, as an approver entry.
    public init(credentialID: Data, spki: Data, name: String) {
        self.init(id: Base64URL.encode(credentialID), name: String(name.filter { $0 != "\"" && $0 != "\\" }.prefix(60)), publicKey: Base64URL.encode(spki))
    }
}

public struct NodeSetupClient: Sendable {
    public let api: URL
    private let transport: Transport

    public init(api: URL, transport: Transport = URLSessionTransport()) {
        self.api = api
        self.transport = transport
    }

    public struct Added: Decodable, Sendable { public let id: String; public let name: String }

    public func addApprover(code: String, approver: ApproverEntry) async throws -> Added {
        struct Body: Encodable { let code: String; let approver: ApproverEntry }
        struct Answer: Decodable { let added: Added }
        let answer: Answer = try await postJSON(transport, URL(string: api.absoluteString + "/node/approvers"), Body(code: code, approver: approver))
        return answer.added
    }
}

public struct PushRelayClient: Sendable {
    public let relay: URL
    private let transport: Transport

    // Only an https relay is spoken to.
    public init?(relay: String, transport: Transport = URLSessionTransport()) {
        guard let url = URL(string: relay), url.scheme?.lowercased() == "https", url.host != nil, url.user == nil else { return nil }
        self.relay = url
        self.transport = transport
    }

    public func register(_ push: PushRegistration) async throws -> String {
        struct Body: Encodable { let token: String; let bundleId: String; let environment: String }
        struct Answer: Decodable { let ticket: String }
        let base = relay.absoluteString.hasSuffix("/") ? String(relay.absoluteString.dropLast()) : relay.absoluteString
        let answer: Answer = try await postJSON(transport, URL(string: base + "/v1/register"), Body(token: push.token, bundleId: push.bundleId, environment: push.development ? "development" : "production"))
        guard answer.ticket.range(of: "^[A-Za-z0-9._-]{20,1024}$", options: .regularExpression) != nil else { throw IssuerError.unreadable }
        return answer.ticket
    }
}

private struct Failure: Decodable { let error: String?; let message: String? }

private func postJSON<Body: Encodable, Answer: Decodable>(_ transport: Transport, _ url: URL?, _ body: Body) async throws -> Answer {
    guard let url else { throw IssuerError.unreadable }
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "content-type")
    request.httpBody = try JSONEncoder().encode(body)
    let (data, response) = try await transport.send(request)
    guard (200..<300).contains(response.statusCode) else {
        let failure = try? JSONDecoder().decode(Failure.self, from: data)
        throw IssuerError.api(status: response.statusCode, code: failure?.error, message: failure?.message)
    }
    guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw IssuerError.unreadable }
    return answer
}
