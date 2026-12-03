import Foundation
import DueCore

/// Ablation arm: the model does everything, including resolving dates and times to ISO values. No resolver, no ask rules,
/// no guards, no fallback. This is what a plain "prompt an LLM" version of the app would do. Compare with `--policy never`.
enum DirectArm {
    static let schema: [String: Any] = [
        "type": "object",
        "properties": [
            "title": ["type": "string"],
            "category": ["type": "string", "enum": ["CS2680", "Recruiting", "Personal"]],
            "kind": ["type": "string", "enum": ["timed", "date_only", "ongoing"]],
            "event": ["type": "boolean"],
            "date": ["type": ["string", "null"]],
            "time": ["type": ["string", "null"]],
            "duration_min": ["type": ["integer", "null"]],
            "reminders_min": ["type": "array", "items": ["type": "integer"]],
        ],
        "required": ["title", "category", "kind", "event", "date", "time", "duration_min", "reminders_min"],
        "additionalProperties": false,
    ]

    static let system = """
    You turn one line a student typed into a calendar entry. Reply with JSON only.
    - category: CS2680 (the course: assignments, lectures, office hours, project work), Recruiting (jobs and internships: applications, resumes, interviews and interview prep, career fairs, networking, recommendation letters), Personal (everything else).
    - kind: "timed" if a clock time is stated or clearly implied, "date_only" if there is a date but no time, "ongoing" if there is no date and it is a note to keep in view.
    - event: true for something the user attends (meeting, class, interview, dinner), false for a deadline or task.
    - date: the calendar date as YYYY-MM-DD, resolved from the "Now:" line. null if ongoing.
    - time: 24-hour HH:MM, null if none. duration_min: stated length in minutes, else null. reminders_min: minutes before, only if the user asked for reminders, else [].
    """

    struct Out: Decodable {
        var title: String, category: String, kind: String, event: Bool
        var date: String?, time: String?, duration_min: Int?, reminders_min: [Int]
    }

    @MainActor static func run(_ g: GoldRow, client: LLMClient, model: String, now: Date, tz: TimeZone) async -> RowResult {
        var r = RowResult.blank(for: g, expected: Evaluator.describe(g))
        let f = DateFormatter(); f.timeZone = tz; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "EEEE, yyyy-MM-dd HH:mm"
        let user = "Now: \(f.string(from: now)) (\(tz.identifier))\nInput: \(g.input)"
        do {
            let res = try await client.complete(model: model, system: system, user: user, schema: schema)
            r.latency = res.latency; r.promptTokens = res.usage.promptTokens; r.cachedTokens = res.usage.cachedTokens
            r.completionTokens = res.usage.completionTokens; r.costUSD = costUSD(model: res.model, usage: res.usage)
            guard let d = res.content.data(using: .utf8), let o = try? JSONDecoder().decode(Out.self, from: d) else {
                r.error = "invalid JSON"; r.predicted = "ERROR"; return finish(&r, g)
            }
            let kind = Kind(rawValue: o.kind) ?? .ongoing
            let date = kind == .ongoing ? nil : o.date
            let time = kind == .timed ? o.time : nil
            let cat = DueCore.Category.from(o.category)
            let isEvent = kind == .timed && (o.event || (o.duration_min ?? 0) > 0)
            let rem: [Int] = !o.reminders_min.isEmpty ? o.reminders_min : (kind == .timed ? (isEvent ? [60] : [1440, 60]) : (kind == .dateOnly ? [900, -540] : []))
            r.modelFields = "kind=\(o.kind) event=\(o.event) date=\(o.date ?? "-") time=\(o.time ?? "-") cat=\(o.category)"
            r.predicted = "\(kind.rawValue) \(cat.rawValue) \(date ?? "-") \(time ?? "-")" + (isEvent ? " \(o.duration_min ?? 60)m" : "") + " rem\(rem)"
            r.kindOK = kind == g.kind
            r.categoryOK = g.categories.contains(cat)
            r.dateOK = date == g.date
            r.timeOK = time == g.time
            if let gd = g.durationMin { r.durationOK = isEvent && (o.duration_min ?? 60) == gd }
            if let gr = g.reminders { r.remindersOK = !rem.isEmpty && Set(rem).isSubset(of: Set(gr)) }
        } catch {
            r.error = error.localizedDescription; r.predicted = "ERROR"
        }
        return finish(&r, g)
    }

    static func finish(_ r: inout RowResult, _ g: GoldRow) -> RowResult {
        r.finalCorrect = r.error == nil && r.kindOK && r.categoryOK && r.dateOK && r.timeOK && r.durationOK && r.remindersOK
        r.strictCorrect = r.finalCorrect && !g.shouldAsk
        r.silentError = g.shouldAsk && !r.finalCorrect
        return r
    }

    @MainActor static func runAll(_ rows: [GoldRow], cfg: LLMConfig, now: Date, tz: TimeZone, concurrency: Int) async -> [RowResult] {
        let client = LLMClient(config: cfg)
        var out = [RowResult?](repeating: nil, count: rows.count)
        await withTaskGroup(of: (Int, RowResult).self) { group in
            var next = 0
            func launch() { guard next < rows.count else { return }; let i = next; next += 1
                group.addTask { (i, await run(rows[i], client: client, model: cfg.primaryModel, now: now, tz: tz)) } }
            for _ in 0..<min(concurrency, rows.count) { launch() }
            while let (i, res) = await group.next() { out[i] = res; launch() }
        }
        // Provider outages must not look like model errors: retry failed rows one at a time.
        for _ in 0..<2 {
            for i in out.indices where out[i]?.error != nil {
                try? await Task.sleep(for: .seconds(3))
                let again = await run(rows[i], client: client, model: cfg.primaryModel, now: now, tz: tz)
                if again.error == nil { out[i] = again }
            }
        }
        return out.compactMap { $0 }
    }
}
