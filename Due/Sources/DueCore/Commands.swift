import Foundation

/// Something typed that changes an item you already have: "move dentist to friday 11am", "push gym back a day", "mark pset done", "cancel the interview".
public enum ItemCommand: Equatable, Sendable {
    case reschedule(target: Item, newStart: Date, newKind: Kind, label: String)
    case done(Item)
    case cancel(Item)
    case setDuration(Item, minutes: Int)
    case addReminder(Item, minutes: Int)
    case clearReminders(Item)
    case rename(Item, to: String)
    case setCategory(Item, to: String)
    /// Skip one occurrence of a repeating item.
    case skip(Item, day: Date)
    /// Several items match equally well. `original` is the sentence, so a chosen item can be matched again.
    case ambiguous(verb: String, candidates: [Item], original: String)
}

private let commandStop: Set<String> = ["the", "my", "a", "an", "to", "with", "w", "for", "of", "and", "up", "that", "this", "it", "again", "meeting", "appointment", "appt"]

private func commandTokens(_ s: String) -> Set<String> {
    Set(s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { !commandStop.contains($0) && $0.count > 1 })
}

/// The open item whose title best matches the words after the verb, or several when two match equally well, or nil when nothing matches.
func matchTargets(_ words: String, in items: [Item], needsDate: Bool) -> (best: Item?, tied: [Item]) {
    let want = commandTokens(words)
    guard !want.isEmpty else { return (nil, []) }
    var scored: [(Item, Double)] = []
    for it in items where !(needsDate && it.start == nil) {
        let have = commandTokens(it.title)
        guard !have.isEmpty else { continue }
        let inter = Double(want.intersection(have).count)
        guard inter > 0 else { continue }
        let score = inter / Double(want.count) * 0.7 + inter / Double(have.count) * 0.3
        if inter / Double(want.count) >= 0.67 { scored.append((it, score)) }
    }
    scored.sort { $0.1 > $1.1 }
    guard let top = scored.first else { return (nil, []) }
    let tied = scored.filter { abs($0.1 - top.1) < 0.02 }.map(\.0)
    return tied.count > 1 ? (nil, tied) : (top.0, [])
}

