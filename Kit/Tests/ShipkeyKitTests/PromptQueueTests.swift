import XCTest
@testable import ShipkeyKit

@MainActor
final class PromptQueueTests: XCTestCase {
    private struct Failed: Error {}
    @MainActor private final class Log { var lines: [String] = [] }

    func testPromptsRunOneAtATimeInOrder() async throws {
        let queue = PromptQueue()
        let log = Log()
        let tasks = (1...3).map { number in
            Task { @MainActor in
                try await queue.run {
                    log.lines.append("start \(number)")
                    try await Task.sleep(for: .milliseconds(20))
                    log.lines.append("end \(number)")
                }
            }
        }
        for task in tasks { try await task.value }
        XCTAssertEqual(log.lines, ["start 1", "end 1", "start 2", "end 2", "start 3", "end 3"])
    }

    func testTheNextWaitsForTheLastToSettle() async throws {
        let queue = PromptQueue()
        try await queue.run(settle: .seconds(60)) {}        // nothing came before it: no wait
        let ended = ContinuousClock.now
        try await queue.run(settle: .milliseconds(150)) {}
        XCTAssertGreaterThanOrEqual(ended.duration(to: .now), .milliseconds(140))
    }

    func testAFailedPromptLetsTheNextOneRun() async throws {
        let queue = PromptQueue()
        let first = Task { @MainActor in
            try await queue.run {
                try await Task.sleep(for: .milliseconds(20))
                throw Failed()
            }
        }
        let second = Task { @MainActor in try await queue.run { "signed" } }
        do {
            try await first.value
            XCTFail("the first prompt failed")
        } catch is Failed {}
        let answer = try await second.value
        XCTAssertEqual(answer, "signed")
    }
}
