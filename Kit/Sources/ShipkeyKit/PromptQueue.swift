import Foundation

// The system's signing prompts (a passkey sheet, Face ID), one at a time and in the order they were asked for.
//
// A passkey sheet belongs to another process: the system's, and behind it a password manager's extension. It answers
// before it is gone from the screen. A second sheet asked for while the first is up, or still closing, can fail in the
// password manager with its own error, so each waits for the one before it, and then a moment more.
@MainActor
public final class PromptQueue {
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var lastEnded: ContinuousClock.Instant?

    public init() {}

    // Runs one prompt once every earlier one has ended, and no sooner than `settle` after the last of them did.
    public func run<Answer>(settle: Duration = .zero, _ prompt: @MainActor () async throws -> Answer) async throws -> Answer {
        if busy {
            await withCheckedContinuation { waiting.append($0) }    // woken by its turn: `busy` stays set for it
        } else {
            busy = true
        }
        defer {
            lastEnded = .now
            if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() }
        }
        if let lastEnded {
            let since = lastEnded.duration(to: .now)
            if since < settle { try await Task.sleep(for: settle - since) }
        }
        return try await prompt()
    }
}
