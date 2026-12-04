import CryptoKit
import Foundation

// A P-256 key that signs for this device: its requests to an issuer's inbox, or (as an approver) the assertions
// themselves. The private half stays wherever the app keeps it (the Secure Enclave on a phone).
public protocol P256Signer: Sendable {
    var publicKeyX963: Data { get }                      // 0x04 || X || Y, 65 bytes
    func sign(_ message: Data) throws -> Data            // ECDSA over SHA-256 of the message, DER
}

public enum PublicKeyFormat {
    // SubjectPublicKeyInfo for a P-256 key: the form an issuer's configuration and endpoints take.
    private static let prefix = Data([
        0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01,
        0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00
    ])

    public static func spki(x963: Data) -> Data { prefix + x963 }

    // What a person compares between the app and the issuer's page: the first 8 bytes of the SHA-256 of the SPKI.
    public static func fingerprint(spki: Data) -> String {
        SHA256.hash(data: spki).prefix(8).map { String(format: "%02x", $0) }.joined(separator: " ")
    }

    // The id an issuer gives a device: derived from its key, so the app knows it before the issuer answers.
    public static func deviceId(spki: Data) -> String {
        "dv-" + SHA256.hash(data: spki).prefix(10).map { String(format: "%02x", $0) }.joined()
    }
}

// A key in memory, for tests and the demo.
public struct SoftwareSigner: P256Signer {
    private let key: P256.Signing.PrivateKey
    public init() { key = P256.Signing.PrivateKey() }
    public var publicKeyX963: Data { key.publicKey.x963Representation }
    public func sign(_ message: Data) throws -> Data { try key.signature(for: message).derRepresentation }
}

// A WebAuthn assertion made by a key the app holds itself (docs/design.md, "Signing"): what a passkey's
// authenticator would answer, assembled here. The issuer verifies it exactly like a passkey's: relying party hash,
// user presence and verification flags, client data with its challenge and origin, signature over both.
public enum LocalAssertion {
    public static func make(options: AssertionOptions, origin: String, credentialID: Data, signer: P256Signer) throws -> AssertionCredential {
        // Field order and spelling as browsers write them; the issuer reads it as JSON.
        let client: [(String, String)] = [("type", "\"webauthn.get\""), ("challenge", quoted(options.publicKey.challenge)), ("origin", quoted(origin)), ("crossOrigin", "false")]
        let clientData = Data(("{" + client.map { "\"\($0.0)\":\($0.1)" }.joined(separator: ",") + "}").utf8)
        var authenticator = Data(SHA256.hash(data: Data(options.publicKey.rpId.utf8)))
        authenticator.append(0x05)                       // user present, user verified: the key needs Face ID to sign
        authenticator.append(contentsOf: [0, 0, 0, 0])   // no signature counter
        let signature = try signer.sign(authenticator + Data(SHA256.hash(data: clientData)))
        return AssertionCredential(credentialID: credentialID, clientDataJSON: clientData, authenticatorData: authenticator, signature: signature)
    }

    private static func quoted(_ text: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [text], options: [.withoutEscapingSlashes])) ?? Data("[\"\"]".utf8)
        return String(String(decoding: data, as: UTF8.self).dropFirst().dropLast())
    }
}
