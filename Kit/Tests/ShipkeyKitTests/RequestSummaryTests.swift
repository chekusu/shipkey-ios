import XCTest
@testable import ShipkeyKit

final class RequestSummaryTests: XCTestCase {
    private func paid(_ why: String?, note: String? = nil) -> RequestSummary {
        RequestSummary(why: why, note: note, capability: "spend.paid", gateway: true)
    }

    func testTheHighestAmountInTheReasonIsTheOneShown() {
        let cases: [(String, Double)] = [
            ("two test runs; estimate $2, hard cap $5", 5),
            ("预计约 5 美元，上限 8 美元", 8),
            ("每次约 0.6–1.6 美元，合计不超过 5 美元", 5),
            ("预计 0.01 美元，上限 0.05 美元", 0.05),
            ("约 250 个回答，预计 7 美元，超过 12 美元就停", 12),
            ("最多 40 张，预计 5 美元以内", 5),
            ("within 3 USD, 8 clips", 3),
            ("between $2-5 for 90 images", 5),
            ("a batch for $1,500.50", 1500.5),
            ("training, US$1.5k", 1500),
            ("预算 2 万美元", 20000),
            ("cap 5$", 5),
            ("$3 may be enough", 3),
        ]
        for (why, usd) in cases { XCTAssertEqual(paid(why).spending?.usd, usd, why) }
    }

    func testAPaidRequestWithoutAnAmountSaysSo() {
        for why in ["render 6 shots on RunPod", "", nil] as [String?] {
            let summary = paid(why)
            XCTAssertNotNil(summary.spending)
            XCTAssertNil(summary.spending?.usd)
        }
    }

    func testServicesAreTheOnesNamedInTheirOrder() {
        XCTAssertEqual(paid("Setbox 渲染（RunPod GPU、DeepSeek）对比 Wan（fal），$8").spending?.services, ["runpod", "deepseek", "fal"])
        XCTAssertEqual(paid("用 OpenAI gpt-image 生成素材图").spending?.services, ["openai"])
        XCTAssertEqual(paid("a false start in the market").spending?.services, [])
    }

    func testAnAmountCountsOnlyWhereItCanBeSpent() {
        XCTAssertNil(RequestSummary(why: "set the store price to $5", note: nil, capability: "store.write", gateway: false).spending)
        XCTAssertEqual(RequestSummary(why: "redraw one image, about $0.04", note: nil, capability: nil, gateway: true).spending?.usd, 0.04)
        XCTAssertNil(RequestSummary(why: "run the tests", note: nil, capability: nil, gateway: true).spending)
    }

    func testWhatTheAgentDeclaredWinsOverItsReason() {
        let spend = DeclaredSpend(limitUsd: 8, estimateUsd: 5, services: ["fal"])
        let summary = RequestSummary(title: "Render test", why: "RunPod against fal, $100 saved", note: nil, capability: "spend.paid", gateway: true, spend: spend)
        XCTAssertEqual(summary.purpose, "Render test")
        XCTAssertEqual(summary.spending, .init(usd: 8, expectedUsd: 5, services: ["fal"], source: .declared))
        // An estimate above the limit is not hidden.
        let odd = RequestSummary(why: nil, note: nil, capability: "spend.paid", gateway: true, spend: DeclaredSpend(limitUsd: 5, estimateUsd: 9))
        XCTAssertEqual(odd.spending?.usd, 9)
    }

    func testASessionLabelIsNoReason() {
        let summary = paid(nil, note: "claude session 1a2B3c4D")
        XCTAssertEqual(summary.session, "1a2B3c4D")
        XCTAssertNil(summary.purpose)
        XCTAssertNil(paid(nil, note: "codex session ?").session)
        XCTAssertNil(paid(nil, note: "codex session ?").purpose)
        XCTAssertNil(paid(nil, note: "mcp").purpose)
        XCTAssertEqual(paid(nil, note: "Nightly build agent").purpose, "Nightly build agent")
    }

    func testAnIssuerThatSendsNeitherFieldStillDecodes() throws {
        let old = #"{"id":"g-1","env":"agent-1","code":"ABCD-1234","profile":"cap:spend.paid","why":"cap $5"}"#
        XCTAssertEqual(try JSONDecoder().decode(InboxGrant.self, from: Data(old.utf8)).summary.spending?.usd, 5)
        let new = #"{"id":"g-1","env":"agent-1","status":"pending","title":"Render test","spend":{"limitUsd":8,"estimateUsd":null,"services":["runpod"]}}"#
        let request = try JSONDecoder().decode(GrantRequest.self, from: Data(new.utf8))
        XCTAssertEqual(request.summary.spending?.usd, 8)
        XCTAssertEqual(request.summary.spending?.services, ["runpod"])
    }
}
