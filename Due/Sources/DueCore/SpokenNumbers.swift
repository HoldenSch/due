import Foundation

/// Turns spoken or spelled-out numbers and clock phrases into the digit forms the resolver understands:
/// "december third at three thirty p m" -> "december 3rd at 3:30 pm", "twenty to six" -> "5:40", "half six" -> "6:30",
/// "twenty twenty seven" -> "2027", "a fortnight" -> "2 weeks". Voice dictation, British phrasing and people who just type words.
enum SpokenNumbers {
    private static let ones = ["zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
                               "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19]
    private static let tens = ["twenty": 20, "thirty": 30, "forty": 40, "fourty": 40, "fifty": 50, "sixty": 60]
    private static let ordinals = ["first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8, "ninth": 9, "tenth": 10,
                                   "eleventh": 11, "twelfth": 12, "thirteenth": 13, "fourteenth": 14, "fifteenth": 15, "sixteenth": 16, "seventeenth": 17,
                                   "eighteenth": 18, "nineteenth": 19, "twentieth": 20, "thirtieth": 30]

    private static let n1 = "one|two|three|four|five|six|seven|eight|nine"
    private static let teens = "ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen"
    private static let tensRe = "twenty|thirty|forty|fourty|fifty|sixty"
    private static let numWord = "(?:(?:\(tensRe))(?:[\\s-]+(?:\(n1)))?|\(teens)|\(n1)|zero)"
    private static let ord1 = "first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|eleventh|twelfth|thirteenth|fourteenth|fifteenth|sixteenth|seventeenth|eighteenth|nineteenth|twentieth|thirtieth"
    private static let ord = "(?:(?:twenty|thirty)[\\s-]+(?:first|second|third|fourth|fifth|sixth|seventh|eighth|ninth)|\(ord1))"
    private static let month = "jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sept(?:ember)?|sep|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?"

    static func value(ofNumber w: String) -> Int? {
        let parts = w.split(whereSeparator: { $0 == " " || $0 == "-" }).map(String.init)
        if parts.count == 1 { return ones[parts[0]] ?? tens[parts[0]] }
        if parts.count == 2, let t = tens[parts[0]], let u = ones[parts[1]], u >= 1, u <= 9 { return t + u }
        return nil
    }

    static func value(ofOrdinal w: String) -> Int? {
        let parts = w.split(whereSeparator: { $0 == " " || $0 == "-" }).map(String.init)
        if parts.count == 1 { return ordinals[parts[0]] }
        if parts.count == 2, let t = tens[parts[0]], let u = ordinals[parts[1]], u >= 1, u <= 9 { return t + u }
        return nil
    }

    private static func suffix(_ n: Int) -> String {
        if (11...13).contains(n % 100) { return "th" }
        switch n % 10 { case 1: return "st"; case 2: return "nd"; case 3: return "rd"; default: return "th" }
    }

    /// Replaces every match of `pattern` using a closure over its capture groups.
    private static func sub(_ s: String, _ pattern: String, _ f: ([String]) -> String?) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return s }
        let ns = s as NSString
        var out = s
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed() {
            let groups = (0..<m.numberOfRanges).map { i -> String in
                let r = m.range(at: i); return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
            if let rep = f(groups) { out = (out as NSString).replacingCharacters(in: m.range, with: rep) }
        }
        return out
    }

