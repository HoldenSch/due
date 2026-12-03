import XCTest
@testable import DueCore

/// Returns canned JSON for each input so the ask/accept rules can be tested offline.
final class MockLLM: LLM, @unchecked Sendable {
    var byInput: [String: String] = [:]
    var bySystem: [String: String] = [:]    // a system-prompt fragment -> reply, for the small side questions
    var invalidFor: Set<String> = []     // model names that return garbage
    var throwFor: [String: Error] = [:]  // model names whose request fails
    var perModel: [String: [String: String]] = [:]   // model -> input -> JSON, overrides byInput
    private(set) var calls: [String] = []
    private(set) var users: [String] = []

    func complete(model: String, system: String, user: String, schema: [String: Any]) async throws -> LLMResult {
        calls.append(model); users.append(user)
        if let hit = bySystem.first(where: { system.contains($0.key) }) { return LLMResult(content: hit.value, finishReason: "stop", usage: Usage(promptTokens: 120, completionTokens: 6, cachedTokens: 0), latency: 0.3, model: model) }
        if let e = throwFor[model] { throw e }
        let content = invalidFor.contains(model) ? "not json"
            : ((perModel[model] ?? byInput).first { user.contains("Input: \($0.key)") }?.value ?? byInput.first { user.contains("Input: \($0.key)") }?.value ?? "{}")
        return LLMResult(content: content, finishReason: "stop", usage: Usage(promptTokens: 700, completionTokens: 60, cachedTokens: 640), latency: 0.5, model: model)
    }
}

func fields(_ title: String, cat: String = "Personal", kind: String, event: Bool = false, date: String? = nil, time: String? = nil,
            dur: Int? = nil, rem: [Int] = [], amb: Bool = false, nudge: String? = nil) -> String {
    func q(_ s: String?) -> String { s.map { "\"\($0)\"" } ?? "null" }
    return "{\"title\":\"\(title)\",\"category\":\"\(cat)\",\"kind\":\"\(kind)\",\"event\":\(event),\"date_phrase\":\(q(date)),\"time_phrase\":\(q(time)),\"duration_min\":\(dur.map(String.init) ?? "null"),\"reminders_min\":\(rem),\"ambiguous\":\(amb),\"nudge\":\(q(nudge))}"
}

