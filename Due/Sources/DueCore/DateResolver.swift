import Foundation

/// A concrete answer to an ambiguity question.
public struct Candidate: Equatable, Sendable, Identifiable {
    public var id: String { label }
    public var label: String
    public var day: Date?
    public var time: HM?
    public init(label: String, day: Date? = nil, time: HM? = nil) { self.label = label; self.day = day; self.time = time }
}

/// Why a phrase could not be resolved with confidence.
public enum Flag: Equatable, Sendable {
    case missingDate
    case weekdayNext(candidates: [Candidate])      // "next tues"
    case weekdaySame(candidates: [Candidate])      // "fri", said on a Friday
    case weekend(candidates: [Candidate])
    case vagueDay(text: String, candidates: [Candidate])   // "next week", "end of month"
    case bareTime(candidates: [Candidate])         // "at 3"
    case eod(candidates: [Candidate])
    case vagueTime(text: String, candidates: [Candidate])  // "morning"
    case pastTime(candidates: [Candidate])
    case unparsed(String)

    public var isDayQuestion: Bool {
        switch self {
        case .missingDate, .weekdayNext, .weekdaySame, .weekend, .vagueDay, .pastTime: return true
        default: return false
        }
    }
}

public struct Resolved: Sendable {
    public var day: Date?       // start of day in the resolver's calendar
    public var time: HM?
    public var end: HM?        // end of a time range such as "9-10am"
    public var flags: [Flag] = []
}

public struct DateResolver {
    public let now: Date
    public var calendar: Calendar
    /// True where "3/12" means 3 December (most of the world outside the US). A first number above 12 is read day-first either way.
    public var dayFirst: Bool

    public init(now: Date, timeZone: TimeZone = .current, dayFirst: Bool = false) {
        self.now = now
        self.dayFirst = dayFirst
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        c.firstWeekday = 1
        self.calendar = c
    }

    /// Whether a locale writes the day before the month in short numeric dates.
    public static func dayFirst(for locale: Locale) -> Bool {
        let f = DateFormatter.dateFormat(fromTemplate: "yMd", options: 0, locale: locale) ?? "M/d/y"
        let d = f.firstIndex(of: "d"), m = f.firstIndex(of: "M")
        if let d, let m { return d < m }
        return false
    }

    // MARK: helpers
    private var today: Date { calendar.startOfDay(for: now) }
    private func addDays(_ n: Int, to d: Date) -> Date { calendar.date(byAdding: .day, value: n, to: d) ?? d }
    private func fmtDay(_ d: Date) -> String {
        let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone
        f.dateFormat = "EEE MMM d"; return f.string(from: d)
    }
    private func cand(_ d: Date) -> Candidate { Candidate(label: fmtDay(d), day: d) }

    private static let months: [String: Int] = [
        "jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6, "jul": 7, "aug": 8,
        "sep": 9, "sept": 9, "oct": 10, "nov": 11, "dec": 12,
    ]
    private static let weekdays: [(String, Int)] = [
        ("sunday", 1), ("sun", 1), ("monday", 2), ("mon", 2), ("tuesday", 3), ("tues", 3), ("tue", 3),
        ("wednesday", 4), ("wed", 4), ("thursday", 5), ("thurs", 5), ("thur", 5), ("thu", 5),
        ("friday", 6), ("fri", 6), ("saturday", 7), ("sat", 7),
    ]

    private func match(_ pattern: String, in s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
    }