    static func normalize(_ input: String) -> String {
        var s = input
        // Cheap exit: no letters that could start a number word, so nothing to do.
        let lower = s.lowercased()
        let hasWord = lower.range(of: "zero|one|two|three|four|five|six|seven|eight|nine|nint|ten|eleven|twel|teen|twent|thirt|fort|fift|sixt|first|second|third|fourth|fifth|couple|fortnight|half|quarter|ate |to morrow|to day|tu s|wednes |thurs |a m|p m|o clock", options: .regularExpression) != nil
        if !hasWord { return s }
        s = lower

        // dictation habits
        s = s.replacingOccurrences(of: #"\bto morrow\b"#, with: "tomorrow", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\bto day\b"#, with: "today", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\btu\s?s\s?day\b"#, with: "tuesday", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\bwednes\s?day\b"#, with: "wednesday", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\bthurs\s?day\b"#, with: "thursday", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\b([ap])\s+m\b"#, with: "$1m", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\bate\s+(am|pm)\b"#, with: "8 $1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\bo\s+clock\b"#, with: "oclock", options: .regularExpression)

        s = sub(s, #"\boh\s+(\#(n1))\s+hundred\b"#) { g in value(ofNumber: g[1]).map { "0\($0):00" } }
        s = s.replacingOccurrences(of: #"\bhalf an hour\b"#, with: "30 minutes", options: .regularExpression)
        // clock phrases spoken with words: "twenty to six", "quarter past eight", "half six"
        let hourWord = "(?:\(numWord)|\\d{1,2}|noon|midnight)"
        s = sub(s, #"\b(a\s+quarter|quarter|half|\#(numWord))(?:\s+minutes?)?\s+(past|after|to|till)\s+(\#(hourWord))\b"#) { g in
            let minWord = g[1].replacingOccurrences(of: "a ", with: "")
            let mins = minWord == "quarter" ? 15 : minWord == "half" ? 30 : value(ofNumber: minWord)
            let hour = Int(g[3]) ?? value(ofNumber: g[3])
            guard let mins, mins >= 1, mins < 60, let hour, hour >= 1, hour <= 12 else { return nil }
            if g[2] == "past" || g[2] == "after" { return "\(hour):" + String(format: "%02d", mins) }
            let h = hour == 1 ? 12 : hour - 1
            return "\(h):" + String(format: "%02d", 60 - mins)
        }
        s = sub(s, #"\bhalf\s+(\#(numWord)|\d{1,2})\b(?!\s+(?:an|a|of|hour|the))"#) { g in
            guard let hour = Int(g[1]) ?? value(ofNumber: g[1]), hour >= 1, hour <= 12 else { return nil }
            return "\(hour):30"
        }

        // ordinal days
        s = sub(s, #"\b(\#(month))\.?\s+(\#(ord))\b"#) { g in value(ofOrdinal: g[2]).map { "\(g[1]) \($0)\(suffix($0))" } }
        s = sub(s, #"\b(\#(ord))\s+of\s+(\#(month))\b"#) { g in value(ofOrdinal: g[1]).map { "\($0)\(suffix($0)) of \(g[2])" } }
        s = sub(s, #"\bthe\s+(\#(ord))\b(?!\s+(?:floor|half|time|place|thing|one|person|row|week of))"#) { g in value(ofOrdinal: g[1]).map { "the \($0)\(suffix($0))" } }

        // cardinals (two to sixty-nine), left to right so "twenty one" stays one number
        s = sub(s, #"\b\#(numWord)\b"#) { g in value(ofNumber: g[0]).map(String.init) }

        // digit forms: "3 30 pm" -> "3:30 pm", "at 6 30" -> "at 6:30"
        s = s.replacingOccurrences(of: #"\b(\d{1,2})\s+([0-5]\d)\s*(am|pm)\b"#, with: "$1:$2$3", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\b(\d{1,2})\s+([0-5]\d)(\s+in the\s+(?:morning|afternoon|evening))"#, with: "$1:$2$3", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\bat\s+(\d{1,2})\s+([0-5]\d)\b(?!\s*\d)"#, with: "at $1:$2", options: .regularExpression)
        // spoken years: "january 14th 20 27" -> "january 14th 2027"
        s = s.replacingOccurrences(of: #"(\d{1,2}(?:st|nd|rd|th))\s+20\s+(\d{2})\b"#, with: "$1 20$2", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\b((?:\#(month))\s+\d{1,2})\s+20\s+(\d{2})\b"#, with: "$1 20$2", options: .regularExpression)

        // offsets in words
        s = s.replacingOccurrences(of: #"\ba\s+couple\s+(?:of\s+)?(day|days|week|weeks|month|months|hour|hours)\b"#, with: "2 $1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\b(?:a|1)\s+fortnight\b"#, with: "2 weeks", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\bfortnight\b"#, with: "2 weeks", options: .regularExpression)
        return s
    }
}
