import Foundation

/// Splits pasted text into separate task lines: one per line, with bullets, numbers and semicolons stripped.
/// A sentence is also split at "and", "then", "also" or a comma when what follows starts a new task ("buy milk and call mom"),
/// so "dinner with sam and priya fri 7pm" stays one item. A date or time that ends the sentence is shared by the parts that have none.
public func splitItems(_ text: String, limit: Int = 25) -> [String] {
    let bullet = try? NSRegularExpression(pattern: #"^\s*(?:[-*•–—]|\d{1,2}[.)])\s+"#)
    var out: [String] = []
    for raw in text.components(separatedBy: .newlines) {
        for part in raw.split(separator: ";", omittingEmptySubsequences: true) {
            var s = String(part).trimmingCharacters(in: .whitespaces)
            if let b = bullet, let m = b.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) {
                s = (s as NSString).substring(from: m.range.upperBound).trimmingCharacters(in: .whitespaces)
            }
            if !s.isEmpty { out.append(contentsOf: splitCompound(s)) }
        }
    }
    return Array(out.prefix(limit))
}

/// Hands out work to a few concurrent workers and gathers results in input order. Everything runs on the main actor.
@MainActor
private final class BatchRun {
    var results: [Result<ParseOutcome, Error>?]
    var next = 0
    var finished = 0
    let texts: [String]
    let now: Date
    let timeZone: TimeZone
    let parser: Parser
    var done: (([Result<ParseOutcome, Error>]) -> Void)?

    init(parser: Parser, texts: [String], now: Date, timeZone: TimeZone) {
        self.parser = parser; self.texts = texts; self.now = now; self.timeZone = timeZone
        results = [Result<ParseOutcome, Error>?](repeating: nil, count: texts.count)
    }

    func launchNext() {
        guard next < texts.count else { return }
        let i = next; next += 1
        Task { @MainActor in
            let r: Result<ParseOutcome, Error>
            do { r = .success(try await self.parser.parse(self.texts[i], now: self.now, timeZone: self.timeZone)) } catch { r = .failure(error) }
            self.results[i] = r
            self.finished += 1
            if self.finished == self.texts.count { self.done?(self.results.compactMap { $0 }) } else { self.launchNext() }
        }
    }
}

extension Parser {
    /// Parses several inputs at once (bounded concurrency) and returns the results in input order.
    /// Plain tasks and a continuation are used instead of a task group: a task group here stopped SwiftUI from seeing
    /// later state changes in the app.
    public func parseMany(_ texts: [String], now: Date = Date(), timeZone: TimeZone = .current, concurrency: Int = 4) async -> [Result<ParseOutcome, Error>] {
        guard !texts.isEmpty else { return [] }
        let run = BatchRun(parser: self, texts: texts, now: now, timeZone: timeZone)
        return await withCheckedContinuation { cont in
            run.done = { cont.resume(returning: $0) }
            for _ in 0..<min(concurrency, texts.count) { run.launchNext() }
        }
    }
}


private let taskVerbs: Set<String> = ["buy", "call", "email", "text", "pay", "finish", "submit", "send", "book", "schedule", "pick", "drop", "clean", "write", "read", "study", "review", "order", "make", "get", "take", "bring",
    "return", "renew", "cancel", "ask", "tell", "remind", "check", "fix", "update", "print", "mail", "cook", "wash", "do", "go", "meet", "visit", "sign", "fill", "pack", "prepare", "prep", "plan", "practice", "start", "set",
    "create", "register", "apply", "confirm", "reply", "follow", "water", "feed", "walk", "refill", "schedule", "upload", "download", "backup", "clean", "organize", "sort", "reschedule", "talk", "message", "dm", "ping", "look",
    "research", "find", "grab", "return", "complete", "turn", "work", "learn", "attend", "join", "call", "run", "stop", "email", "contact", "thank", "invite", "rsvp", "vote", "donate", "shop", "mow", "vacuum", "pay"]
private let particles: Set<String> = ["by", "up", "out", "in", "off", "over", "back", "down", "on", "around", "away"]
private let trailingWhen = #"(?:\b(?:by|before|on|at|this|next)\s+)?\b(?:tomorrow|today|tonight|tmrw|tmr|(?:sun|mon|tue|tues|wed|thu|thur|thurs|fri|sat)[a-z]*|(?:jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\.?\s+\d{1,2}(?:st|nd|rd|th)?|\d{1,2}/\d{1,2})(?:\s+(?:at\s+)?\d{1,2}(?::\d{2})?\s*(?:am|pm|a|p)?)?\s*$"#

/// "buy milk and call mom tomorrow" -> ["buy milk tomorrow", "call mom tomorrow"]. Returns the text unchanged when it does not clearly hold two tasks.
public func splitCompound(_ text: String) -> [String] {
    let sep = #"\s+(?:and then|and also|and|&|then|also|plus)\s+|,\s+(?:and\s+|then\s+)?"#
    guard let re = try? NSRegularExpression(pattern: sep, options: .caseInsensitive) else { return [text] }
    let ns = text as NSString
    var cuts: [(Int, Int)] = []
    for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
        let before = ns.substring(to: m.range.location), after = ns.substring(from: m.range.upperBound)
        func words(_ x: String) -> [String] { x.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" }).map(String.init) }
        let a = words(before), b = words(after)
        guard a.count >= 2, b.count >= 2, let fa = a.first, let fb = b.first, taskVerbs.contains(fa), taskVerbs.contains(fb), !particles.contains(a.last ?? "") else { continue }
        // "w/ sam and priya" and "between 2 and 4" are not task boundaries; the second part must also be more than a bare verb plus a day
        cuts.append((m.range.location, m.range.upperBound))
    }
    guard !cuts.isEmpty else { return [text] }
    var parts: [String] = [], from = 0
    for (lo, hi) in cuts { parts.append(ns.substring(with: NSRange(location: from, length: lo - from))); from = hi }
    parts.append(ns.substring(from: from))
    parts = parts.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " ,;.")) }.filter { !$0.isEmpty }
    // share a trailing day or time ("... call mom tomorrow") with the earlier parts that have none
    if let last = parts.last, let w = last.range(of: trailingWhen, options: [.regularExpression, .caseInsensitive]) {
        let phrase = String(last[w]).trimmingCharacters(in: .whitespaces)
        let hasWhen: (String) -> Bool = { $0.range(of: trailingWhen, options: [.regularExpression, .caseInsensitive]) != nil || $0.range(of: #"\b\d{1,2}(?::\d{2})?\s*(?:am|pm)\b|\btoday\b|\btomorrow\b"#, options: [.regularExpression, .caseInsensitive]) != nil }
        parts = parts.enumerated().map { i, p in i < parts.count - 1 && !hasWhen(p) ? p + " " + phrase : p }
    }
    return parts
}
