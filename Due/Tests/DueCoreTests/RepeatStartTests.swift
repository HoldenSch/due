import XCTest
@testable import DueCore

@MainActor
final class RepeatStartTests: XCTestCase {
    let tz = TimeZone(identifier: "America/New_York")!
    func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ mi: Int) -> Date {
        var c = Calendar(identifier: .gregorian); c.timeZone = tz
        return c.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: mi))!
    }
    func local(_ d: Date?) -> String {
        guard let d else { return "nil" }
        let f = DateFormatter(); f.timeZone = tz; f.dateFormat = "yyyy-MM-dd HH:mm"; return f.string(from: d)
    }
    func run(_ input: String, datePhrase: String, time: String, now: Date) async throws -> (ParseOutcome, Item?) {
        let llm = MockLLM(); llm.byInput[input] = fields("Submit the food order", kind: "timed", event: false, date: datePhrase, time: time)
        let p = Parser(llm: llm, config: LLMConfig(apiKey: "x"), memory: nil)
        let o = try await p.parse(input, now: now, timeZone: tz)
        if case .accept = o.decision { return (o, p.makeItem(o)) }
        return (o, nil)
    }

    // Tuesday 2026-12-01 1:00 PM
    func testWeeklyTodayTimePassedStartsNextWeekWithoutAsking() async throws {
        for (input, dp) in [("REMIND ME every tues at 12:30pm to submit the food order", "every tues"), ("every tuesday at 12:30pm submit the food order", "every tuesday"), ("submit the food order every tues 12:30pm", "tues")] {
            let (o, it) = try await run(input, datePhrase: dp, time: "12:30pm", now: at(2026, 12, 1, 13, 0))
            XCTAssertEqual(o.decision, .accept, input)
            XCTAssertEqual(local(it?.start), "2026-12-08 12:30", input)
            XCTAssertEqual(it?.repeats, .weekly)
        }
    }
    func testWeeklyTodayTimeStillAheadStartsToday() async throws {
        let (o, it) = try await run("every tues at 6pm submit the food order", datePhrase: "every tues", time: "6pm", now: at(2026, 12, 1, 13, 0))
        XCTAssertEqual(o.decision, .accept); XCTAssertEqual(local(it?.start), "2026-12-01 18:00")
    }
    func testWeeklyOtherWeekdayUnchanged() async throws {
        let (o, it) = try await run("every thursday 12:30pm submit the food order", datePhrase: "every thursday", time: "12:30pm", now: at(2026, 12, 1, 13, 0))
        XCTAssertEqual(o.decision, .accept); XCTAssertEqual(local(it?.start), "2026-12-03 12:30")
    }
    func testOneOffTodayPastStillAsks() async throws {
        let (o, _) = try await run("submit the food order tues 12:30pm", datePhrase: "tues", time: "12:30pm", now: at(2026, 12, 1, 13, 0))
        if case .ask = o.decision {} else { XCTFail("a one-off whose time has passed should still ask") }
    }
}

final class NextWeekdayTests: XCTestCase {
    let tz = TimeZone(identifier: "America/New_York")!
    func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 13) -> Date {
        var c = Calendar(identifier: .gregorian); c.timeZone = tz
        return c.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: 0))!
    }
    func ymd(_ d: Date?) -> String {
        guard let d else { return "nil" }
        let f = DateFormatter(); f.timeZone = tz; f.dateFormat = "yyyy-MM-dd"; return f.string(from: d)
    }
    func testNextTuesdayOnATuesdayIsAWeekOutAndNeedsNoQuestion() {
        let r = DateResolver(now: at(2026, 12, 1), timeZone: tz, dayFirst: false).resolve(["next tuesday", "11:59pm"])
        XCTAssertEqual(ymd(r.day), "2026-12-08")
        XCTAssertFalse(r.flags.contains { $0.isDayQuestion })
    }
    func testNextTuesdayOnAMondayStillAsks() {
        let r = DateResolver(now: at(2026, 11, 30), timeZone: tz, dayFirst: false).resolve(["next tuesday", "11:59pm"])
        XCTAssertTrue(r.flags.contains { $0.isDayQuestion }, "tomorrow or a week from tomorrow: genuinely ambiguous")
    }
}

