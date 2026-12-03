import XCTest
@testable import DueCore

/// The resolver sees whatever a model or a user produces. It must never crash, hang, or return a day in the past.
final class FuzzTests: XCTestCase {
    let tz = TimeZone(identifier: "America/New_York")!
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = tz; return c }

    func testRandomTextNeverCrashesOrReturnsThePast() {
        var rng = SystemRandomNumberGenerator()
        let words = ["tomorrow", "tmrw", "next", "fri", "friday", "dec", "december", "12/25", "3pm", "noon", "at", "in", "2", "weeks", "o'clock", "half", "past", "quarter", "to",
                     "the", "21st", "morning", "tonight", "eod", "-", ":", "/", ".", "30", "0", "99", "2026", "☕️", "🎓", "é", "\n", "\t", "x", "of", "day", "after", "from", "today", "ish", "am", "pm", "10:00", "1030"]
        let start = Date()
        for i in 0..<4000 {
            let n = Int.random(in: 0...14, using: &rng)
            let text = (0..<n).map { _ in words.randomElement(using: &rng)! }.joined(separator: i % 7 == 0 ? "" : " ")
            let day = cal.date(from: DateComponents(year: 2025 + i % 4, month: 1 + i % 12, day: 1 + (i * 7) % 28, hour: 10, minute: 30))!
            let r = DateResolver(now: day, timeZone: tz, dayFirst: i % 2 == 0).resolve([text])
            if let d = r.day {
                let nowDay = cal.startOfDay(for: day)
                // A resolved day is never before today, except a stated past year, which must be rejected rather than resolved.
                XCTAssertGreaterThanOrEqual(d, nowDay, "'\(text)' resolved to a past day from \(day)")
            }
            if let t = r.time { XCTAssertTrue((0...23).contains(t.h) && (0...59).contains(t.m), "'\(text)' gave time \(t)") }
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 20, "resolver is too slow on random input")
    }

    func testPathologicalInputsAreFast() {
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 10, minute: 42))!
        let nasty = [String(repeating: "1 ", count: 3000), String(repeating: "a", count: 50_000), String(repeating: "dec 1 ", count: 2000),
                     String(repeating: "9:", count: 5000), String(repeating: "(", count: 5000) + "tomorrow", String(repeating: "next ", count: 4000) + "fri",
                     String(repeating: "in 5 ", count: 2000), String(repeating: "12/", count: 3000), String(repeating: "☕️", count: 10_000)]
        let start = Date()
        for s in nasty { _ = DateResolver(now: now, timeZone: tz).resolve([s]) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 10, "a long input stalled the resolver")
    }
}
