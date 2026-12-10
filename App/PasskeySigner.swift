import AuthenticationServices
import ShipkeyKit
import UIKit

enum SignError: Error {
    case cancelled
    case unavailable(String)    // the system would not offer a passkey for this relying party
    case notHere                // this build may not use the relying party's passkeys, and no key of its own is listed
    case biometry(String)       // Face ID would not unlock this phone's key, and why, in the app's language
}

// Asks the system for a passkey assertion over the issuer's challenge. The sheet offers what the device's passkey
// providers hold for the relying party (iCloud Keychain, 1Password and other managers) and hardware security keys.
// The answer carries the origin https://<rpId>, exactly as the issuer's approval page would send it.
@MainActor
final class PasskeySigner: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var continuation: CheckedContinuation<AssertionCredential, Error>?
    private var controller: ASAuthorizationController?

    func sign(_ options: AssertionOptions) async throws -> AssertionCredential {
        let key = options.publicKey
        guard let challenge = Base64URL.decode(key.challenge), !challenge.isEmpty else { throw IssuerError.unreadable }
        let ids = key.allowCredentials.compactMap { Base64URL.decode($0.id) }

        let platform = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: key.rpId)
            .createCredentialAssertionRequest(challenge: challenge)
        platform.allowedCredentials = ids.map { ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: $0) }
        platform.userVerificationPreference = .required

        let hardware = ASAuthorizationSecurityKeyPublicKeyCredentialProvider(relyingPartyIdentifier: key.rpId)
            .createCredentialAssertionRequest(challenge: challenge)
        hardware.allowedCredentials = ids.map {
            ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor(credentialID: $0, transports: ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor.Transport.allSupported)
        }
        hardware.userVerificationPreference = .required

        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let controller = ASAuthorizationController(authorizationRequests: [platform, hardware])
            controller.delegate = self
            controller.presentationContextProvider = self
            self.controller = controller
            controller.performRequests()
        }
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first.map { ASPresentationAnchor(windowScene: $0) } ?? ASPresentationAnchor()
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard let assertion = authorization.credential as? ASAuthorizationPublicKeyCredentialAssertion else {
            return finish(.failure(SignError.unavailable("unexpected credential")))
        }
        finish(.success(AssertionCredential(
            credentialID: assertion.credentialID,
            clientDataJSON: assertion.rawClientDataJSON,
            authenticatorData: assertion.rawAuthenticatorData,
            signature: assertion.signature
        )))
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        if let error = error as? ASAuthorizationError, error.code == .canceled { return finish(.failure(SignError.cancelled)) }
        finish(.failure(SignError.unavailable(error.localizedDescription)))
    }

    private func finish(_ result: Result<AssertionCredential, Error>) {
        continuation?.resume(with: result)
        continuation = nil
        controller = nil
    }
}