final class NextYearTests: XCTestCase {
    let tz = TimeZone(identifier: "America/New_York")!
    var now: Date { var c = Calendar(identifier: .gregorian); c.timeZone = tz; return c.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 13))! }
    func ymd(_ d: Date?) -> String {
        guard let d else { return "nil" }
        let f = DateFormatter(); f.timeZone = tz; f.dateFormat = "yyyy-MM-dd"; return f.string(from: d)
    }
    func r(_ p: String) -> Resolved { DateResolver(now: now, timeZone: tz, dayFirst: false).resolve([p]) }

    func testNextYearMeansNextYear() {
        XCTAssertEqual(ymd(r("dec 5 next year").day), "2027-12-05", "without the words it would be this year's Dec 5, which has passed or not")
        XCTAssertEqual(ymd(r("mar 3 next year").day), "2027-03-03")
        XCTAssertEqual(ymd(r("jan 15 next year").day), "2027-01-15")
        XCTAssertEqual(ymd(r("12/20 next year").day), "2027-12-20")
        XCTAssertEqual(ymd(r("dec 20").day), "2026-12-20", "no year words: unchanged")
    }
    func testFeb29NextYearAsksInsteadOfJumpingToTheNextLeapYear() {
        let x = r("Feb 29th next year")
        let q = x.flags.compactMap { f -> [Candidate]? in if case .vagueDay(_, let c) = f { return c }; return nil }.first
        XCTAssertEqual(q?.count, 3)
        XCTAssertEqual(q?.compactMap { ymd($0.day) }, ["2027-02-28", "2027-03-01", "2028-02-29"])
    }
}

final class LaneTests: XCTestCase {
    func testOverlappingEventsGoSideBySide() {
        let l = Lanes.assign([(0, 60), (30, 90), (120, 180)])
        XCTAssertEqual(l[0].lane, 0); XCTAssertEqual(l[0].lanes, 2)
        XCTAssertEqual(l[1].lane, 1); XCTAssertEqual(l[1].lanes, 2)
        XCTAssertEqual(l[2].lane, 0); XCTAssertEqual(l[2].lanes, 1, "a later event on its own gets the full width")
    }
    func testThreeAtTheSameTimeAndAChain() {
        let same = Lanes.assign([(0, 60), (0, 60), (0, 60)])
        XCTAssertEqual(Set(same.map(\.lane)), [0, 1, 2]); XCTAssertTrue(same.allSatisfy { $0.lanes == 3 })
        // A overlaps B, B overlaps C, A does not overlap C: C can reuse A's lane, so two lanes cover all three.
        let chain = Lanes.assign([(0, 60), (50, 110), (100, 160)])
        XCTAssertEqual(chain.map(\.lane), [0, 1, 0]); XCTAssertTrue(chain.allSatisfy { $0.lanes == 2 })
    }
    func testBackToBackDoesNotOverlap() {
        let l = Lanes.assign([(60, 120), (0, 60)])
        XCTAssertTrue(l.allSatisfy { $0.lane == 0 && $0.lanes == 1 })
    }
}

final class LaneClusterTests: XCTestCase {
    func testClustersAreNumberedInOrder() {
        let l = Lanes.assign([(0, 60), (30, 90), (200, 260), (400, 460), (410, 470)])
        XCTAssertEqual(l.map(\.cluster), [0, 0, 1, 2, 2])
    }
}

