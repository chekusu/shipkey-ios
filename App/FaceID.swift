import LocalAuthentication
import UIKit

// Face ID (or Touch ID) for this phone's approver key, asked by the app itself before the key signs.
//
// The key was made to sign only after the biometry enrolled when it was made. Left to itself, the keychain raises that
// prompt from inside SecKeyCreateSignature, on whatever thread signs, with no reason of ours, and it fails as a whole
// when it comes at a bad moment: while the app is still coming to the front (a notification was tapped, a sheet is
// closing), or while another prompt is up (two cards approved one after the other). The answer was then only "could not
// use a passkey", whatever went wrong. Here the prompt is asked on the main thread, once the app is in front, one at a
// time, and is tried again once when the system cut it short; the context that passed then unlocks the key for the
// one signature, and each way it can fail says what to do.
@MainActor
enum FaceID {
    private static var busy = false

    // A context that passed Face ID, for the key to sign with.
    static func unlock(reason: String) async throws -> LAContext {
        // One prompt at a time: a second one would cancel the first.
        while busy { try await Task.sleep(for: .milliseconds(100)) }
        busy = true
        defer { busy = false }

        for attempt in 0..<2 {
            await untilActive()
            let context = LAContext()
            context.localizedFallbackTitle = ""         // the key takes only the biometry: a passcode button would not work
            context.touchIDAuthenticationAllowableReuseDuration = 0
            var error: NSError?
            guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
                throw problem(error.map { LAError(_nsError: $0) })
            }
            do {
                try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
                return context
            } catch let error as LAError where attempt == 0 && [.systemCancel, .notInteractive, .appCancel].contains(error.code) {
                // The system took the prompt away (the app was not in front yet, or something else came up): once more.
                try await Task.sleep(for: .milliseconds(400))
                continue
            } catch let error as LAError {
                throw problem(error)
            }
        }
        throw SignError.cancelled
    }

    // Waits, a little, for the app to be in front: Face ID is not shown to an app that is not.
    private static func untilActive() async {
        for _ in 0..<30 where UIApplication.shared.applicationState != .active {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    static func problem(_ error: LAError?) -> SignError {
        guard let error else { return .biometry(String(localized: "Face ID is not available right now. Try again.")) }
        switch error.code {
        case .userCancel, .appCancel, .systemCancel, .userFallback:
            return .cancelled
        case .authenticationFailed:
            return .biometry(String(localized: "Face ID did not recognise you. Try again."))
        case .biometryLockout:
            return .biometry(String(localized: "Face ID is locked after too many tries. Lock the iPhone and unlock it with its passcode, then try again."))
        case .biometryNotEnrolled, .passcodeNotSet:
            return .biometry(String(localized: "Face ID is not set up on this iPhone. This iPhone's key signs only after Face ID."))
        case .biometryNotAvailable:
            return .biometry(String(localized: "Face ID is turned off for Shipkey. Turn it on in Settings › Shipkey, then try again."))
        case .notInteractive:
            return .biometry(String(localized: "Face ID could not be shown just now. Try again."))
        default:
            return .biometry(String(localized: "Face ID is not available right now. Try again.") + " (\(error.code.rawValue))")
        }
    }
}
