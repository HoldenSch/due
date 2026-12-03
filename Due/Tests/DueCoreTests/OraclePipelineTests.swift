import XCTest
@testable import DueCore

/// The same generated phrases, but through the whole Parser (mock model that copies the phrases correctly, then a variant that drops
/// or mangles them). Invariant: the app may ask a question, but when it accepts it must never save a wrong day or time.
@MainActor
final class OraclePipelineTests: XCTestCase {
    func testAcceptedEntriesNeverHaveTheWrongDayOrTime() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/oracle.json")
        let all = try JSONDecoder().decode([OracleTests.Case].self, from: Data(contentsOf: url))
        let cases = all.enumerated().filter { $0.offset % 7 == 0 }.map(\.element)      // about 2,200 cases, spread over every template
        var wrong: [String] = [], asked = 0, total = 0
        for c in cases {
            guard c.expect.day != nil, !c.expect.flag, c.expect.dayOneOf == nil else { continue }
            let tz = TimeZone(identifier: c.tz)!
            var cal = Calendar(identifier: .gregorian); cal.timeZone = tz
            let nf = DateFormatter(); nf.calendar = cal; nf.timeZone = tz; nf.locale = Locale(identifier: "en_US_POSIX"); nf.dateFormat = "yyyy-MM-dd'T'HH:mm"
            let df = DateFormatter(); df.calendar = cal; df.timeZone = tz; df.locale = Locale(identifier: "en_US_POSIX"); df.dateFormat = "yyyy-MM-dd"
            guard let now = nf.date(from: c.now) else { continue }
            let text = c.phrases.joined(separator: " ")
            for variant in 0..<2 {
                // variant 0: the model copies both phrases; variant 1: it copies only the first phrase (a common failure)
                let datePhrase = c.phrases[0], timePhrase: String? = variant == 0 ? c.phrases.dropFirst().first : nil
                let llm = MockLLM()
                llm.byInput[text] = fields("Item", kind: c.expect.time == nil ? "date_only" : "timed", event: true, date: datePhrase, time: timePhrase)
                let p = Parser(llm: llm, config: LLMConfig(apiKey: "x"), memory: nil)
                total += 1
                guard let o = try? await p.parse(text, now: now, timeZone: tz) else { continue }
                guard case .accept = o.decision else { asked += 1; continue }
                let day = o.day.map { df.string(from: $0) }
                var time: String? = nil
                if let t = o.time { time = String(format: "%02d:%02d", t.h, t.m) }
                if day != c.expect.day || (o.kind == .timed && c.expect.time != nil && time != c.expect.time) {
                    wrong.append("[\(c.t)] [\(c.tz) \(c.now)] \(c.phrases) variant \(variant): got \(day ?? "nil") \(time ?? "-"), expected \(c.expect.day ?? "nil") \(c.expect.time ?? "-")")
                }
            }
        }
        if !wrong.isEmpty { XCTFail("\(wrong.count) of \(total) accepted entries were wrong, e.g.\n" + wrong.prefix(12).joined(separator: "\n")) }
        print("PIPELINE total \(total) asked \(asked)")
        XCTAssertGreaterThan(total, 1500, "the test ran too few cases to mean anything")
        XCTAssertLessThan(Double(asked) / Double(max(total, 1)), 0.30, "too many questions on unambiguous phrases (\(asked) of \(total))")
    }
}