    /// Phone keyboards and fast typing glue words together or add stray spaces: "inthree days", "nextfriday", "tmrw9am", "dec3rd",
    /// "3: 30 pm", "12 / 5", "dec-10". Splits and joins them before anything else reads the text.
    private func preclean(_ s: String) -> String {
        var t = s
        let nums = "one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve"
        let monthsShort = "jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec", monthsFull = "january|february|march|april|june|july|august|september|october|november|december", wdaysAll = "sunday|monday|tuesday|wednesday|thursday|friday|saturday|sun|mon|tues|tue|wed|thurs|thur|thu|fri|sat"
        let rules: [(String, String)] = [
            (#"\b(in|at|on|by)(?=(?:\#(nums))\b)"#, "$1 "),
            (#"\b(next|this|last|coming)(?=(?:\#(wdaysAll)|weekend|week|month)\b)"#, "$1 "),
            (#"\b(\#(monthsShort)|\#(monthsFull)|tmrw|tmr|tomorrow|frday|fryday|satday|mnday|wensday|thrusday|\#(wdaysAll))(?=\d)"#, "$1 "),
            (#"(?<=\d)(?=(?:\#(monthsShort))[a-z]*\b)"#, " "),
            (#"(\d):\s+(\d)"#, "$1:$2"), (#"(\d)\s+:(\d)"#, "$1:$2"), (#"\b(\d{1,2})\s*/\s+(\d{1,2})\b"#, "$1/$2"), (#"\b(\d{1,2})\s+/\s*(\d{1,2})\b"#, "$1/$2"),
            (#"\b(\#(monthsShort)|\#(monthsFull))\.?\s*-\s*(\d{1,2})\b"#, "$1 $2"), (#"\b(\d{1,2})\s*-\s*(\#(monthsShort)|\#(monthsFull))\b"#, "$1 $2"),
        ]
        for (p, r) in rules { t = t.replacingOccurrences(of: p, with: r, options: .regularExpression) }
        return t
    }

    private func normalize(_ s: String) -> String {
        var t = " " + (Ablation.on("spoken") ? SpokenNumbers.normalize(Ablation.on("preclean") ? preclean(s.lowercased()) : s.lowercased()) : (Ablation.on("preclean") ? preclean(s.lowercased()) : s.lowercased())).replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "") + " "
        let subs: [(String, String)] = [
            ("tmrw", "tomorrow"), ("tmr", "tomorrow"), ("2morrow", "tomorrow"), ("tomorow", "tomorrow"), ("2moro", "tomorrow"),
            ("tmw", "tomorrow"),  ("tmmrw", "tomorrow"),
            ("tonite", "tonight"), ("aftn", "afternoon"), ("afternoon", "afternoon"),
            ("a.m.", "am"), ("p.m.", "pm"), ("noon", "noon"),
        ]
        for (a, b) in subs { t = t.replacingOccurrences(of: a, with: b) }
        // Whole-word phone slang ("tn", "wknd", "nxt wk"); word boundaries so "attn" and "network" are untouched.
        let slang: [(String, String)] = [
            (#"\bweds\b"#, "wednesday"), (#"\brn\b"#, "today"), (#"\bright now\b"#, "today"),
            (#"(\d(?::\d{2})?\s*(?:am|pm)?)\s*(?:gmt|utc|est|edt|cst|cdt|pst|pdt|cet|cest|bst|ist|pt|et|ct)\b"#, "$1"),
            (#"\bfollowing\s+(?=(?:sun|mon|tue|tues|wed|thu|thur|thurs|fri|sat)[a-z]*\b)"#, "next "),
            (#"\btn\b"#, "tonight"), (#"\bwk ?ends?\b"#, "weekend"), (#"\bwknds?\b"#, "weekend"), (#"\bwks?\b"#, "week"),
            (#"\bnxt\b"#, "next"), (#"\b(?:after|within)\s+(?=(?:a|an|\d{1,3})\s*(?:day|days|week|weeks|month|months)\b)"#, "in "), (#"\b(a|an|\d{1,3})\s*(day|days|week|weeks|month|months)\s+later\b"#, "in $1 $2"), (#"between\s+(\d{1,2}(?::\d{2})?\s*(?:am|pm)?)\s+and\s+(\d{1,2}(?::\d{2})?\s*(?:am|pm))"#, "$1 to $2"),
            // "745-945", "745-9pm": a range of compact three-digit times ("7:45"); four-digit pairs ("0900-1030") stay military times, and a phone number ("555-1234") is not a range.
            (#"\b([1-9])([0-5]\d)(\s*(?:am|pm)?\s*(?:-|–|to|until|till)\s*)([1-9])([0-5]\d)\b(?!\d)"#, "$1:$2$3$4:$5"),
            (#"\b([1-9])([0-5]\d)(\s*(?:am|pm)?\s*(?:-|–|to|until|till)\s*)(1[0-2])([0-5]\d)(\s*(?:am|pm)\b)"#, "$1:$2$3$4:$5$6"),
            (#"\b([1-9])([0-5]\d)(\s*(?:am|pm)?\s*(?:-|–|to|until|till)\s*\d{1,2}(?::\d\d)?\s*(?:am|pm)\b)"#, "$1:$2$3"),
            (#"\b(\d{1,2})\.(\d{2})\s*(am|pm)\b"#, "$1:$2 $3"), (#"\b(\d{1,2})([0-5]\d)\s*(am|pm)\b"#, "$1:$2 $3"),
            (#"\b(\d{1,2})\s+clock\b"#, "$1 oclock"), (#"\btwos\s?day\b"#, "tuesday"),
            (#"\b(?:wensday|wendsday|wedensday|wednsday|wensdy)\b"#, "wednesday"), (#"\b(?:thrusday|thursdy|thurday|thusday)\b"#, "thursday"),
            (#"\b(?:fryday|firday|firiday)\b"#, "friday"), (#"\b(?:satarday|saterday|saturdy|satday)\b"#, "saturday"), (#"\b(?:frday|fryda|firday)\b"#, "friday"), (#"\b(?:mnday|mondy|moday)\b"#, "monday"), (#"\bsundy\b"#, "sunday"), (#"\b(?:wedsday|wdnesday)\b"#, "wednesday"), (#"\b(?:tuseday|tuesdy|teusday)\b"#, "tuesday"), (#"\barvo\b"#, "afternoon"), (#"([a-z])\s+pm\b"#, "$1 afternoon"), (#"\blunch ?time\b"#, "lunchtime"), (#"(\d)\s*-?ish\b"#, "$1"), (#"\bthis wknd\b"#, "this weekend"), (#"\bmnth\b"#, "month"),
        ]
        if Ablation.on("slang") { for (p, r) in slang { t = t.replacingOccurrences(of: p, with: r, options: .regularExpression) } }
        // Number words (one to twelve) only where they are clearly part of a time or an offset, so "one on one" is untouched.
        let w = "one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve"
        let digits = ["one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6", "seven": "7", "eight": "8", "nine": "9", "ten": "10", "eleven": "11", "twelve": "12"]
        func swapWords(_ pattern: String) {
            guard let re = try? NSRegularExpression(pattern: pattern) else { return }
            let ns = t as NSString
            for m in re.matches(in: t, range: NSRange(location: 0, length: ns.length)).reversed() where m.numberOfRanges > 1 {
                let r = m.range(at: 1)
                if let d = digits[ns.substring(with: r)] { t = (t as NSString).replacingCharacters(in: r, with: d) }
            }
        }
        swapWords(#"\b(?:half|quarter)\s+(?:past|to)\s+(\#(w))\b"#)
        swapWords(#"\b(\#(w))(?=\s*o\s?clock)"#)
        swapWords(#"\b(\#(w))(?=\s+in the (?:morning|afternoon|evening))"#)
        swapWords(#"\bat\s+(\#(w))(?=\s*(?:am|pm)\b)"#)
        swapWords(#"\bin\s+(\#(w))(?=\s+(?:day|days|week|weeks|month|months|hour|hours|minute|minutes|min|mins)\b)"#)
        swapWords(#"\b(\#(w))(?=\s+(?:day|days|week|weeks)\s+from\b)"#)
        return Ablation.on("typos") ? fixTypos(t) : t
    }

    /// Repairs one-letter typos and transpositions in weekday words ("thrus", "tuesdy", "fryday").
    private func fixTypos(_ text: String) -> String {
        let names = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "tues", "thur", "thurs", "wednes"]
        guard let re = try? NSRegularExpression(pattern: "[a-z]{4,}") else { return text }
        let ns = text as NSString
        var out = text
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let w = ns.substring(with: m.range)
            if names.contains(w) { continue }
            let near = names.filter { Self.osa(w, $0) == 1 }
            if let hit = near.first, Set(near.map { $0.prefix(3) }).count == 1 {       // a typo that is one edit from two different days ("tursday") is left alone
                out = (out as NSString).replacingCharacters(in: m.range, with: hit)
            } else if (6...9).contains(w.count), w.hasPrefix("t"), w != "tomorrow", Self.osa(w, "tomorrow") <= 2 {
                out = (out as NSString).replacingCharacters(in: m.range, with: "tomorrow")      // "tomorow", "tommorrow", "tomoro", "tmorrow"
            } else if w.count >= 6, let hit = ["january", "february", "september", "october", "november", "december"].first(where: { Self.osa(w, $0) <= (w.count >= 7 ? 2 : 1) && w != $0 }) {
                out = (out as NSString).replacingCharacters(in: m.range, with: hit)       // "decmber", "feburary"
            }
        }
        return out
    }

    /// Optimal string alignment distance (edits and adjacent transpositions).
    private static func osa(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if abs(x.count - y.count) > 2 { return 99 }
        var d = [[Int]](repeating: [Int](repeating: 0, count: y.count + 1), count: x.count + 1)
        for i in 0...x.count { d[i][0] = i }
        for j in 0...y.count { d[0][j] = j }
        for i in stride(from: 1, through: x.count, by: 1) {
            for j in stride(from: 1, through: y.count, by: 1) {
                let c = x[i - 1] == y[j - 1] ? 0 : 1
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + c)
                if i > 1, j > 1, x[i - 1] == y[j - 2], x[i - 2] == y[j - 1] { d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1) }
            }
        }
        return d[x.count][y.count]
    }

    // MARK: public
    /// `context` is the full input. It only supplies hints ("tonight", "morning") for bare hours; it never supplies a date.
    /// Resolves the date phrase and the time phrase each on its own, so digits in one cannot be read as part of the other
    /// ("10th of dec" + "1 afternoon" must not become "dec 1"), and merges them; falls back to reading them joined.
    public func resolve(_ phrases: [String?], context: String? = nil) -> Resolved {
        // "dec 5 next year", "feb 29 next year": the year is stated, so the date belongs to next year, not to the next time that month and day come round.
        let yearWords = #"\b(?:next|the following) year\b"#
        if Ablation.on("next-year"), let idx = phrases.firstIndex(where: { $0?.range(of: yearWords, options: [.regularExpression, .caseInsensitive]) != nil }),
           phrases[idx]?.range(of: #"\b(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\b|\d{1,2}\s*[/\-]\s*\d{1,2}"#, options: [.regularExpression, .caseInsensitive]) != nil {
            var stripped = phrases
            stripped[idx] = phrases[idx]!.replacingOccurrences(of: yearWords, with: "", options: [.regularExpression, .caseInsensitive]).trimmingCharacters(in: .whitespaces)
            var r = resolveSplit(stripped, context: context)
            if let d = r.day {
                let thisYear = calendar.component(.year, from: now)
                let c = calendar.dateComponents([.year, .month, .day], from: d)
                if c.year == thisYear, let m = c.month, let dd = c.day {
                    if let shifted = calendar.date(from: DateComponents(year: thisYear + 1, month: m, day: dd)), calendar.component(.month, from: shifted) == m, calendar.component(.day, from: shifted) == dd {
                        r.day = shifted
                        r.flags.removeAll { if case .pastTime = $0 { return true }; return false }
                    }
                } else if c.year == thisYear + 1 || c.year! > thisYear + 1, let m = c.month, let dd = c.day, m == 2, dd == 29, !isLeap(thisYear + 1) {
                    // Feb 29 does not exist next year: the app asks instead of quietly moving it to the next leap year.
                    let feb28 = calendar.date(from: DateComponents(year: thisYear + 1, month: 2, day: 28)), mar1 = calendar.date(from: DateComponents(year: thisYear + 1, month: 3, day: 1))
                    r.flags.append(.vagueDay(text: "Feb 29 (there is none in \(thisYear + 1))", candidates: [feb28, mar1, d].compactMap { $0 }.map { cand($0) }))
                }
            }
            return r
        }
        return resolveSplit(phrases, context: context)
    }

    private func isLeap(_ y: Int) -> Bool { (y % 4 == 0 && y % 100 != 0) || y % 400 == 0 }

    private func resolveSplit(_ phrases: [String?], context: String? = nil) -> Resolved {
        let given = phrases.compactMap { $0 }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if Ablation.on("split-resolve"), given.count == 2 {
            let ctx = context ?? given.joined(separator: " ")
            let a = resolveJoined([given[0]], context: ctx), b = resolveJoined([given[1]], context: ctx)
            let bUnparsed = b.flags.contains { if case .unparsed = $0 { return true }; return false }
            if a.day != nil, b.time != nil, !bUnparsed {
                var out = Resolved()
                out.day = a.day; out.time = b.time; out.end = b.end
                out.flags = a.flags.filter { $0.isDayQuestion } + b.flags.filter { !$0.isDayQuestion }
                if let day = out.day, day == today, let time = out.time {
                    let nowHM = calendar.dateComponents([.hour, .minute], from: now)
                    if time.minutes <= (nowHM.hour ?? 0) * 60 + (nowHM.minute ?? 0) { out.flags.append(.pastTime(candidates: [cand(addDays(1, to: today))])) }
                }
                return out
            }
        }
        return resolveJoined(phrases, context: context)
    }

    func resolveJoined(_ phrases: [String?], context: String? = nil) -> Resolved {
        let raw = phrases.compactMap { $0 }.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        var out = Resolved()
        if raw.isEmpty { return out }
        let t = normalize(raw)
        var usedTimeWordForDay = false

        // ---- time ----
        let hintText = context.map { normalize($0) } ?? t
        let eveningHint = t.contains("tonight") || t.contains("evening") || t.contains("afternoon") || (t.range(of: #"\bnight\b"#, options: .regularExpression) != nil) || hintText.contains("tonight") || hintText.contains("evening") || hintText.contains("afternoon") || (hintText.range(of: #"\bnight\b"#, options: .regularExpression) != nil)
        let morningHint = t.contains("morning") || hintText.contains("morning")
        let pmContext = hintText.range(of: #"\b(dinner|supper|tea|pub|drinks|cocktails|happy hour|party|movie|concert|show|night|date night|bedtime|study group|study session|club|rehearsal|recital|game night|barbecue|bbq|potluck|reservation|reservations)\b"#, options: .regularExpression) != nil
        let amContext = hintText.range(of: #"\b(breakfast|brunch|standup|stand-up|commute|wake up|wake-up|alarm|sunrise|drop off the kids|drop-off|school bus|bus stop|paper route|opening shift|early shift)\b"#, options: .regularExpression) != nil
        func bare(_ h: Int, _ mi: Int) {
            // "at 9": evening words mean pm, morning words mean am, 12 is noon, otherwise ask.
            if h == 12 { out.time = HM(12, mi); return }
            if pmContext && !amContext && !morningHint { out.time = HM(h % 12 + 12, mi); return }
            if amContext && !pmContext && !eveningHint { out.time = HM(h % 12, mi); return }
            if eveningHint { out.time = HM(h % 12 + 12, mi); return }
            if morningHint { out.time = HM(h % 12, mi); return }
            let guess = (h >= 1 && h <= 6) ? h + 12 : h
            out.time = HM(guess, mi)
            out.flags.append(.bareTime(candidates: [
                Candidate(label: formatTime(HM(h % 12, mi)), time: HM(h % 12, mi)),
                Candidate(label: formatTime(HM(h % 12 + 12, mi)), time: HM(h % 12 + 12, mi)),
            ]))
        }
        /// A clock hour typed without am/pm: hour 13+ is already 24-hour; "morning" means am; afternoon, evening and night mean pm; otherwise ask.
        func clock(_ h: Int, _ mi: Int) {
            if h >= 13 { out.time = HM(h, mi); return }
            if h == 12 { out.time = HM(morningHint && !eveningHint ? 0 : 12, mi); return }
            if morningHint && !eveningHint { out.time = HM(h, mi); return }
            if eveningHint { out.time = HM(h + 12, mi); return }
            bare(h, mi)
        }
        func to24(_ h: Int, _ ap: String) -> Int { h == 12 ? (ap == "am" ? 0 : 12) : (ap == "pm" ? h + 12 : h) }

        func apm(_ x: String) -> String { x.hasPrefix("p") ? "pm" : (x.hasPrefix("a") ? "am" : "") }
        if let (dep, arr) = departureAndArrival(in: t) {
            out.time = dep; out.end = arr
        } else if let m = match(#"\b(\d{1,2})(?::(\d{2}))?\s*(am|pm|a|p)?(?![a-z])\s*(?:-|–|to|until|till)\s*(\d{1,2})(?::(\d{2}))?\s*(am|pm|a|p)(?![a-z])"#, in: t),
           let h1 = Int(m[1]), let h2 = Int(m[4]), h1 >= 1, h1 <= 12, h2 >= 1, h2 <= 12 {
            // a range: "9-10am", "3 to 4pm", "9am to 1pm", "7p-7a" (an end before the start runs past midnight)
            let m1 = Int(m[2]) ?? 0, m2 = Int(m[5]) ?? 0
            let endAP = apm(m[6]), startAP = apm(m[3])
            let end24 = to24(h2, endAP)
            var start24 = to24(h1, startAP.isEmpty ? endAP : startAP)
            if startAP.isEmpty, start24 * 60 + m1 >= end24 * 60 + m2 { start24 = to24(h1, endAP == "pm" ? "am" : "pm") }
            out.time = HM(start24, m1); out.end = HM(end24, m2)
        } else if let lp = phrases.compactMap({ $0 }).last.map({ normalize($0) }),
                  let m = match(#"^\s*(?:at\s+|from\s+)?(\d{1,2})(?::(\d{2}))?\s*(?:-|–|to|until|till)\s*(\d{1,2})(?::(\d{2}))?\s*$"#, in: lp),
                  let h1 = Int(m[1]), let h2 = Int(m[3]), h1 >= 1, h1 <= 12, h2 >= 1, h2 <= 12 {
            // a range with no am/pm ("4-5", "9 to 10:30"): infer the period from hints, else from the hour
            let m1 = Int(m[2]) ?? 0, m2 = Int(m[4]) ?? 0
            let pm: Bool
            if h1 == 12 { pm = true } else if eveningHint { pm = true } else if morningHint { pm = false } else { pm = h1 <= 7 }
            let s24 = h1 == 12 ? 12 : (pm ? h1 + 12 : h1)
            var e24 = h2 == 12 ? 12 : (pm ? h2 + 12 : h2)
            if e24 * 60 + m2 <= s24 * 60 + m1 { e24 = (e24 + 12) % 24 }
            out.time = HM(s24, m1); out.end = HM(e24, m2)
        } else if let m = match(#"\bin\s+(a|an|\d{1,3})\s*(min|mins|minute|minutes|hr|hrs|hour|hours)\b"#, in: t) {
            let n = Int(m[1]) ?? 1
            var target = now.addingTimeInterval(Double(m[2].hasPrefix("h") ? n * 60 : n) * 60)
            // Times keep only hours and minutes, so round UP to the next whole minute: rounding down made "in 1 min" land up to a minute early,
            // and by the time the sentence was parsed and saved that minute could already be over, so the reminder never fired.
            let secs = calendar.component(.second, from: target)
            if secs > 0 { target = target.addingTimeInterval(Double(60 - secs)) }
            let c = calendar.dateComponents([.hour, .minute], from: target)
            out.time = HM(c.hour ?? 0, c.minute ?? 0)
            out.day = calendar.startOfDay(for: target)
        } else if let m = match(#"\b([01]\d|2[0-3])([0-5]\d)\s*(?:hrs|hours|h)?\s*(?:-|–|to|until|till)\s*([01]\d|2[0-3])([0-5]\d)\s*(?:hrs|hours|h)?\b"#, in: t) {
            // military-style range: "1500-2330", "0900 to 0930"
            out.time = HM(Int(m[1]) ?? 0, Int(m[2]) ?? 0); out.end = HM(Int(m[3]) ?? 0, Int(m[4]) ?? 0)
        } else if let m = match(#"\b([01]\d|2[0-3])([0-5]\d)\s*(?:hrs|hours|h)\b|\b(0[0-9])([0-5]\d)\b(?!\s*[-/.]\s*\d)"#, in: t) {
            // "1900 hrs", "0930"
            let h = Int(m[1].isEmpty ? m[3] : m[1]) ?? 0, mi = Int(m[2].isEmpty ? m[4] : m[2]) ?? 0
            out.time = HM(h, mi)
        } else if let m = match(#"(?:\b(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sept(?:ember)?|sep|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?|mon|tue|wed|thu|fri|sat|sun|today|tomorrow|tonight|at)[a-z]*\.?|\b\d{1,2}(?:st|nd|rd|th)?|\b\d{1,2}[/.]\d{1,2})\s+(?:at\s+)?(1[3-9]|2[0-3])(00|15|30|45)\b(?![\d:]|\s*(?:am|pm))"#, in: t) {
            // "6 dec 1800", "3/12 1600": a four-digit 24-hour time right after a date word
            out.time = HM(Int(m[1]) ?? 0, Int(m[2]) ?? 0)
        } else if let m = match(#"\b([01]?\d|2[0-3]):([0-5]\d)\s*(?:-|–|to|until|till)\s*([01]?\d|2[0-3]):([0-5]\d)\b"#, in: t), m[1].hasPrefix("0") || (Int(m[1]) ?? 0) >= 13 || (Int(m[3]) ?? 0) >= 13 {
            // a 24-hour range: "10:00 to 13:00", "17:30-19:00"
            out.time = HM(Int(m[1]) ?? 0, Int(m[2]) ?? 0); out.end = HM(Int(m[3]) ?? 0, Int(m[4]) ?? 0)
        } else if let m = match(#"(?<![\d:])\b(1[0-2]|[1-9]):([0-5]\d)\s*(?:-|–|to|until|till)\s*(1[0-2]|[1-9]):([0-5]\d)\b(?!\s*(?:am|pm))"#, in: t),
                  let h1 = Int(m[1]), let h2 = Int(m[3]) {
            // "2:30-4:00", "11:00-12:30" with no am or pm: pick the period the way a bare hour is picked, keep the end after the start
            let m1 = Int(m[2]) ?? 0, m2 = Int(m[4]) ?? 0
            let pm: Bool = eveningHint ? true : (morningHint ? false : (h1 == 12 || h1 <= 7))
            let s24 = h1 == 12 ? (pm ? 12 : 0) : (pm ? h1 + 12 : h1)
            var e24 = h2 == 12 ? 12 : (pm ? h2 + 12 : h2)
            if e24 * 60 + m2 <= s24 * 60 + m1 { e24 = (e24 + 12) % 24 }
            out.time = HM(s24, m1); out.end = HM(e24, m2)
        } else if let m = match(#"\b(half|quarter)\s+(past|to)\s+(\d{1,2})\b"#, in: t), let h0 = Int(m[3]), h0 >= 1, h0 <= 12 {
            // "half past 9" = 9:30, "quarter past 9" = 9:15, "quarter to 5" = 4:45
            let past = m[2] == "past"
            let mins = m[1] == "half" ? 30 : (past ? 15 : 45)
            let hh = past ? h0 : (h0 == 1 ? 12 : h0 - 1)
            clock(hh, mins)
        } else if let m = match(#"(?<![\d:])\b(\d{1,2})\s*o\s?clock\b"#, in: t), let h0 = Int(m[1]), h0 >= 1, h0 <= 12 {
            clock(h0, 0)
        } else if let m = match(#"(?<![\d:])\b(\d{1,2})\s+in the\s+(morning|afternoon|evening|night)\b"#, in: t), let h0 = Int(m[1]), h0 >= 1, h0 <= 12 {
            clock(h0, 0)
        } else if let m = match(#"(?<!(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]{0,6} )(?<![\d:/.-])\b(\d{1,2})\s+(morning|afternoon|evening|night)\b"#, in: t), let h0 = Int(m[1]), h0 >= 1, h0 <= 12 {
            clock(h0, 0)       // "7 evening", "4 afternoon"
        } else if let m = match(#"\blate\s+(\d{1,2})\b(?![:\d]|\s*(?:am|pm))"#, in: t), let h0 = Int(m[1]), h0 >= 6, h0 <= 12 {
            out.time = HM(h0 % 12 + 12, 0)      // "tonight late 11"
        } else if let m = match(#"\b(?:at|around)\s+(1[0-2]|[1-9])([0-5]\d)\b(?!\s*(?:am|pm|\d|:))"#, in: t), let h0 = Int(m[1]) {
            bare(h0, Int(m[2]) ?? 0)            // "at 1015"
        } else if let m = match(#"\baround\s+(\d{1,2})\b(?![:\d]|\s*(?:am|pm))"#, in: t), let h0 = Int(m[1]), h0 >= 1, h0 <= 12 {
            bare(h0, 0)                         // "around 11" (from "11ish")
        } else if let m = match(#"\b(\d{1,2}):([0-5]\d)\s+in the\s+(?:morning|afternoon|evening)\b"#, in: t), let h0 = Int(m[1]), h0 >= 1, h0 <= 12 {
            clock(h0, Int(m[2]) ?? 0)     // "5:40 in the morning"
        } else if let m = match(#"\b(?:morning|afternoon|evening|tonight|night)\s+(\d{1,2})(?::(\d{2}))?\b(?![\d:]|\s*(?:am|pm)\b)"#, in: t), let h0 = Int(m[1]), h0 >= 1, h0 <= 12 {
            clock(h0, Int(m[2]) ?? 0)     // "tmrw morning 10"
        } else if let m = match(#"\b(\d{1,2})(?::(\d{2}))?\s*(am|pm)\b"#, in: t) {
            var h = Int(m[1]) ?? 0; let mi = Int(m[2]) ?? 0
            if h == 12 { h = m[3] == "am" ? 0 : 12 } else if m[3] == "pm" { h += 12 }
            if h < 24 && mi < 60 { out.time = HM(h, mi) }
        } else if let m = match(#"\b(\d{1,2})(?::(\d{2}))?\s*([ap])\b"#, in: t), let h0 = Int(m[1]), h0 >= 1, h0 <= 12 {
            let mi = Int(m[2]) ?? 0
            let h = h0 == 12 ? (m[3] == "a" ? 0 : 12) : (m[3] == "p" ? h0 + 12 : h0)
            if mi < 60 { out.time = HM(h, mi) }
        } else if match(#"\b(?:noon|midday)\b"#, in: t) != nil {
            out.time = HM(12, 0)
        } else if match(#"\bmidnight\b"#, in: t) != nil {
            out.time = HM(23, 59)
        } else if match(#"\b(eod|end of (the )?day|cob)\b"#, in: t) != nil {
            out.time = HM(17, 0)
            out.flags.append(.eod(candidates: [
                Candidate(label: "5 PM", time: HM(17, 0)), Candidate(label: "11:59 PM", time: HM(23, 59)),
            ]))
        } else if let m = match(#"\b([01]?\d|2[0-3]):([0-5]\d)\b"#, in: t) {
            let h = Int(m[1]) ?? 0, mi = Int(m[2]) ?? 0
            if h >= 13 || m[1].hasPrefix("0") { out.time = HM(h, mi) } else if h == 11 && mi == 59 { out.time = HM(23, 59) } else { bare(h, mi) }
        } else if let lp = phrases.compactMap({ $0 }).last.map({ normalize($0) }),
                  let m = match(#"^\s*(?:at\s+)?(\d{1,2})(\d{2})\s*$"#, in: lp), let h = Int(m[1]), let mi = Int(m[2]), h <= 23, mi < 60, !(h == 20 && mi == 26) {
            // "1030", "930", "1330": clock time typed without a colon
            if h >= 13 || m[1].hasPrefix("0") { out.time = HM(h, mi) } else { bare(h, mi) }
        } else if let m = match(#"\bat\s+(\d{1,2})\b"#, in: t), let h = Int(m[1]), h >= 1, h <= 12 {
            bare(h, 0)
        } else if let last = phrases.compactMap({ $0 }).last.map({ normalize($0) }), let m = match(#"^\s*(\d{1,2})\s*$"#, in: last), let h = Int(m[1]), h >= 1, h <= 12 {
            bare(h, 0)      // a lone "7" as the time phrase
        } else if let m = match(#"\b(?:mon|tue|wed|thu|fri|sat|sun|today|tomorrow|tonight)[a-z]*\s+(\d{1,2})\s*$"#, in: t), let h = Int(m[1]), h >= 1, h <= 12 {
            bare(h, 0)      // "thurs 6", "sun 2", "tonight 7": a bare hour right after a day word
        } else if let w = [("early morning", HM(6, 0)), ("after dinner", HM(20, 0)), ("after school", HM(15, 30)), ("after work", HM(17, 30)), ("morning", HM(9, 0)), ("afternoon", HM(15, 0)), ("evening", HM(18, 0)),
                           ("tonight", HM(20, 0)), ("lunchtime", HM(12, 30))].first(where: { t.contains($0.0) }).map({ (key: $0.0, value: $0.1) }) {
            out.time = w.value
            out.flags.append(.vagueTime(text: w.key, candidates: [
                Candidate(label: formatTime(w.value), time: w.value),
            ]))
            if w.key == "tonight" { usedTimeWordForDay = true }
        }

        // ---- day ----
        let t0 = today
        func setDay(_ d: Date) { out.day = d }
        /// "dec 3 2025": use the stated year; a date already in the past is left unresolved so the app asks.
        func explicitMonthDay(_ mo: Int, _ d: Int, _ y: Int) {
            if let date = calendar.date(from: DateComponents(year: y, month: mo, day: d)), calendar.component(.day, from: date) == d, date >= t0 { setDay(date) }
        }

        do {
        let t = stripClockTimes(t)    // "14 dec 17:30" must not read as "dec 17"
        if let m = match(#"\b(\d{4})-(\d{2})-(\d{2})\b"#, in: t), let y = Int(m[1]), let mo = Int(m[2]), let d = Int(m[3]),
           let date = calendar.date(from: DateComponents(year: y, month: mo, day: d)) {
            setDay(date)
        } else if let m = match(dayFirst ? #"\b(\d{1,2})[/.-](\d{1,2})[/.-](\d{4}|\d{2})\b|(?<![\w.])(?:(\d{1,2})[/.](\d{1,2})|(0\d)-(0\d|1[0-2]))(?![\d.]|\s*(?:am|pm|:))"# : #"\b(\d{1,2})[/.-](\d{1,2})[/.-](\d{4}|\d{2})\b|\b(\d{1,2})/(\d{1,2})\b"#, in: t),
                  var a = Int([m[1], m[4], m.count > 6 ? m[6] : ""].first { !$0.isEmpty } ?? ""), var b = Int([m[2], m[5], m.count > 7 ? m[7] : ""].first { !$0.isEmpty } ?? "") {
            // numeric date. Locale decides 3/12; a number above 12 settles it either way.
            if dayFirst || a > 12 { swap(&a, &b) }
            let mo = a, d = b
            if mo >= 1, mo <= 12, d >= 1, d <= 31 {
                var y = calendar.component(.year, from: now)
                var explicitYear = false
                if let ys = Int(m[3]), !m[3].isEmpty { y = ys < 100 ? 2000 + ys : ys; explicitYear = true }
                if let date = calendar.date(from: DateComponents(year: y, month: mo, day: d)), calendar.component(.day, from: date) == d {
                    if explicitYear { if date >= t0 { setDay(date) } }
                    else if let md = monthDay(mo, d) { setDay(md) }
                }
            }
        } else if let m = match(#"\b(first|second|third|fourth|last|1st|2nd|3rd|4th)\s+(sunday|sun|monday|mon|tuesday|tues|tue|wednesday|wed|thursday|thurs|thur|thu|friday|fri|saturday|sat)\s+of\s+(?:the\s+)?(next month|this month|jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sept(?:ember)?|sep|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\b"#, in: t),
                  let target = Self.weekdays.first(where: { $0.0 == m[2] })?.1 {
            // "second friday of december", "last monday of the month"
            let nth = ["first": 1, "1st": 1, "second": 2, "2nd": 2, "third": 3, "3rd": 3, "fourth": 4, "4th": 4, "last": -1][m[1]] ?? 1
            let cur = calendar.dateComponents([.year, .month], from: t0)
            var y = cur.year ?? 2026, mo = cur.month ?? 1
            if m[3] == "next month" { mo += 1; if mo > 12 { mo = 1; y += 1 } }
            else if m[3] != "this month", let named = Self.months[String(m[3].prefix(3))] { mo = named; if let c = nthWeekday(year: y, month: mo, weekday: target, nth: nth), c < t0 { y += 1 } }
            if let date = nthWeekday(year: y, month: mo, weekday: target, nth: nth) { setDay(date) }
        } else if let m = match(#"\bnext\s+(?:to\s+next|next)\s+week\b(?:\s+(sunday|sun|monday|mon|tuesday|tues|tue|wednesday|wed|thursday|thurs|thur|thu|friday|fri|saturday|sat)\b)?"#, in: t) {
            // "next to next week tues": the week after next
            let dow = calendar.component(.weekday, from: t0)
            let toMon = (dow == 1 ? 7 : 8 - dow) + 1
            let mon2 = addDays(toMon + 7, to: t0)
            if let target = Self.weekdays.first(where: { $0.0 == m[1] })?.1 { setDay(addDays((target - 2 + 7) % 7, to: mon2)) }
            else { out.day = mon2; out.flags.append(.vagueDay(text: "the week after next", candidates: [cand(mon2), cand(addDays(4, to: mon2))])) }
        } else if let m = match(#"\b(sunday|sun|monday|mon|tuesday|tues|tue|wednesday|wed|thursday|thurs|thur|thu|friday|fri|saturday|sat)\s+after\s+next\b"#, in: t), let target = Self.weekdays.first(where: { $0.0 == m[1] })?.1 {
            let dow = calendar.component(.weekday, from: t0)
            let delta = (target - dow + 7) % 7
            setDay(addDays((delta == 0 ? 7 : delta) + 7, to: t0))
        } else if let m = match(#"\bend of (?:the )?q([1-4])\b"#, in: t), let q = Int(m[1]) {
            // calendar quarters: Q1 ends Mar 31, Q2 Jun 30, Q3 Sep 30, Q4 Dec 31
            let (mo, dd) = [1: (3, 31), 2: (6, 30), 3: (9, 30), 4: (12, 31)][q] ?? (12, 31)
            if let last = monthDay(mo, dd) { out.day = last; out.flags.append(.vagueDay(text: "end of Q\(q)", candidates: [cand(last)])) }
        } else if match(#"\bend of (?:the |this )?year\b"#, in: t) != nil {
            var comps = calendar.dateComponents([.year], from: t0); comps.month = 12; comps.day = 31
            if let last = calendar.date(from: comps) { out.day = last; out.flags.append(.vagueDay(text: "end of year", candidates: [cand(last)])) }
        } else if let dm = match(#"\b(\d{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sept(?:ember)?|sep|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\b"#, in: t), let dmLoc = t.range(of: dm[0]).map({ t.distance(from: t.startIndex, to: $0.lowerBound) }),
                  let mdm = match(#"\b(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sept(?:ember)?|sep|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\.?\s+(\d{1,2})(?:st|nd|rd|th)?\b"#, in: t), let mdLoc = t.range(of: mdm[0]).map({ t.distance(from: t.startIndex, to: $0.lowerBound) }), dmLoc < mdLoc,
                  let mo = Self.months[String(dm[2].prefix(3))], let day = Int(dm[1]), let date = monthDay(mo, day) {
            // "10th dec 11-3": the day written before the month comes first, so the 11 is not the day
            setDay(date)
        } else if let m = match(#"\b(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sept(?:ember)?|sep|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\.?\s+(\d{1,2})(?:st|nd|rd|th)?(?:,?\s+(20\d{2}))?\b"#, in: t),
                  let mo = Self.months[String(m[1].prefix(m[1].hasPrefix("sept") ? 4 : 3))] ?? Self.months[String(m[1].prefix(3))], let d = Int(m[2]) {
            if let y = Int(m[3]), !m[3].isEmpty { explicitMonthDay(mo, d, y) } else if let md = monthDay(mo, d) { setDay(md) }
        } else if let m = match(#"\b(\d{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sept(?:ember)?|sep|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\b"#, in: t),
                  let mo = Self.months[String(m[2].prefix(3))], let d = Int(m[1]) {
            if let md = monthDay(mo, d) { setDay(md) }
        } else if let m = match(#"\b(a|an|\d{1,3})\s*(?:week|weeks)\s+(?:from|on|after)\s+(?:next\s+|this\s+)?(sunday|sun|monday|mon|tuesday|tues|tue|wednesday|wed|thursday|thurs|thur|thu|friday|fri|saturday|sat)\b"#, in: t),
                  let target = Self.weekdays.first(where: { $0.0 == m[2] })?.1 {
            // "a week from friday", "2 weeks on friday": the coming weekday, then whole weeks later
            let dow = calendar.component(.weekday, from: t0)
            let n = Int(m[1]) ?? 1
            setDay(addDays((target - dow + 7) % 7 + 7 * n, to: t0))
        } else if let m = match(#"\b(a|an|\d{1,3})\s*(day|days|week|weeks)\s+from\s+(today|tomorrow|now)\b"#, in: t) {
            let n = Int(m[1]) ?? 1
            let base = m[3] == "tomorrow" ? 1 : 0
            setDay(addDays(base + (m[2].hasPrefix("w") ? 7 * n : n), to: t0))
        } else if match(#"\b(?:day )?after tomorrow\b"#, in: t) != nil {
            setDay(addDays(2, to: t0))
        } else if match(#"\btomorrow\b"#, in: t) != nil {
            setDay(addDays(1, to: t0))
        } else if match(#"\b(today|tonight|this (?:morning|afternoon|evening))\b"#, in: t) != nil || usedTimeWordForDay {
            setDay(t0)
        } else if let m = match(#"\bin\s+(a|an|\d{1,3})\s*(day|days|week|weeks|wk|wks|month|months)\b"#, in: t) {
            let n = Int(m[1]) ?? 1
            let unit = m[2]
            if unit.hasPrefix("day") { setDay(addDays(n, to: t0)) }
            else if unit.hasPrefix("w") { setDay(addDays(7 * n, to: t0)) }
            else { setDay(calendar.date(byAdding: .month, value: n, to: t0) ?? t0) }
        } else if match(#"\b(this )?weekend\b"#, in: t) != nil {
            let dow = calendar.component(.weekday, from: t0)
            let toSat = (7 - dow + 7) % 7
            let sat = addDays(toSat == 0 && dow == 7 ? 0 : toSat, to: t0)
            out.day = sat
            out.flags.append(.weekend(candidates: [cand(sat), cand(addDays(1, to: sat))]))
        } else if match(#"\bnext week\b"#, in: t) != nil {
            let dow = calendar.component(.weekday, from: t0)
            let toMon = (dow == 1 ? 7 : 8 - dow) + 1          // weeks start on Sunday: next week's Monday is after the coming Sunday
            let mon = addDays(toMon, to: t0)
            out.day = mon
            out.flags.append(.vagueDay(text: "next week", candidates: [cand(mon), cand(addDays(4, to: mon))]))
        } else if match(#"\b(end of (the )?month|eom|last day of (the )?month)\b"#, in: t) != nil {
            let r = calendar.range(of: .day, in: .month, for: t0)!
            var comps = calendar.dateComponents([.year, .month], from: t0); comps.day = r.count
            let last = calendar.date(from: comps) ?? t0
            out.day = last
            out.flags.append(.vagueDay(text: "end of month", candidates: [cand(last)]))
        } else if let m = match(#"\b(christmas eve|xmas eve|christmas day|xmas day|christmas|xmas|new years eve|new year eve|nye|new years day|new year day|new years|halloween|valentines day|valentines)\b"#, in: t) {
            let h: [String: (Int, Int)] = ["christmas eve": (12, 24), "christmas day": (12, 25), "christmas": (12, 25), "new years eve": (12, 31), "new year eve": (12, 31), "nye": (12, 31), "xmas eve": (12, 24), "xmas day": (12, 25), "xmas": (12, 25), "new year day": (1, 1),
                                          "new years day": (1, 1), "new years": (1, 1), "halloween": (10, 31), "valentines day": (2, 14), "valentines": (2, 14)]
            if let (mo, d) = h[m[1]], let md = monthDay(mo, d) { setDay(md) }
        } else if let m = match(#"\b(\d{1,2})(?:st|nd|rd|th)\b"#, in: t), let d = Int(m[1]), d >= 1, d <= 31 {
            // the next month (counting this one) that has a day d on or after today ("the 31st" skips 30-day months)
            for add in 0...12 {
                guard let first = calendar.date(byAdding: .month, value: add, to: calendar.date(from: calendar.dateComponents([.year, .month], from: t0)) ?? t0),
                      let rng = calendar.range(of: .day, in: .month, for: first), d <= rng.count else { continue }
                var comps = calendar.dateComponents([.year, .month], from: first); comps.day = d
                if let date = calendar.date(from: comps), date >= t0 { setDay(date); break }
            }
        } else if let m = match(#"\b(sunday|sun|monday|mon|tuesday|tues|tue|wednesday|wed|thursday|thurs|thur|thu|friday|fri|saturday|sat)\s+or\s+(sunday|sun|monday|mon|tuesday|tues|tue|wednesday|wed|thursday|thurs|thur|thu|friday|fri|saturday|sat)\b"#, in: t),
                  let a = Self.weekdays.first(where: { $0.0 == m[1] })?.1, let b = Self.weekdays.first(where: { $0.0 == m[2] })?.1 {
            // "wed or thu": two possible days, so the app asks which
            let dow = calendar.component(.weekday, from: t0)
            let da = addDays((a - dow + 7) % 7, to: t0), db = addDays((b - dow + 7) % 7, to: t0)
            out.day = da
            out.flags.append(.vagueDay(text: "\(m[1]) or \(m[2])", candidates: [cand(da), cand(db)]))
        } else if let m = match(#"\b(next|this|coming)?\s*(sunday|sun|monday|mon|tuesday|tues|tue|wednesday|wed|thursday|thurs|thur|thu|friday|fri|saturday|sat)\b"#, in: t),
                  let target = Self.weekdays.first(where: { $0.0 == m[2] })?.1 {
            let dow = calendar.component(.weekday, from: t0)
            let delta = (target - dow + 7) % 7
            let mod = m[1]
            if mod == "next", delta == 0 {
                // "next tuesday" said on a Tuesday means a week from today: the other reading (today) is not "next", and +14 is not what anyone means.
                setDay(addDays(7, to: t0))
            } else if mod == "next" {
                let first = delta == 0 ? 7 : delta
                let firstDate = addDays(first, to: t0), secondDate = addDays(first + 7, to: t0)
                let sameWeek = calendar.isDate(firstDate, equalTo: t0, toGranularity: .weekOfYear)
                out.day = sameWeek ? secondDate : firstDate
                out.flags.append(.weekdayNext(candidates: [cand(firstDate), cand(secondDate)]))
            } else if mod == "this" || mod == "coming" {
                setDay(addDays(delta, to: t0))
            } else if delta == 0 {
                out.day = t0
                out.flags.append(.weekdaySame(candidates: [cand(t0), cand(addDays(7, to: t0))]))
            } else {
                setDay(addDays(delta, to: t0))
            }
        } else if match(#"\b(eow|end of (the )?week)\b"#, in: t) != nil {
            let dow = calendar.component(.weekday, from: t0)
            let fri = addDays((6 - dow + 7) % 7, to: t0)
            out.day = fri
            out.flags.append(.vagueDay(text: "end of week", candidates: [cand(fri)]))
        }

        }
        // ---- past check ----
        if let day = out.day, let time = out.time, day == t0 {
            let nowHM = calendar.dateComponents([.hour, .minute], from: now)
            if time.minutes <= (nowHM.hour ?? 0) * 60 + (nowHM.minute ?? 0) {
                out.flags.append(.pastTime(candidates: [cand(addDays(1, to: t0))]))
            }
        }

        // ---- nothing found ----
        if out.day == nil && out.time == nil && out.flags.isEmpty {
            out.flags.append(.unparsed(raw))
        }
        return out
    }

    /// Removes clock-time expressions so their digits are never mistaken for a day of the month. Days written next to a month
    /// ("feb 21 in the morning", "21 feb at ...") are protected first so the strip cannot eat them.
    private func stripClockTimes(_ s: String) -> String {
        var t = s
        let months = "jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sept(?:ember)?|sep|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?"
        // "5 december 7 in the evening": the number before the month is the day, so the 7 stays a time. Otherwise "feb 21" is the day.
        let dayFirst = #"\b(\d{1,2})((?:st|nd|rd|th)?\s+(?:of\s+)?(?:\#(months))\b)"#
        if t.range(of: dayFirst, options: .regularExpression) != nil {
            t = t.replacingOccurrences(of: dayFirst, with: "zq$1$2", options: .regularExpression)
        } else {
            t = t.replacingOccurrences(of: #"\b(\#(months))\.?\s+(\d{1,2})(?![\d:]|\s*(?:am|pm)\b)"#, with: "$1 zq$2", options: .regularExpression)
        }
        let pats = [#"\b\d{1,2}:\d{2}\s*(?:am|pm|a|p)?\b"#, #"\b\d{1,2}\s*(?:am|pm)\b"#, #"\b\d{1,2}\s*o\s?clock\b"#,
                    #"\b\d{1,2}\s+in the\s+(?:morning|afternoon|evening)\b"#, #"\b(?:half|quarter)\s+(?:past|to)\s+\d{1,2}\b"#]
        for q in pats { t = t.replacingOccurrences(of: q, with: " ", options: .regularExpression) }
        return t.replacingOccurrences(of: "zq", with: "")
    }

    /// "dep 0915 arr 1348", "departs 6:05 AM, arrives 9:12 AM": the two clock times of a trip leg.
    private func departureAndArrival(in t: String) -> (HM, HM)? {
        let strict = match(#"\bdep(?:art(?:s|ure)?)?\.?\s+(?:at\s+)?(\d{1,2}[:.]?\d{2}\s*(?:am|pm)?|\d{1,2}\s*(?:am|pm))(?![\d:]).*?\barr(?:ive|ives|ival)?\.?\s+(?:at\s+)?(\d{1,2}[:.]?\d{2}\s*(?:am|pm)?|\d{1,2}\s*(?:am|pm))(?![\d:])"#, in: t)
        // "departs Dec 19, 2026 6:05 AM, arrives 9:12 AM": a date may sit between the word and the time. A colon or am/pm is required there so "2026" is not a time.
        let loose = #"\bdep(?:art(?:s|ure)?)?\b.{0,30}?(\d{1,2}[:.]\d{2}\s*(?:am|pm)?|\d{1,2}\s*(?:am|pm))(?![\d:]).*?\barr(?:ive|ives|ival)?\b\s*(?:at\s+)?(\d{1,2}[:.]\d{2}\s*(?:am|pm)?|\d{1,2}\s*(?:am|pm))(?![\d:])"#
        guard let m = strict ?? match(loose, in: t), let a = clockToken(m[1]), let b = clockToken(m[2]) else { return nil }
        return (a, b)
    }

    private func clockToken(_ raw: String) -> HM? {
        let s = raw.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ".", with: ":")
        guard let m = match(#"^(\d{1,2}):?(\d{2})?(am|pm)?$"#, in: s), var h = Int(m[1]) else { return nil }
        let mi = Int(m[2]) ?? 0
        guard mi < 60 else { return nil }
        if m[3] == "pm", h < 12 { h += 12 } else if m[3] == "am", h == 12 { h = 0 }
        return h < 24 ? HM(h, mi) : nil
    }

    /// The nth (1...4) or last (-1) occurrence of a weekday (Calendar numbering, Sunday = 1) in the given month.
    private func nthWeekday(year: Int, month: Int, weekday: Int, nth: Int) -> Date? {
        guard let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let n = calendar.range(of: .day, in: .month, for: first)?.count else { return nil }
        let days = (1...n).compactMap { calendar.date(from: DateComponents(year: year, month: month, day: $0)) }.filter { calendar.component(.weekday, from: $0) == weekday }
        return nth == -1 ? days.last : (nth <= days.count ? days[nth - 1] : nil)
    }

    /// The next real occurrence of month/day (Feb 29 skips to a leap year). Nil when the date never exists ("feb 30").
    private func monthDay(_ month: Int, _ day: Int) -> Date? {
        let y = calendar.component(.year, from: now)
        for yr in y...(y + 4) {
            guard let date = calendar.date(from: DateComponents(year: yr, month: month, day: day)),
                  calendar.component(.day, from: date) == day, calendar.component(.month, from: date) == month else { continue }
            if date >= today { return date }
        }
        return nil
    }

    /// Combine a day and a wall-clock time in the resolver's time zone.
    public func combine(day: Date, time: HM) -> Date {
        var c = calendar.dateComponents([.year, .month, .day], from: day)
        c.hour = time.h; c.minute = time.m
        return calendar.date(from: c) ?? day
    }
}
