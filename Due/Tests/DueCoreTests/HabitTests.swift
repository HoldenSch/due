import XCTest
@testable import DueCore

@MainActor
final class HabitTests: XCTestCase {
    let tz = TimeZone(identifier: "America/New_York")!
    var now: Date {
        var c = Calendar(identifier: .gregorian); c.timeZone = tz
        return c.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 10, minute: 42))!
    }
    func parser(_ llm: MockLLM, _ mem: Memory) -> Parser { Parser(llm: llm, config: LLMConfig(apiKey: "x"), memory: mem) }

    /// Saves an item the way the app does: observe what the user supplied.
    func saveStated(_ mem: Memory, title: String, dur: Int? = nil, rem: [Int]? = nil, cat: DueCore.Category = .personal, event: Bool = true, daysAgo: Int = 0) {
        var it = Item(title: title, category: cat, kind: .timed, start: now, isEvent: event, durationMin: dur ?? 60, remindersMin: rem ?? [60], createdAt: now.addingTimeInterval(Double(-daysAgo) * 86_400))
        if dur != nil { it.durationSource = "stated" }
        if rem != nil { it.remindersSource = "stated" }
        mem.observe(it)
    }

    func testNeedsThreeExamplesBeforeSuggesting() async throws {
        let mem = Memory(url: nil)
        saveStated(mem, title: "Gym", dur: 45, daysAgo: 3); saveStated(mem, title: "Gym", dur: 45, daysAgo: 2)
        XCTAssertNil(mem.habitDefaults(title: "Gym", people: [], category: .personal, isEvent: true).duration)
        saveStated(mem, title: "Gym", dur: 45, daysAgo: 1)
        XCTAssertEqual(mem.habitDefaults(title: "Gym", people: [], category: .personal, isEvent: true).duration?.0, 45)
    }

    func testSuggestsButNeverAppliesTheHabit() async throws {
        let mem = Memory(url: nil)
        for d in 1...4 { saveStated(mem, title: "Gym", dur: 45, daysAgo: d) }
        let llm = MockLLM(); llm.byInput["gym tomorrow 6pm"] = fields("Gym", kind: "timed", event: true, date: "tomorrow", time: "6pm")
        let p = parser(llm, mem)
        let it = p.makeItem(try await p.parse("gym tomorrow 6pm", now: now, timeZone: tz))
        XCTAssertEqual(it.durationMin, 60, "the item keeps the default until the user taps")
        XCTAssertNil(it.durationSource)
        let sg = try XCTUnwrap(it.suggestions?.first { $0.field == .duration })
        XCTAssertEqual(sg.durationMin, 45); XCTAssertEqual(sg.n, 4); XCTAssertTrue(sg.text.contains("Usually 45 min for gym"))
    }

    func testStatedValueSuppressesSuggestion() async throws {
        let mem = Memory(url: nil)
        for d in 1...4 { saveStated(mem, title: "Gym", dur: 45, daysAgo: d) }
        let llm = MockLLM(); llm.byInput["gym tomorrow 6pm for 90 min"] = fields("Gym", kind: "timed", event: true, date: "tomorrow", time: "6pm", dur: 90)
        let p = parser(llm, mem)
        let it = p.makeItem(try await p.parse("gym tomorrow 6pm for 90 min", now: now, timeZone: tz))
        XCTAssertEqual(it.durationMin, 90); XCTAssertNil(it.suggestions)
    }

    func testDefaultsDoNotReinforceThemselves() async throws {
        let mem = Memory(url: nil)
        // Ten items saved with the built-in default never become a habit.
        for d in 1...10 { saveStated(mem, title: "Gym", dur: nil, daysAgo: d) }
        XCTAssertTrue(mem.habitObservations.allSatisfy { $0.durationMin == nil && $0.remindersMin == nil }, "no length or reminders recorded from defaults")
        XCTAssertNil(mem.habitDefaults(title: "Gym", people: [], category: .personal, isEvent: true).duration)
    }

    func testMixedHabitIsNoHabit() {
        let mem = Memory(url: nil)
        for (i, d) in [30, 60, 45, 90, 30, 60].enumerated() { saveStated(mem, title: "Sync", dur: d, daysAgo: 10 - i) }
        XCTAssertNil(mem.habitDefaults(title: "Sync", people: [], category: .personal, isEvent: true).duration)
    }

    func testSimilarWordIsNotTheSameHabit() {
        let mem = Memory(url: nil)
        for d in 1...4 { saveStated(mem, title: "Call mom", dur: 30, daysAgo: d) }
        let g = mem.habitDefaults(title: "Call dentist", people: [], category: .recruiting, isEvent: true)
        XCTAssertNil(g.duration, "call mom and call dentist share a word, not a habit")
        XCTAssertEqual(mem.habitDefaults(title: "Call mom sunday", people: [], category: .personal, isEvent: true).duration?.0, 30)
    }

    func testPeopleNamesDoNotSplitAHabit() {
        let mem = Memory(url: nil)
        for (i, n) in ["Sam", "Kim", "Lee", "Sam"].enumerated() { saveStated(mem, title: "1:1 with \(n)", dur: 30, daysAgo: 5 - i) }
        XCTAssertEqual(mem.habitDefaults(title: "1:1 with Priya", people: ["Priya"], category: .personal, isEvent: true).duration?.0, 30)
    }

    func testCategoryLevelFallback() {
        let mem = Memory(url: nil)
        for (i, t) in ["Office hours", "Section", "Lab", "Review session"].enumerated() { saveStated(mem, title: t, dur: 50, cat: .cs2680, daysAgo: 5 - i) }
        let g = mem.habitDefaults(title: "Recitation", people: [], category: .cs2680, isEvent: true)
        XCTAssertEqual(g.duration?.0, 50); XCTAssertEqual(g.duration?.1.basis, .category)
    }

    func testRecentBehaviorWins() {
        let mem = Memory(url: nil)
        for d in 1...3 { saveStated(mem, title: "Gym", dur: 45, daysAgo: 60 - d) }
        for d in 1...25 { saveStated(mem, title: "Gym", dur: 90, daysAgo: 30 - d) }
        XCTAssertEqual(mem.habitDefaults(title: "Gym", people: [], category: .personal, isEvent: true).duration?.0, 90)
    }

    func testDismissTwiceForgetsTheHabit() {
        let mem = Memory(url: nil)
        for d in 1...4 { saveStated(mem, title: "Gym", dur: 45, daysAgo: d) }
        let sg = HabitSuggestion(field: .duration, durationMin: 45, remindersMin: nil, basis: "topic", label: "gym", key: "gym", n: 4, of: 4, category: "Personal", isEvent: true, topic: ["gym"])
        mem.dismiss(sg)
        XCTAssertNotNil(mem.habitDefaults(title: "Gym", people: [], category: .personal, isEvent: true).duration)
        mem.dismiss(sg)
        XCTAssertNil(mem.habitDefaults(title: "Gym", people: [], category: .personal, isEvent: true).duration)
    }

    func testThreeAcceptsOfferARuleThatThenAppliesAutomatically() async throws {
        let mem = Memory(url: nil)
        for d in 1...4 { saveStated(mem, title: "Gym", dur: 45, daysAgo: d) }
        let sg = HabitSuggestion(field: .duration, durationMin: 45, remindersMin: nil, basis: "topic", label: "gym", key: "gym", n: 4, of: 4, category: "Personal", isEvent: true, topic: ["gym"])
        XCTAssertNil(mem.accept(sg)); XCTAssertNil(mem.accept(sg))
        let rule = try XCTUnwrap(mem.accept(sg))
        XCTAssertNil(mem.accept(sg), "asked once")
        mem.add(rule: rule)
        let llm = MockLLM(); llm.byInput["gym tomorrow 6pm"] = fields("Gym", kind: "timed", event: true, date: "tomorrow", time: "6pm")
        let p = parser(llm, mem)
        let it = p.makeItem(try await p.parse("gym tomorrow 6pm", now: now, timeZone: tz))
        XCTAssertEqual(it.durationMin, 45); XCTAssertEqual(it.durationSource, "rule"); XCTAssertNil(it.suggestions)
        // A topic rule does not leak into other items in the category.
        llm.byInput["dentist tomorrow 3pm"] = fields("Dentist", kind: "timed", event: true, date: "tomorrow", time: "3pm")
        let other = p.makeItem(try await p.parse("dentist tomorrow 3pm", now: now, timeZone: tz))
        XCTAssertEqual(other.durationMin, 60)
    }

    func testDeletedItemTeachesNothingAndToggleTurnsItOff() {
        let mem = Memory(url: nil)
        for d in 1...3 { saveStated(mem, title: "Gym", dur: 45, daysAgo: d) }
        let extra = Item(title: "Gym", category: .personal, kind: .timed, start: now, isEvent: true, durationMin: 20)
        var e = extra; e.durationSource = "stated"; mem.observe(e); mem.unobserve(e.id)
        XCTAssertEqual(mem.habitObservations.count, 3)
        mem.setHabitsEnabled(false)
        XCTAssertNil(mem.habitDefaults(title: "Gym", people: [], category: .personal, isEvent: true).duration)
    }

    func testAblationSwitchesSuggestionsOff() async throws {
        let mem = Memory(url: nil)
        for d in 1...4 { saveStated(mem, title: "Gym", dur: 45, daysAgo: d) }
        let llm = MockLLM(); llm.byInput["gym tomorrow 6pm"] = fields("Gym", kind: "timed", event: true, date: "tomorrow", time: "6pm")
        Ablation.off = ["habits"]; defer { Ablation.off = [] }
        let p = parser(llm, mem)
        let it = p.makeItem(try await p.parse("gym tomorrow 6pm", now: now, timeZone: tz))
        XCTAssertNil(it.suggestions)
    }

    func testOldMemoryFileStillLoads() throws {
        let json = #"{"corrections":[],"rules":[],"eodMinutes":1020}"#
        let s = try JSONDecoder().decode(MemoryState.self, from: Data(json.utf8))
        XCTAssertEqual(s.eodMinutes, 1020); XCTAssertNil(s.habits)
    }

    func testHabitRuleIsDroppedAfterTwoOverridesButUserRulesStay() {
        let mem = Memory(url: nil)
        mem.add(rule: Rule(text: "gym: 45 min", category: nil, isEvent: true, remindersMin: nil, durationMin: 45, topic: ["gym"], fromHabit: true))
        mem.add(rule: Rule(text: "Personal events last 45 min", category: .personal, isEvent: true, remindersMin: nil, durationMin: 45))
        var it = Item(title: "Gym", category: .personal, kind: .timed, start: now, isEvent: true, durationMin: 45)
        it.durationSource = "rule"
        mem.noteRuleOverride(old: it, field: .duration)
        XCTAssertEqual(mem.rules.count, 2)
        mem.noteRuleOverride(old: it, field: .duration)
        XCTAssertEqual(mem.rules.map(\.text), ["Personal events last 45 min"], "the habit rule is gone; the rule the user approved from an edit stays")
    }

    func timedItem(_ title: String, hour: Int, minute: Int = 0, daysAgo: Int, guessed: Bool = false) -> Item {
        let c = Calendar.current
        let start = c.date(bySettingHour: hour, minute: minute, second: 0, of: now.addingTimeInterval(Double(-daysAgo) * 86_400))!
        var it = Item(title: title, category: .personal, kind: .timed, start: start, isEvent: true, durationMin: 60, remindersMin: [60], createdAt: now.addingTimeInterval(Double(-daysAgo) * 86_400))
        if guessed { it.guessed = true }
        return it
    }

    func testUsualTimeIsOfferedWhenTheSentenceHasNoTime() async throws {
        let mem = Memory(url: nil)
        for d in 1...4 { mem.observe(timedItem("Gym", hour: 18, daysAgo: d)) }
        let llm = MockLLM(); llm.byInput["gym tomorrow"] = fields("Gym", kind: "timed", event: true, date: "tomorrow", time: nil)
        let p = parser(llm, mem)
        let it = p.makeItem(try await p.parse("gym tomorrow", now: now, timeZone: tz))
        XCTAssertEqual(it.kind, .dateOnly, "saved as all-day until the user taps")
        let sg = try XCTUnwrap(it.suggestions?.first { $0.field == .time })
        XCTAssertEqual(sg.timeMin, 18 * 60); XCTAssertTrue(sg.text.contains("Usually 6 PM for gym")); XCTAssertEqual(sg.action, "Set it to 6 PM")
    }

    func testGuessedTimesAndOtherTopicsDoNotMakeAUsualTime() async throws {
        let mem = Memory(url: nil)
        for d in 1...4 { mem.observe(timedItem("Gym", hour: 18, daysAgo: d, guessed: true)) }     // guessed items teach nothing
        for d in 1...4 { mem.observe(timedItem("Dentist", hour: 9, daysAgo: d + 4)) }            // another topic
        let llm = MockLLM(); llm.byInput["gym tomorrow"] = fields("Gym", kind: "timed", event: true, date: "tomorrow", time: nil)
        let p = parser(llm, mem)
        let it = p.makeItem(try await p.parse("gym tomorrow", now: now, timeZone: tz))
        XCTAssertNil(it.suggestions?.first { $0.field == .time })
    }

    func testTappingTheUsualTimeMakesItATimedEvent() async throws {
        let mem = Memory(url: nil)
        for d in 1...4 { mem.observe(timedItem("Gym", hour: 18, daysAgo: d)) }
        let llm = MockLLM(); llm.byInput["gym tomorrow"] = fields("Gym", kind: "timed", event: true, date: "tomorrow", time: nil)
        let p = parser(llm, mem)
        var it = p.makeItem(try await p.parse("gym tomorrow", now: now, timeZone: tz))
        let sg = try XCTUnwrap(it.suggestions?.first { $0.field == .time }); it.suggestions = nil
        let store = ItemStore(directory: nil); let saved = await store.add(it)
        await store.applySuggestion(saved.id, sg)
        let after = try XCTUnwrap(store.item(saved.id))
        XCTAssertEqual(after.kind, .timed); XCTAssertTrue(after.isEvent)
        let c = Calendar.current.dateComponents([.hour, .minute], from: try XCTUnwrap(after.start)); XCTAssertEqual(c.hour, 18); XCTAssertEqual(c.minute, 0)
    }
}
