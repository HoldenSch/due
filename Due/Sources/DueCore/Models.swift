import Foundation

/// How the item is shaped in time.
public enum Kind: String, Codable, CaseIterable, Sendable {
    case timed          // has a clock time
    case dateOnly = "date_only"   // due that day, no time
    case ongoing        // no date, stays visible
}

public enum Nudge: String, Codable, CaseIterable, Sendable {
    case pinned, weekly, monthly
    public var label: String {
        switch self {
        case .pinned: return "pinned"
        case .weekly: return "nudges weekly"
        case .monthly: return "nudges monthly"
        }
    }
}

public enum Repeat: String, Codable, CaseIterable, Sendable {
    case daily, weekdays, weekly, biweekly, monthly, yearly
    public var label: String {
        switch self { case .daily: return "daily"; case .weekdays: return "every weekday"; case .weekly: return "weekly"; case .biweekly: return "every 2 weeks"; case .monthly: return "monthly"; case .yearly: return "yearly" }
    }
}

/// A recurrence read from the typed text, in code. `days` are weekday numbers (1 = Sunday ... 7 = Saturday).
public struct Recurrence: Equatable, Sendable {
    public var repeats: Repeat
    public var days: [Int]? = nil          // weekly on these days ("tue/thu", "MWF"), or the weekday of a monthly "first monday"
    public var interval: Int? = nil        // every N weeks / days / months (N >= 3; 2 weeks is `.biweekly`)
    public var nth: Int? = nil             // monthly: 1...4, or -1 for the last
    public var untilPhrase: String? = nil  // the date text after "until", resolved by the parser
    public var monthDays: [Int]? = nil     // monthly on these days of the month (-1 = last day)
}

private let wdIndex: [String: Int] = ["sun": 1, "mon": 2, "tue": 3, "wed": 4, "thu": 5, "fri": 6, "sat": 7]
private func weekdayNumber(_ w: String) -> Int? {
    let k = String(w.lowercased().prefix(3))
    if k == "thr" { return 5 }
    return wdIndex[k]
}