@MainActor
final class RelativeReminderTests: XCTestCase {
    let tz = TimeZone(identifier: "America/New_York")!
    var now: Date { var c = Calendar(identifier: .gregorian); c.timeZone = tz; return c.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 23, minute: 25))! }
    func local(_ d: Date?) -> String { guard let d else { return "nil" }; let f = DateFormatter(); f.timeZone = tz; f.dateFormat = "yyyy-MM-dd HH:mm"; return f.string(from: d) }
    func item(_ input: String, _ json: String) async throws -> Item {
        let llm = MockLLM(); llm.byInput[input] = json
        let p = Parser(llm: llm, config: LLMConfig(apiKey: "x"), memory: nil)
        let o = try await p.parse(input, now: now, timeZone: tz)
        XCTAssertEqual(o.decision, .accept, input)
        return p.makeItem(o)
    }

    func testRemindMeInFiveMinutesIsATimedReminderEvenIfTheModelCalledItANote() async throws {
        let input = "remind me to wash my shaker bottle in 5 min"
        let it = try await item(input, fields("Wash shaker bottle", kind: "ongoing", event: false, nudge: "pinned"))
        XCTAssertEqual(it.kind, .timed); XCTAssertEqual(local(it.start), "2026-12-01 23:30")
        XCTAssertFalse(it.isEvent); XCTAssertEqual(it.remindersMin, [0], "notify at that moment")
        XCTAssertEqual(it.trueReminder, true); XCTAssertEqual(it.durationMin, 15, "a true reminder is drawn as 15 minutes")
    }
    func testRelativeReminderIsNotASixtyMinuteEvent() async throws {
        let it = try await item("remind me to call mom in 2 hours", fields("Call mom", kind: "timed", event: true))
        XCTAssertFalse(it.isEvent); XCTAssertEqual(it.durationMin, 15); XCTAssertEqual(local(it.start), "2026-12-02 01:25"); XCTAssertEqual(it.remindersMin, [0])
    }
    func testMeetingInThirtyMinutesStaysAnEvent() async throws {
        let it = try await item("team meeting in 30 min", fields("Team meeting", kind: "timed", event: true))
        XCTAssertTrue(it.isEvent); XCTAssertEqual(local(it.start), "2026-12-01 23:55"); XCTAssertNil(it.trueReminder)
    }
    func testEchoedLeadTimeIsDroppedSoTheAlertIsAtTheMoment() async throws {
        // The model sometimes reads "in 1 min" as "1 minute before"; that alert would fire before the thing is due, and be dropped.
        let it = try await item("remind me in 1 min to check notification", fields("Check notification", kind: "timed", event: false, time: "in 1 min", rem: [1]))
        XCTAssertEqual(it.remindersMin, [0])
        // A lead time the sentence really states is kept.
        let kept = try await item("remind me in 2 hours to call mom, 15 min before", fields("Call mom", kind: "timed", event: false, time: "in 2 hours", rem: [15]))
        XCTAssertEqual(kept.remindersMin, [15])
    }
    func testInNMinutesRoundsUpSoItIsNeverEarlierThanAsked() async throws {
        var c = Calendar(identifier: .gregorian); c.timeZone = tz
        let at = c.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 23, minute: 25, second: 40))!
        let llm = MockLLM(); llm.byInput["remind me in 1 min to x"] = fields("X", kind: "timed", event: false, time: "in 1 min")
        let p = Parser(llm: llm, config: LLMConfig(apiKey: "x"), memory: nil)
        let it = p.makeItem(try await p.parse("remind me in 1 min to x", now: at, timeZone: tz))
        XCTAssertEqual(local(it.start), "2026-12-01 23:27", "23:26:40 rounds up to 23:27, not down to 23:26")
    }
    func testWeeksAreStillADateNotAReminderOffset() {
        XCTAssertNil(Parser.relativeOffset(in: "dentist in 2 weeks"))
        XCTAssertEqual(Parser.relativeOffset(in: "stretch in an hour"), "in an hour")
        XCTAssertEqual(Parser.relativeOffset(in: "take out trash in half an hour"), "in 30 minutes")
    }
    func testRemindMeAtAClockTimeNotifiesAtThatTime() async throws {
        let it = try await item("remind me to call mom tomorrow at 3pm", fields("Call mom", kind: "timed", event: false, date: "tomorrow", time: "3pm"))
        XCTAssertEqual(it.remindersMin, [0])
    }
    func testStatedLeadTimeIsRespected() async throws {
        let it = try await item("remind me to call mom tomorrow at 3pm, 1 hour before", fields("Call mom", kind: "timed", event: false, date: "tomorrow", time: "3pm", rem: [60]))
        XCTAssertEqual(it.remindersMin, [60])
    }
}

