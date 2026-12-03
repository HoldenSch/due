import Foundation

// MARK: - CSV

public enum CSV {
    /// Minimal RFC 4180 parser: quoted fields, doubled quotes, commas and newlines inside quotes.
    public static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = "", inQ = false
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inQ {
                if c == "\"" { if i + 1 < chars.count, chars[i + 1] == "\"" { field.append("\""); i += 1 } else { inQ = false } }
                else { field.append(c) }
            } else if c == "\"" { inQ = true }
            else if c == "," { row.append(field); field = "" }
            else if c == "\n" || c == "\r" || c == "\r\n" {     // Swift treats CRLF as a single Character
                if c == "\r", i + 1 < chars.count, chars[i + 1] == "\n" { i += 1 }
                row.append(field); field = ""
                if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
                row = []
            } else { field.append(c) }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }
}

// MARK: - Gold labels

/// One labeled input, in the column format of dataset/SPEC.md.
public struct GoldRow: Sendable {
    public var input: String
    public var stratum: String
    public var kind: Kind
    public var categories: [Category]          // more than one when the label allows either
    public var date: String?                   // yyyy-MM-dd
    public var time: String?                   // HH:mm
    public var durationMin: Int?
    public var reminders: [Int]?               // nil means any default is fine
    public var shouldAsk: Bool
    public var askReason: String
    public var answer: String?
    /// Optional columns. nil means the set does not label them, so they are not scored.
    public var repeatRule: String? = nil   // none, daily, weekdays, weekly, biweekly, monthly (anything else is a rule the app cannot yet store)
    public var title: String? = nil
}

public func loadGold(_ text: String) -> [GoldRow] {
    let rows = CSV.parse(text)
    guard let head = rows.first else { return [] }
    let col = Dictionary(uniqueKeysWithValues: head.enumerated().map { ($1.trimmingCharacters(in: .whitespaces), $0) })
    func get(_ r: [String], _ k: String) -> String { col[k].flatMap { $0 < r.count ? r[$0].trimmingCharacters(in: .whitespaces) : nil } ?? "" }
    return rows.dropFirst().compactMap { r in
        let input = get(r, "input")
        guard !input.isEmpty, !input.hasPrefix("EXAMPLE") else { return nil }
        let cats = get(r, "category").split(separator: "/").map { Category.from(String($0)) }
        let rem = get(r, "reminders_min")
        return GoldRow(
            input: input, stratum: get(r, "stratum"), kind: Kind(rawValue: get(r, "kind")) ?? .ongoing,
            categories: cats.isEmpty ? [.personal] : cats,
            date: get(r, "date").isEmpty ? nil : get(r, "date"), time: get(r, "time").isEmpty ? nil : get(r, "time"),
            durationMin: Int(get(r, "duration_min")),
            reminders: (rem.isEmpty || rem == "default") ? nil : rem.split(separator: " ").compactMap { Int($0) },
            shouldAsk: get(r, "should_ask") == "1", askReason: get(r, "ask_reason"),
            answer: get(r, "answer_if_asked").isEmpty ? nil : get(r, "answer_if_asked"),
            repeatRule: col["repeat"] == nil ? nil : (get(r, "repeat").isEmpty ? "none" : get(r, "repeat").lowercased()),
            title: get(r, "title").isEmpty ? nil : get(r, "title"))
    }
}

// MARK: - Results

public extension RowResult {
    /// An empty, all-false result for a row; arms outside DueCore (the model-only ablation) fill it in.
    static func blank(for g: GoldRow, expected: String) -> RowResult {
        RowResult(input: g.input, stratum: g.stratum, shouldAsk: g.shouldAsk, asked: false, askType: nil, finalCorrect: false,
                  strictCorrect: false, silentError: false, unnecessaryAsk: false, kindOK: false, categoryOK: false, dateOK: false,
                  timeOK: false, durationOK: true, remindersOK: true, predicted: "", expected: expected, error: nil,
                  latency: 0, costUSD: 0, promptTokens: 0, cachedTokens: 0, completionTokens: 0, calls: 1, escalated: false)
    }
}

public struct RowResult: Codable, Sendable {
    public var input: String
    public var stratum: String
    public var shouldAsk: Bool
    public var asked: Bool
    public var askType: String?
    public var finalCorrect: Bool          // final entry matches the label (after answering any question)
    public var strictCorrect: Bool         // finalCorrect and, when a question was expected, it was asked
    public var silentError: Bool           // a question was expected, none asked, and the entry is wrong
    public var unnecessaryAsk: Bool        // no question expected, one asked
    public var kindOK: Bool, categoryOK: Bool, dateOK: Bool, timeOK: Bool, durationOK: Bool, remindersOK: Bool
    public var predicted: String
    public var expected: String
    public var modelFields: String = ""
    public var error: String?
    public var latency: Double
    public var costUSD: Double
    public var promptTokens: Int, cachedTokens: Int, completionTokens: Int
    public var calls: Int
    public var escalated: Bool
    public var retried: Bool = false
    /// nil when the set has no such label.
    public var repeatOK: Bool? = nil
    public var savedTitle: String? = nil
    public var titleOK: Bool? = nil
}

