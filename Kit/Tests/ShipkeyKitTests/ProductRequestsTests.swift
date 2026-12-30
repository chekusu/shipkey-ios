import XCTest
@testable import ShipkeyKit

final class ProductRequestsTests: XCTestCase {
    static let waiting = #"{"requests":[{"code":"ABCD-1234","approveUrl":"https://issuer.example.com/provision/#ABCD-1234","request":{"id":"pr-1","status":"pending","product":"example-app","worker":"example-app-prod","secretName":"GATEWAY_TOKEN","providers":["openai"],"days":365,"audience":"gw.example.com","note":"launch","requestedBy":"agent-1","createdAt":"2026-01-02T03:04:05.678Z","expiresAt":"2026-01-03T03:04:05.678Z","decidedAt":null,"decidedBy":null,"token":null,"error":null,"apple":{"bundleId":"com.example.app","name":"Example","sku":"example","locale":"en-US","group":"Team"},"backend":null,"domain":{"name":"example.com","years":1,"total":"10.00","currency":"USD"},"email":null}}]}"#
    static let token = #"{"code":"ABCD-1234","request":{"id":"pr-1","status":"pending","product":"example-app"}}"#
    static let options = #"{"publicKey":{"challenge":"Y2hhbGxlbmdl","rpId":"issuer.example.com","timeout":120000,"userVerification":"required","allowCredentials":[]}}"#

    func testTheListIsSignedByTheDevice() async throws {
        let transport = StubTransport()
        let client = DeviceClient(api: URL(string: "https://issuer.example.com/provision")!, signer: SoftwareSigner(), transport: transport)
        transport.queue(200, Self.waiting)
        let list = try await client.productRequests()
        XCTAssertEqual(list.requests.first?.code, "ABCD-1234")
        XCTAssertEqual(list.requests.first?.request.product, "example-app")
        XCTAssertEqual(list.requests.first?.request.domain?.name, "example.com")
        XCTAssertEqual(list.requests.first?.request.apple?.name, "Example")
        XCTAssertEqual(transport.requests[0].url?.absoluteString, "https://issuer.example.com/provision/app/requests")
        XCTAssertEqual(transport.requests[0].value(forHTTPHeaderField: "x-shipkey-device"), client.deviceId)
    }

    func testADecisionAsksForTheChallengeThenSendsTheSignature() async throws {
        let transport = StubTransport()
        let client = DeviceClient(api: URL(string: "https://issuer.example.com/provision")!, signer: SoftwareSigner(), transport: transport)
        transport.queue(200, Self.options)
        _ = try await client.productOptions(.approve, code: "ABCD-1234")
        XCTAssertEqual(transport.requests[0].url?.path, "/provision/actions/options")
        XCTAssertEqual(transport.body(0) as NSDictionary, ["action": "approve", "code": "ABCD-1234"] as NSDictionary)
        XCTAssertNil(transport.requests[0].value(forHTTPHeaderField: "x-shipkey-signature"))
        let request = #"{"request":{"id":"pr-1","status":"approved","product":"example-app"}}"#
        transport.queue(200, request)
        let credential = AssertionCredential(credentialID: Data([1, 2, 3]), clientDataJSON: Data("{}".utf8), authenticatorData: Data([0]), signature: Data([1]))
        let answer = try await client.decideProduct(.approve, code: "ABCD-1234", credential: credential)
        XCTAssertEqual(answer.status, "approved")
        XCTAssertEqual(transport.requests[1].url?.path, "/provision/actions/act")
        XCTAssertEqual(transport.body(1)["action"] as? String, "approve")
        XCTAssertEqual(transport.body(1)["code"] as? String, "ABCD-1234")
    }

    func testOnlyATokenAloneIsWholeHere() throws {
        let nulls = Self.token.replacingOccurrences(of: "}}", with: #","audience":null,"token":null,"apple":null,"backend":null,"deploy":null}}"#)
        for text in [Self.token, nulls] {
            XCTAssertTrue(try JSONDecoder().decode(WaitingProductRequest.self, from: Data(text.utf8)).request.isWholeHere)
        }
        for part in [#""apple":{"name":"Example"}"#, #""domain":{"name":"example.com"}"#, #""email":{"name":"Example"}"#] {
            let text = Self.token.replacingOccurrences(of: "}}", with: ",\(part)}}")
            XCTAssertFalse(try JSONDecoder().decode(WaitingProductRequest.self, from: Data(text.utf8)).request.isWholeHere, part)
        }
        for part in ["backend", "deploy", "somethingNew"] {
            let text = Self.token.replacingOccurrences(of: "}}", with: ",\"\(part)\":{\"product\":\"example-app\"}}}")
            let read = try JSONDecoder().decode(WaitingProductRequest.self, from: Data(text.utf8))
            XCTAssertFalse(read.request.isWholeHere, part)
            XCTAssertEqual(read.request.other, [part])
            // Kept on the phone and read again, it still knows.
            XCTAssertEqual(try JSONDecoder().decode(WaitingProductRequest.self, from: JSONEncoder().encode(read)), read)
        }
    }

    func testARequestSaysHowItEnded() throws {
        func request(_ status: String, _ extra: String = "") throws -> ProductRequest {
            try JSONDecoder().decode(ProductRequest.self, from: Data(#"{"id":"pr-1","status":"\#(status)","product":"example-app","expiresAt":"2026-01-03T03:04:05.678Z"\#(extra)}"#.utf8))
        }
        let before = Date(timeIntervalSince1970: 1_767_300_000), after = Date(timeIntervalSince1970: 1_767_500_000)
        XCTAssertNil(try request("pending").outcome(now: before))
        XCTAssertEqual(try request("pending").outcome(now: after), .lapsed)
        XCTAssertEqual(try request("lapsed").outcome(now: after), .lapsed)
        XCTAssertEqual(try request("rejected").outcome(now: before), .rejected)
        XCTAssertEqual(try request("failed").outcome(now: before), .failed)
        let approved = try request("approved", #","decidedAt":"2026-01-02T04:00:00.000Z","decidedBy":"passkey:Ann""#)
        XCTAssertEqual(approved.outcome(now: after), .approved)
        XCTAssertEqual(approved.decidedBy, "passkey:Ann")
        // Kept on the phone with the decision, and read again.
        XCTAssertEqual(try JSONDecoder().decode(ProductRequest.self, from: JSONEncoder().encode(approved)), approved)
    }
}
