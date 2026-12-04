import CryptoKit
import XCTest
@testable import ShipkeyKit

final class DeviceClientTests: XCTestCase {
    let api = URL(string: "https://issuer.example.com/keys")!
    static let options = #"{"device":{"id":"dv-1","name":"Phone"},"publicKey":{"challenge":"Y2hhbGxlbmdl","rpId":"issuer.example.com","timeout":300000,"userVerification":"required","allowCredentials":[{"type":"public-key","id":"AQID"}]}}"#

    func testTheDeviceIdAndFingerprintComeFromTheKey() {
        let signer = SoftwareSigner()
        let spki = PublicKeyFormat.spki(x963: signer.publicKeyX963)
        XCTAssertEqual(spki.count, 91)
        // The same bytes CryptoKit calls the key's DER representation.
        XCTAssertEqual(spki, try P256.Signing.PublicKey(x963Representation: signer.publicKeyX963).derRepresentation)
        let id = PublicKeyFormat.deviceId(spki: spki)
        XCTAssertNotNil(id.range(of: "^dv-[0-9a-f]{20}$", options: .regularExpression))
        XCTAssertNotNil(PublicKeyFormat.fingerprint(spki: spki).range(of: "^([0-9a-f]{2} ){7}[0-9a-f]{2}$", options: .regularExpression))
    }