public struct Summary: Codable, Sendable {
    public var label: String
    public var n: Int
    public var finalAccuracy: Double
    public var finalCI95: [Double]
    public var strictAccuracy: Double
    public var askRecall: Double?          // asked | should ask
    public var askPrecision: Double?       // should ask | asked
    public var unnecessaryAskRate: Double  // asked | should not ask
    public var silentErrorRate: Double
    public var questionsPerItem: Double
    public var kindAccuracy: Double, categoryAccuracy: Double, dateAccuracy: Double, timeAccuracy: Double
    public var costPerItemUSD: Double
    public var totalCostUSD: Double
    public var latencyP50: Double, latencyP95: Double
    public var escalationRate: Double
    public var errors: Int
    public var byStratum: [String: [Double]]   // [correct, n]
    public var repeatAccuracy: Double? = nil   // over rows whose set labels `repeat`
    public var titleAccuracy: Double? = nil    // over rows whose set labels `title`
}

public func wilson(_ k: Int, _ n: Int, z: Double = 1.96) -> [Double] {
    guard n > 0 else { return [0, 0] }
    let p = Double(k) / Double(n), d = 1 + z * z / Double(n)
    let c = p + z * z / (2 * Double(n)), m = z * sqrt(p * (1 - p) / Double(n) + z * z / (4 * Double(n * n)))
    return [(c - m) / d, (c + m) / d]
}

private func pct(_ xs: [Double], _ q: Double) -> Double {
    guard !xs.isEmpty else { return 0 }
    let s = xs.sorted(); return s[min(s.count - 1, Int((Double(s.count - 1) * q).rounded()))]
}

public func summarize(_ rs: [RowResult], label: String) -> Summary {
    let n = max(rs.count, 1), nd = Double(n)
    func frac(_ f: (RowResult) -> Bool) -> Double { Double(rs.filter(f).count) / nd }
    let should = rs.filter { $0.shouldAsk }, asked = rs.filter { $0.asked }, shouldNot = rs.filter { !$0.shouldAsk }
    var strata: [String: [Double]] = [:]
    for r in rs { var v = strata[r.stratum] ?? [0, 0]; v[1] += 1; if r.finalCorrect { v[0] += 1 }; strata[r.stratum] = v }
    func labeled(_ k: KeyPath<RowResult, Bool?>) -> Double? {
        let l = rs.filter { $0[keyPath: k] != nil }; return l.isEmpty ? nil : Double(l.filter { $0[keyPath: k] == true }.count) / Double(l.count)
    }
    var summary = Summary(
        label: label, n: rs.count, finalAccuracy: frac { $0.finalCorrect }, finalCI95: wilson(rs.filter { $0.finalCorrect }.count, rs.count),
        strictAccuracy: frac { $0.strictCorrect },
        askRecall: should.isEmpty ? nil : Double(should.filter { $0.asked }.count) / Double(should.count),
        askPrecision: asked.isEmpty ? nil : Double(asked.filter { $0.shouldAsk }.count) / Double(asked.count),
        unnecessaryAskRate: shouldNot.isEmpty ? 0 : Double(shouldNot.filter { $0.asked }.count) / Double(shouldNot.count),
        silentErrorRate: frac { $0.silentError }, questionsPerItem: frac { $0.asked },
        kindAccuracy: frac { $0.kindOK }, categoryAccuracy: frac { $0.categoryOK }, dateAccuracy: frac { $0.dateOK }, timeAccuracy: frac { $0.timeOK },
        costPerItemUSD: rs.map(\.costUSD).reduce(0, +) / nd, totalCostUSD: rs.map(\.costUSD).reduce(0, +),
        latencyP50: pct(rs.map(\.latency), 0.5), latencyP95: pct(rs.map(\.latency), 0.95),
        escalationRate: frac { $0.escalated }, errors: rs.filter { $0.error != nil }.count, byStratum: strata)
    summary.repeatAccuracy = labeled(\.repeatOK); summary.titleAccuracy = labeled(\.titleOK)
    return summary
}

// MARK: - Running

@MainActor
public enum Evaluator {
    public static func describe(_ g: GoldRow) -> String {
        "\(g.kind.rawValue) \(g.categories.map(\.rawValue).joined(separator: "/")) \(g.date ?? "-") \(g.time ?? "-")" + (g.durationMin.map { " \($0)m" } ?? "") + (g.reminders.map { " rem\($0)" } ?? "")
    }

