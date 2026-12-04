import CryptoKit
import XCTest
@testable import ShipkeyKit

final class VaultClientTests: XCTestCase {
    // A deployment's configuration key as its Worker derives it: HMAC-SHA256(root, "shipkey/config-key/v1").
    static func configKey(root: String) -> Curve25519.KeyAgreement.PrivateKey {
        let seed = HMAC<SHA256>.authenticationCode(for: Data("shipkey/config-key/v1".utf8), using: SymmetricKey(data: Data(root.utf8)))
        return try! Curve25519.KeyAgreement.PrivateKey(rawRepresentation: Data(seed))
    }

    // Made by the issuer's own code (scripts/seal.ts) with this root: the two sides agree on the format.
    func testOpensWhatTheIssuersCodeSealed() throws {
        let key = Self.configKey(root: "test-root-not-a-secret")
        XCTAssertEqual(Base64URL.encode(key.publicKey.rawRepresentation), "0zHxZM_2vfskUhZgUnjHj6BD1Ew7Rg36jlKYK5XbOAw")
        let sealed = "sealed1.MKFmxVN9fWXvUTEFxXbD-Xnnw2IZdwcMiRsyHdAkXls.KV4zu1XCUFm7WiTo.5jcjipVVsIZjOfjmDXeazVOTRzfgHc3inz08DSAKgYxx"
        XCTAssertEqual(try Sealed.open(sealed, name: "VAULT_TOKEN", with: key), "ops_example_token")
    }

    func testASealedValueOpensOnlyUnderItsNameAndKey() throws {
        let key = Self.configKey(root: "test-root-not-a-secret")
        let publicKey = Base64URL.encode(key.publicKey.rawRepresentation)
        let sealed = try Sealed.seal("a token", name: "VAULT_TOKEN", to: publicKey)
        XCTAssertNotNil(sealed.range(of: "^sealed1\\.[A-Za-z0-9_-]{43}\\.[A-Za-z0-9_-]{16}\\.[A-Za-z0-9_-]+$", options: .regularExpression))
        XCTAssertFalse(sealed.contains("a token"))
        XCTAssertEqual(try Sealed.open(sealed, name: "VAULT_TOKEN", with: key), "a token")
        XCTAssertThrowsError(try Sealed.open(sealed, name: "KEY_VALUE", with: key))
        XCTAssertThrowsError(try Sealed.open(sealed, name: "VAULT_TOKEN", with: Self.configKey(root: "another root")))
        XCTAssertNotEqual(sealed, try Sealed.seal("a token", name: "VAULT_TOKEN", to: publicKey))
        XCTAssertThrowsError(try Sealed.seal("a token", name: "VAULT_TOKEN", to: "AAAA")) { XCTAssertEqual($0 as? Sealed.SealError, .badKey) }
    }

    static let state = #"{"configKey":"0zHxZM_2vfskUhZgUnjHj6BD1Ew7Rg36jlKYK5XbOAw","providers":[{"id":"openai","name":"OpenAI","secret":"OPENAI_API_KEY","console":"https://platform.openai.com/api-keys","permissions":["Model capabilities: write"],"automated":true}],"vault":{"kind":"1password","name":"Gateway","items":[{"item":"OpenAI","field":"credential","secret":"OPENAI_API_KEY"}],"canWrite":true,"connectedAt":"2026-01-02T03:04:05.678Z","lastSync":{"at":"2026-01-02T04:00:00.000Z","changed":["OPENAI_API_KEY"],"failed":[]}},"plans":[{"id":"kp-1","provider":"openai","keyName":"gateway","secret":"OPENAI_API_KEY","item":"OpenAI","rotateDays":90,"mode":"agent","status":"waiting","detail":null,"handoff":"https://browser.example.com/h/1","lastRotatedAt":null,"nextRotationAt":null}]}"#
    static let options = #"{"publicKey":{"challenge":"Y2hhbGxlbmdl","rpId":"issuer.example.com","timeout":300000,"userVerification":"required","allowCredentials":[]}}"#

    func testReadingTheVaultIsSignedByTheDevice() async throws {
        let transport = StubTransport()
        let client = DeviceClient(api: URL(string: "https://issuer.example.com/provision")!, signer: SoftwareSigner(), transport: transport)
        transport.queue(200, Self.state)
        let state = try await client.vault()
        XCTAssertEqual(state.vault?.items.first?.secret, "OPENAI_API_KEY")
        XCTAssertEqual(state.plans.first?.status, "waiting")
        XCTAssertEqual(transport.requests[0].url?.absoluteString, "https://issuer.example.com/provision/app/vault")
        XCTAssertEqual(transport.requests[0].value(forHTTPHeaderField: "x-shipkey-device"), client.deviceId)
        XCTAssertNotNil(transport.requests[0].value(forHTTPHeaderField: "x-shipkey-signature"))
    }

    func testConnectingSendsTheSameRequestForTheChallengeAndWithTheSignature() async throws {
        let transport = StubTransport()
        let client = DeviceClient(api: URL(string: "https://issuer.example.com/provision")!, signer: SoftwareSigner(), transport: transport)
        transport.queue(200, Self.options)
        transport.queue(200, Self.state)
        let request = VaultRequest(kind: "1password", name: "Gateway", items: [VaultItem(item: "OpenAI", secret: "OPENAI_API_KEY")], token: "sealed1.a.b.c")
        _ = try await client.connectOptions(request)
        let credential = AssertionCredential(credentialID: Data([1, 2, 3]), clientDataJSON: Data("{}".utf8), authenticatorData: Data([0]), signature: Data([1]))
        _ = try await client.connect(request, credential: credential)
        XCTAssertEqual(transport.requests[1].url?.path, "/provision/vault/connect")
        var sent = transport.body(1)
        XCTAssertEqual((sent.removeValue(forKey: "credential") as? [String: Any])?["id"] as? String, "AQID")
        XCTAssertEqual(sent as NSDictionary, transport.body(0) as NSDictionary)
        XCTAssertEqual(sent["token"] as? String, "sealed1.a.b.c")
        XCTAssertNil(transport.requests[1].value(forHTTPHeaderField: "x-shipkey-signature"))
    }

    func testAKeyPlanCarriesAPastedKeyOnlySealed() async throws {
        let transport = StubTransport()
        let client = DeviceClient(api: URL(string: "https://issuer.example.com/provision")!, signer: SoftwareSigner(), transport: transport)
        transport.queue(200, Self.options)
        let key = Self.configKey(root: "test-root-not-a-secret")
        let sealed = try Sealed.seal("sk-example", name: DeviceClient.keyValueName, to: Base64URL.encode(key.publicKey.rawRepresentation))
        _ = try await client.planOptions(KeyPlanRequest(provider: "openai", keyName: "gateway", item: "OpenAI", rotateDays: nil, mode: "manual", value: sealed))
        XCTAssertEqual(transport.requests[0].url?.path, "/provision/keys/plans/options")
        XCTAssertFalse(String(decoding: transport.requests[0].httpBody ?? Data(), as: UTF8.self).contains("sk-example"))
        XCTAssertEqual(try Sealed.open(transport.body(0)["value"] as? String ?? "", name: "KEY_VALUE", with: key), "sk-example")
    }
}
