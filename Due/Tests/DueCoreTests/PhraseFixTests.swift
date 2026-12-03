import XCTest
@testable import DueCore

/// Fixes found by reading the misses of the live runs (Nov 30). Each is a general phrasing class, not a copy of one row.
@MainActor
final class PhraseFixTests: XCTestCase {
    let tz = TimeZone(identifier: "America/New_York")!
    var now: Date { var c = Calendar(identifier: .gregorian); c.timeZone = tz; return c.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 10, minute: 42))! }
    func parser(_ llm: MockLLM) -> Parser { Parser(llm: llm, config: LLMConfig(apiKey: "x"), memory: nil) }
    func ymdhm(_ d: Date?) -> String { guard let d else { return "nil" }; let f = DateFormatter(); f.timeZone = tz; f.dateFormat = "yyyy-MM-dd HH:mm"; return f.string(from: d) }

    func testDepartureWithADateBeforeTheTimeGivesALength() async throws {
        let s = "Flight AA 1234 departs Dec 19, 2026 6:05 AM, arrives 9:12 AM"
        let llm = MockLLM(); llm.byInput[s] = fields("Flight AA 1234", kind: "timed", event: true, date: "Dec 19, 2026", time: "6:05 AM")
        let p = parser(llm); let it = p.makeItem(try await p.parse(s, now: now, timeZone: tz))
        XCTAssertEqual(ymdhm(it.start), "2026-12-19 06:05"); XCTAssertEqual(it.durationMin, 187)
    }

    func testArriveEarlyIsNotTheLength() async throws {
        let s = "Dr. Patel's office: see you the 4th at 10, arrive 15 min early"
        let llm = MockLLM(); llm.byInput[s] = fields("Dr. Patel's office", kind: "timed", event: true, date: "the 4th", time: "10", dur: 15)
        let p = parser(llm); let it = p.makeItem(try await p.parse(s, now: now, timeZone: tz))
        XCTAssertNotEqual(it.durationMin, 15)
    }

    func testOneAndAHalfHourIsAStatedLength() async throws {
        let s = "interview with stripe dec 10 1pm, one and half hour"
        let llm = MockLLM(); llm.byInput[s] = fields("Interview with Stripe", kind: "timed", event: true, date: "dec 10", time: "1pm", dur: 90)
        let p = parser(llm); let it = p.makeItem(try await p.parse(s, now: now, timeZone: tz))
        XCTAssertEqual(it.durationMin, 90)
    }

    func testRightNowMeansToday() async throws {
        let s = "call grandma rn"
        let llm = MockLLM(); llm.byInput[s] = fields("Call grandma", kind: "timed", event: true)
        let o = try await parser(llm).parse(s, now: now, timeZone: tz)
        XCTAssertEqual(o.decision, .accept)
    }

    func testTimeZoneAbbreviationAfterATimeIsConvertedNotAsked() async throws {
        let s = "Eurostar 2 Jan 9:13 GMT"
        let llm = MockLLM(); llm.byInput[s] = fields("Eurostar", kind: "timed", event: true, date: "2 Jan", time: "9:13 GMT")
        let p = parser(llm); let o = try await p.parse(s, now: now, timeZone: tz)
        XCTAssertEqual(o.decision, .accept); XCTAssertEqual(ymdhm(p.makeItem(o).start), "2027-01-02 04:13")
    }

    func testRescheduleOrReminderNotesAreNotUndatedEvents() async throws {
        for s in ["dentist apt reschedule", "Reminder: bring ID to the appointment"] {
            let llm = MockLLM(); llm.byInput[s] = fields("Note", kind: "ongoing")
            let o = try await parser(llm).parse(s, now: now, timeZone: tz)
            XCTAssertEqual(o.decision, .accept, s)
        }
    }

    func testNewYearEveWithoutAnApostrophe() async throws {
        let s = "new year eve party at 9 in the night"
        let llm = MockLLM(); llm.byInput[s] = fields("New Year Eve party", kind: "timed", event: true, date: "new year eve", time: "9 in the night")
        let p = parser(llm); let o = try await p.parse(s, now: now, timeZone: tz)
        XCTAssertEqual(ymdhm(p.makeItem(o).start), "2026-12-31 21:00")
    }
}