@MainActor
final class TitleGuardTests: XCTestCase {
    func testSummarizedTitleFallsBackToWhatWasTyped() {
        let input = "Book: GC -> Antigua (just me) and Atitlan -> GC (all of us) today at 1:30pm"
        XCTAssertEqual(Parser.guardTitle("Shuttles", input: input, datePhrase: "today", timePhrase: "1:30pm"), "Book: GC -> Antigua (just me) and Atitlan -> GC (all of us)")
    }
    func testNormalCleanedTitlesAreKept() {
        XCTAssertEqual(Parser.guardTitle("Dentist", input: "dentist dec 12 3:30pm", datePhrase: "dec 12", timePhrase: "3:30pm"), "Dentist")
        XCTAssertEqual(Parser.guardTitle("Ask professor about rec letter", input: "ask prof about rec letter sometime", datePhrase: nil, timePhrase: nil), "Ask professor about rec letter")
        XCTAssertEqual(Parser.guardTitle("Coffee chat with the McKinsey rec", input: "coffee chat w/ the mckinsey rec on 12/3 at 3:15pm", datePhrase: "12/3", timePhrase: "3:15pm"), "Coffee chat with the McKinsey rec")
        XCTAssertEqual(Parser.guardTitle("Interview with Google", input: "interview with Google on 12/5. reminder me one week before, 1 hour, and 30 minutes before", datePhrase: "12/5", timePhrase: nil), "Interview with Google")
    }
}

/// Records which items were asked to be removed from the calendar, and can be told to fail.
final class RecordingCalendar: CalendarWriting, @unchecked Sendable {
    var removed: [Item] = []; var fail = false
    func save(_ item: Item) async throws -> String? { item.kind == .ongoing ? nil : "ev-\(item.id.uuidString)" }
    func remove(eventID: String) async throws {}
    func remove(item: Item) async throws { if fail { throw NSError(domain: "t", code: 1, userInfo: [NSLocalizedDescriptionKey: "offline"]) }; removed.append(item) }
}

@MainActor
final class DeleteRemovesFromCalendarTests: XCTestCase {
    func testDeletingAnItemRemovesItsCalendarEntry() async {
        let cal = RecordingCalendar(); let store = ItemStore(directory: nil, calendar: cal)
        let saved = await store.add(Item(title: "Dentist", category: .personal, kind: .timed, start: Date().addingTimeInterval(86400), isEvent: true))
        XCTAssertNotNil(saved.calendarEventID)
        await store.delete(saved.id)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertEqual(cal.removed.map(\.title), ["Dentist"]); XCTAssertEqual(cal.removed.first?.calendarEventID, saved.calendarEventID)
        XCTAssertNil(store.calendarError)
    }
    func testAFailedRemovalIsReportedNotSwallowed() async {
        let cal = RecordingCalendar(); let store = ItemStore(directory: nil, calendar: cal)
        let saved = await store.add(Item(title: "Dentist", category: .personal, kind: .timed, start: Date().addingTimeInterval(86400), isEvent: true))
        cal.fail = true
        await store.delete(saved.id)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertTrue(store.calendarError?.contains("could not be removed from Calendar") == true, store.calendarError ?? "nil")
    }
    func testAnItemNeverWrittenToCalendarIsJustDeleted() async {
        let cal = RecordingCalendar(); let store = ItemStore(directory: nil, calendar: cal)
        let saved = await store.add(Item(title: "Idea", category: .personal, kind: .ongoing))
        await store.delete(saved.id)
        XCTAssertTrue(cal.removed.isEmpty)
    }
}

final class DetailsAndMapsTests: XCTestCase {
    func testMapsLinkForALocation() {
        var it = Item(title: "Derm", category: .personal, kind: .timed, start: Date(), isEvent: true)
        XCTAssertNil(it.mapsURL)
        it.location = "Kaiser Honolulu"
        XCTAssertEqual(it.mapsURL?.absoluteString, "https://www.google.com/maps/search/?api=1&query=Kaiser%20Honolulu")
        it.location = "  "; XCTAssertNil(it.mapsURL)
        it.location = "Tom & Jerry's"; XCTAssertTrue(it.mapsURL!.absoluteString.contains("query=Tom%20%26%20Jerry"))
    }
    func testLinksInDetailsAreFoundInOrder() {
        var it = Item(title: "Flight", category: .personal, kind: .timed, start: Date(), isEvent: true)
        it.details = "Confirmation ABC123 https://example.com/trip?id=9 and also see www.delta.com/status"
        XCTAssertEqual(it.detailLinks.first?.absoluteString, "https://example.com/trip?id=9"); XCTAssertEqual(it.detailLinks.count, 2)
        it.details = nil; XCTAssertTrue(it.detailLinks.isEmpty)
    }
    func testDetailsSurviveSavingAndLoading() throws {
        var it = Item(title: "Dinner", category: .personal, kind: .timed, start: Date(), isEvent: true)
        it.details = "Table for 6, ask for the patio"; it.location = "Tonino"
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let back = try dec.decode(Item.self, from: enc.encode(it))
        XCTAssertEqual(back.details, it.details); XCTAssertEqual(back.location, "Tonino")
        // an item saved before details existed still loads
        var d = try JSONSerialization.jsonObject(with: enc.encode(it)) as! [String: Any]; d.removeValue(forKey: "details")
        XCTAssertNil(try dec.decode(Item.self, from: JSONSerialization.data(withJSONObject: d)).details)
    }
}