    static func describe(_ it: Item, tz: TimeZone) -> String {
        let df = DateFormatter(); df.timeZone = tz; df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"; let d = it.start.map { df.string(from: $0) } ?? "-"
        df.dateFormat = "HH:mm"; let t = (it.kind == .timed ? it.start.map { df.string(from: $0) } : nil) ?? "-"
        return "\(it.kind.rawValue) \(it.category.rawValue) \(d) \(t)" + (it.isEvent ? " \(it.durationMin ?? 0)m" : "") + " rem\(it.remindersMin)"
    }

    public static func run(_ g: GoldRow, parser: Parser, now: Date, tz: TimeZone, checkCategory: Bool = true, scheduleOnly: Bool = false) async -> RowResult {
        var r = RowResult(input: g.input, stratum: g.stratum, shouldAsk: g.shouldAsk, asked: false, askType: nil, finalCorrect: false,
                          strictCorrect: false, silentError: false, unnecessaryAsk: false, kindOK: false, categoryOK: false, dateOK: false,
                          timeOK: false, durationOK: true, remindersOK: true, predicted: "", expected: describe(g), error: nil,
                          latency: 0, costUSD: 0, promptTokens: 0, cachedTokens: 0, completionTokens: 0, calls: 0, escalated: false)
        do {
            var o = try await parser.parse(g.input, now: now, timeZone: tz)
            let mf = o.fields
            r.modelFields = "kind=\(mf.kind) event=\(mf.event) date=\(mf.datePhrase ?? "-") time=\(mf.timePhrase ?? "-") cat=\(mf.category) amb=\(mf.ambiguous)"
            let t = o.telemetry
            r.latency = t.latency; r.costUSD = t.costUSD; r.promptTokens = t.usage.promptTokens; r.cachedTokens = t.usage.cachedTokens
            r.completionTokens = t.usage.completionTokens; r.calls = t.calls; r.escalated = t.escalated
            var rounds = 0
            while case .ask(let q) = o.decision, rounds < 3 {
                r.asked = true; if r.askType == nil { r.askType = q.ask.rawValue }
                rounds += 1
                guard let a = g.answer else { break }
                let next = parser.answer(o, text: a)
                if next.day == o.day && next.time == o.time && next.flags == o.flags { break }   // the scripted answer changed nothing
                o = next
            }
            if case .ask = o.decision { r.predicted = "(unanswered question)"; return finish(&r, g) }
            let it = parser.makeItem(o)
            r.predicted = describe(it, tz: tz)
            let df = DateFormatter(); df.timeZone = tz; df.locale = Locale(identifier: "en_US_POSIX")
            df.dateFormat = "yyyy-MM-dd"; let d = it.start.map { df.string(from: $0) }
            df.dateFormat = "HH:mm"; let tm = it.kind == .timed ? it.start.map { df.string(from: $0) } : nil
            r.kindOK = it.kind == g.kind
            if let gr = g.repeatRule { r.repeatOK = repeatsMatch(it, gold: gr, tz: tz) }
            if let gt = g.title { r.titleOK = titlesMatch(it.title, gt); r.savedTitle = it.title }
            r.categoryOK = !checkCategory || g.categories.contains(it.category)
            r.dateOK = d == g.date
            r.timeOK = tm == g.time
            if let gd = g.durationMin, !scheduleOnly { r.durationOK = it.durationMin == gd }
            if let gr = g.reminders, !scheduleOnly {
                // A date-only item has no clock time, so "3 days before" may be measured from midnight or from 9 AM that day; both are right.
                var allowed = Set(gr)
                if it.kind == .dateOnly { for x in gr where x % 1440 == 0 { allowed.insert(x - 540) } }
                r.remindersOK = !it.remindersMin.isEmpty && Set(it.remindersMin).isSubset(of: allowed)
            }
        } catch {
            r.error = error.localizedDescription; r.predicted = "ERROR"
        }
        return finish(&r, g)
    }

    private static func finish(_ r: inout RowResult, _ g: GoldRow) -> RowResult {
        r.finalCorrect = r.error == nil && r.kindOK && r.categoryOK && r.dateOK && r.timeOK && r.durationOK && r.remindersOK && r.repeatOK != false && r.titleOK != false
        r.strictCorrect = r.finalCorrect && (!g.shouldAsk || r.asked)
        r.silentError = g.shouldAsk && !r.asked && !r.finalCorrect
        r.unnecessaryAsk = !g.shouldAsk && r.asked
        return r
    }

