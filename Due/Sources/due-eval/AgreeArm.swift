import Foundation
import DueCore

/// Self-consistency experiment: parse each row once at temperature 0 (what the app does) and K more times at a higher
/// temperature, and record the resolved (kind, day, time) of each. Disagreement between samples is a candidate signal for
/// "this item is uncertain, ask". Analysis happens offline in eval/tools/agree_analysis.py against the scored runs.
enum AgreeArm {
    static func sig(_ o: ParseOutcome) -> String {
        let f = DateFormatter(); f.timeZone = o.timeZone; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return "\(o.kind.rawValue)|\(o.day.map { f.string(from: $0) } ?? "-")|\(o.time.map { String(format: "%02d:%02d", $0.h, $0.minutes % 60) } ?? "-")|\(o.fields.category)"
    }

    @MainActor static func runAll(_ rows: [GoldRow], cfg: LLMConfig, now: Date, tz: TimeZone, k: Int, temperature: Double, concurrency: Int, dayFirst: Bool) async -> [[String: Any]] {
        let cold = LLMClient(config: cfg), hot = LLMClient(config: cfg); hot.temperature = temperature
        let p0 = Parser(llm: cold, config: cfg, memory: nil), p1 = Parser(llm: hot, config: cfg, memory: nil)
        p0.dayFirst = dayFirst; p1.dayFirst = dayFirst
        var out = [[String: Any]?](repeating: nil, count: rows.count)
        func one(_ i: Int) async -> [String: Any] {
            var rec: [String: Any] = ["input": rows[i].input]
            for _ in 0..<2 {
                do {
                    let ref = try await p0.parse(rows[i].input, now: now, timeZone: tz)
                    rec["ref"] = sig(ref)
                    var s: [String] = []
                    for _ in 0..<k { if let o = try? await p1.parse(rows[i].input, now: now, timeZone: tz) { s.append(sig(o)) } }
                    rec["samples"] = s; rec["error"] = nil
                    return rec
                } catch { rec["error"] = error.localizedDescription; try? await Task.sleep(for: .seconds(3)) }
            }
            return rec
        }
        await withTaskGroup(of: (Int, [String: Any]).self) { group in
            var next = 0
            func launch() { guard next < rows.count else { return }; let i = next; next += 1; group.addTask { @MainActor in (i, await one(i)) } }
            for _ in 0..<min(concurrency, rows.count) { launch() }
            while let (i, r) = await group.next() { out[i] = r; launch() }
        }
        return out.compactMap { $0 }
    }
}
