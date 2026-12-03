import Foundation
import DueCore

/// `due-eval --prefetch-sim 0.5,1.5,3 --n 30`: what parsing while typing buys, measured against the live API with SIMULATED typing. For each sentence the
/// "person" stops typing, waits `pause` seconds, then presses Enter; we time what they wait after Enter, with and without the speculative parse, and count calls.
/// Scenario "steady" types the whole sentence and pauses once; scenario "dither" pauses once in the middle of the sentence first (a wasted speculative call).
/// The pause lengths are assumptions, not measurements of a person; real pauses come from the app's timing log.
enum PrefetchSim {
    @MainActor static func run(rows: [GoldRow], cfg: LLMConfig, tz: TimeZone, now: Date, pauses: [Double], n: Int, label: String, out: String) async {
        let parser = Parser(llm: LLMClient(config: cfg), config: cfg, memory: nil)
        _ = try? await parser.parse("warm up", now: now, timeZone: tz)
        let sample = Array(rows.filter { ParsePrefetcher.eligible($0.input) }.prefix(n))
        func med(_ a: [Double]) -> Double { a.isEmpty ? 0 : a.sorted()[a.count / 2] }
        func p95(_ a: [Double]) -> Double { a.isEmpty ? 0 : a.sorted()[Int(0.95 * Double(a.count - 1))] }
        var lines = ["scenario,pause_s,n,wait_median_s,wait_p95_s,hit_rate,calls_per_entry,cost_per_entry_usd"]
        // baseline: no speculation
        var base: [Double] = [], baseCost = 0.0
        for g in sample {
            let t = Date(); if let o = try? await parser.parse(g.input, now: now, timeZone: tz) { baseCost += o.telemetry.costUSD }
            base.append(Date().timeIntervalSince(t))
        }
        lines.append(String(format: "none,0,%d,%.3f,%.3f,0,1.00,%.6f", sample.count, med(base), p95(base), baseCost / Double(sample.count)))
        for scenario in ["steady", "dither"] {
            for pause in pauses {
                var waits: [Double] = [], hits = 0, calls = 0, cost = 0.0
                for g in sample {
                    let pf = ParsePrefetcher()
                    var spent = 0.0
                    let call: @MainActor (String) async -> ParseOutcome? = { text in let o = try? await parser.parse(text, now: now, timeZone: tz); spent += o?.telemetry.costUSD ?? 0; return o }
                    if scenario == "dither" {
                        let cut = g.input.index(g.input.startIndex, offsetBy: max(10, g.input.count * 6 / 10))
                        pf.textChanged(String(g.input[..<cut]), parse: call)
                        try? await Task.sleep(for: .seconds(1.0))          // pauses mid-sentence, then carries on typing
                    }
                    pf.textChanged(g.input, parse: call)
                    try? await Task.sleep(for: .seconds(pause))
                    let enter = Date()
                    var o = await pf.take(g.input); let hit = o != nil
                    if o == nil { o = await call(g.input) }
                    waits.append(Date().timeIntervalSince(enter)); hits += hit ? 1 : 0
                    calls += pf.started + (hit ? 0 : 1); cost += spent
                }
                lines.append(String(format: "%@,%.1f,%d,%.3f,%.3f,%.2f,%.2f,%.6f", scenario, pause, sample.count, med(waits), p95(waits), Double(hits) / Double(sample.count), Double(calls) / Double(sample.count), cost / Double(sample.count)))
            }
        }
        let dir = out + "/" + label; try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? lines.joined(separator: "\n").appending("\n").write(toFile: dir + "/prefetch_sim.csv", atomically: true, encoding: .utf8)
        print(lines.joined(separator: "\n")); print("wrote \(dir)/prefetch_sim.csv")
    }
}
