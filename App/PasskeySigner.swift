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
//
// Several requests approved in a row each raise a sheet. The next one waits for its turn (SigningPrompts), for the app
// to be back in front and for the last sheet to have gone, since a password manager's extension that is asked again
// while it closes can answer that the passkey cannot be used. A sheet that fails, other than by the person closing it,
// is asked for once more: nothing was signed, so the challenge still stands.
@MainActor
final class PasskeySigner: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var continuation: CheckedContinuation<AssertionCredential, Error>?
    private var controller: ASAuthorizationController?
    private let notes: SigningNotes
    private var started = ContinuousClock.now
    private var ended: ContinuousClock.Instant?     // when the last sheet did
    private var about = ""                          // what a failure's note says of the sheet, and where it goes
    private var host = ""

    init(notes: SigningNotes) { self.notes = notes }

    func sign(_ options: AssertionOptions, for host: String?) async throws -> AssertionCredential {
        do {
            return try await ask(options, for: host)
        } catch SignError.unavailable {
            return try await ask(options, for: host)
        }
    }

    private func ask(_ options: AssertionOptions, for host: String?) async throws -> AssertionCredential {
        try await SigningPrompts.queue.run(settle: SigningPrompts.settle) {
            await SigningPrompts.untilActive()
            return try await self.present(options, for: host)
        }
    }

    private func present(_ options: AssertionOptions, for host: String?) async throws -> AssertionCredential {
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
            started = .now
            self.host = host ?? key.rpId       // the issuer asked, which the RP ID may be a parent domain of
            about = "since last \(self.ended.map { Self.seconds($0.duration(to: started)) } ?? "none"), app \(UIApplication.shared.applicationState.rawValue)"
            controller.performRequests()
            // A sheet that never answers would hold up every later one: it ends when the issuer's time for it does.
            let limit = min(max(key.timeout ?? 120_000, 30_000), 300_000)
            Task { [weak self, weak controller] in
                try? await Task.sleep(for: .milliseconds(Int(limit)))
                guard let self, let controller, self.controller === controller else { return }
                self.note("no answer")
                self.finish(.failure(SignError.cancelled))
                controller.cancel()
            }
        }
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first.map { ASPresentationAnchor(windowScene: $0) } ?? ASPresentationAnchor()
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard controller === self.controller else { return }        // one given up on: not the answer to this one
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
        guard controller === self.controller else { return }
        // Noted even when it says the person closed the sheet: a password manager that refused reads the same here.
        note(SigningNotes.chain(error))
        if let error = error as? ASAuthorizationError, error.code == .canceled { return finish(.failure(SignError.cancelled)) }
        // The system's words are the same for most failures; the code tells them apart in a screenshot.
        let system = error as NSError
        finish(.failure(SignError.unavailable("\(system.localizedDescription) (\(system.code))")))
    }

    private func note(_ outcome: String) {
        notes.add("\(outcome); after \(Self.seconds(started.duration(to: .now))), \(about)", for: host)
    }

    private static func seconds(_ duration: Duration) -> String {
        String(format: "%.1fs", Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18)
    }

    private func finish(_ result: Result<AssertionCredential, Error>) {
        continuation?.resume(with: result)
        continuation = nil
        controller = nil
        ended = .now
    }
}

// What every signing prompt of the app goes through, a passkey sheet or Face ID.
@MainActor
enum SigningPrompts {
    static let queue = PromptQueue()
    // How long after one prompt a passkey sheet may come: the last one's closing animation and its extension's exit.
    static let settle = Duration.milliseconds(800)

    // Waits, a little, for the app to be in front: neither prompt is shown to an app that is not.
    static func untilActive() async {
        for _ in 0..<30 where UIApplication.shared.applicationState != .active {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
}
