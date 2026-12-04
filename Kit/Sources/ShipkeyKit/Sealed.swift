import CryptoKit
import Foundation

// A secret only one deployment can read: sealed to the configuration key it publishes at /config-key.json
// (packages/issuer/README.md in the shipkey repository, "Sealed settings"). The phone seals a pasted token before it
// is sent, so nothing between the phone and the deployment's Worker holds it readable, and it is not kept here.
//
//   sealed1.<ephemeral X25519 public key>.<iv>.<AES-256-GCM ciphertext and tag>      (base64url parts)
//
// The AES key is HKDF-SHA256 of the shared secret, salted with both public keys, with the value's name as info and
// as additional data: a value sealed under one name cannot be used under another.
public enum Sealed {
    public enum SealError: Error, Equatable {
        case badKey
    }

    public static func seal(_ value: String, name: String, to publicKey: String) throws -> String {
        try seal(value, name: name, to: publicKey, ephemeral: Curve25519.KeyAgreement.PrivateKey(), nonce: AES.GCM.Nonce())
    }

    static func seal(_ value: String, name: String, to publicKey: String, ephemeral: Curve25519.KeyAgreement.PrivateKey, nonce: AES.GCM.Nonce) throws -> String {
        guard let raw = Base64URL.decode(publicKey), raw.count == 32,
              let recipient = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: raw) else { throw SealError.badKey }
        let mine = ephemeral.publicKey.rawRepresentation
        let key = try self.key(shared: ephemeral.sharedSecretFromKeyAgreement(with: recipient), ephemeral: mine, recipient: raw, name: name)
        let box = try AES.GCM.seal(Data(value.utf8), using: key, nonce: nonce, authenticating: Data(name.utf8))
        return ["sealed1", Base64URL.encode(mine), Base64URL.encode(Data(nonce)), Base64URL.encode(box.ciphertext + box.tag)].joined(separator: ".")
    }

    // The deployment's side, here for the tests: what its Worker does with its private key.
    static func open(_ sealed: String, name: String, with privateKey: Curve25519.KeyAgreement.PrivateKey) throws -> String {
        let parts = sealed.split(separator: ".").map(String.init)
        guard parts.count == 4, parts[0] == "sealed1",
              let ephemeral = Base64URL.decode(parts[1]), let iv = Base64URL.decode(parts[2]), let body = Base64URL.decode(parts[3]), body.count >= 16 else {
            throw SealError.badKey
        }
        let shared = try privateKey.sharedSecretFromKeyAgreement(with: Curve25519.KeyAgreement.PublicKey(rawRepresentation: ephemeral))
        let key = self.key(shared: shared, ephemeral: ephemeral, recipient: privateKey.publicKey.rawRepresentation, name: name)
        let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: iv), ciphertext: body.dropLast(16), tag: body.suffix(16))
        return String(decoding: try AES.GCM.open(box, using: key, authenticating: Data(name.utf8)), as: UTF8.self)
    }

    private static func key(shared: SharedSecret, ephemeral: Data, recipient: Data, name: String) -> SymmetricKey {
        shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: ephemeral + recipient, sharedInfo: Data("shipkey/sealed/v1/\(name)".utf8), outputByteCount: 32)
    }
}
