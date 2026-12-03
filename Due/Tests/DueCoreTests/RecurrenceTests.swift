import XCTest
@testable import DueCore

@MainActor
final class RecurrenceTests: XCTestCase {
    func testDetection() {
        XCTAssertEqual(detectRecurrence("gym every tuesday 6pm")?.repeats, .weekly)
        XCTAssertEqual(detectRecurrence("cs2680 office hrs tue/thu 4pm")?.days, [3, 5])
        XCTAssertEqual(detectRecurrence("MWF lecture 10am")?.days, [2, 4, 6])
        XCTAssertEqual(detectRecurrence("pick up kids mon & wed 3:15")?.days, [2, 4])
        XCTAssertEqual(detectRecurrence("fortnightly pset group wed 7pm")?.repeats, .biweekly)
        XCTAssertEqual(detectRecurrence("haircut every 3 weeks")?.interval, 3)
        XCTAssertEqual(detectRecurrence("mom's birthday every march 3")?.repeats, .yearly)
        XCTAssertEqual(detectRecurrence("take vitamins every day")?.repeats, .daily)
        XCTAssertEqual(detectRecurrence("each morning stretch")?.repeats, .daily)
        let nth = detectRecurrence("first monday of the month budget review")
        XCTAssertEqual(nth?.repeats, .monthly); XCTAssertEqual(nth?.nth, 1); XCTAssertEqual(nth?.days, [2])
        XCTAssertEqual(detectRecurrence("last friday of every month send invoices")?.nth, -1)
        XCTAssertEqual(detectRecurrence("every tuesday until dec 15 office hrs 3pm")?.untilPhrase, "dec 15 office hrs 3pm")
    }

    func testPluralWeekdaysAndThroughAndWeeks() {
        XCTAssertEqual(detectRecurrence("team practice mondays and thursdays 3:30pm")?.days, [2, 5])
        XCTAssertEqual(detectRecurrence("cs2680 section prep wednesdays 2pm")?.days, nil)
        XCTAssertEqual(detectRecurrence("cs2680 section prep wednesdays 2pm")?.repeats, .weekly)
        XCTAssertEqual(detectRecurrence("practice scales daily through the 12th")?.untilPhrase, "the 12th")
        XCTAssertEqual(detectRecurrence("change crib sheets every 4 wks")?.interval, 4)
        XCTAssertNil(detectRecurrence("mon through fri hrs went fine, send invoice")?.untilPhrase)   // a weekday range, not an end date
    }

    func testDocumentNounsAndReportedSpeechAreNotRules() {
        XCTAssertNil(detectRecurrence("daily planner refill"))
        XCTAssertNil(detectRecurrence("monthly rent receipt - email landlord today"))
        XCTAssertNil(detectRecurrence("call mom tonight 7, she says she calls every sunday"))
        XCTAssertNil(detectRecurrence("tuesdays are chaos, just finish the slides tue"))
        XCTAssertEqual(detectRecurrence("weekly team call for cs2680 project")?.repeats, .weekly)   // a standing meeting is a rule
    }

    func testAbbreviationsQuarterlyAndEveryNthWeekday() {
        XCTAssertEqual(detectRecurrence("m/w/f lifting 6am")?.days, [2, 4, 6])
        XCTAssertEqual(detectRecurrence("wkly team sync m/th 1pm")?.days, [2, 5])
        XCTAssertEqual(detectRecurrence("weds team standup 9:30")?.repeats, nil)       // one weekday with no rule word
        XCTAssertEqual(detectRecurrence("q-ly estimated taxes")?.interval, 3)
        XCTAssertEqual(detectRecurrence("quarterly insurance premium on the 10th")?.repeats, .monthly)
        let nth = detectRecurrence("every 2nd thursday grad seminar 4pm")
        XCTAssertEqual(nth?.nth, 2); XCTAssertEqual(nth?.days, [5])
    }