@MainActor
final class ParserTests: XCTestCase {
    let tz = TimeZone(identifier: "America/New_York")!
    var now: Date {
        var c = Calendar(identifier: .gregorian); c.timeZone = tz
        return c.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 10, minute: 42))!   // Sunday
    }
    func parser(_ llm: MockLLM, memory: Memory? = nil) -> Parser { Parser(llm: llm, config: LLMConfig(apiKey: "x"), memory: memory) }
    func local(_ d: Date?) -> String {
        guard let d else { return "nil" }
        let f = DateFormatter(); f.timeZone = tz; f.dateFormat = "yyyy-MM-dd HH:mm"; return f.string(from: d)
    }

    func testTimedEventAccepted() async throws {
        let llm = MockLLM(); llm.byInput["coffee fri 3pm"] = fields("Coffee", kind: "timed", event: true, date: "fri", time: "3pm")
        let p = parser(llm)
        let o = try await p.parse("coffee fri 3pm", now: now, timeZone: tz)
        XCTAssertEqual(o.decision, .accept)
        let it = p.makeItem(o)
        XCTAssertEqual(local(it.start), "2026-12-04 15:00"); XCTAssertEqual(it.durationMin, 60); XCTAssertEqual(it.remindersMin, [60])
        XCTAssertTrue(it.isEvent)
    }

    // MARK: skipping a question ("save it anyway")
    func testSkipUndatedEventSavesAsPinnedNote() async throws {
        let llm = MockLLM(); llm.byInput["coffee chat with alex"] = fields("Coffee chat", kind: "ongoing", event: true)
        let p = parser(llm)
        let o = p.skip(try await p.parse("coffee chat with alex", now: now, timeZone: tz))
        XCTAssertEqual(o.decision, .accept); XCTAssertTrue(o.guessed)
        let it = p.makeItem(o)
        XCTAssertEqual(it.kind, .ongoing); XCTAssertNil(it.start); XCTAssertEqual(it.guessed, true)
    }

    func testSkipMissingTimeKeepsDayDropsClock() async throws {
        let llm = MockLLM(); llm.byInput["call the bank monday"] = fields("Call the bank", kind: "timed", event: true, date: "monday")
        let p = parser(llm); p.askMissingTime = true
        let o = p.skip(try await p.parse("call the bank monday", now: now, timeZone: tz))
        XCTAssertEqual(o.decision, .accept)
        let it = p.makeItem(o)
        XCTAssertEqual(it.kind, .dateOnly); XCTAssertEqual(local(it.start), "2026-11-30 00:00"); XCTAssertEqual(it.guessed, true)
    }

    func testSkipAmbiguousWeekdayTakesFirstCandidate() async throws {
        let llm = MockLLM(); llm.byInput["interview next tues 2pm"] = fields("Interview", kind: "timed", event: true, date: "next tues", time: "2pm")
        let p = parser(llm)
        let first = try await p.parse("interview next tues 2pm", now: now, timeZone: tz)
        guard case .ask(let q) = first.decision, let c = q.candidates.first else { return XCTFail("expected a question") }
        let it = p.makeItem(p.skip(first))
        XCTAssertEqual(String(local(it.start).prefix(10)), String(local(c.day).prefix(10))); XCTAssertEqual(it.guessed, true)
    }

    func testAnsweredItemIsNotMarkedGuessed() async throws {
        let llm = MockLLM(); llm.byInput["coffee fri 3pm"] = fields("Coffee", kind: "timed", event: true, date: "fri", time: "3pm")
        let p = parser(llm)
        let it = p.makeItem(try await p.parse("coffee fri 3pm", now: now, timeZone: tz))
        XCTAssertNil(it.guessed)
    }

    func testUndatedEventAsksForDay() async throws {
        let llm = MockLLM(); llm.byInput["coffee chat with alex"] = fields("Coffee chat", kind: "ongoing", event: true)
        let o = try await parser(llm).parse("coffee chat with alex", now: now, timeZone: tz)
        guard case .ask(let q) = o.decision else { return XCTFail("expected a question") }
        XCTAssertEqual(q.ask, .day)
    }

    func testMissingTimeBecomesDateOnlyByDefault() async throws {
        let llm = MockLLM(); llm.byInput["call the bank monday"] = fields("Call the bank", kind: "timed", event: true, date: "monday")
        let p = parser(llm)
        let o = try await p.parse("call the bank monday", now: now, timeZone: tz)
        XCTAssertEqual(o.decision, .accept); XCTAssertEqual(o.kind, .dateOnly)
        p.askMissingTime = true
        let o2 = try await p.parse("call the bank monday", now: now, timeZone: tz)
        guard case .ask(let q) = o2.decision else { return XCTFail("expected a time question") }
        XCTAssertEqual(q.ask, .time)
    }

    func testNextTuesdayAsksThenCandidateResolves() async throws {
        let llm = MockLLM(); llm.byInput["interview next tues 2pm"] = fields("Interview", cat: "Recruiting", kind: "timed", event: true, date: "next tues", time: "2pm")
        let p = parser(llm)
        let o = try await p.parse("interview next tues 2pm", now: now, timeZone: tz)
        guard case .ask(let q) = o.decision else { return XCTFail("expected a question") }
        XCTAssertEqual(q.candidates.count, 2)
        let o2 = p.answer(o, with: q.candidates[1])
        XCTAssertEqual(o2.decision, .accept)
        XCTAssertEqual(local(p.makeItem(o2).start), "2026-12-08 14:00")
    }

    func testTypedAnswerFillsMissingDate() async throws {
        let llm = MockLLM(); llm.byInput["assignment due 11:59pm"] = fields("Assignment", cat: "CS2680", kind: "timed", time: "11:59pm")
        let p = parser(llm)
        let o = try await p.parse("assignment due 11:59pm", now: now, timeZone: tz)
        guard case .ask(let q) = o.decision else { return XCTFail("expected a question") }
        XCTAssertEqual(q.prompt, "What day?")
        let o2 = p.answer(o, text: "friday")
        XCTAssertEqual(o2.decision, .accept)
        XCTAssertEqual(local(p.makeItem(o2).start), "2026-12-04 23:59")
    }

    func testTypedAnswerClearsUnreadablePhraseQuestion() async throws {
        // Regression: "hang out sometime blorp" left an unreadable-phrase flag that a typed day never cleared.
        let llm = MockLLM(); llm.byInput["hang out blorp"] = fields("Hang out", kind: "timed", event: true, date: "blorp", time: "6pm")
        let p = parser(llm)
        let o = try await p.parse("hang out blorp", now: now, timeZone: tz)
        guard case .ask = o.decision else { return XCTFail("expected a question") }
        let o2 = p.answer(o, text: "saturday")
        XCTAssertEqual(o2.decision, .accept)
        XCTAssertEqual(local(p.makeItem(o2).start), "2026-12-05 18:00")
    }

    func testUndatedEventIsAskedNotSavedAsNote() async throws {
        let llm = MockLLM()
        llm.byInput["birthday dinner for my roommate, still need to pick a day"] = fields("Birthday dinner", kind: "ongoing")
        llm.byInput["recipe ideas for dinner"] = fields("Recipe ideas", kind: "ongoing")
        let p = parser(llm)
        let a = try await p.parse("birthday dinner for my roommate, still need to pick a day", now: now, timeZone: tz)
        guard case .ask = a.decision else { return XCTFail("an event with no date should ask for the day") }
        let b = try await p.parse("recipe ideas for dinner", now: now, timeZone: tz)
        XCTAssertEqual(b.kind, .ongoing); XCTAssertEqual(b.decision, .accept)
    }

    func testIdeaNoteMentioningADateStaysANote() async throws {
        let s = "poster idea: use the dec 7 slot to demo it live"
        let llm = MockLLM(); llm.byInput[s] = fields("Poster idea", cat: "CS2680", kind: "date_only", event: true, date: "dec 7")
        let o = try await parser(llm).parse(s, now: now, timeZone: tz)
        XCTAssertEqual(o.kind, .ongoing); XCTAssertEqual(o.decision, .accept)
    }

    func testInAnHourIsNotADuration() async throws {
        let llm = MockLLM(); llm.byInput["call dad in 2 hours"] = fields("Call dad", kind: "timed", event: true, time: "in 2 hours", dur: 120)
        let p = parser(llm)
        let it = p.makeItem(try await p.parse("call dad in 2 hours", now: now, timeZone: tz))
        XCTAssertEqual(it.durationMin, 60)
        llm.byInput["call dad for 2 hours tmrw 5pm"] = fields("Call dad", kind: "timed", event: true, date: "tmrw", time: "5pm", dur: 120)
        let it2 = p.makeItem(try await p.parse("call dad for 2 hours tmrw 5pm", now: now, timeZone: tz))
        XCTAssertEqual(it2.durationMin, 120)
    }

    func testEndOfDayQuestionIsLearnedAfterTheFirstAnswer() async throws {
        let llm = MockLLM()
        llm.byInput["pset due eod fri"] = fields("Pset", kind: "timed", date: "fri", time: "eod")
        llm.byInput["report due eod mon"] = fields("Report", kind: "timed", date: "mon", time: "eod")
        let mem = Memory(url: nil)
        let p = Parser(llm: llm, config: LLMConfig(apiKey: "x"), memory: mem)
        let a = try await p.parse("pset due eod fri", now: now, timeZone: tz)
        guard case .ask(let q) = a.decision else { return XCTFail("first eod should ask") }
        let late = q.candidates.first { $0.time == HM(23, 59) }!
        XCTAssertEqual(p.answer(a, with: late).decision, .accept)
        let b = try await p.parse("report due eod mon", now: now, timeZone: tz)
        XCTAssertEqual(b.decision, .accept); XCTAssertEqual(b.time, HM(23, 59))
    }

    func testOvernightRangeBecomesALongEvent() async throws {
        let llm = MockLLM(); llm.byInput["night shift tue 11p-7:30a"] = fields("Night shift", kind: "timed", event: true, date: "tue", time: "11p-7:30a")
        let p = parser(llm)
        let it = p.makeItem(try await p.parse("night shift tue 11p-7:30a", now: now, timeZone: tz))
        XCTAssertEqual(it.durationMin, 510)
    }

    func testCategoryHintsAreSentOnlyWhenSet() async throws {
        let llm = MockLLM(); llm.byInput["stats pset due fri"] = fields("Stats pset", kind: "date_only", date: "fri")
        let p = parser(llm)
        _ = try await p.parse("stats pset due fri", now: now, timeZone: tz)
        XCTAssertFalse(llm.users.last!.contains("own notes on categories"))
        p.categoryHints = ["Personal": "other classes like stats", "CS2680": "  "]
        _ = try await p.parse("stats pset due fri", now: now, timeZone: tz)
        XCTAssertTrue(llm.users.last!.contains("- Personal: other classes like stats"))
        XCTAssertFalse(llm.users.last!.contains("- CS2680:"), "blank hints are not sent")
    }

    func testCommonBareHoursAreGuessedButSixAndSevenAreAsked() async throws {
        let llm = MockLLM()
        llm.byInput["meet at 3 tmrw"] = fields("Meet", kind: "timed", event: true, date: "tmrw", time: "at 3")
        llm.byInput["call at 9 tmrw"] = fields("Call", kind: "timed", event: true, date: "tmrw", time: "at 9")
        llm.byInput["gym at 7 tmrw"] = fields("Gym", kind: "timed", event: true, date: "tmrw", time: "at 7")
        let p = parser(llm)
        let a = try await p.parse("meet at 3 tmrw", now: now, timeZone: tz); XCTAssertEqual(a.decision, .accept); XCTAssertEqual(a.time, HM(15, 0))
        let b = try await p.parse("call at 9 tmrw", now: now, timeZone: tz); XCTAssertEqual(b.decision, .accept); XCTAssertEqual(b.time, HM(9, 0))
        let c = try await p.parse("gym at 7 tmrw", now: now, timeZone: tz)
        guard case .ask(let q) = c.decision else { return XCTFail("7 is ambiguous and must be asked") }
        XCTAssertEqual(q.prompt, "AM or PM?")
        p.guessConfidentBareHours = false
        let d = try await p.parse("meet at 3 tmrw", now: now, timeZone: tz)
        guard case .ask = d.decision else { return XCTFail("with guessing off, 3 is asked") }
    }

    func testOnDeviceModelAnswersWhenTheCloudIsUnreachable() async throws {
        let llm = MockLLM()
        llm.perModel["apple"] = ["dentist fri 3pm": fields("Dentist", kind: "timed", event: true, date: "fri", time: "3pm")]
        llm.throwFor["standard"] = LLMError.offline
        let p = parser(llm); p.offlineModel = "apple"
        let o = try await p.parse("dentist fri 3pm", now: now, timeZone: tz)
        XCTAssertEqual(o.decision, .accept); XCTAssertEqual(o.time, HM(15, 0)); XCTAssertTrue(o.telemetry.escalated)
        XCTAssertEqual(llm.calls, ["standard", "apple"])
        XCTAssertEqual(o.telemetry.escalationReason, "cloud unavailable (You appear to be offline. Try again when you have a connection.), used the on-device model")
        // the next item skips the unreachable cloud instead of waiting for it again
        _ = try await p.parse("dentist fri 3pm", now: now, timeZone: tz)
        XCTAssertEqual(llm.calls, ["standard", "apple", "apple"])
        // a rejected key (401) also falls back, and says so
        let llm2 = MockLLM(); llm2.perModel["apple"] = ["dentist fri 3pm": fields("Dentist", kind: "timed", event: true, date: "fri", time: "3pm")]
        llm2.throwFor["standard"] = LLMError.http(401, "Invalid or expired API key")
        let p2 = parser(llm2); p2.offlineModel = "apple"
        let o2 = try await p2.parse("dentist fri 3pm", now: now, timeZone: tz)
        XCTAssertEqual(o2.decision, .accept); XCTAssertEqual(o2.telemetry.escalationReason, "cloud unavailable (HTTP 401), used the on-device model")
        // without an on-device model the error still reaches the user
        p.offlineModel = nil
        do { _ = try await p.parse("dentist fri 3pm", now: now, timeZone: tz); XCTFail("should throw") } catch {}
    }

    func testLiteralNullPhrasesAreEmpty() async throws {
        let llm = MockLLM(); llm.byInput["keep in mind: renew passport"] = fields("Renew passport", kind: "ongoing", date: "null", time: "None")
        let o = try await parser(llm).parse("keep in mind: renew passport", now: now, timeZone: tz)
        XCTAssertEqual(o.kind, .ongoing); XCTAssertEqual(o.decision, .accept)
    }

    func testDurationsMustBeStatedInTheText() async throws {
        let llm = MockLLM()
        llm.byInput["dinner reservation dec 22 8pm for 4"] = fields("Dinner", kind: "timed", event: true, date: "dec 22", time: "8pm", dur: 480)
        llm.byInput["lecture dec 3 2pm 75 min"] = fields("Lecture", kind: "timed", event: true, date: "dec 3", time: "2pm", dur: 75)
        llm.byInput["call w/ sam dec 3 2pm for an hour and a half"] = fields("Call", kind: "timed", event: true, date: "dec 3", time: "2pm", dur: 90)
        llm.byInput["review dec 3 2pm two hours"] = fields("Review", kind: "timed", event: true, date: "dec 3", time: "2pm", dur: 120)
        let p = parser(llm)
        func dur(_ s: String) async throws -> Int? { p.makeItem(try await p.parse(s, now: now, timeZone: tz)).durationMin }
        let a = try await dur("dinner reservation dec 22 8pm for 4"); XCTAssertEqual(a, 60, "a head count is not a length")
        let b = try await dur("lecture dec 3 2pm 75 min"); XCTAssertEqual(b, 75)
        let c = try await dur("call w/ sam dec 3 2pm for an hour and a half"); XCTAssertEqual(c, 90)
        let d = try await dur("review dec 3 2pm two hours"); XCTAssertEqual(d, 120)
    }

    func testOnDeviceNoteCalledAnEventBecomesANote() async throws {
        let llm = MockLLM()
        llm.perModel["apple"] = ["tipping norms in uk?": fields("Tipping norms", kind: "timed", event: true),
                                 "dinner with the team": fields("Dinner with the team", kind: "timed", event: true)]
        llm.throwFor["standard"] = LLMError.offline
        let p = parser(llm); p.offlineModel = "apple"
        let a = try await p.parse("tipping norms in uk?", now: now, timeZone: tz)
        XCTAssertEqual(a.kind, .ongoing); XCTAssertEqual(a.decision, .accept)
        let b = try await p.parse("dinner with the team", now: now, timeZone: tz)
        guard case .ask = b.decision else { return XCTFail("a real undated event still asks for the day") }
    }

    func testModelTimeThatIsTheDayNumberAndVagueTimesAreRepaired() async throws {
        let llm = MockLLM()
        llm.byInput["call gran sun 6 dec 1800"] = fields("Call gran", kind: "timed", event: true, date: "sun 6 dec", time: "6")
        llm.byInput["december 5th morning 10 haircut"] = fields("Haircut", kind: "timed", event: true, date: "december 5th", time: "morning")
        let p = parser(llm)
        let a = try await p.parse("call gran sun 6 dec 1800", now: now, timeZone: tz); XCTAssertEqual(a.decision, .accept); XCTAssertEqual(a.time, HM(18, 0))
        let b = try await p.parse("december 5th morning 10 haircut", now: now, timeZone: tz); XCTAssertEqual(b.time, HM(10, 0))
    }

    func testCopiedSentenceIsNotADate() async throws {
        let s = "Keep an eye on the CS2680 Piazza for announcements about the Monday extension policy"
        let llm = MockLLM(); llm.byInput[s] = fields("Watch Piazza", cat: "CS2680", kind: "date_only", date: s)
        let p = parser(llm)
        let o = try await p.parse(s, now: now, timeZone: tz)
        XCTAssertEqual(o.kind, .ongoing); XCTAssertEqual(o.decision, .accept); XCTAssertNil(o.day)
    }

    func testPastRemindersAreDropped() async throws {
        let llm = MockLLM(); llm.byInput["take out trash tonight"] = fields("Take out trash", kind: "timed", date: "tonight", time: "tonight")
        let p = parser(llm)
        let it = p.makeItem(try await p.parse("take out trash tonight", now: now, timeZone: tz))
        XCTAssertEqual(local(it.start), "2026-11-29 20:00")
        XCTAssertEqual(it.remindersMin, [60])      // the 1-day-before reminder is already in the past
    }

    func testDateOnlyDefaultsAndExplicitReminderShift() async throws {
        let llm = MockLLM()
        llm.byInput["rent on dec 20"] = fields("Rent", kind: "date_only", date: "dec 20")
        llm.byInput["rent dec 20 remind 3 days before"] = fields("Rent", kind: "date_only", date: "dec 20", rem: [4320])
        let p = parser(llm)
        let a = p.makeItem(try await p.parse("rent on dec 20", now: now, timeZone: tz))
        XCTAssertEqual(a.remindersMin, [900, -540])
        let b = p.makeItem(try await p.parse("rent dec 20 remind 3 days before", now: now, timeZone: tz))
        XCTAssertEqual(b.remindersMin, [3780])      // 9 AM three days ahead, not midnight
    }

    func testEscalatesWhenPrimaryReturnsInvalidJSON() async throws {
        let llm = MockLLM(); llm.invalidFor = ["standard"]
        llm.byInput["lunch tmrw noon"] = fields("Lunch", kind: "timed", event: true, date: "tmrw", time: "noon")
        let o = try await parser(llm).parse("lunch tmrw noon", now: now, timeZone: tz)
        XCTAssertTrue(o.telemetry.escalated); XCTAssertEqual(o.telemetry.calls, 2)
        XCTAssertEqual(llm.calls, ["standard", "expert"]); XCTAssertEqual(o.decision, .accept)
    }

    func testDatedItemMislabeledOngoingIsRecovered() async throws {
        let llm = MockLLM(); llm.byInput["submit form in 2 wks"] = fields("Submit form", kind: "ongoing", date: "in 2 wks")
        let p = parser(llm)
        let o = try await p.parse("submit form in 2 wks", now: now, timeZone: tz)
        XCTAssertEqual(o.kind, .dateOnly); XCTAssertEqual(o.decision, .accept)
        XCTAssertEqual(local(p.makeItem(o).start), "2026-12-13 00:00")
    }

    func testDroppedWordsAreFilledFromTheInput() async throws {
        // The model kept only "9" and lost "tonight": the raw input supplies the day and the pm hint.
        let llm = MockLLM(); llm.byInput["tonight at 9 movie night"] = fields("Movie night", kind: "timed", event: true, time: "9")
        let p = parser(llm)
        let o = try await p.parse("tonight at 9 movie night", now: now, timeZone: tz)
        XCTAssertEqual(o.decision, .accept)
        XCTAssertEqual(local(p.makeItem(o).start), "2026-11-29 21:00")
    }

    func testModelSaysOngoingButCodeFindsADate_EscalatesThenTrustsCode() async throws {
        let llm = MockLLM()
        llm.perModel["standard"] = ["get package 3 days from now": fields("Pick up package", kind: "ongoing")]
        llm.perModel["expert"] = ["get package 3 days from now": fields("Pick up package", kind: "date_only", date: "3 days from now")]
        let p = parser(llm)
        var o = try await p.parse("get package 3 days from now", now: now, timeZone: tz)
        XCTAssertTrue(o.telemetry.escalated); XCTAssertEqual(o.kind, .dateOnly)
        XCTAssertEqual(local(p.makeItem(o).start), "2026-12-02 00:00")
        // Both models miss it: the code's reading of the raw input wins.
        llm.perModel["expert"] = ["get package 3 days from now": fields("Pick up package", kind: "ongoing")]
        o = try await p.parse("get package 3 days from now", now: now, timeZone: tz)
        XCTAssertEqual(o.kind, .dateOnly); XCTAssertEqual(local(p.makeItem(o).start), "2026-12-02 00:00")
    }

    func testPlainNoteIsNotMistakenForADate() async throws {
        let llm = MockLLM(); llm.byInput["read that paper on speculative decoding"] = fields("Read paper", kind: "ongoing")
        llm.byInput["renew passport, expires mar 2027"] = fields("Renew passport", kind: "ongoing")
        let p = parser(llm)
        for text in ["read that paper on speculative decoding", "renew passport, expires mar 2027"] {
            let o = try await p.parse(text, now: now, timeZone: tz)
            XCTAssertEqual(o.kind, .ongoing, text); XCTAssertFalse(o.telemetry.escalated, text)
        }
    }

    func testPhrasesLiftedFromTheNowLineAreDropped() async throws {
        // A weak model copies "Sunday" and "10:42" from the context line for an undated note.
        let llm = MockLLM(); llm.byInput["renew passport"] = fields("Renew passport", kind: "ongoing", date: "Sunday, 2026-11-29", time: "10:42")
        llm.byInput["sun 5pm dentist"] = fields("Dentist", kind: "timed", event: true, date: "sunday", time: "5pm")
        let p = parser(llm)
        let o = try await p.parse("renew passport", now: now, timeZone: tz)
        XCTAssertEqual(o.kind, .ongoing); XCTAssertEqual(o.decision, .accept)
        // A phrase that really is in the input is kept, and a legitimate expansion is recovered from the raw text.
        let o2 = try await p.parse("sun 5pm dentist", now: now, timeZone: tz)
        XCTAssertNotNil(o2.day); XCTAssertEqual(o2.time, HM(17, 0))
    }

    func testSplitItems() {
        XCTAssertEqual(splitItems("- dentist dec 12 3pm\n* pset 5 due friday\n3) call mom tonight\n\n  \n• renew passport"),
                       ["dentist dec 12 3pm", "pset 5 due friday", "call mom tonight", "renew passport"])
        XCTAssertEqual(splitItems("gym tmrw 6pm; laundry sat; buy groceries"), ["gym tmrw 6pm", "laundry sat", "buy groceries"])
        XCTAssertEqual(splitItems("dinner with sam and priya fri 7pm, bring wine"), ["dinner with sam and priya fri 7pm, bring wine"])
        XCTAssertEqual(splitItems("1. pset due friday"), ["pset due friday"])
        XCTAssertEqual(splitItems("   "), [])
        XCTAssertEqual(splitItems((1...40).map { "task \($0)" }.joined(separator: "\n")).count, 25)
    }

    func testParseManyKeepsOrderAndMixesAcceptAndAsk() async throws {
        let llm = MockLLM()
        llm.byInput["coffee fri 3pm"] = fields("Coffee", kind: "timed", event: true, date: "fri", time: "3pm")
        llm.byInput["interview next tues 2pm"] = fields("Interview", cat: "Recruiting", kind: "timed", event: true, date: "next tues", time: "2pm")
        llm.byInput["renew passport"] = fields("Renew passport", kind: "ongoing")
        let p = parser(llm)
        let rs = await p.parseMany(["coffee fri 3pm", "interview next tues 2pm", "renew passport"], now: now, timeZone: tz)
        XCTAssertEqual(rs.count, 3)
        guard case .success(let a) = rs[0], case .success(let b) = rs[1], case .success(let c) = rs[2] else { return XCTFail("a parse failed") }
        XCTAssertEqual(a.decision, .accept); XCTAssertEqual(c.decision, .accept)
        if case .ask = b.decision {} else { XCTFail("the ambiguous one should ask") }
        XCTAssertEqual(a.fields.title, "Coffee"); XCTAssertEqual(c.fields.title, "Renew passport")
    }

    func testDetectRepeat() {
        XCTAssertEqual(detectRepeat("gym every tuesday 6pm"), .weekly)
        XCTAssertEqual(detectRepeat("lecture mon and wed 11am every week"), .weekly)
        XCTAssertEqual(detectRepeat("standup every other monday"), .biweekly)
        XCTAssertEqual(detectRepeat("take vitamins every day at 8am"), .daily)
        XCTAssertEqual(detectRepeat("pay rent monthly on the 1st"), .monthly)
        XCTAssertEqual(detectRepeat("daily standup 9:30"), .daily)
        XCTAssertNil(detectRepeat("dentist fri 3pm"))
        XCTAssertNil(detectRepeat("everyone comes tuesday"))
    }

    func testRepeatingItemNeedsNoFirstDateQuestion() async throws {
        let llm = MockLLM()
        llm.byInput["take vitamins every day at 8am"] = fields("Take vitamins", kind: "timed", event: false, time: "8am")
        llm.byInput["gym every sunday 6pm"] = fields("Gym", kind: "timed", event: true, date: "sunday", time: "6pm")
        let p = parser(llm)
        let a = try await p.parse("take vitamins every day at 8am", now: now, timeZone: tz)
        XCTAssertEqual(a.decision, .accept)
        let ia = p.makeItem(a)
        XCTAssertEqual(ia.repeats, .daily); XCTAssertEqual(local(ia.start), "2026-11-30 08:00")     // 8am has passed today: starts tomorrow
        let b = try await p.parse("gym every sunday 6pm", now: now, timeZone: tz)                   // today is Sunday: no "today or next week?"
        XCTAssertEqual(b.decision, .accept); XCTAssertEqual(p.makeItem(b).repeats, .weekly)
    }

    func testStatedLengthMakesItAnEventAndRepeatsGetShortReminders() async throws {
        let llm = MockLLM()
        llm.byInput["gym every tuesday 6pm for an hour"] = fields("Gym", kind: "timed", event: false, date: "tuesday", time: "6pm", dur: 60)
        let p = parser(llm)
        let it = p.makeItem(try await p.parse("gym every tuesday 6pm for an hour", now: now, timeZone: tz))
        XCTAssertTrue(it.isEvent); XCTAssertEqual(it.durationMin, 60); XCTAssertEqual(it.remindersMin, [60]); XCTAssertEqual(it.repeats, .weekly)
    }

    func testOccursOnCountsRepeats() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = tz
        let start = cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 18))!        // a Tuesday
        func day(_ d: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: 12))! }
        var it = Item(title: "Gym", category: .personal, kind: .timed, start: start, isEvent: true)
        XCTAssertTrue(it.occurs(on: day(1), calendar: cal)); XCTAssertFalse(it.occurs(on: day(8), calendar: cal))
        it.repeats = .weekly
        XCTAssertTrue(it.occurs(on: day(8), calendar: cal)); XCTAssertFalse(it.occurs(on: day(9), calendar: cal)); XCTAssertFalse(it.occurs(on: day(1) - 86400 * 7, calendar: cal))
        it.repeats = .biweekly
        XCTAssertFalse(it.occurs(on: day(8), calendar: cal)); XCTAssertTrue(it.occurs(on: day(15), calendar: cal))
        it.repeats = .daily
        XCTAssertTrue(it.occurs(on: day(5), calendar: cal))
    }

    func testOngoingNeedsNoDate() async throws {
        let llm = MockLLM(); llm.byInput["renew passport"] = fields("Renew passport", kind: "ongoing", nudge: "monthly")
        let p = parser(llm)
        let o = try await p.parse("renew passport", now: now, timeZone: tz)
        XCTAssertEqual(o.decision, .accept)
        let it = p.makeItem(o)
        XCTAssertNil(it.start); XCTAssertEqual(it.nudge, .monthly); XCTAssertTrue(it.remindersMin.isEmpty)
    }

    func testRulesOverrideDefaults() async throws {
        let mem = Memory(url: nil)
        mem.add(rule: Rule(text: "Recruiting events: remind 2 days before", category: .recruiting, isEvent: true, remindersMin: [2880], durationMin: 45))
        let llm = MockLLM(); llm.byInput["interview dec 10 2pm"] = fields("Interview", cat: "Recruiting", kind: "timed", event: true, date: "dec 10", time: "2pm")
        let p = parser(llm, memory: mem)
        let it = p.makeItem(try await p.parse("interview dec 10 2pm", now: now, timeZone: tz))
        XCTAssertEqual(it.remindersMin, [2880]); XCTAssertEqual(it.durationMin, 45)
    }

    func testCorrectionsAndRuleSuggestion() {
        let old = Item(title: "Interview", category: .personal, kind: .timed, start: Date(), isEvent: true, remindersMin: [60], sourceText: "interview w/ acme")
        var new = old; new.category = .recruiting; new.remindersMin = [2880]
        let cs = diffCorrections(old: old, new: new)
        XCTAssertEqual(Set(cs.map(\.field)), ["category", "reminders"])
        XCTAssertEqual(suggestRule(old: old, new: new)?.remindersMin, [2880])
    }

    func testMemoryRetrievesSimilarCorrections() {
        let mem = Memory(url: nil)
        let old = Item(title: "Interview", category: .personal, kind: .timed, isEvent: true, sourceText: "interview w/ acme")
        var new = old; new.category = .recruiting
        mem.record(diffCorrections(old: old, new: new))
        XCTAssertEqual(mem.relevant(to: "interview with initech").count, 1)
        XCTAssertTrue(mem.relevant(to: "buy milk").isEmpty)
        XCTAssertTrue(mem.promptBlock(for: "interview with initech").contains("Recruiting"))
    }
}
