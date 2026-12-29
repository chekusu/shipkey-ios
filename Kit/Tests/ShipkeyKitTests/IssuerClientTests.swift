import XCTest
@testable import ShipkeyKit

// Answers with what a test queued, and keeps what was asked.
final class StubTransport: Transport, @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [(Int, String)] = []
    private(set) var requests: [URLRequest] = []

    func queue(_ status: Int, _ body: String) { lock.withLock { answers.append((status, body)) } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (status, body) = lock.withLock { () -> (Int, String) in
            requests.append(request)
            return answers.isEmpty ? (500, "{}") : answers.removeFirst()
        }
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    func body(_ index: Int) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: requests[index].httpBody ?? Data())) as? [String: Any] ?? [:]
    }
}

final class IssuerClientTests: XCTestCase {
    let api = URL(string: "https://issuer.example.com/keys")!

    static let grant = """
    {"id":"g-1","env":"laptop","profile":null,"enrolled":true,"anonymous":true,"requestedEnv":"laptop","status":"pending",
     "note":"first run","why":"new product: DNS for its domain","account":"dev@example.com","requestedFrom":"Tokyo, JP","createdAt":"2026-01-02T03:04:05.678Z","expiresAt":null,"manifestHash":"h",
     "somethingNew":{"a":1},
     "manifest":{"version":1,"tokenHours":12,"renewDays":30,"read":{"keys":{"web":["API_KEY"],"api":["DB_URL","TOKEN"]}},
       "cloudflare":[{"scope":"account","permissions":["Workers Scripts Write"]},{"scope":"r2-bucket","bucket":"assets","permissions":["Workers R2 Storage Bucket Item Read"]}],
       "tailscale":{"tags":["tag:ci"]},"jwt":{"audiences":["gw.example.com"]},"gateway":{"providers":["anthropic","openai"]},
       "seal":{"names":["browser"],"keys":[{"name":"profile","version":3,"scope":"env","previous":[{"version":2,"until":"2026-02-01T00:00:00.000Z"}]}]}},
     "manifestCurrent":true}
    """

    func testFindDecodesARequestAndWhatItGives() async throws {
        let transport = StubTransport()
        transport.queue(200, Self.grant)
        let request = try await IssuerClient(api: api, transport: transport).find(code: "ABCD1234")

        XCTAssertEqual(transport.requests[0].url?.absoluteString, "https://issuer.example.com/keys/approvals/find")
        XCTAssertEqual(transport.requests[0].httpMethod, "POST")
        XCTAssertEqual(transport.body(0)["code"] as? String, "ABCD1234")
        XCTAssertEqual(request.env, "laptop")
        XCTAssertEqual(request.why, "new product: DNS for its domain")
        XCTAssertEqual(request.account, "dev@example.com")
        XCTAssertEqual(request.manifestCurrent, true)
        XCTAssertFalse(request.isGranted)
        XCTAssertNotNil(Timestamp.date(request.createdAt))

        let groups = try XCTUnwrap(request.manifest).groups
        XCTAssertEqual(groups.map(\.kind), [.gateway, .jwt, .cloudflare, .cloudflare, .tailscale, .seal, .reads, .reads])
        XCTAssertEqual(groups[3].detail, "r2-bucket assets")
        XCTAssertEqual(groups[5].items, ["browser", "profile@3 +@2 · env"])
        XCTAssertEqual(groups[6].detail, "api")
        XCTAssertEqual(groups[7].items, ["API_KEY"])
    }