    func testPairingSendsTheKeyAndTheApproversAnswer() async throws {
        let transport = StubTransport()
        let signer = SoftwareSigner()
        let client = DeviceClient(api: api, signer: signer, transport: transport)
        transport.queue(200, Self.options)
        transport.queue(200, #"{"device":{"id":"dv-1","name":"Phone","pairedBy":"owner","createdAt":"2026-01-02T03:04:05.678Z","lastSeenAt":null,"push":false}}"#)
        let options = try await client.pairOptions(name: "Phone")
        XCTAssertEqual(options.publicKey.rpId, "issuer.example.com")
        let credential = AssertionCredential(credentialID: Data([1, 2, 3]), clientDataJSON: Data("{}".utf8), authenticatorData: Data([0]), signature: Data([1]))
        let device = try await client.pair(name: "Phone", credential: credential)
        XCTAssertEqual(device.pairedBy, "owner")
        XCTAssertEqual(transport.requests[0].url?.absoluteString, "https://issuer.example.com/keys/devices/pair/options")
        XCTAssertEqual(transport.body(1)["publicKey"] as? String, Base64URL.encode(client.publicKey))
        XCTAssertEqual((transport.body(1)["credential"] as? [String: Any])?["id"] as? String, "AQID")
        XCTAssertNil(transport.requests[1].value(forHTTPHeaderField: "x-shipkey-signature"))
    }

    func testThePairingPageCarriesTheKeyInItsFragment() {
        let client = DeviceClient(api: api, signer: SoftwareSigner(), transport: StubTransport())
        let url = client.pairPage(name: "Ada's iPhone")
        XCTAssertEqual(url?.absoluteString, "https://issuer.example.com/keys/pair#k=\(Base64URL.encode(client.publicKey))&n=Ada%27s%20iPhone")
    }

    func testTheInboxIsSignedByTheDeviceKey() async throws {
        let transport = StubTransport()
        let signer = SoftwareSigner()
        let client = DeviceClient(api: api, signer: signer, transport: transport, now: { Date(timeIntervalSince1970: 1_800_000_000) })
        transport.queue(200, """
        {"device":{"id":"\(client.deviceId)","name":"Phone","pairedBy":"owner","createdAt":null,"lastSeenAt":null,"push":true,"current":true},
         "pushConfigured":true,
         "grants":[{"id":"cg-1","env":"laptop","note":"n","code":"ABCD-EFGH","profile":null,"enrolled":false,"requestedFrom":"Tokyo, JP","createdAt":"2026-01-02T03:04:05.678Z"}],
         "deploys":[{"id":"ca-000000000000000000000001","rule":"deploy","repository":"example/app","ref":"refs/heads/main","sha":"abc","workflow":"w.yml","runId":"1","actor":"octocat","createdAt":null,"expiresAt":null}],
         "devices":[]}
        """)
        let inbox = try await client.inbox(push: PushRegistration(token: "ab12", bundleId: "com.example.shipkey", development: true))
        XCTAssertEqual(inbox.grants.first?.code, "ABCD-EFGH")
        XCTAssertEqual(inbox.deploys.first?.rule, "deploy")

        let request = transport.requests[0]
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-shipkey-device"), client.deviceId)
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-shipkey-time"), "1800000000000")
        XCTAssertEqual(transport.body(0)["pushEnvironment"] as? String, "development")
        let signature = try XCTUnwrap(Base64URL.decode(request.value(forHTTPHeaderField: "x-shipkey-signature") ?? ""))
        let message = DeviceClient.message(method: "POST", path: "/keys/app/inbox", time: "1800000000000", body: request.httpBody ?? Data())
        let key = try P256.Signing.PublicKey(x963Representation: signer.publicKeyX963)
        XCTAssertTrue(key.isValidSignature(try P256.Signing.ECDSASignature(derRepresentation: signature), for: message))
    }

    func testALocalAssertionIsWhatAnIssuerVerifies() throws {
        let signer = SoftwareSigner()
        let options = try JSONDecoder().decode(AssertionOptions.self, from: Data(Self.options.utf8))
        let credential = try LocalAssertion.make(options: options, origin: "https://issuer.example.com", credentialID: Data([9, 9]), signer: signer)
        let clientData = try XCTUnwrap(Base64URL.decode(credential.response.clientDataJSON))
        let parsed = try XCTUnwrap(JSONSerialization.jsonObject(with: clientData) as? [String: Any])
        XCTAssertEqual(parsed["type"] as? String, "webauthn.get")
        XCTAssertEqual(parsed["challenge"] as? String, "Y2hhbGxlbmdl")
        XCTAssertEqual(parsed["origin"] as? String, "https://issuer.example.com")
        XCTAssertEqual(parsed["crossOrigin"] as? Bool, false)
        XCTAssertTrue(String(decoding: clientData, as: UTF8.self).contains(#""origin":"https://issuer.example.com""#))

        let authenticator = try XCTUnwrap(Base64URL.decode(credential.response.authenticatorData))
        XCTAssertEqual(authenticator.count, 37)
        XCTAssertEqual(authenticator.prefix(32), Data(SHA256.hash(data: Data("issuer.example.com".utf8))))
        XCTAssertEqual(authenticator[32], 0x05)
        let signature = try XCTUnwrap(Base64URL.decode(credential.response.signature))
        let key = try P256.Signing.PublicKey(x963Representation: signer.publicKeyX963)
        XCTAssertTrue(key.isValidSignature(try P256.Signing.ECDSASignature(derRepresentation: signature), for: authenticator + Data(SHA256.hash(data: clientData))))
        XCTAssertEqual(credential.id, Base64URL.encode(Data([9, 9])))
    }

    func testListAndRevoke() async throws {
        let transport = StubTransport()
        let client = IssuerClient(api: api, transport: transport)
        transport.queue(200, #"{"grants":[{"id":"cg-1","env":"laptop","status":"issued","expiresAt":"2026-01-02T03:04:05.678Z"}],"manifest":null}"#)
        transport.queue(200, #"{"revoked":["cg-1"]}"#)
        let credential = AssertionCredential(credentialID: Data([1]), clientDataJSON: Data(), authenticatorData: Data(), signature: Data())
        let list = try await client.list(credential: credential)
        XCTAssertEqual(list.grants.first?.env, "laptop")
        try await client.revoke(grant: "cg-1", credential: credential)
        XCTAssertEqual(transport.requests[1].url?.path, "/keys/grants/cg-1/revoke")
    }
}