/// "until dec 15", "till the 10th": the end of a repeat, which must not be read as the first date.
public func splitUntil(_ text: String) -> (main: String, until: String?) {
    guard let r = text.range(of: #"\b(?:until|till|til)\s+|\b(?:through|thru)\s+(?=(?:the\s+)?(?:\d|(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)))"#, options: [.regularExpression, .caseInsensitive]) else { return (text, nil) }
    return (String(text[..<r.lowerBound]).trimmingCharacters(in: .whitespaces), String(text[r.upperBound...]).trimmingCharacters(in: .whitespaces))
}

/// Recognizes "every tuesday", "daily", "tue/thu", "first monday of the month", "every 3 weeks", "every march 3" and similar.
public func detectRecurrence(_ text: String) -> Recurrence? {
    let (main, until) = splitUntil(text)
    var t = " " + main.lowercased() + " "
    // abbreviations: m/w/f, t/th, m/th, weds, wkly, q-ly
    for (pat, rep) in [(#"\bm\s*/\s*w\s*/\s*f\b"#, "mwf"), (#"\bt\s*/\s*(?:th|r)\b"#, "tue thu"), (#"\bm\s*/\s*th\b"#, "mon thu"), (#"\bm\s*/\s*w\b"#, "mon wed"), (#"\bw\s*/\s*f\b"#, "wed fri"),
                       (#"\bweds\b"#, "wed"), (#"\bwkly\b"#, "weekly"), (#"\bq-?ly\b"#, "quarterly")] {
        t = t.replacingOccurrences(of: pat, with: rep, options: .regularExpression)
    }
    func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
    let days = "(?:sun(?:day)?s?|mon(?:day)?s?|tue(?:s|sday)?s?|wed(?:s|nesday|nes)?s?|thu(?:r|rs|rsday)?s?|fri(?:day)?s?|sat(?:urday)?s?)"
    let months = "(?:jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*"
    // A frequency word before a noun is an adjective ("the weekly report", "a monthly pass"), not a rule, and a one-off with a due date is not a rule either.
    // A one-off anchor in the sentence (a deadline, "tomorrow", "by wed", "this thursday", "dec 5") means a frequency word is describing something, not setting a rule.
    let anchored = has(#"\b(?:due|deadline|today|tonight|tomorrow|tmrw|tmr|before|by\s+\S+|(?:this|next)\s+\w+|(?:jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\.?\s+\d{1,2})\b"#)
    let adjective = has(#"\b(?:the|a|an|my|this|that|our|your|their)\s+(?:weekly|daily|monthly|biweekly|annual|yearly)\b"#)
        || (anchored && !has(#"\bevery\b|\beach\b"#) && has(#"\b(?:daily|weekly|monthly|biweekly|bi-weekly|yearly|annual|annually|quarterly|nightly)\s+(?!at\b|on\b|by\b|from\b|until\b|for\b|\d)[a-z]"#))
        || has(#"\b(?:daily double|annual physical|annual checkup|annual review)\b"#)
    // "daily planner refill", "monthly rent receipt": the frequency word describes a document or list, not the task.
    let docNoun = "organizer|paycheck|paychecks|planner|report|reports|newsletter|notes|note|receipt|receipts|taxes|pass|quiz|schedule|schedules|summary|digest|spreadsheet|slides|deck|update|updates|printouts?|tourney"
    let adjectiveNoun = has(#"\b(?:daily|weekly|monthly|biweekly|bi-weekly|yearly|annual|annually)\s+(?:[a-z]+\s+)?(?:"# + docNoun + #")\b"#)
    // Reported speech is not a rule for this task: "she says she calls every sunday", "they said weekly updates".
    let reported = has(#"\b(?:says?|said|told|mentioned|apparently|supposedly|heard)\b.{0,40}\b(?:every|each|weekly|daily|monthly)\b"#)
    if adjectiveNoun || reported { return nil }
    func mk(_ r: Repeat, days: [Int]? = nil, interval: Int? = nil, nth: Int? = nil, monthDays: [Int]? = nil) -> Recurrence { Recurrence(repeats: r, days: days, interval: interval, nth: nth, untilPhrase: until, monthDays: monthDays) }
    // monthly on given days: "1st and 15th", "first of every month", "last day of the month", "on the 1st every month", rent and bills "the 1st"
    let hasMonthName = has(#"\b(?:jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\.?\s*\d|\d\s*(?:st|nd|rd|th)?\s+(?:of\s+)?(?:jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)"#)
    if !hasMonthName, !adjective {
        if has(#"\blast day of (?:the|every|each) month\b"#) { return mk(.monthly, monthDays: [-1]) }
        if let re = try? NSRegularExpression(pattern: #"\b(?:the\s+)?(\d{1,2})(?:st|nd|rd|th)\s*(?:and|&|,|/)\s*(?:the\s+)?(\d{1,2})(?:st|nd|rd|th)\b"#),
           let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let a1 = Range(m.range(at: 1), in: t), let b1 = Range(m.range(at: 2), in: t),
           let x = Int(t[a1]), let y = Int(t[b1]), (1...31).contains(x), (1...31).contains(y), x != y { return mk(.monthly, monthDays: [x, y].sorted()) }
        if let re = try? NSRegularExpression(pattern: #"\b(?:the\s+)?(first|1st|15th|\d{1,2}(?:st|nd|rd|th))\s+of\s+(?:the|every|each)\s+month\b"#),
           let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let r1 = Range(m.range(at: 1), in: t) {
            let w = String(t[r1]); let d = w == "first" ? 1 : Int(w.filter(\.isNumber)) ?? 0
            if (1...31).contains(d) { return mk(.monthly, monthDays: [d]) }
        }
        if has(#"\bevery month\b|\bmonthly\b|\beach month\b"#), let re = try? NSRegularExpression(pattern: #"\b(?:on\s+)?the\s+(\d{1,2})(?:st|nd|rd|th)\b"#),
           let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let r1 = Range(m.range(at: 1), in: t), let d = Int(t[r1]), (1...31).contains(d) { return mk(.monthly, monthDays: [d]) }
        if has(#"\b(?:rent|bills?|premium|mortgage|payroll|subscription|dues|insurance|invoices?|utilities|tuition)\b"#), let re = try? NSRegularExpression(pattern: #"\b(?:on\s+)?the\s+(\d{1,2})(?:st|nd|rd|th)\b"#),
           let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let r1 = Range(m.range(at: 1), in: t), let d = Int(t[r1]), (1...31).contains(d) { return mk(.monthly, monthDays: [d]) }
    }
    // monthly by position: "first monday of the month", "last friday of every month", "2nd tuesday of every month"
    let ords = ["first": 1, "1st": 1, "second": 2, "2nd": 2, "third": 3, "3rd": 3, "fourth": 4, "4th": 4, "last": -1]
    if let re = try? NSRegularExpression(pattern: #"\b(first|1st|second|2nd|third|3rd|fourth|4th|last)\s+("# + days + #")\s+(?:of\s+)?(?:the|every|each)\s+month\b"#),
       let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let o = Range(m.range(at: 1), in: t), let d = Range(m.range(at: 2), in: t),
       let n = ords[String(t[o])], let wd = weekdayNumber(String(t[d])) { return mk(.monthly, days: [wd], nth: n) }
    if has(#"\bonce (?:a|per|each) week\b|\bonce weekly\b"#) { return mk(.weekly) }
    if has(#"\bquarterly\b"#) && !adjective { return mk(.monthly, interval: 3) }
    if let re = try? NSRegularExpression(pattern: #"\bevery\s+(?:other\s+)?(first|1st|second|2nd|third|3rd|fourth|4th|last)\s+("# + days + #")\b(?!\s+of)"#),
       let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let o = Range(m.range(at: 1), in: t), let d = Range(m.range(at: 2), in: t),
       let n = ords[String(t[o])], let wd = weekdayNumber(String(t[d])) { return mk(.monthly, days: [wd], nth: n) }
    if has(#"\bevery other (?:week|"# + days + #")\b|\bbi-?weekly\b|\bevery (?:2|two) weeks\b|\bfortnightly\b"#) && !adjective {
        return mk(.biweekly, days: weekdaySet(t))
    }
    if let re = try? NSRegularExpression(pattern: #"\bevery\s+(\d+|three|four|five|six)\s+(weeks?|wks?|days?|months?)\b"#), let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
       let nr = Range(m.range(at: 1), in: t), let ur = Range(m.range(at: 2), in: t) {
        let words = ["three": 3, "four": 4, "five": 5, "six": 6]
        let n = Int(t[nr]) ?? words[String(t[nr])] ?? 0
        let unit = String(t[ur])
        if n >= 3 { return mk((unit.hasPrefix("week") || unit.hasPrefix("wk")) ? .weekly : unit.hasPrefix("day") ? .daily : .monthly, days: nil, interval: n) }
    }
    if has(#"\bevery weekday\b|\bweekdays\b|\bmon(?:day)?\s*(?:-|–|to|thru|through)\s*fri(?:day)?\b|\bmonday through friday\b"#) { return mk(.weekdays) }
    if has(#"\bevery (?:day|morning|evening|night|afternoon)\b|\beveryday\b|\bdaily\b|\beach (?:day|morning|evening|night|afternoon)\b"#) && !adjective { return mk(.daily) }
    if has(#"\b(?:yearly|annually|every year|each year)\b"#) && !adjective { return mk(.yearly) }
    if has(#"\bevery\s+(?:"# + months + #")\s+\d{1,2}\b|\bevery\s+\d{1,2}(?:st|nd|rd|th)?\s+(?:of\s+)?(?:"# + months + #")\b"#) { return mk(.yearly) }
    if has(#"\bevery (?:month|1st|first|15th)\b|\bmonthly\b|\beach month\b|\bevery month\b"#) && !adjective { return mk(.monthly) }
    // several weekdays: "tue/thu", "mon wed fri", "mon & wed", "MWF", "tues thurs"
    let hasClock = has(#"\d\s*(?::\d{2})?\s*(?:am|pm|a|p)\b|\d:\d{2}|\bnoon\b"#)
    if let set = weekdaySet(t), set.count >= 2, !adjective, hasClock || set.count >= 3 || has(#"\bevery\b|\beach\b|\bweekly\b"#) || has(#"\bmwf\b|\btth\b"#) { return mk(.weekly, days: set) }
    // "wednesdays 2pm", "cs2680 section prep wednesdays": a plural weekday is a standing slot, unless it is only the subject of a remark ("tuesdays are chaos").
    if !adjective, has(#"\b(?:sun|mon|tues|wednes|thurs|fri|satur)days\b"#), !has(#"\b(?:sun|mon|tues|wednes|thurs|fri|satur)days\s+(?:are|is|were|was|always|usually|suck|blow)\b"#), !has(#"\bevery\b"#), !has(#"\b(?:this|next)\s+"# + days + #"\b"#) {
        let one = weekdaySet(t) ?? ["sun": [1], "mon": [2], "tue": [3], "wed": [4], "thu": [5], "fri": [6], "sat": [7]].first(where: { t.contains(" " + $0.key) })?.value
        if let one { return mk(.weekly, days: one.count > 1 ? one : nil) }
    }
    if has(#"\bevery "# + days + #"\b|\bevery week\b|\bweekly\b|\beach week\b"#) && has(#"\bevery\b|\bweekly\b|\beach\b"#) && !adjective { return mk(.weekly, days: weekdaySet(t).flatMap { $0.count > 1 ? $0 : nil }) }
    return nil
}

/// Two or more weekdays written together ("tue/thu", "mon wed fri", "mon & wed", "MWF"); nil when the text has fewer, or a month name or "or" (an either-or question).
func weekdaySet(_ t: String) -> [Int]? {
    if t.range(of: #"\b(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\s+\d|\bor\b"#, options: .regularExpression) != nil { return nil }
    if t.range(of: #"\b(?:sun|mon|tue|tues|wed|thu|thur|thurs|fri|sat)[a-z]*s?\s*(?:[/,&+]|and)?\s*(?:(?:sun|mon|tue|tues|wed|thu|thur|thurs|fri|sat)[a-z]*s?\s+)*(?:are|is|were|was|always|usually)\b"#, options: .regularExpression) != nil { return nil }
    if t.range(of: #"\bmwf\b"#, options: .regularExpression) != nil { return [2, 4, 6] }
    if t.range(of: #"\btth\b|\btr\b"#, options: .regularExpression) != nil { return [3, 5] }
    guard let re = try? NSRegularExpression(pattern: #"\b(?:sun(?:day)?s?|mon(?:day)?s?|tue(?:s|sday)?s?|wed(?:s|nesday|nes)?s?|thu(?:r|rs|rsday)?s?|fri(?:day)?s?|sat(?:urday)?s?)\b(?:\s*(?:[/,&+]|and)?\s*\b(?:sun(?:day)?s?|mon(?:day)?s?|tue(?:s|sday)?s?|wed(?:s|nesday|nes)?s?|thu(?:r|rs|rsday)?s?|fri(?:day)?s?|sat(?:urday)?s?)\b)+"#) else { return nil }
    let ns = t as NSString
    guard let m = re.firstMatch(in: t, range: NSRange(location: 0, length: ns.length)) else { return nil }
    let words = ns.substring(with: m.range).split(whereSeparator: { !$0.isLetter }).compactMap { weekdayNumber(String($0)) }
    let uniq = Array(Set(words)).sorted()
    return uniq.count >= 2 ? uniq : nil
}

public func detectRepeat(_ text: String) -> Repeat? { detectRecurrence(text)?.repeats }

/// A count with no fixed time: "twice a week", "3x a day", "three times a month". Returns the label ("2× a week"), or nil.
public func detectFrequency(_ text: String) -> String? {
    let t = text.lowercased()
    let words = ["once": 1, "twice": 2, "two times": 2, "three times": 3, "thrice": 3, "four times": 4, "five times": 5]
    var n: Int? = nil, unit: String? = nil
    if let re = try? NSRegularExpression(pattern: #"\b(?:(\d)\s*(?:x|times|time)|(once|twice|thrice|two times|three times|four times|five times))\s*(?:a|per|each|every)\s*(day|week|month)\b|\b(twice|once)\s+(daily|weekly|monthly)\b"#),
       let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) {
        func g(_ i: Int) -> String? { Range(m.range(at: i), in: t).map { String(t[$0]) } }
        if let d = g(1), let v = Int(d) { n = v } else if let w = g(2) { n = words[w] } else if let w = g(4) { n = words[w] }
        unit = g(3) ?? g(5).map { $0 == "daily" ? "day" : $0 == "weekly" ? "week" : "month" }
    }
    guard let n, let unit, n >= 2 else { return nil }      // "once a week" is an ordinary weekly repeat
    return "\(n)× a \(unit)"
}

public struct Item: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var category: Category
    public var kind: Kind
    /// Timed: the start (event) or due moment (deadline). DateOnly: start of the due day. Ongoing: nil.
    public var start: Date?
    /// True for something you attend (meeting, class, interview); false for a deadline or task.
    public var isEvent: Bool
    public var durationMin: Int?
    /// Minutes before `start` to remind. For date-only items a negative value means minutes after the start of day.
    public var remindersMin: [Int]
    public var done: Bool
    public var createdAt: Date
    public var nudge: Nudge?
    public var calendarEventID: String?
    public var repeats: Repeat? = nil
    /// Detail for a repeat: weekdays (1 = Sunday), every N units, the nth weekday of a month, and when it ends.
    public var repeatDays: [Int]? = nil
    public var repeatInterval: Int? = nil
    public var repeatNth: Int? = nil
    public var repeatUntil: Date? = nil
    /// Monthly on these days of the month ("1st and 15th" is [1, 15]); -1 is the last day.
    public var repeatMonthDays: [Int]? = nil
    /// A habit with no fixed time: "2× a week". Such an item stays a pinned note.
    public var frequency: String? = nil
    /// Last day of an all-day item that spans several days ("dec 3-5").
    public var endDay: Date? = nil
    public var location: String? = nil
    /// Free text the user adds to an entry: more detail, a link, a confirmation number. Written into the calendar entry's notes.
    public var details: String? = nil
    public var people: [String]? = nil
    /// Minutes of travel before an event; a "time to leave" reminder is added.
    public var travelMin: Int? = nil
    /// The zone a time was given in ("3pm PT"); the start is already converted to the device's zone.
    public var timeZoneID: String? = nil
    /// A work block planned for this deadline.
    public var workBlockFor: UUID? = nil
    /// When it was marked done, so the completed list can show the latest first.
    public var completedAt: Date? = nil
    /// Days of a repeating item that were skipped (start of day).
    public var skipped: [Date]? = nil
    /// Saved after the user skipped a question: the date or time is a best guess. Cleared when they edit or confirm it.
    public var guessed: Bool? = nil
    /// A "remind me to ..." request: a notification at a moment, not something you attend. Kept in Reminders (checkable, with the alert) and
    /// shown on the calendar as a 5-minute entry.
    public var trueReminder: Bool? = nil
    /// How long a true reminder is drawn on the calendar: long enough to see, short enough to read as a moment.
    public static let reminderMinutes = 15
    /// Where the length and the reminders came from: "stated" (in the sentence), "edited" (by the user later), "rule" (a saved rule), "habit" (inferred from past items), nil (built-in default).
    public var durationSource: String? = nil
    public var remindersSource: String? = nil
    /// Habit-based suggestions the user has not answered yet (shown on the confirmation card, cleared when applied or dismissed).
    public var suggestions: [HabitSuggestion]? = nil
    /// The text the user typed, kept for corrections and evaluation.
    public var sourceText: String

    public init(id: UUID = UUID(), title: String, category: Category, kind: Kind, start: Date? = nil,
                isEvent: Bool = false, durationMin: Int? = nil, remindersMin: [Int] = [], done: Bool = false,
                createdAt: Date = Date(), nudge: Nudge? = nil, calendarEventID: String? = nil, repeats: Repeat? = nil, sourceText: String = "") {
        self.id = id; self.title = title; self.category = category; self.kind = kind; self.start = start
        self.isEvent = isEvent; self.durationMin = durationMin; self.remindersMin = remindersMin
        self.done = done; self.createdAt = createdAt; self.nudge = nudge
        self.calendarEventID = calendarEventID; self.repeats = repeats; self.sourceText = sourceText
    }

    /// A Google Maps search for the location, so it can be tapped open in Maps. Nil when there is no location.
    public var mapsURL: URL? {
        guard let l = location?.trimmingCharacters(in: .whitespacesAndNewlines), !l.isEmpty else { return nil }
        var c = URLComponents(string: "https://www.google.com/maps/search/"); c?.queryItems = [URLQueryItem(name: "api", value: "1"), URLQueryItem(name: "query", value: l)]
        return c?.url
    }
    /// Web links found in the details text, in order.
    public var detailLinks: [URL] {
        guard let t = details, !t.isEmpty, let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        return det.matches(in: t, range: NSRange(t.startIndex..., in: t)).compactMap { $0.url }.filter { $0.scheme == "http" || $0.scheme == "https" }
    }
    /// Plain-words description of the repeat, with its details ("weekly on Tue, Thu", "every 3 weeks", "first Monday of each month, until Dec 15").
    public var repeatLabel: String? {
        guard let r = repeats else { return nil }
        let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let full = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        var s: String
        if r == .monthly, let md = repeatMonthDays, !md.isEmpty {
            func ord(_ d: Int) -> String { d == -1 ? "last day" : "\(d)" + ([1: "st", 2: "nd", 3: "rd"][d % 10] ?? "th") }
            s = "monthly on the " + md.map(ord).joined(separator: " and ")
        } else if r == .monthly, let n = repeatNth, let w = repeatDays?.first {
            s = ([1: "first", 2: "second", 3: "third", 4: "fourth", -1: "last"][n] ?? "") + " " + full[w - 1] + " of each month"
        } else if let set = repeatDays, set.count > 1 {
            s = (r == .biweekly ? "every 2 weeks" : "weekly") + " on " + set.map { names[$0 - 1] }.joined(separator: ", ")
        } else if let n = repeatInterval, n > 1 {
            s = "every \(n) " + (r == .daily ? "days" : r == .weekly ? "weeks" : "months")
        } else { s = r.label }
        if let u = repeatUntil { let f = DateFormatter(); f.dateFormat = "MMM d"; s += ", until " + f.string(from: u) }
        return s
    }

    /// Whether this item falls on the given day, counting repeats (the first occurrence is `start`).
    public func occurs(on day: Date, calendar cal: Calendar = .current) -> Bool {
        guard let s = start, kind != .ongoing else { return false }
        let first = cal.startOfDay(for: s), d = cal.startOfDay(for: day)
        if let sk = skipped, sk.contains(where: { cal.isDate($0, inSameDayAs: d) }) { return false }
        if repeats == nil, let e = endDay { return d >= first && d <= cal.startOfDay(for: e) }
        guard let r = repeats else { return first == d }
        guard d >= first else { return false }
        let days = cal.dateComponents([.day], from: first, to: d).day ?? 0
        if let u = repeatUntil, d > cal.startOfDay(for: u) { return false }
        let wd = cal.component(.weekday, from: d)
        switch r {
        case .daily: return days % max(repeatInterval ?? 1, 1) == 0
        case .weekdays: return wd >= 2 && wd <= 6
        case .weekly:
            let step = max(repeatInterval ?? 1, 1)
            if let set = repeatDays, !set.isEmpty { return set.contains(wd) && (days / 7) % step == 0 }
            return days % (7 * step) == 0
        case .biweekly:
            if let set = repeatDays, !set.isEmpty { return set.contains(wd) && (days / 7) % 2 == 0 }
            return days % 14 == 0
        case .monthly:
            if let md = repeatMonthDays, !md.isEmpty {
                let dom = cal.component(.day, from: d), len = cal.range(of: .day, in: .month, for: d)?.count ?? 30
                return md.contains(dom) || (md.contains(-1) && dom == len)
            }
            if let n = repeatNth, let set = repeatDays, let w = set.first {
                guard wd == w else { return false }
                let dom = cal.component(.day, from: d)
                if n > 0 { return (dom - 1) / 7 + 1 == n }
                let len = cal.range(of: .day, in: .month, for: d)?.count ?? 30
                return dom + 7 > len
            }
            let months = cal.dateComponents([.month], from: cal.startOfDay(for: first), to: d).month ?? 0
            return cal.component(.day, from: first) == cal.component(.day, from: d) && months % max(repeatInterval ?? 1, 1) == 0
        case .yearly:
            return cal.component(.day, from: first) == cal.component(.day, from: d) && cal.component(.month, from: first) == cal.component(.month, from: d)
        }
    }

    /// The first day on or after `day` that this item occurs (for "skip the next one"), within a year.
    public func nextOccurrence(onOrAfter day: Date, calendar cal: Calendar = .current) -> Date? {
        var d = cal.startOfDay(for: day)
        for _ in 0..<370 {
            if occurs(on: d, calendar: cal) { return d }
            guard let n = cal.date(byAdding: .day, value: 1, to: d) else { return nil }
            d = n
        }
        return nil
    }

    public var end: Date? {
        guard kind == .timed, isEvent, let s = start else { return nil }
        return s.addingTimeInterval(Double(durationMin ?? 60) * 60)
    }
}

/// Wall-clock hour and minute.
public struct HM: Equatable, Hashable, Codable, Sendable {
    public var h: Int
    public var m: Int
    public init(_ h: Int, _ m: Int = 0) { self.h = h; self.m = m }
    public var minutes: Int { h * 60 + m }
}

public func formatTime(_ hm: HM) -> String {
    let ap = hm.h >= 12 ? "PM" : "AM"
    let h12 = hm.h % 12 == 0 ? 12 : hm.h % 12
    return hm.m == 0 ? "\(h12) \(ap)" : String(format: "%d:%02d %@", h12, hm.m, ap)
}

public func formatTime(_ d: Date, calendar: Calendar = .current) -> String {
    let c = calendar.dateComponents([.hour, .minute], from: d)
    return formatTime(HM(c.hour ?? 0, c.minute ?? 0))
}

/// "2 days before", "1 hour before", "9 AM that day".
public func reminderLabel(_ minutes: Int, kind: Kind) -> String {
    if kind == .dateOnly {
        if minutes < 0 { return formatTime(HM(-minutes / 60, (-minutes) % 60)) + " that day" }
        // Positive minutes count back from midnight at the start of the due day.
        let day = (minutes + 1439) / 1440
        let tod = day * 1440 - minutes              // minutes after midnight on that earlier day
        let hm = HM((tod / 60) % 24, tod % 60)
        return day == 1 ? formatTime(hm) + " the day before" : formatTime(hm) + " \(day) days before"
    }
    if minutes == 0 { return "at the time" }
    if minutes % 1440 == 0 { let d = minutes / 1440; return d == 1 ? "1 day before" : "\(d) days before" }
    if minutes % 60 == 0 { let h = minutes / 60; return h == 1 ? "1 hour before" : "\(h) hours before" }
    return "\(minutes) min before"
}
