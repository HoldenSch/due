import XCTest
@testable import DueCore

@MainActor
final class MoreGapTests: XCTestCase {
    let tz = TimeZone(identifier: "America/New_York")!
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = tz; return c }
    var now: Date { cal.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 10, minute: 42))! }
    func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: mi))! }
    let cats = ["CS2680", "Recruiting", "Personal"]

    func items() -> [Item] {
        var gym = Item(title: "Gym", category: .personal, kind: .timed, start: day(2026, 12, 1, 18), isEvent: true, durationMin: 60, remindersMin: [60], repeats: .weekly)
        gym.repeatDays = nil
        return [Item(title: "Dentist", category: .personal, kind: .timed, start: day(2026, 12, 2, 15), isEvent: true, durationMin: 60, remindersMin: [60]),
                Item(title: "Interview with Acme", category: .recruiting, kind: .timed, start: day(2026, 12, 3, 14), isEvent: true, durationMin: 60),
                Item(title: "CS2680 pset 6", category: .personal, kind: .dateOnly, start: day(2026, 12, 4)),
                gym]
    }
    func cmd(_ s: String) -> ItemCommand? { parseCommand(s, items: items(), now: now, timeZone: tz, categories: cats) }

    func testLengthReminderRenameCategory() {
        guard case .setDuration(let t, let m)? = cmd("make dentist 30 min") else { return XCTFail("length") }
        XCTAssertEqual(t.title, "Dentist"); XCTAssertEqual(m, 30)
        guard case .setDuration(_, let m2)? = cmd("set the interview to an hour and a half") else { return XCTFail("length words") }
        XCTAssertEqual(m2, 90)
        guard case .setDuration(_, let m3)? = cmd("dentist is 45 minutes") else { return XCTFail("is") }
        XCTAssertEqual(m3, 45)
        guard case .addReminder(let r, let rm)? = cmd("remind me 2 hours before the interview") else { return XCTFail("remind") }
        XCTAssertEqual(r.title, "Interview with Acme"); XCTAssertEqual(rm, 120)
        guard case .addReminder(_, let rm2)? = cmd("remind me about the dentist 1 day before") else { return XCTFail("remind 2") }
        XCTAssertEqual(rm2, 1440)
        guard case .addReminder(_, let rm3)? = cmd("remind me 2 days before pset 6") else { return XCTFail("date-only reminder") }
        XCTAssertEqual(rm3, 2340)                                                          // 2 days before, at 9 AM
        guard case .clearReminders(let c)? = cmd("no reminders for gym") else { return XCTFail("clear") }
        XCTAssertEqual(c.title, "Gym")
        guard case .rename(_, let name)? = cmd("rename dentist to Dr. Kim cleaning") else { return XCTFail("rename") }
        XCTAssertEqual(name, "Dr. Kim cleaning")
        guard case .setCategory(let cc, let cat)? = cmd("move gym to recruiting") else { return XCTFail("category") }
        XCTAssertEqual(cc.title, "Gym"); XCTAssertEqual(cat, "Recruiting")
        if case .reschedule? = cmd("move dentist to thursday 11am") {} else { XCTFail("a move to a day is still a reschedule") }
    }

    func testSkipOneOccurrence() {
        guard case .skip(let t, let d)? = cmd("skip gym this week") else { return XCTFail("skip this week") }
        XCTAssertEqual(t.title, "Gym"); XCTAssertEqual(cal.startOfDay(for: d), day(2026, 12, 1))
        guard case .skip(_, let d2)? = cmd("skip gym") else { return XCTFail("skip the next one") }
        XCTAssertEqual(cal.startOfDay(for: d2), day(2026, 12, 1))
        guard case .skip(_, let d3)? = cmd("skip gym next week") else { return XCTFail("skip next week") }
        XCTAssertEqual(cal.startOfDay(for: d3), day(2026, 12, 8))
        guard case .skip(_, let d4)? = cmd("cancel gym tuesday") else { return XCTFail("cancel one day") }
        XCTAssertEqual(cal.startOfDay(for: d4), day(2026, 12, 1))
        XCTAssertNil(cmd("skip gym thursday"))                                              // it does not repeat on thursdays
        if case .skip? = cmd("skip the dentist") { XCTFail("dentist does not repeat") }
        var g = items()[3]; g.skipped = [day(2026, 12, 1)]
        XCTAssertFalse(g.occurs(on: day(2026, 12, 1), calendar: cal)); XCTAssertTrue(g.occurs(on: day(2026, 12, 8), calendar: cal))
        XCTAssertEqual(cal.startOfDay(for: g.nextOccurrence(onOrAfter: now, calendar: cal)!), day(2026, 12, 8))
    }

    func testAmbiguousCarriesTheSentence() {
        let its = [Item(title: "Pset 5", category: .personal, kind: .dateOnly, start: day(2026, 12, 4)), Item(title: "Pset 6", category: .personal, kind: .dateOnly, start: day(2026, 12, 5))]
        guard case .ambiguous(_, let c, let original)? = parseCommand("mark pset done", items: its, now: now, timeZone: tz, categories: cats) else { return XCTFail("ambiguous") }
        XCTAssertEqual(c.count, 2); XCTAssertEqual(original, "mark pset done")
        // choosing one: match the same sentence against only that item
        guard case .done(let d)? = parseCommand(original, items: [c[1]], now: now, timeZone: tz, categories: cats) else { return XCTFail("rerun") }
        XCTAssertEqual(d.title, c[1].title)
    }

    func testDuplicates() {
        let a = Item(title: "Coffee w/ Priya", category: .personal, kind: .timed, start: day(2026, 12, 4, 10), isEvent: true)
        let same = Item(title: "Coffee with Priya", category: .personal, kind: .timed, start: day(2026, 12, 4, 10), isEvent: true)
        XCTAssertEqual(findDuplicate(of: same, in: [a], calendar: cal)?.id, a.id)
        let later = Item(title: "Coffee w/ Priya", category: .personal, kind: .timed, start: day(2026, 12, 4, 15), isEvent: true)
        XCTAssertNil(findDuplicate(of: later, in: [a], calendar: cal))                      // same words, different time
        let other = Item(title: "Coffee w/ Sam", category: .personal, kind: .timed, start: day(2026, 12, 4, 10), isEvent: true)
        XCTAssertNil(findDuplicate(of: other, in: [a], calendar: cal))
        var done = a; done.done = true
        XCTAssertNil(findDuplicate(of: same, in: [done], calendar: cal))                    // a finished item is not a duplicate
        let n1 = Item(title: "Renew passport", category: .personal, kind: .ongoing), n2 = Item(title: "renew passport", category: .personal, kind: .ongoing)
        XCTAssertNotNil(findDuplicate(of: n2, in: [n1], calendar: cal))
    }

    func testBusyTimeOnOtherCalendars() {
        let ev = Item(title: "Coffee", category: .personal, kind: .timed, start: day(2026, 12, 2, 10, 30), isEvent: true, durationMin: 30)
        XCTAssertEqual(busyOverlaps(for: ev, busy: [(day(2026, 12, 2, 10), day(2026, 12, 2, 11))]).count, 1)
        XCTAssertTrue(busyOverlaps(for: ev, busy: [(day(2026, 12, 2, 11), day(2026, 12, 2, 12))]).isEmpty)
        // a work block avoids busy time on another calendar: 9 to 11 is taken, so a 60 minute block starts at 11
        let slot = WorkScheduler.findSlot(minutes: 60, before: day(2026, 12, 2, 17), items: [], now: day(2026, 12, 2, 8), busy: [(day(2026, 12, 2, 9), day(2026, 12, 2, 11))], calendar: cal)
        XCTAssertEqual(slot, day(2026, 12, 2, 11))
    }

    func testCompletingRecordsWhenAndClearingRemovesOnlyCompleted() async {
        let store = ItemStore(directory: nil)
        let a = await store.add(Item(title: "A", category: .personal, kind: .dateOnly, start: day(2026, 12, 4)))
        let b = await store.add(Item(title: "B", category: .personal, kind: .dateOnly, start: day(2026, 12, 5)))
        await store.toggleDone(a.id)
        XCTAssertNotNil(store.item(a.id)?.completedAt); XCTAssertEqual(store.item(a.id)?.done, true)
        await store.toggleDone(a.id); XCTAssertNil(store.item(a.id)?.completedAt)       // un-completing clears it
        await store.toggleDone(a.id)
        await store.removeCompleted()
        XCTAssertNil(store.item(a.id)); XCTAssertNotNil(store.item(b.id))
    }
}
