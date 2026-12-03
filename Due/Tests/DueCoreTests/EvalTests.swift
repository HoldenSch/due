import XCTest
@testable import DueCore

/// The evaluator is the instrument behind every number in the writeup, so it gets its own tests.
final class CSVTests: XCTestCase {
    func testQuotedCommasQuotesAndNewlines() {
        let rows = CSV.parse("a,b,c\n\"x, y\",\"he said \"\"hi\"\"\",z\n\"line1\nline2\",2,3\r\nlast,row,here")
        XCTAssertEqual(rows.count, 4, "\(rows)")
        XCTAssertEqual(rows[1], ["x, y", "he said \"hi\"", "z"])
        XCTAssertEqual(rows[2][0], "line1\nline2")
        XCTAssertEqual(rows[3], ["last", "row", "here"])
    }

    func testLoadGoldHandlesEitherCategoryRemindersAndExamples() {
        let text = """
        input,stratum,kind,category,date,time,duration_min,reminders_min,should_ask,ask_reason,answer_if_asked
        EXAMPLE ignore me,explicit,timed,Personal,2026-12-12,15:30,,default,0,,
        "coffee, w/ priya fri 3pm",weekday,timed,Recruiting/Personal,2026-12-04,15:00,45,1440 120,1,next fri,dec 4
        renew passport,ongoing,ongoing,Personal,,,,default,0,,
        """
        let g = loadGold(text)
        XCTAssertEqual(g.count, 2)
        XCTAssertEqual(g[0].input, "coffee, w/ priya fri 3pm")
        XCTAssertEqual(g[0].categories, [.recruiting, .personal])
        XCTAssertEqual(g[0].reminders, [1440, 120]); XCTAssertEqual(g[0].durationMin, 45)
        XCTAssertTrue(g[0].shouldAsk); XCTAssertEqual(g[0].answer, "dec 4")
        XCTAssertNil(g[1].reminders); XCTAssertNil(g[1].date); XCTAssertEqual(g[1].kind, .ongoing)
    }
}

final class StatsTests: XCTestCase {
    func testWilsonIntervals() {
        let w = wilson(7, 10)
        XCTAssertEqual(w[0], 0.397, accuracy: 0.002); XCTAssertEqual(w[1], 0.892, accuracy: 0.002)
        XCTAssertEqual(wilson(10, 10)[1], 1.0, accuracy: 1e-9)
        XCTAssertEqual(wilson(0, 0), [0, 0])
    }

    private func row(_ id: String, shouldAsk: Bool, asked: Bool, correct: Bool, latency: Double = 0.5, cost: Double = 0.0001, stratum: String = "s") -> RowResult {
        RowResult(input: id, stratum: stratum, shouldAsk: shouldAsk, asked: asked, askType: asked ? "day" : nil, finalCorrect: correct,
                  strictCorrect: correct && (!shouldAsk || asked), silentError: shouldAsk && !asked && !correct, unnecessaryAsk: !shouldAsk && asked,
                  kindOK: correct, categoryOK: correct, dateOK: correct, timeOK: correct, durationOK: true, remindersOK: true,
                  predicted: "", expected: "", error: nil, latency: latency, costUSD: cost, promptTokens: 700, cachedTokens: 640,
                  completionTokens: 60, calls: 1, escalated: false)
    }

    func testSummaryMetrics() {
        let rs = [
            row("a", shouldAsk: true, asked: true, correct: true),       // asked when needed
            row("b", shouldAsk: true, asked: false, correct: false),     // silent error
            row("c", shouldAsk: false, asked: true, correct: true),      // unnecessary ask
            row("d", shouldAsk: false, asked: false, correct: true),
            row("e", shouldAsk: false, asked: false, correct: false, latency: 2.0),
        ]
        let s = summarize(rs, label: "t")
        XCTAssertEqual(s.n, 5)
        XCTAssertEqual(s.finalAccuracy, 3.0 / 5, accuracy: 1e-9)
        XCTAssertEqual(s.askRecall!, 0.5, accuracy: 1e-9)             // 1 of 2 expected questions asked
        XCTAssertEqual(s.askPrecision!, 0.5, accuracy: 1e-9)          // 1 of 2 questions was expected
        XCTAssertEqual(s.unnecessaryAskRate, 1.0 / 3, accuracy: 1e-9) // 1 of 3 no-question rows asked
        XCTAssertEqual(s.silentErrorRate, 0.2, accuracy: 1e-9)
        XCTAssertEqual(s.questionsPerItem, 0.4, accuracy: 1e-9)
        XCTAssertEqual(s.latencyP95, 2.0, accuracy: 1e-9)
        XCTAssertEqual(s.totalCostUSD, 0.0005, accuracy: 1e-9)
    }
}

