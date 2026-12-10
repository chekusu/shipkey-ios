import XCTest
@testable import ShipkeyKit

final class NodeSetupTests: XCTestCase {
    let api = URL(string: "https://keys.example.com")!

    func testSetupLinks() throws {
        let link = try XCTUnwrap(ApprovalLink("https://keys.example.com/node/setup#abcdefghjkmn2345"))
        XCTAssertEqual(link.kind, .setup(code: "ABCDEFGHJKMN2345"))
        XCTAssertEqual(link.api.absoluteString, "https://keys.example.com")
        XCTAssertEqual(link.url.absoluteString, "https://keys.example.com/node/setup#ABCDEFGHJKMN2345")
        for text in ["https://keys.example.com/node/setup", "https://keys.example.com/node/setup#SHORT", "https://keys.example.com/node/setup#ABCDEFGHJKMN2345/x"] {
            XCTAssertNil(ApprovalLink(text), text)
        }
    }

    func testAddingThisPhonesKeyAsAnApprover() async throws {
        let transport = StubTransport()
        transport.queue(200, #"{"added":{"id":"AQID","name":"Phone"}}"#)
        let entry = ApproverEntry(credentialID: Data([1, 2, 3]), spki: Data([4, 5, 6]), name: #"Ada's "Phone""#)
        XCTAssertEqual(entry.name, "Ada's Phone")
        let added = try await NodeSetupClient(api: api, transport: transport).addApprover(code: "ABCDEFGHJKMN2345", approver: entry)
        XCTAssertEqual(added.id, "AQID")
        XCTAssertEqual(transport.requests[0].url?.absoluteString, "https://keys.example.com/node/approvers")
        XCTAssertEqual(transport.body(0)["code"] as? String, "ABCDEFGHJKMN2345")
        XCTAssertEqual((transport.body(0)["approver"] as? [String: Any])?["publicKey"] as? String, "BAUG")
    }

    func testAUsedCodeSaysSo() async {
        let transport = StubTransport()
        transport.queue(403, #"{"error":"invite_invalid","message":"used"}"#)
        do {
            _ = try await NodeSetupClient(api: api, transport: transport).addApprover(code: "X", approver: ApproverEntry(id: "a", name: "b", publicKey: "c"))
            XCTFail("no error")
        } catch {
            XCTAssertEqual(error as? IssuerError, .api(status: 403, code: "invite_invalid", message: "used"))
        }
    }

    func testTheRelayTradesTheTokenForATicket() async throws {
        XCTAssertNil(PushRelayClient(relay: "http://push.example.com"))
        let transport = StubTransport()
        transport.queue(200, #"{"ticket":"tk1.abcdefghijklmnopqrstuvwxyz"}"#)
        let relay = try XCTUnwrap(PushRelayClient(relay: "https://push.example.com/", transport: transport))
        let ticket = try await relay.register(PushRegistration(token: "ab", bundleId: "com.example.shipkey", development: true))
        XCTAssertEqual(ticket, "tk1.abcdefghijklmnopqrstuvwxyz")
        XCTAssertEqual(transport.requests[0].url?.absoluteString, "https://push.example.com/v1/register")
        XCTAssertEqual(transport.body(0)["environment"] as? String, "development")
    }

    func testTheInboxSendsATicketAndNeverTheToken() async throws {
        let transport = StubTransport()
        let client = DeviceClient(api: api, signer: SoftwareSigner(), transport: transport)
        transport.queue(200, """
        {"device":{"id":"\(client.deviceId)","name":"Phone"},"pushConfigured":true,"pushRelay":"https://push.example.com","grants":[],"deploys":[],"devices":[]}
        """)
        let inbox = try await client.inbox(push: PushRegistration(token: "ab", bundleId: "com.example.shipkey", development: false), ticket: "tk1.abcdefghijklmnopqrstuvwxyz")
        XCTAssertEqual(inbox.pushRelay, "https://push.example.com")
        XCTAssertEqual(transport.body(0) as NSDictionary, ["pushTicket": "tk1.abcdefghijklmnopqrstuvwxyz"] as NSDictionary)
    }

    func testANodeSaysWhatItIs() throws {
        let info = try JSONDecoder().decode(DeploymentInfo.self, from: Data(#"{"version":1,"name":"Home","rpId":"keys.example.com","origin":"https://keys.example.com","issuer":"https://keys.example.com","api":"https://keys.example.com","gatewayAudience":"keys.example.com","deployApprovals":false,"apps":[],"provisioner":null,"gateway":"https://keys.example.com/gateway","pushRelay":"https://push.example.com","kind":"node"}"#.utf8))
        XCTAssertTrue(info.isNode)
        XCTAssertEqual(info.gateway, "https://keys.example.com/gateway")
        let old = try JSONDecoder().decode(DeploymentInfo.self, from: Data(#"{"version":1,"name":"W","rpId":"a.example.com","origin":"https://a.example.com","issuer":"https://a.example.com","api":"https://a.example.com","gatewayAudience":null,"deployApprovals":false,"apps":[],"provisioner":null}"#.utf8))
        XCTAssertFalse(old.isNode)
    }
}
