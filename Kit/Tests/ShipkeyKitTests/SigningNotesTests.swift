import XCTest
@testable import ShipkeyKit

final class SigningNotesTests: XCTestCase {
    private final class Recorder: Transport, @unchecked Sendable {
        var headers: [String?] = []
        var fails = false
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            headers.append(request.value(forHTTPHeaderField: SigningNotes.header))
            if fails { throw URLError(.notConnectedToInternet) }
            return (Data(), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    private let issuer = URLRequest(url: URL(string: "https://issuer.example.com/app/inbox")!)
    private let other = URLRequest(url: URL(string: "https://relay.example.com/v1/register")!)

    func testANoteGoesOnceToItsOwnHost() async throws {
        let notes = SigningNotes(), recorder = Recorder()
        let transport = NotingTransport(recorder, notes: notes)
        notes.add("canceled 1001", for: "Issuer.example.com")
        _ = try await transport.send(other)
        _ = try await transport.send(issuer)
        _ = try await transport.send(issuer)
        XCTAssertEqual(recorder.headers, [nil, "canceled 1001", nil])
    }

    func testANoteThatWasNotDeliveredIsSentAgain() async throws {
        let notes = SigningNotes(), recorder = Recorder()
        let transport = NotingTransport(recorder, notes: notes)
        notes.add("failed 1004", for: "issuer.example.com")
        recorder.fails = true
        _ = try? await transport.send(issuer)
        recorder.fails = false
        _ = try await transport.send(issuer)
        XCTAssertEqual(recorder.headers, ["failed 1004", "failed 1004"])
    }

    func testOnlyPlainTextGetsIntoAHeader() {
        let notes = SigningNotes()
        notes.add("无法 1001\r\nx: y", for: "a")
        XCTAssertEqual(notes.take(for: "a"), " 1001x: y")
    }

    func testAnErrorIsNamedWithWhatIsUnderIt() {
        let under = NSError(domain: "com.example.Extension", code: -4)
        let error = NSError(domain: "com.apple.AuthenticationServices.AuthorizationError", code: 1001, userInfo: [NSUnderlyingErrorKey: under])
        XCTAssertEqual(SigningNotes.chain(error), "AuthorizationError 1001 < Extension -4")
    }
}