    func testFrequencyWordWithAOneOffAnchorIsNotARule() {
        XCTAssertNil(detectRecurrence("yearly physical results came back, call dr tomorrow 10am"))
        XCTAssertNil(detectRecurrence("weekly planning doc needs my comments by wed noon"))
        XCTAssertNil(detectRecurrence("biweekly paycheck deposited? check acct tmrw"))
        XCTAssertNil(detectRecurrence("tuesdays class got moved, room change mtg this tuesday 4"))
        XCTAssertEqual(detectRecurrence("weekly 1:1 w advisor")?.repeats, .weekly)
        XCTAssertEqual(detectRecurrence("daily standup 9:30")?.repeats, .daily)
    }

    func testEverydayOnceAWeekAndRemarks() {
        XCTAssertEqual(detectRecurrence("tell line cooks the specials everyday 3pm")?.repeats, .daily)
        XCTAssertEqual(detectRecurrence("call the grandkids once a week")?.repeats, .weekly)
        XCTAssertEqual(detectRecurrence("order produce every tue + fri")?.days, [3, 6])
        XCTAssertNil(detectRecurrence("tues and thurs are bad for me so move dentist to fri 11am"))
    }

    func testLookAlikesAreNotRepeats() {
        XCTAssertNil(detectRecurrence("the weekly report is due friday"))
        XCTAssertNil(detectRecurrence("pick up the monthly pass at the station thursday"))
        XCTAssertNil(detectRecurrence("weekly wrap up slides for sec 3 due weds noon"))
        XCTAssertNil(detectRecurrence("movie with friends saturday at 7"))          // "friends" is not Friday
        XCTAssertNil(detectRecurrence("wed or thu dentist 3pm"))                    // an either-or question, not a set
        XCTAssertNil(detectRecurrence("tue/thu section notes: backprop derivation unclear"))   // no time, no "every"
        XCTAssertNil(detectRecurrence("annual physical dr kim jan 6 10am"))
    }

    func testCleanTitleRemovesScheduleWords() {
        XCTAssertEqual(Parser.cleanTitle("Call grandma every sun 5pm", repeating: true), "Call grandma")
        XCTAssertEqual(Parser.cleanTitle("take vitamins every day", repeating: true), "Take vitamins")
        XCTAssertEqual(Parser.cleanTitle("Trash out every thursday nite", repeating: true), "Trash out")
        XCTAssertEqual(Parser.cleanTitle("leetcode daily", repeating: true), "Leetcode")
        XCTAssertEqual(Parser.cleanTitle("MWF lecture 10am cs2680", repeating: true), "Lecture cs2680")
        XCTAssertEqual(Parser.cleanTitle("CS2680 project proposal due", repeating: false), "CS2680 project proposal")
        XCTAssertEqual(Parser.cleanTitle("Weekly report", repeating: false), "Weekly report")        // an adjective, not a rule
        XCTAssertEqual(Parser.cleanTitle("3pm", repeating: false), "3pm")                              // never empty the title
        XCTAssertEqual(Parser.cleanTitle("Dentist", repeating: false), "Dentist")
        XCTAssertEqual(Parser.cleanTitle("Sunday night meal prep", repeating: true), "Meal prep")
    }

    func testTitlesMatch() {
        XCTAssertTrue(titlesMatch("Pay rent", "pay the rent"))
        XCTAssertTrue(titlesMatch("Dentist", "Dentist"))
        XCTAssertFalse(titlesMatch("Gym", "Pay rent"))
    }

    func testOccursMultiDayAndUntil() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/New_York")!
        let start = cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 16))!     // Tuesday
        var it = Item(title: "Office hours", category: .personal, kind: .timed, start: start, repeats: .weekly)
        it.repeatDays = [3, 5]; it.repeatUntil = cal.date(from: DateComponents(year: 2026, month: 12, day: 10))
        func on(_ d: Int) -> Bool { it.occurs(on: cal.date(from: DateComponents(year: 2026, month: 12, day: d))!, calendar: cal) }
        XCTAssertTrue(on(1)); XCTAssertTrue(on(3)); XCTAssertFalse(on(2)); XCTAssertTrue(on(8)); XCTAssertFalse(on(15))   // Dec 15 is after the end
    }
}