final class TypoFixTests: XCTestCase {
    func testDateWordTyposAreCorrected() {
        XCTAssertEqual(TypoFix.dateWords("PSET due every tuesdsay at noon"), "PSET due every tuesday at noon")
        XCTAssertEqual(TypoFix.dateWords("Pick classes toady"), "Pick classes today")
        XCTAssertEqual(TypoFix.dateWords("call mom Wensday and tomorow"), "call mom Wednesday and tomorrow")
        XCTAssertEqual(TypoFix.dateWords("Thrusday 5pm"), "Thursday 5pm")
    }
    func testOrdinaryWordsAreLeftAlone() {
        for s in ["friends dinner monthly report", "Sunday brunch", "mondays and fridays", "tonight", "sundae", "totally today", "monkey", "satisfy", "thunder"] {
            XCTAssertEqual(TypoFix.dateWords(s), s, s)
        }
    }
}

@MainActor
final class EndOfDayTests: XCTestCase {
    let tz = TimeZone(identifier: "America/New_York")!
    var now: Date { var c = Calendar(identifier: .gregorian); c.timeZone = tz; return c.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 12, minute: 0))! }
    func outcome(_ input: String, _ json: String) async throws -> ParseOutcome {
        let llm = MockLLM(); llm.byInput[input] = json
        return try await Parser(llm: llm, config: LLMConfig(apiKey: "x"), memory: nil).parse(input, now: now, timeZone: tz)
    }
    func testEndOfTheDayIsElevenFiftyNineWithoutAQuestion() async throws {
        let o = try await outcome("print poster by end of day Friday", fields("Print poster", kind: "timed", event: false, date: "Friday", time: "end of day"))
        XCTAssertEqual(o.decision, .accept); XCTAssertEqual(o.time, HM(23, 59))
    }
    func testEodJargonStillAsks() async throws {
        let o = try await outcome("send deck by eod Friday", fields("Send deck", kind: "timed", event: false, date: "Friday", time: "eod"))
        if case .ask = o.decision {} else { XCTFail("eod should still ask") }
    }
}

/// Records the system prompt and user turn the parser sends.
final class CapturingLLM: LLM, @unchecked Sendable {
    private(set) var systems: [String] = []; private(set) var users: [String] = []
    func complete(model: String, system: String, user: String, schema: [String: Any]) async throws -> LLMResult {
        systems.append(system); users.append(user)
        return LLMResult(content: fields("Dentist", kind: "timed", event: true, date: "fri", time: "3pm"), finishReason: "stop", usage: Usage(), latency: 0, model: model)
    }
}

@MainActor
final class PromptPrefixTests: XCTestCase {
    let tz = TimeZone(identifier: "America/New_York")!
    func run(_ off: Set<String>) async throws -> CapturingLLM {
        let saved = Ablation.off; Ablation.off = off; defer { Ablation.off = saved }
        let llm = CapturingLLM(); let p = Parser(llm: llm, config: LLMConfig(apiKey: "x"), memory: nil)
        _ = try await p.parse("dentist fri 3pm", now: Date(timeIntervalSince1970: 1_800_000_000), timeZone: tz)
        return llm
    }
    func testByDefaultTheDateIsLastSoThePrefixIsIdenticalEveryRequest() async throws {
        let a = try await run([]); let b = try await run([])
        XCTAssertEqual(a.systems.first, b.systems.first)
        XCTAssertFalse(a.systems[0].hasPrefix("Now:")); XCTAssertTrue(a.users[0].hasPrefix("Now:"))
    }
    func testTheExperimentMovesTheDateToTheStartOfThePrompt() async throws {
        let e = try await run(["stable-prefix"])
        XCTAssertTrue(e.systems[0].hasPrefix("Now:")); XCTAssertFalse(e.users[0].hasPrefix("Now:")); XCTAssertTrue(e.users[0].hasPrefix("Input:"))
    }
}