    /// Runs all rows with bounded concurrency. Stops early if spend passes `maxCost`.
    public static func runAll(_ rows: [GoldRow], parser: Parser, now: Date, tz: TimeZone, concurrency: Int = 4, maxCost: Double = 1.0, checkCategory: Bool = true, scheduleOnly: Bool = false, nowStepMinutes: Double = 0,
                              progress: ((Int, Int) -> Void)? = nil) async -> [RowResult] {
        var out = [RowResult?](repeating: nil, count: rows.count)
        var spent = 0.0, done = 0, next = 0
        await withTaskGroup(of: (Int, RowResult).self) { group in
            func launch() {
                guard next < rows.count, spent < maxCost else { return }
                let i = next; next += 1
                // nowStepMinutes: row i is "typed" i steps later, as in real use where every entry arrives at a different minute (matters for prompt-prefix caching).
                let rowNow = now.addingTimeInterval(Double(i) * nowStepMinutes * 60)
                group.addTask { @MainActor in (i, await run(rows[i], parser: parser, now: rowNow, tz: tz, checkCategory: checkCategory, scheduleOnly: scheduleOnly)) }
            }
            for _ in 0..<min(concurrency, rows.count) { launch() }
            while let (i, res) = await group.next() {
                out[i] = res; spent += res.costUSD; done += 1; progress?(done, rows.count); launch()
            }
        }
        // Provider outages must not look like model errors: retry rows that failed with a request error, one at a time.
        for i in out.indices where out[i]?.error != nil {
            try? await Task.sleep(for: .seconds(3))
            let again = await run(rows[i], parser: parser, now: now, tz: tz, checkCategory: checkCategory, scheduleOnly: scheduleOnly)
            if again.error == nil { out[i] = again; out[i]?.retried = true }
        }
        return out.compactMap { $0 }
    }
}


/// Titles are free text, so exact match would punish harmless wording. Two titles match when, ignoring case, punctuation and
/// filler words (the, a, to, my, with, for, of), at least 60% of the longer one's words appear in the other.
public func titlesMatch(_ a: String, _ b: String) -> Bool {
    let stop: Set<String> = ["the", "a", "an", "to", "my", "our", "your", "his", "her", "their", "with", "for", "of", "and", "w"]
    func toks(_ s: String) -> Set<String> {
        Set(s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { !stop.contains($0) })
    }
    let x = toks(a), y = toks(b)
    guard !x.isEmpty, !y.isEmpty else { return x == y }
    return Double(x.intersection(y).count) / Double(max(x.count, y.count)) >= 0.6
}


/// Gold repeat labels are plain words: none, daily, weekdays, weekly, biweekly, monthly, yearly, or a detailed rule such as
/// tue-thu, mon-wed-fri, every-3-weeks, weekly-until-2026-12-15, monthly-first-monday. Match the saved item against the label.
func repeatsMatch(_ it: Item, gold: String, tz: TimeZone) -> Bool {
    if let f = it.frequency {            // "2× a week" matches twice-weekly, "3× a day" matches three-times-daily
        let n = Int(f.prefix(1)) ?? 0, unit = f.contains("day") ? "daily" : f.contains("week") ? "weekly" : "monthly"
        let word = [2: "twice", 3: "three-times", 4: "four-times"][n] ?? "\(n)x"
        return gold == "\(word)-\(unit)" || (n == 3 && gold == "mon-wed-fri" && unit == "weekly")
    }
    if let md = it.repeatMonthDays, it.repeats == .monthly {
        if md.count == 2 && gold == "twice-monthly" { return true }
        if md == [-1] && gold == "monthly-last-day" { return true }
        if md.count == 1 && gold == "monthly" { return true }
    }
    guard let r = it.repeats else { return gold == "none" }
    let names = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
    var parts: [String] = []
    if r == .monthly, let n = it.repeatNth, let w = it.repeatDays?.first {
        let ord = [1: "first", 2: "second", 3: "third", 4: "fourth", -1: "last"][n] ?? "\(n)"
        let full = ["sun": "sunday", "mon": "monday", "tue": "tuesday", "wed": "wednesday", "thu": "thursday", "fri": "friday", "sat": "saturday"][names[w - 1]] ?? names[w - 1]
        parts = ["monthly-\(ord)-\(full)"]
    } else if let set = it.repeatDays, set.count > 1 {
        parts = [set.map { names[$0 - 1] }.joined(separator: "-")]
    } else if r == .monthly, it.repeatInterval == 3 {
        parts = ["quarterly"]
    } else if let n = it.repeatInterval, n > 1 {
        parts = ["every-\(n)-\(r == .daily ? "days" : r == .weekly ? "weeks" : "months")"]
    } else { parts = [r.rawValue] }
    if let u = it.repeatUntil {
        let f = DateFormatter(); f.timeZone = tz; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        parts = [parts[0] + "-until-" + f.string(from: u)]
    }
    let got = parts[0]
    return got == gold
}
