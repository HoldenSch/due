import Foundation
import DueCore

/// Terminal test tool: parse one or more lines through the same pipeline the app uses.
///   source ~/.cs2680_env && swift run due-parse "coffee w/ priya fri 3pm" "keep in mind: renew passport"
/// Options: --now 2026-11-29T10:42   --tz America/New_York   --model standard   --fallback expert
@main struct DueParse {
    @MainActor static func main() async {
        var args = Array(CommandLine.arguments.dropFirst())
        func opt(_ name: String) -> String? {
            guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
            let v = args[i + 1]; args.removeSubrange(i...(i + 1)); return v
        }
        let tzName = opt("--tz") ?? "America/New_York"
        let tz = TimeZone(identifier: tzName) ?? .current
        var now = Date()
        if let s = opt("--now") {
            let f = DateFormatter(); f.timeZone = tz; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm"
            guard let d = f.date(from: s) else { print("bad --now (use 2026-11-29T10:42)"); exit(2) }
            now = d
        }
        var cfg = LLMConfig(apiKey: ProcessInfo.processInfo.environment["CS2680_API_KEY"] ?? "")
        if let m = opt("--model") { cfg.primaryModel = m }
        if let m = opt("--fallback") { cfg.fallbackModel = m }
        guard !cfg.apiKey.isEmpty else { print("Set CS2680_API_KEY (source ~/.cs2680_env)"); exit(2) }
        let forceDayFirst = args.contains("--day-first"); args.removeAll { $0 == "--day-first" }
        if args.isEmpty { print("usage: due-parse [--now ...] [--tz ...] \"text\" ..."); exit(2) }

        let apple = makeAppleLLM()
        let parser = Parser(llm: RouterLLM(cloud: LLMClient(config: cfg), apple: apple), config: cfg, memory: nil)
        parser.offlineModel = apple == nil ? nil : "apple"
        parser.dayFirst = forceDayFirst || DateResolver.dayFirst(for: .current)
        let f = DateFormatter(); f.timeZone = tz; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "EEE yyyy-MM-dd HH:mm"
        for text in args {
            print("> \(text)")
            do {
                let o = try await parser.parse(text, now: now, timeZone: tz)
                let fl = o.fields
                print("  model:    kind=\(fl.kind) event=\(fl.event) date=\(fl.datePhrase ?? "-") time=\(fl.timePhrase ?? "-") cat=\(fl.category) ambiguous=\(fl.ambiguous)")
                switch o.decision {
                case .accept:
                    let it = parser.makeItem(o)
                    let when = it.start.map { f.string(from: $0) } ?? "no date"
                    print("  ACCEPT:   \(it.title) | \(it.category.rawValue) | \(it.kind.rawValue)\(it.isEvent ? " event" : "") | \(when) | dur=\(it.durationMin.map(String.init) ?? "-") | remind \(it.remindersMin.map { reminderLabel($0, kind: it.kind) })\(o.soft ? " | soft-uncertain" : "")")
                case .ask(let q):
                    print("  ASK:      \(q.prompt)  [\(q.candidates.map(\.label).joined(separator: " / "))]")
                }
                let t = o.telemetry
                print(String(format: "  telemetry: %.2fs  %@  prompt=%d cached=%d out=%d  $%.5f  calls=%d%@", t.latency, t.model, t.usage.promptTokens,
                             t.usage.cachedTokens, t.usage.completionTokens, t.costUSD, t.calls, t.escalated ? "  ESCALATED(\(t.escalationReason ?? ""))" : ""))
            } catch {
                print("  ERROR: \(error.localizedDescription)")
            }
        }
    }
}