    func testApprovingSendsThePasskeyAnswerAndKeepsTheEnvironmentKey() async throws {
        let transport = StubTransport()
        transport.queue(200, #"{"publicKey":{"challenge":"Y2hhbGxlbmdl","rpId":"issuer.example.com","timeout":120000,"userVerification":"required","allowCredentials":[{"type":"public-key","id":"AQID","transports":["internal","hybrid"]}]}}"#)
        transport.queue(200, #"{"id":"g-1","env":"laptop","status":"issued","envKeyValue":"example-value"}"#)
        let client = IssuerClient(api: api, transport: transport)

        let options = try await client.options(grant: "g-1", .approve, code: "ABCD1234")
        XCTAssertEqual(options.publicKey.rpId, "issuer.example.com")
        XCTAssertEqual(Base64URL.decode(options.publicKey.allowCredentials[0].id), Data([1, 2, 3]))

        let credential = AssertionCredential(credentialID: Data([1, 2, 3]), clientDataJSON: Data("{}".utf8), authenticatorData: Data([9]), signature: Data([0xff]))
        let done = try await client.decide(grant: "g-1", .approve, code: "ABCD1234", credential: credential)

        XCTAssertEqual(transport.requests.map { $0.url!.path }, ["/keys/grants/g-1/approve/options", "/keys/grants/g-1/approve"])
        let sent = try XCTUnwrap(transport.body(1)["credential"] as? [String: Any])
        XCTAssertEqual(sent["id"] as? String, "AQID")
        XCTAssertEqual(sent["rawId"] as? String, "AQID")
        XCTAssertEqual(sent["type"] as? String, "public-key")
        XCTAssertEqual((sent["response"] as? [String: String])?["signature"], "_w")
        XCTAssertTrue(done.isGranted)
        XCTAssertEqual(done.envKeyValue, "example-value")
    }

    // An issuer with members: the button follows who this phone's person is and how far the request got.
    func testWhoSaysYesToWhat() throws {
        func state(_ json: String) throws -> ApprovalState { try JSONDecoder().decode(ApprovalState.self, from: Data(json.utf8)) }
        let own = try state(#"{"person":"ben","needs":"member","confirmedBy":null,"confirmedAt":null}"#)
        let red = try state(#"{"person":"ben","needs":"owner","confirmedBy":null,"confirmedAt":null}"#)
        let confirmed = try state(#"{"person":"ben","needs":"owner","confirmedBy":"passkey:Ben","confirmedAt":"2026-12-29T00:00:00.000Z"}"#)
        XCTAssertEqual([own, red, confirmed].map { $0.yes(member: true) }, [.approve, .confirm, nil])
        XCTAssertEqual([own, red, confirmed].map { $0.yes(member: false) }, [.approve, .approve, .approve])
    }

    func testConfirmingHasItsOwnPath() async throws {
        let transport = StubTransport()
        transport.queue(200, #"{"id":"cg-1","env":"box","status":"pending","approval":{"person":"ben","needs":"owner","confirmedBy":"passkey:Ben","confirmedAt":null}}"#)
        let client = IssuerClient(api: URL(string: "https://keys.example.com")!, transport: transport)
        let credential = AssertionCredential(credentialID: Data([1]), clientDataJSON: Data(), authenticatorData: Data(), signature: Data())
        let answer = try await client.decide(grant: "cg-1", .confirm, code: "ABCD-1234", credential: credential)
        XCTAssertEqual(transport.requests[0].url?.path, "/grants/cg-1/confirm")
        XCTAssertEqual(answer.approval?.confirmed, true)
        XCTAssertFalse(answer.isGranted)
    }

    func testAMembersInboxLeavesOutWhatWaitsForAnOwner() throws {
        func inbox(_ role: String) throws -> Inbox {
            let grant = #""env":"box","code":"C","person":"ben""#
            return try JSONDecoder().decode(Inbox.self, from: Data(#"{"device":{"id":"dv-1","name":"p"},"grants":[{"id":"a",\#(grant)},{"id":"b",\#(grant),"confirmedBy":"passkey:Ben"}],"deploys":[],"devices":[]\#(role)}"#.utf8))
        }
        XCTAssertEqual(try inbox(#","role":"member","person":"ben""#).waiting, 1)
        XCTAssertEqual(try inbox(#","role":"owner""#).waiting, 2)
        XCTAssertEqual(try inbox("").waiting, 2)
    }

    func testAMembersInboxSaysHowRequestsEnded() throws {
        func inbox(_ rest: String) throws -> Inbox {
            try JSONDecoder().decode(Inbox.self, from: Data(#"{"device":{"id":"dv-1","name":"p"},"grants":[],"deploys":[],"devices":[]\#(rest)}"#.utf8))
        }
        XCTAssertNil(try inbox("").decided)
        let decided = try XCTUnwrap(try inbox(#","decided":[{"id":"a","env":"box","capability":{"name":"send.it"},"outcome":"approved","decidedBy":"passkey:Ann","decidedAt":"2026-12-29T00:00:00.000Z"},{"id":"b","env":"box","capability":null,"outcome":"rejected","decidedBy":"passkey:Ann"},{"id":"c","env":"box","outcome":"lapsed","decidedBy":"timeout"}]"#).decided)
        XCTAssertEqual(decided.map(\.decider), ["Ann", "Ann", nil])
        XCTAssertEqual(decided.map(\.approved), [true, false, false])
        XCTAssertEqual(decided.map(\.lapsed), [false, false, true])
        XCTAssertEqual(decided[0].capability?.summary, "send.it")
    }

    func testDeployApproval() async throws {
        let transport = StubTransport()
        transport.queue(200, #"{"id":"ca-0123456789abcdef01234567","status":"pending","rule":"site","ruleCurrent":true,"repository":"example/site","ref":"refs/heads/main","sha":"0123456789abcdef0123456789abcdef01234567","previousSha":"89abcdef0123456789abcdef0123456789abcdef","workflow":".github/workflows/deploy.yml","runId":"42","actor":"octocat","createdAt":"2026-01-02T03:04:05Z","expiresAt":null,"minutes":30,"cloudflare":[{"scope":"worker","workers":["0123456789abcdef"],"permissions":["Workers Scripts Write"]},{"scope":"custom","resources":{"com.cloudflare.api.account.x":"*"},"permissions":["D1 Write"]}]}"#)
        let deploy = try await IssuerClient(api: api, transport: transport).deploy(id: "ca-0123456789abcdef01234567")

        XCTAssertEqual(transport.requests[0].url?.path, "/keys/ci/approvals/ca-0123456789abcdef01234567")
        XCTAssertTrue(deploy.isPending)
        XCTAssertEqual(deploy.cloudflare?[0].scopeText, "worker 01234567")
        XCTAssertEqual(deploy.cloudflare?[1].scopeText, "account x")
        XCTAssertEqual(deploy.commitURL?.absoluteString, "https://github.com/example/site/commit/0123456789abcdef0123456789abcdef01234567")
        XCTAssertEqual(deploy.compareURL?.absoluteString, "https://github.com/example/site/compare/89abcdef0123456789abcdef0123456789abcdef..0123456789abcdef0123456789abcdef01234567")
        XCTAssertEqual(deploy.runURL?.absoluteString, "https://github.com/example/site/actions/runs/42")
    }

    func testCustomPolicyResourcesAreShort() throws {
        let policy = try JSONDecoder().decode(CloudflarePolicy.self, from: Data(#"{"scope":"custom","permissions":["Workers Scripts Write"],"resources":{"com.cloudflare.api.account.zone.abcdef01zone":"*","com.cloudflare.api.account.01234567account":"*"}}"#.utf8))
        XCTAssertEqual(policy.scopeText, "account 01234567, zone abcdef01")
        XCTAssertEqual(CloudflarePolicy.shortResource("com.cloudflare.api.account.zone.*"), "all zones")
        XCTAssertEqual(CloudflarePolicy.shortResource("com.cloudflare.edge.r2.bucket.01234567_default_photos"), "bucket photos")
    }

    func testLinksAreOnlyBuiltFromWhatLooksLikeGitHub() throws {
        let odd = try JSONDecoder().decode(DeployApproval.self, from: Data(#"{"id":"x","status":"pending","rule":"r","repository":"evil.example/a/b","ref":"r","sha":"zzz","runId":"1/../2"}"#.utf8))
        XCTAssertNil(odd.commitURL)
        XCTAssertNil(odd.compareURL)
        XCTAssertNil(odd.runURL)
    }

    func testTheIssuersRefusalIsKept() async throws {
        let transport = StubTransport()
        transport.queue(404, #"{"error":"not_found","message":"no request with this code"}"#)
        do {
            _ = try await IssuerClient(api: api, transport: transport).find(code: "ABCD1234")
            XCTFail("expected a refusal")
        } catch let error as IssuerError {
            XCTAssertEqual(error, .api(status: 404, code: "not_found", message: "no request with this code"))
        }
    }

    func testIdsThatAreNotIdsNeverReachAPath() async {
        let transport = StubTransport()
        do {
            _ = try await IssuerClient(api: api, transport: transport).deploy(id: "../grants/x")
            XCTFail("expected a refusal")
        } catch {
            XCTAssertTrue(transport.requests.isEmpty)
        }
    }

    func testDeploymentInfo() async throws {
        let origin = URL(string: "https://issuer.example.com")!
        let transport = StubTransport()
        transport.queue(200, #"{"version":1,"name":"Example keys","rpId":"issuer.example.com","origin":"https://issuer.example.com","issuer":"https://issuer.example.com","api":"https://issuer.example.com/keys","gatewayAudience":null,"deployApprovals":true,"apps":["ABCDE12345.com.example.shipkey"]}"#)
        transport.queue(404, #"{"error":"not_found"}"#)
        transport.queue(200, "<html>")

        let info = try await IssuerClient.deployment(origin: origin, transport: transport)
        XCTAssertEqual(info?.name, "Example keys")
        XCTAssertEqual(transport.requests[0].url?.absoluteString, "https://issuer.example.com/.well-known/shipkey.json")
        let old = try await IssuerClient.deployment(origin: origin, transport: transport)
        XCTAssertNil(old)
        do {
            _ = try await IssuerClient.deployment(origin: origin, transport: transport)
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual(error as? IssuerError, .notAnIssuer)
        }
    }
}
