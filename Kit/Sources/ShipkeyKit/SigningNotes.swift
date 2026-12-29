import Foundation

// What the system answered when a passkey sheet ended without a signature. The sheet and the password manager behind it
// are other processes, and the issuer sees only that a challenge was asked for and never used; the words on the sheet
// say little. So the app keeps the system's own error, and tells it to the issuer the signature was meant for with the
// next request there, as a header an operator finds in the request log. It holds no name, no key and no request.
public final class SigningNotes: @unchecked Sendable {
    public static let header = "x-shipkey-signing"
    static let kept = 5

    private let lock = NSLock()
    private var notes: [String: [String]] = [:]     // by the host they are for

    public init() {}

    // "ASAuthorizationError 1001 < SomeError -4": an error and what is under it, codes only.
    public static func chain(_ error: Error) -> String {
        var parts: [String] = []
        var next: NSError? = error as NSError
        while let error = next, parts.count < 4 {
            parts.append("\(error.domain.split(separator: ".").last.map(String.init) ?? error.domain) \(error.code)")
            next = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return parts.joined(separator: " < ")
    }

    public func add(_ note: String, for host: String) {
        // Header text: printable ASCII only, and short.
        let plain = String(String.UnicodeScalarView(note.unicodeScalars.filter { (0x20...0x7e).contains($0.value) }).prefix(600))
        lock.withLock { notes[host.lowercased()] = ((notes[host.lowercased()] ?? []) + [plain]).suffix(Self.kept) }
    }

    func take(for host: String) -> String? {
        lock.withLock { notes.removeValue(forKey: host.lowercased()) }?.joined(separator: " | ")
    }
}

// Sends each host's notes with the next request to it.
public struct NotingTransport: Transport {
    private let base: Transport
    private let notes: SigningNotes

    public init(_ base: Transport, notes: SigningNotes) {
        self.base = base
        self.notes = notes
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let host = request.url?.host, let note = notes.take(for: host) else { return try await base.send(request) }
        var request = request
        request.setValue(note, forHTTPHeaderField: SigningNotes.header)
        do {
            return try await base.send(request)
        } catch {
            notes.add(note, for: host)      // not delivered: with the next one
            throw error
        }
    }
}