@MainActor
final class PrefetchTests: XCTestCase {
    let tz = TimeZone(identifier: "America/New_York")!
    var llm = CapturingLLM()
    func parser() -> Parser { llm = CapturingLLM(); return Parser(llm: llm, config: LLMConfig(apiKey: "x"), memory: nil) }
    func make(_ pause: Int = 30) -> ParsePrefetcher { let p = ParsePrefetcher(); p.pause = .milliseconds(pause); return p }

    func testAPauseStartsOneCallAndEnterUsesIt() async throws {
        let parser = parser(); let pf = make()
        pf.textChanged("dentist fri 3pm") { try? await parser.parse($0, timeZone: self.tz) }
        try await Task.sleep(for: .milliseconds(150))
        let o = await pf.take("dentist fri 3pm")
        XCTAssertNotNil(o); XCTAssertEqual(pf.started, 1); XCTAssertEqual(pf.hits, 1); XCTAssertEqual(llm.users.count, 1, "one model call in total")
    }
    func testKeepingTypingNeverStartsACall() async throws {
        let parser = parser(); let pf = make(120)
        for s in ["dentist f", "dentist fr", "dentist fri", "dentist fri 3pm"] { pf.textChanged(s) { try? await parser.parse($0, timeZone: self.tz) }; try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(pf.started, 0); XCTAssertEqual(llm.users.count, 0)
    }
    func testAnEditedSentenceIsNotServedAStaleResult() async throws {
        let parser = parser(); let pf = make()
        pf.textChanged("dentist fri 3pm") { try? await parser.parse($0, timeZone: self.tz) }
        try await Task.sleep(for: .milliseconds(150))
        let o = await pf.take("dentist sat 3pm")
        XCTAssertNil(o); XCTAssertEqual(pf.hits, 0)
    }
    func testEnterWhileTheCallIsInFlightWaitsForItInsteadOfStartingAnother() async throws {
        let parser = parser(); let pf = make(10)
        pf.textChanged("dentist fri 3pm") { try? await parser.parse($0, timeZone: self.tz) }
        try await Task.sleep(for: .milliseconds(40))
        let o = await pf.take("dentist fri 3pm")
        XCTAssertNotNil(o); XCTAssertEqual(llm.users.count, 1)
    }
    func testSentencesMeasuredFromNowAndShortOnesAreNotParsedEarly() {
        XCTAssertFalse(ParsePrefetcher.eligible("remind me in 5 min"))
        XCTAssertFalse(ParsePrefetcher.eligible("call mom right now"))
        XCTAssertFalse(ParsePrefetcher.eligible("gym"))
        XCTAssertFalse(ParsePrefetcher.eligible("a\nb c d e f g h"))
        XCTAssertTrue(ParsePrefetcher.eligible("dentist thu 3pm, remind me the day before"))
    }
    func testTheNumberOfSpeculativeCallsIsCapped() async throws {
        let parser = parser(); let pf = make(); pf.maxPerSession = 2
        for s in ["dentist fri 3pm", "dentist fri 3pm and more", "dentist fri 3pm and more words", "dentist fri 3pm and more words here"] {
            pf.textChanged(s) { try? await parser.parse($0, timeZone: self.tz) }; try await Task.sleep(for: .milliseconds(120))
        }
        XCTAssertEqual(pf.started, 2)
    }
}

@MainActor final class CourseCodeTitleTests: XCTestCase {
    func testLowercaseCourseCodeIsShownAsCode() {
        XCTAssertEqual(Parser.cleanTitle("cs2680 midterm", repeating: false), "CS2680 midterm")
        XCTAssertEqual(Parser.cleanTitle("econ1010a quiz", repeating: false), "ECON1010A quiz")
        XCTAssertEqual(Parser.cleanTitle("dentist", repeating: false), "Dentist")
    }
}