@MainActor
final class EvaluatorTests: XCTestCase {
    let tz = TimeZone(identifier: "America/New_York")!
    var now: Date {
        var c = Calendar(identifier: .gregorian); c.timeZone = tz
        return c.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 10, minute: 42))!
    }

    func gold(_ input: String, kind: Kind, cat: DueCore.Category, date: String?, time: String?, ask: Bool = false, answer: String? = nil, dur: Int? = nil, rem: [Int]? = nil) -> GoldRow {
        GoldRow(input: input, stratum: "t", kind: kind, categories: [cat], date: date, time: time, durationMin: dur, reminders: rem,
                shouldAsk: ask, askReason: "", answer: answer)
    }

    func testScriptedAnswerPathIsScoredAsCorrectAndAsked() async {
        let llm = MockLLM(); llm.byInput["interview next tues 2pm"] = fields("Interview", cat: "Recruiting", kind: "timed", event: true, date: "next tues", time: "2pm")
        let p = Parser(llm: llm, config: LLMConfig(apiKey: "x"), memory: nil)
        let r = await Evaluator.run(gold("interview next tues 2pm", kind: .timed, cat: .recruiting, date: "2026-12-08", time: "14:00", ask: true, answer: "dec 8"), parser: p, now: now, tz: tz)
        XCTAssertTrue(r.asked); XCTAssertTrue(r.finalCorrect); XCTAssertTrue(r.strictCorrect); XCTAssertFalse(r.silentError)
    }

    func testUnneededQuestionIsFlaggedAndExpectedQuestionNotAskedIsSilentError() async {
        let llm = MockLLM()
        llm.byInput["call mom fri 5pm"] = fields("Call mom", kind: "timed", event: true, date: "next fri", time: "5pm")   // model/rules ask, label says no
        llm.byInput["meet at 3pm"] = fields("Meet", kind: "timed", event: true, date: "tmrw", time: "3pm")              // saves a guess; label says a question was needed
        let p = Parser(llm: llm, config: LLMConfig(apiKey: "x"), memory: nil)
        let a = await Evaluator.run(gold("call mom fri 5pm", kind: .timed, cat: .personal, date: "2026-12-04", time: "17:00"), parser: p, now: now, tz: tz)
        XCTAssertTrue(a.unnecessaryAsk); XCTAssertFalse(a.finalCorrect)
        let b = await Evaluator.run(gold("meet at 3pm", kind: .timed, cat: .personal, date: "2026-12-04", time: "15:00", ask: true, answer: "friday"), parser: p, now: now, tz: tz)
        XCTAssertFalse(b.asked); XCTAssertTrue(b.silentError); XCTAssertFalse(b.finalCorrect)
    }

    func testFieldChecksAreIndependent() async {
        let llm = MockLLM(); llm.byInput["gym tmrw 6pm"] = fields("Gym", kind: "timed", event: true, date: "tmrw", time: "6pm", dur: 60)
        let p = Parser(llm: llm, config: LLMConfig(apiKey: "x"), memory: nil)
        let r = await Evaluator.run(gold("gym tmrw 6pm", kind: .timed, cat: .personal, date: "2026-11-30", time: "18:00", dur: 90), parser: p, now: now, tz: tz)
        XCTAssertTrue(r.kindOK && r.categoryOK && r.dateOK && r.timeOK); XCTAssertFalse(r.durationOK); XCTAssertFalse(r.finalCorrect)
    }

    func testRemindersMustBeWithinTheAllowedSet() async {
        let llm = MockLLM(); llm.byInput["dentist dec 12 3pm remind me 1 hour before"] = fields("Dentist", kind: "timed", event: true, date: "dec 12", time: "3pm", rem: [60])
        let p = Parser(llm: llm, config: LLMConfig(apiKey: "x"), memory: nil)
        var r = await Evaluator.run(gold("dentist dec 12 3pm remind me 1 hour before", kind: .timed, cat: .personal, date: "2026-12-12", time: "15:00", rem: [60]), parser: p, now: now, tz: tz)
        XCTAssertTrue(r.remindersOK && r.finalCorrect)
        r = await Evaluator.run(gold("dentist dec 12 3pm remind me 1 hour before", kind: .timed, cat: .personal, date: "2026-12-12", time: "15:00", rem: [1440]), parser: p, now: now, tz: tz)
        XCTAssertFalse(r.remindersOK)
    }

    func testRequestErrorsAreRecordedNotCounted() async {
        let llm = MockLLM(); llm.invalidFor = ["standard", "expert"]
        let p = Parser(llm: llm, config: LLMConfig(apiKey: "x"), memory: nil)
        let r = await Evaluator.run(gold("anything", kind: .ongoing, cat: .personal, date: nil, time: nil), parser: p, now: now, tz: tz)
        XCTAssertNotNil(r.error); XCTAssertFalse(r.finalCorrect)
    }
}
