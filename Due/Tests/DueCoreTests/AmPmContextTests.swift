import XCTest
@testable import DueCore

@MainActor
final class AmPmContextTests: XCTestCase {
    let tz = TimeZone(identifier: "America/New_York")!
    var now: Date { var c = Calendar(identifier: .gregorian); c.timeZone = tz; return c.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 10, minute: 42))! }
    func parser(_ llm: MockLLM) -> Parser { Parser(llm: llm, config: LLMConfig(apiKey: "x"), memory: nil) }
    func at(_ d: Date?) -> String { guard let d else { return "nil" }; let f = DateFormatter(); f.timeZone = tz; f.dateFormat = "yyyy-MM-dd HH:mm"; return f.string(from: d) }

    func testTodayOnlyOneReadingIsStillAhead() async throws {
        // 10:42 AM: 7 AM has passed, so "today at 7" is 7 PM, with no question and no model call
        let s = "ping sam today at 7"
        let llm = MockLLM(); llm.byInput[s] = fields("Ping Sam", kind: "timed", event: true, date: "today", time: "7")
        let p = parser(llm); let o = try await p.parse(s, now: now, timeZone: tz)
        XCTAssertEqual(o.decision, .accept); XCTAssertEqual(at(p.makeItem(o).start), "2026-11-29 19:00"); XCTAssertEqual(llm.calls.count, 1)
    }

    func testSentenceContextWithoutAModel() async throws {
        let s = "breakfast with sam tomorrow at 7"
        let llm = MockLLM(); llm.byInput[s] = fields("Breakfast with Sam", kind: "timed", event: true, date: "tomorrow", time: "7")
        let p = parser(llm); let o = try await p.parse(s, now: now, timeZone: tz)
        XCTAssertEqual(at(p.makeItem(o).start), "2026-11-30 07:00"); XCTAssertEqual(llm.calls.count, 1)
    }

    func testModelSettlesAmbiguousHourOrLeavesTheQuestion() async throws {
        let s = "pick up mom tomorrow at 7"
        let llm = MockLLM(); llm.byInput[s] = fields("Pick up mom", kind: "timed", event: true, date: "tomorrow", time: "7")
        llm.bySystem["no am or pm"] = "{\"ampm\":\"pm\"}"
        let p = parser(llm); let o = try await p.parse(s, now: now, timeZone: tz)
        XCTAssertEqual(o.decision, .accept); XCTAssertEqual(at(p.makeItem(o).start), "2026-11-30 19:00"); XCTAssertEqual(llm.calls.count, 2)
        llm.bySystem["no am or pm"] = "{\"ampm\":\"unsure\"}"
        let o2 = try await p.parse(s, now: now, timeZone: tz)
        guard case .ask(let q) = o2.decision else { return XCTFail("unsure should ask") }
        XCTAssertEqual(q.ask, .time)
        p.contextAmPm = false; llm.bySystem["no am or pm"] = "{\"ampm\":\"pm\"}"
        let o3 = try await p.parse(s, now: now, timeZone: tz)
        guard case .ask = o3.decision else { return XCTFail("switched off should ask") }
    }
}