@MainActor
final class RecurrenceParserTests: XCTestCase {
    let tz = TimeZone(identifier: "America/New_York")!
    var now: Date { var c = Calendar(identifier: .gregorian); c.timeZone = tz; return c.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 10, minute: 42))! }
    func parser(_ llm: MockLLM) -> Parser { Parser(llm: llm, config: LLMConfig(apiKey: "x"), memory: nil) }
    func ymd(_ d: Date?) -> String { guard let d else { return "nil" }; let f = DateFormatter(); f.timeZone = tz; f.dateFormat = "yyyy-MM-dd"; return f.string(from: d) }

    func testDailyWithNoDateStartsToday() async throws {
        let llm = MockLLM(); llm.byInput["take vitamins every day"] = fields("Take vitamins", kind: "ongoing")
        let p = parser(llm); let o = try await p.parse("take vitamins every day", now: now, timeZone: tz)
        XCTAssertEqual(o.decision, .accept)
        let it = p.makeItem(o)
        XCTAssertEqual(it.kind, .dateOnly); XCTAssertEqual(it.repeats, .daily); XCTAssertEqual(ymd(it.start), "2026-11-29")
    }

    func testTueThuStartsAtNearestListedDay() async throws {
        let llm = MockLLM(); llm.byInput["office hrs tue/thu 4pm"] = fields("Office hours", kind: "timed", event: true, date: "tue/thu", time: "4pm")
        let p = parser(llm); let o = try await p.parse("office hrs tue/thu 4pm", now: now, timeZone: tz)
        XCTAssertEqual(o.decision, .accept)
        let it = p.makeItem(o)
        XCTAssertEqual(it.repeatDays, [3, 5]); XCTAssertEqual(ymd(it.start), "2026-12-01")
    }

    func testFirstMondayOfMonthRollsToNextMonth() async throws {
        let llm = MockLLM(); llm.byInput["first monday of the month budget review"] = fields("Budget review", kind: "date_only", date: "first monday of the month")
        let p = parser(llm); let o = try await p.parse("first monday of the month budget review", now: now, timeZone: tz)
        let it = p.makeItem(o)
        XCTAssertEqual(ymd(it.start), "2026-12-07"); XCTAssertEqual(it.repeatNth, 1)
    }

    func testUntilDateIsTheEndNotTheStart() async throws {
        let llm = MockLLM(); llm.byInput["every tuesday until dec 15 office hrs 3pm"] = fields("Office hours", kind: "timed", event: true, date: "every tuesday until dec 15", time: "3pm")
        let p = parser(llm); let o = try await p.parse("every tuesday until dec 15 office hrs 3pm", now: now, timeZone: tz)
        let it = p.makeItem(o)
        XCTAssertEqual(ymd(it.start), "2026-12-01"); XCTAssertEqual(ymd(it.repeatUntil), "2026-12-15")
    }

    func testWeeklyWithNoDayIsAsked() async throws {
        let llm = MockLLM(); llm.byInput["weekly team call"] = fields("Team call", kind: "timed", event: true)
        let o = try await parser(llm).parse("weekly team call", now: now, timeZone: tz)
        guard case .ask = o.decision else { return XCTFail("expected a question") }
    }

    func testAsapWithNoDayAsks() async throws {
        let llm = MockLLM(); llm.byInput["submit proposal asap"] = fields("Submit proposal", kind: "ongoing")
        let o = try await parser(llm).parse("submit proposal asap", now: now, timeZone: tz)
        guard case .ask(let q) = o.decision else { return XCTFail("expected a question") }
        XCTAssertEqual(q.ask, .day)
    }

    func testHorizonInNoteBecomesADate() async throws {
        let llm = MockLLM(); llm.byInput["get the oil changed in a couple weeks"] = fields("Oil change", kind: "ongoing")
        let p = parser(llm); let o = try await p.parse("get the oil changed in a couple weeks", now: now, timeZone: tz)
        XCTAssertEqual(o.kind, .dateOnly); XCTAssertEqual(ymd(p.makeItem(o).start), "2026-12-13")
    }
}
