import CryptoKit
import Foundation
import LocalAuthentication
import Security
import ShipkeyKit

// A P-256 key kept by the system. On a phone it is made in the Secure Enclave and never leaves it. The simulator has
// no enclave, and an unsigned simulator build has no keychain either, so there the key is kept in the app's
// preferences (for trying the app, not for approving anything real).
struct KeychainKey: P256Signer, @unchecked Sendable {
    enum Purpose: String {
        case device = "shipkey.device.v1"       // signs this device's inbox requests; no prompt
        case approver = "shipkey.approver.v1"   // signs approvals; every signature needs Face ID or Touch ID
    }

    enum KeyError: Error {
        case unavailable(String)
        case cancelled
    }

    private let key: SecKey
    let publicKeyX963: Data

    private init(key: SecKey) throws {
        guard let publicKey = SecKeyCopyPublicKey(key), let data = SecKeyCopyExternalRepresentation(publicKey, nil) as Data? else {
            throw KeyError.unavailable("public key")
        }
        self.key = key
        publicKeyX963 = data
    }

    var spki: Data { PublicKeyFormat.spki(x963: publicKeyX963) }

    // The credential id an issuer lists this key under as an approver: derived from the key, so it needs no storage.
    var credentialID: Data { Data(SHA256.hash(data: spki).prefix(16)) }

    func sign(_ message: Data) throws -> Data {
        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, message as CFData, &error) as Data? else {
            let failure = error?.takeRetainedValue()
            if let failure, CFErrorGetDomain(failure) as String == LAError.errorDomain,
               [LAError.userCancel.rawValue, LAError.appCancel.rawValue, LAError.systemCancel.rawValue].contains(CFErrorGetCode(failure)) {
                throw KeyError.cancelled
            }
            throw KeyError.unavailable(failure.map { CFErrorCopyDescription($0) as String } ?? "signature")
        }
        return signature
    }

    #if !targetEnvironment(simulator)
    private static func query(_ purpose: Purpose) -> [String: Any] {
        [kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: Data(purpose.rawValue.utf8), kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom]
    }
    #endif

    #if targetEnvironment(simulator)
    private static let attributes: [String: Any] = [
        kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits as String: 256,
        kSecAttrKeyClass as String: kSecAttrKeyClassPrivate
    ]

    static func load(_ purpose: Purpose, context: LAContext? = nil) -> KeychainKey? {
        guard let data = UserDefaults.standard.data(forKey: purpose.rawValue),
              let key = SecKeyCreateWithData(data as CFData, attributes as CFDictionary, nil) else { return nil }
        return try? KeychainKey(key: key)
    }

    static func create(_ purpose: Purpose) throws -> KeychainKey {
        if let existing = load(purpose) { return existing }
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error),
              let data = SecKeyCopyExternalRepresentation(key, nil) as Data? else {
            throw KeyError.unavailable(error.map { CFErrorCopyDescription($0.takeRetainedValue()) as String } ?? "key")
        }
        UserDefaults.standard.set(data, forKey: purpose.rawValue)
        return try KeychainKey(key: key)
    }

    static func delete(_ purpose: Purpose) {
        UserDefaults.standard.removeObject(forKey: purpose.rawValue)
    }
    #else
    // With `context`, the key comes back tied to it: a context that already passed Face ID lets it sign without asking
    // again, so the prompt is the app's own (with its reason, on the main thread, while the app is in front) and not
    // one the keychain raises from a background thread in the middle of a signature.
    static func load(_ purpose: Purpose, context: LAContext? = nil) -> KeychainKey? {
        var query = query(purpose)
        query[kSecReturnRef as String] = true
        if let context { query[kSecUseAuthenticationContext as String] = context }
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let item else { return nil }
        return try? KeychainKey(key: item as! SecKey)
    }

    static func create(_ purpose: Purpose) throws -> KeychainKey {
        if let existing = load(purpose) { return existing }
        // The approver key signs only after the biometry enrolled now (a new face or finger invalidates it); the
        // device key signs in the background, once the phone was unlocked after a restart.
        let flags: SecAccessControlCreateFlags = purpose == .approver ? [.privateKeyUsage, .biometryCurrentSet] : [.privateKeyUsage]
        let protection = purpose == .approver ? kSecAttrAccessibleWhenUnlockedThisDeviceOnly : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, protection, flags, &error) else {
            throw KeyError.unavailable("access control")
        }
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits as String: 256,
            kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true, kSecAttrApplicationTag as String: Data(purpose.rawValue.utf8),
                kSecAttrAccessControl as String: access
            ] as [String: Any]
        ]
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            throw KeyError.unavailable(error.map { CFErrorCopyDescription($0.takeRetainedValue()) as String } ?? "key")
        }
        return try KeychainKey(key: key)
    }

    static func delete(_ purpose: Purpose) {
        SecItemDelete(query(purpose) as CFDictionary)
    }
    #endif
}
