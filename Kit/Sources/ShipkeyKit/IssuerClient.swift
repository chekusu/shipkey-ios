import Foundation

public protocol Transport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

// Plain HTTPS with nothing kept between requests: no cookies, no cache, no credentials.
public struct URLSessionTransport: Transport {
    private let session: URLSession

    public init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 20
        session = URLSession(configuration: config)
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw IssuerError.unreadable }
        return (data, http)
    }
}

public enum IssuerError: Error, Equatable, Sendable {
    case api(status: Int, code: String?, message: String?)   // the issuer said no, in its own words
    case unreadable                                           // an answer that is not what an issuer sends
    case notAnIssuer                                          // nothing at this address speaks shipkey
}

public enum Decision: String, Sendable {
    case approve, reject
    case confirm        // a member's yes to what an owner still has to approve
}

// The issuer's approval endpoints (packages/issuer/README.md in the shipkey repository). The client holds no secret:
// a decision is only accepted with a passkey assertion over the challenge the issuer made for it.
public struct IssuerClient: Sendable {
    public let api: URL
    private let transport: Transport

    public init(api: URL, transport: Transport = URLSessionTransport()) {
        self.api = api
        self.transport = transport
    }

    public func find(code: String) async throws -> GrantRequest {
        try await post("/approvals/find", ["code": code])
    }

    public func options(grant id: String, _ decision: Decision, code: String) async throws -> AssertionOptions {
        try await post("/grants/\(try segment(id))/\(decision.rawValue)/options", ["code": code])
    }

    public func decide(grant id: String, _ decision: Decision, code: String, credential: AssertionCredential) async throws -> GrantRequest {
        try await post("/grants/\(try segment(id))/\(decision.rawValue)", GrantDecision(code: code, credential: credential))
    }

    public func deploy(id: String) async throws -> DeployApproval {
        try await post("/ci/approvals/\(try segment(id))", [String: String]())
    }

    public func options(deploy id: String, _ decision: Decision) async throws -> AssertionOptions {
        try await post("/ci/approvals/\(try segment(id))/\(decision.rawValue)/options", [String: String]())
    }

    public func decide(deploy id: String, _ decision: Decision, credential: AssertionCredential) async throws -> DeployApproval {
        try await post("/ci/approvals/\(try segment(id))/\(decision.rawValue)", DeployDecision(credential: credential))
    }

    // Every grant of the last 30 days and every live one: behind an approver's assertion.
    public func listOptions() async throws -> AssertionOptions {
        try await post("/admin/list/options", [String: String]())
    }

    public func list(credential: AssertionCredential) async throws -> GrantList {
        try await post("/admin/list", DeployDecision(credential: credential))
    }

    // Revoking ends every grant of the grant's environment and its right to renew.
    public func revokeOptions(grant id: String) async throws -> AssertionOptions {
        try await post("/grants/\(try segment(id))/revoke/options", [String: String]())
    }

    public func revoke(grant id: String, credential: AssertionCredential) async throws {
        let _: Ignored = try await post("/grants/\(try segment(id))/revoke", DeployDecision(credential: credential))
    }

    // What the deployment at this origin says about itself; nil from an issuer too old to say.
    public static func deployment(origin: URL, transport: Transport = URLSessionTransport()) async throws -> DeploymentInfo? {
        guard let url = URL(string: origin.absoluteString + "/.well-known/shipkey.json") else { throw IssuerError.notAnIssuer }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "accept")
        let (data, response) = try await transport.send(request)
        if response.statusCode == 404 { return nil }
        guard response.statusCode == 200, let info = try? JSONDecoder().decode(DeploymentInfo.self, from: data), info.version == 1 else {
            throw IssuerError.notAnIssuer
        }
        return info
    }

    private struct GrantDecision: Encodable { let code: String; let credential: AssertionCredential }
    private struct DeployDecision: Encodable { let credential: AssertionCredential }
    private struct Failure: Decodable { let error: String?; let message: String? }

    // Ids come from the issuer or from a link; only what the issuer itself makes goes into a path.
    private func segment(_ id: String) throws -> String {
        guard id.range(of: "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) != nil else { throw IssuerError.unreadable }
        return id
    }

    private func post<Body: Encodable, Answer: Decodable>(_ path: String, _ body: Body) async throws -> Answer {
        guard let url = URL(string: api.absoluteString + path) else { throw IssuerError.unreadable }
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
}