/// Reads a short single-line sentence as a command on an existing item. Anything long, multi-line, or without a matching item is not a command
/// and goes through the normal parser, so pasted text can never delete or move your items.
public func parseCommand(_ text: String, items: [Item], now: Date = Date(), timeZone: TimeZone = .current, dayFirst: Bool = false, categories: [String] = CategoryRegistry.shared.names) -> ItemCommand? {
    let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard raw.count <= 90, !raw.contains("\n"), !items.isEmpty else { return nil }
    let low = raw.lowercased().replacingOccurrences(of: #"[.!?]+$"#, with: "", options: .regularExpression)
    func rx(_ pattern: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern), let m = re.firstMatch(in: low, range: NSRange(low.startIndex..., in: low)) else { return nil }
        return (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: low).map { String(low[$0]) } ?? "" }
    }
    let open = items.filter { !$0.done }

    var cal = Calendar(identifier: .gregorian); cal.timeZone = timeZone
    func unitMinutes(_ n: Double, _ unit: String) -> Int {
        let u = unit.lowercased()
        return Int((u.hasPrefix("min") ? n : u.hasPrefix("h") ? n * 60 : u.hasPrefix("d") ? n * 1440 : u.hasPrefix("w") ? n * 10080 : n).rounded())
    }
    func lengthMinutes(_ w: String) -> Int? {
        if w.range(of: #"^(?:an?\s+)?hour\s+and\s+a\s+half$|^1\.5\s*(?:h|hr|hrs|hours?)$"#, options: .regularExpression) != nil { return 90 }
        if w.range(of: #"^half\s+an?\s+hour$|^half\s+hour$"#, options: .regularExpression) != nil { return 30 }
        if w.range(of: #"^an?\s+hour$"#, options: .regularExpression) != nil { return 60 }
        if let g = { () -> [String]? in guard let re = try? NSRegularExpression(pattern: #"^(\d+(?:\.\d+)?)\s*(min|mins|minutes?|hr|hrs|hours?|h|m)$"#), let m = re.firstMatch(in: w, range: NSRange(w.startIndex..., in: w)) else { return nil }
            return (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: w).map { String(w[$0]) } ?? "" } }(), let n = Double(g[1]) { return unitMinutes(n, g[2] == "m" ? "min" : g[2]) }
        return nil
    }
    // category: "move gym to personal", "put the pset under cs2680"
    if let g = rx(#"^(?:please\s+)?(?:move|put|file|set|change)\s+(?:my\s+|the\s+)?(.+?)\s+(?:to|in|into|under|as)\s+(?:the\s+)?(.+?)(?:\s+category)?$"#),
       let cat = categories.first(where: { $0.lowercased() == g[2].trimmingCharacters(in: .whitespaces) }) {
        let r = matchTargets(g[1], in: items, needsDate: false)
        if let t = r.best { return .setCategory(t, to: cat) }
        if r.tied.count > 1 { return .ambiguous(verb: "file", candidates: r.tied, original: raw) }
    }
    // length: "make dentist 30 min", "set the interview to an hour and a half", "dentist is 45 minutes"
    for p in [#"^(?:please\s+)?(?:make|set|change)\s+(?:my\s+|the\s+)?(.+?)\s+(?:to\s+|be\s+|last\s+|lasting\s+)?(\d+(?:\.\d+)?\s*(?:min|mins|minutes?|hr|hrs|hours?|h)|an?\s+hour(?:\s+and\s+a\s+half)?|half\s+an?\s+hour|half\s+hour)$"#, #"^(?:my\s+|the\s+)?(.+?)\s+(?:is|lasts?|takes)\s+(?:only\s+|about\s+)?(\d+(?:\.\d+)?\s*(?:min|mins|minutes?|hr|hrs|hours?|h)|an?\s+hour(?:\s+and\s+a\s+half)?|half\s+an?\s+hour)$"#] {
        if let g = rx(p), let mins = lengthMinutes(g[2].trimmingCharacters(in: .whitespaces)), mins >= 5 {
            let r = matchTargets(g[1], in: open.filter { $0.kind == .timed }, needsDate: true)
            if let t = r.best { return .setDuration(t, minutes: mins) }
            if r.tied.count > 1 { return .ambiguous(verb: "change", candidates: r.tied, original: raw) }
        }
    }
    // reminders: "remind me 1 hour before the interview", "remind me about the dentist 2 days before", "no reminders for gym"
    for (pi, p) in [#"^(?:please\s+)?(?:also\s+)?remind me\s+(\d+(?:\.\d+)?)\s*(min|mins|minutes?|hr|hrs|hours?|days?|weeks?)\s+before\s+(?:my\s+|the\s+)?(.+)$"#, #"^(?:please\s+)?(?:also\s+)?remind me\s+(?:about\s+)?(?:my\s+|the\s+)?(.+?)\s+(\d+(?:\.\d+)?)\s*(min|mins|minutes?|hr|hrs|hours?|days?|weeks?)\s+before$"#].enumerated() {
        if let g = rx(p) {
            let first = pi == 0
            let (num, unit, name) = first ? (g[1], g[2], g[3]) : (g[2], g[3], g[1])
            guard let n = Double(num) else { continue }
            let r = matchTargets(name, in: open.filter { $0.start != nil }, needsDate: true)
            if let t = r.best {
                var mins = unitMinutes(n, unit)
                if t.kind == .dateOnly { mins = mins >= 1440 ? mins - 540 : max(mins, 15) }      // a date-only item's reminders are measured from 9 AM
                return .addReminder(t, minutes: mins)
            }
            if r.tied.count > 1 { return .ambiguous(verb: "remind about", candidates: r.tied, original: raw) }
        }
    }
    if let g = rx(#"^(?:please\s+)?(?:no|remove|clear|delete)\s+(?:the\s+)?reminders?\s+(?:for|from|on)\s+(?:my\s+|the\s+)?(.+)$"#) {
        let r = matchTargets(g[1], in: open, needsDate: false)
        if let t = r.best { return .clearReminders(t) }
        if r.tied.count > 1 { return .ambiguous(verb: "clear reminders for", candidates: r.tied, original: raw) }
    }
    // rename
    if let g = rx(#"^(?:please\s+)?rename\s+(?:my\s+|the\s+)?(.+?)\s+(?:to|as)\s+(.+)$"#) {
        let r = matchTargets(g[1], in: items, needsDate: false)
        if let t = r.best, let re = try? NSRegularExpression(pattern: #"^\s*(?:please\s+)?rename\s+(?:my\s+|the\s+)?.+?\s+(?:to|as)\s+(.+)$"#, options: .caseInsensitive),
           let m = re.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)), let nr = Range(m.range(at: 1), in: raw) {
            let name = String(raw[nr]).trimmingCharacters(in: CharacterSet(charactersIn: " .!?\"'"))
            if !name.isEmpty { return .rename(t, to: name) }
        }
        if r.tied.count > 1 { return .ambiguous(verb: "rename", candidates: r.tied, original: raw) }
    }
    // skip one occurrence of a repeating item: "skip gym this week", "skip standup tomorrow", "cancel gym thursday", "no gym on friday"
    let skipRes = DateResolver(now: now, timeZone: timeZone, dayFirst: dayFirst)
    if let g = rx(#"^(?:please\s+)?(?:skip|cancel|no)\s+(?:my\s+|the\s+)?(.+?)\s+((?:this|next)\s+week|this\s+time|just\s+this\s+once|once|today|tomorrow|tonight|on\s+.+|(?:sun|mon|tue|tues|wed|thu|thur|thurs|fri|sat)[a-z]*(?:\s+.+)?)$"#) ?? rx(#"^(?:please\s+)?skip\s+(?:my\s+|the\s+)?(.+?)$"#) {
        let repeating = open.filter { $0.repeats != nil && $0.start != nil }
        let r = matchTargets(g[1], in: repeating, needsDate: true)
        if let t = r.best {
            let when = g.count > 2 ? g[2] : ""
            var day: Date? = nil
            if when.hasPrefix("this week") { day = t.nextOccurrence(onOrAfter: now, calendar: cal) }
            else if when.isEmpty || when.hasPrefix("this time") || when.contains("once") { day = t.nextOccurrence(onOrAfter: now, calendar: cal) }
            else if when.hasPrefix("next week") { let nw = cal.date(byAdding: .day, value: 7, to: cal.startOfDay(for: now)) ?? now; day = t.nextOccurrence(onOrAfter: nw, calendar: cal) }
            else if let d = skipRes.resolve([when.replacingOccurrences(of: #"^on\s+"#, with: "", options: .regularExpression)]).day { day = cal.startOfDay(for: d) }
            if let d = day, t.occurs(on: d, calendar: cal) { return .skip(t, day: d) }
        }
        if r.best == nil, r.tied.count > 1 { return .ambiguous(verb: "skip", candidates: r.tied, original: raw) }
    }

    // done: "mark pset done", "pset done", "finished the pset", "check off gym"
    for p in [#"^(?:please\s+)?(?:mark\s+)?(?:my\s+|the\s+)?(.+?)\s+(?:as\s+)?(?:done|complete|completed|finished)$"#, #"^(?:i\s+)?(?:finished|completed|done with|did)\s+(?:my\s+|the\s+)?(.+)$"#, #"^(?:check|tick|cross)\s+off\s+(?:my\s+|the\s+)?(.+)$"#] {
        if let g = rx(p) {
            let r = matchTargets(g[1], in: open, needsDate: false)
            if let t = r.best { return .done(t) }
            if r.tied.count > 1 { return .ambiguous(verb: "done", candidates: r.tied, original: raw) }
        }
    }
    // cancel
    if let g = rx(#"^(?:please\s+)?(?:cancel|delete|remove|drop|scrap)\s+(?:my\s+|the\s+)?(.+)$"#) {
        let r = matchTargets(g[1], in: items, needsDate: false)
        if let t = r.best { return .cancel(t) }
        if r.tied.count > 1 { return .ambiguous(verb: "cancel", candidates: r.tied, original: raw) }
    }
    // reschedule: "move dentist to friday 11am", "reschedule the interview to next tue", "push gym back a day"
    let resolver = DateResolver(now: now, timeZone: timeZone, dayFirst: dayFirst)
    if let g = rx(#"^(?:please\s+)?(?:move|reschedule|push|postpone|shift|change|bump)\s+(?:my\s+|the\s+)?(.+?)\s+(?:to|until|till|for)\s+(.+)$"#) {
        let r = matchTargets(g[1], in: open, needsDate: true)
        if r.best == nil, r.tied.count > 1 { return .ambiguous(verb: "move", candidates: r.tied, original: raw) }
        if let t = r.best, let start = t.start {
            let res = resolver.resolve([g[2]], context: g[2])
            guard res.day != nil || res.time != nil else { return nil }
            let day = res.day ?? cal.startOfDay(for: start)
            let old = cal.dateComponents([.hour, .minute], from: start)
            let time = res.time ?? (t.kind == .timed ? HM(old.hour ?? 9, old.minute ?? 0) : nil)
            let kind: Kind = (t.kind == .dateOnly && res.time != nil) ? .timed : t.kind
            let newStart = (kind == .timed ? time.map { resolver.combine(day: day, time: $0) } : nil) ?? cal.startOfDay(for: day)
            return .reschedule(target: t, newStart: newStart, newKind: kind, label: g[2])
        }
    }
    if let g = rx(#"^(?:please\s+)?(?:push|move|postpone|bump)\s+(?:my\s+|the\s+)?(.+?)\s+(?:back\s+)?(?:by\s+)?(a|an|one|1|2|two|3|three|\d+)\s*(day|days|week|weeks|hour|hours|hr|hrs)(?:\s+later)?$"#) {
        let r = matchTargets(g[1], in: open, needsDate: true)
        if let t = r.best, let start = t.start {
            let words = ["a": 1, "an": 1, "one": 1, "two": 2, "three": 3]
            let n = Int(g[2]) ?? words[g[2]] ?? 1
            let unit: Calendar.Component = g[3].hasPrefix("day") ? .day : g[3].hasPrefix("week") ? .weekOfYear : .hour
            if let ns = cal.date(byAdding: unit, value: n, to: start) { return .reschedule(target: t, newStart: ns, newKind: t.kind, label: "\(n) \(g[3]) later") }
        }
    }
    return nil
}
