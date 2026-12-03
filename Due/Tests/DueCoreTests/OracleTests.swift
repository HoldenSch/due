import XCTest
@testable import DueCore

/// Thousands of generated phrases whose answers were computed by Python's calendar (tools/gen_oracle.py), over many "now" values and
/// time zones. They check that the resolver is right on any day of the year, not only on the one fixed date the other tests use.
final class OracleTests: XCTestCase {
    struct Case: Decodable {
        struct Expect: Decodable { var day: String?; var time: String?; var end: String?; var flag: Bool; var dayOneOf: [String]? }
        var t: String; var tz: String; var now: String; var phrases: [String]; var expect: Expect
    }

    func testResolverAgreesWithPythonCalendar() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/oracle.json")
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: url))
        var failures: [String: [String]] = [:]
        for c in cases {
            let tz = TimeZone(identifier: c.tz)!
            var cal = Calendar(identifier: .gregorian); cal.timeZone = tz
            let nf = DateFormatter(); nf.calendar = cal; nf.timeZone = tz; nf.locale = Locale(identifier: "en_US_POSIX"); nf.dateFormat = "yyyy-MM-dd'T'HH:mm"
            let df = DateFormatter(); df.calendar = cal; df.timeZone = tz; df.locale = Locale(identifier: "en_US_POSIX"); df.dateFormat = "yyyy-MM-dd"
            guard let now = nf.date(from: c.now) else { continue }   // a wall-clock time that does not exist (DST gap)
            let r = DateResolver(now: now, timeZone: tz).resolve(c.phrases)
            let day = r.day.map { df.string(from: $0) }
            var time: String? = nil
            if let t = r.time { time = String(format: "%02d:%02d", t.h, t.m) }
            var bad: String? = nil
            if let one = c.expect.dayOneOf { if day == nil || !one.contains(day!) { bad = "day \(day ?? "nil") not in \(one)" } }
            else if day != c.expect.day { bad = "day \(day ?? "nil") expected \(c.expect.day ?? "nil")" }
            if bad == nil, let et = c.expect.time, time != et { bad = "time \(time ?? "nil") expected \(et)" }
            if bad == nil, let ee = c.expect.end { let e = r.end.map { String(format: "%02d:%02d", $0.h, $0.m) }; if e != ee { bad = "end \(e ?? "nil") expected \(ee)" } }
            if bad == nil, c.expect.flag != !r.flags.isEmpty { bad = "flags \(r.flags.count) expected flagged=\(c.expect.flag)" }
            if let b = bad { failures[c.t, default: []].append("[\(c.tz) \(c.now)] \(c.phrases) -> \(b)") }
        }
        if !failures.isEmpty {
            let summary = failures.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value.count) fail, e.g. \($0.value.prefix(3).joined(separator: " | "))" }.joined(separator: "\n")
            XCTFail("\(failures.values.map(\.count).reduce(0, +)) of \(cases.count) oracle cases failed\n\(summary)")
        }
    }
}
