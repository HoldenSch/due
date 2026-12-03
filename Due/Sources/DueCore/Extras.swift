import Foundation

/// Details read from the typed text in code, beside the schedule: where, with whom, how long it takes to get there, and the time zone a time was given in.
public struct Extras: Equatable, Sendable {
    public var location: String? = nil
    public var people: [String] = []
    public var travelMin: Int? = nil
}

private let placeStop: Set<String> = ["on", "at", "by", "for", "with", "w", "from", "to", "until", "till", "and", "then", "remind", "because", "so", "but", "tomorrow", "today", "tonight", "tmrw",
    "am", "pm", "sun", "sunday", "mon", "monday", "tue", "tues", "tuesday", "wed", "wednesday", "thu", "thur", "thurs", "thursday", "fri", "friday", "sat", "saturday",
    "jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec", "next", "this", "every", "each", "daily", "weekly", "monthly", "before", "after", "around", "about", "morning", "afternoon", "evening", "night"]
private let notAPlace: Set<String> = ["least", "most", "once", "first", "last", "all", "noon", "midnight", "dawn", "dusk", "night", "lunch", "dinner", "breakfast", "the end", "the same", "the moment", "the latest", "the earliest", "this point", "some point", "any point", "work", "school", "it", "that", "this", "which"]

/// "coffee fri 3pm at Blue Bottle", "@ library", "in room 204", "on zoom" give a location. A time, a day or "at least" never does.
public func detectLocation(_ text: String) -> String? {
    if let re = try? NSRegularExpression(pattern: #"\b(?:on|via)\s+(zoom|teams|google meet|meet|webex|facetime|slack huddle)\b"#, options: .caseInsensitive),
       let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let r = Range(m.range(at: 1), in: text) {
        let v = String(text[r]).lowercased(); return v == "zoom" ? "Zoom" : v == "teams" ? "Teams" : v == "meet" || v == "google meet" ? "Google Meet" : v.capitalized
    }
    if let re = try? NSRegularExpression(pattern: #"\bin\s+((?:the\s+)?(?:room|rm|hall|building|bldg|lab|library|lib|cafe|office|gym|auditorium|lecture hall)(?:\s+[A-Za-z]?\d+[A-Za-z]?)?)\b"#, options: .caseInsensitive),
       let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let r = Range(m.range(at: 1), in: text) {
        return String(text[r]).replacingOccurrences(of: #"^the\s+"#, with: "", options: [.regularExpression, .caseInsensitive]).trimmingCharacters(in: .whitespaces)
    }
    guard let re = try? NSRegularExpression(pattern: #"(?:^|\s)(?:@|at)\s+([^,.;!?()]+)"#, options: .caseInsensitive) else { return nil }
    for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
        guard let r = Range(m.range(at: 1), in: text) else { continue }
        var words: [String] = []
        for raw in String(text[r]).split(separator: " ") {
            let w = String(raw), lw = w.lowercased().trimmingCharacters(in: .punctuationCharacters)
            if placeStop.contains(lw) || lw.range(of: #"^\d{1,2}(?::\d{2})?(?:am|pm|a|p)?$"#, options: .regularExpression) != nil && !words.isEmpty { break }
            if words.isEmpty && (lw.range(of: #"^\d"#, options: .regularExpression) != nil || notAPlace.contains(lw) || placeStop.contains(lw)) { break }
            words.append(w)
            if words.count == 4 { break }
        }
        var name = words.joined(separator: " ")
        if name.lowercased().hasPrefix("the ") { name = String(name.dropFirst(4)) }
        if !name.isEmpty, !notAPlace.contains(name.lowercased()), name.count >= 2 { return name.split(separator: " ").map { $0.first?.isLowercase == true && name == name.lowercased() ? $0.prefix(1).uppercased() + $0.dropFirst() : String($0) }.joined(separator: " ") }
    }
    return nil
}

private let notAPerson: Set<String> = ["the", "my", "a", "an", "extra", "some", "no", "all", "our", "his", "her", "their", "your", "friends", "friend", "family", "team", "lab", "group", "everyone", "anyone", "cheese", "milk",
    "cream", "sugar", "lunch", "dinner", "breakfast", "it", "that", "this", "these", "those", "you", "me", "him", "them", "us", "each", "every", "other", "another", "one", "two", "three", "time", "notes", "slides", "agenda"]

/// "coffee w/ priya", "dinner with Lee and Sam", "meeting with Dr. Chen": the people named after "with".
public func detectPeople(_ text: String) -> [String] {
    guard let re = try? NSRegularExpression(pattern: #"\b(?:with|w/|w)\s+((?:dr\.?\s+|prof\.?\s+|professor\s+)?[A-Za-z][A-Za-z'’-]*(?:\s+(?:and|&)\s+(?:dr\.?\s+|prof\.?\s+)?[A-Za-z][A-Za-z'’-]*)?(?:\s+[A-Z][a-z]+)?)"#, options: .caseInsensitive),
          let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let r = Range(m.range(at: 1), in: text) else { return [] }
    var names: [String] = []
    let chunk = String(text[r]).replacingOccurrences(of: #"\s+(?:and|&)\s+"#, with: "|", options: [.regularExpression, .caseInsensitive])
    for part in chunk.split(separator: "|") {
        var words = part.split(separator: " ").map(String.init)
        // a trailing capitalized word is a surname only when the first word is a capitalized name too
        if words.count == 2, words[0].first?.isUppercase != true || words[1].first?.isUppercase != true { words = [words[0]] }
        guard let first = words.first, !notAPerson.contains(first.lowercased().trimmingCharacters(in: .punctuationCharacters)), placeStop.contains(first.lowercased()) == false else { continue }
        names.append(words.map { $0.first?.isLowercase == true ? $0.prefix(1).uppercased() + $0.dropFirst() : $0 }.joined(separator: " "))
    }
    return names
}

/// "30 min drive", "45 minute commute", "1 hr away": travel time in minutes.
public func detectTravelMinutes(_ text: String) -> Int? {
    guard let re = try? NSRegularExpression(pattern: #"\b(\d+(?:\.\d+)?)\s*(min|mins|minutes?|hr|hrs|hours?)\s+(?:drive|walk|commute|ride|bus|train|trip|travel|away|from (?:here|home|campus|work))\b"#, options: .caseInsensitive),
          let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let a = Range(m.range(at: 1), in: text), let u = Range(m.range(at: 2), in: text), let v = Double(text[a]) else { return nil }
    let mins = text[u].lowercased().hasPrefix("h") ? v * 60 : v
    return mins > 0 && mins <= 600 ? Int(mins.rounded()) : nil
}

public func detectExtras(_ text: String) -> Extras {
    Extras(location: detectLocation(text), people: detectPeople(text), travelMin: detectTravelMinutes(text))
}

/// The zone a time was given in: "3pm PT", "7:13 GMT", "9am est". Daylight saving follows the date.
public func detectSourceZone(_ text: String) -> TimeZone? {
    guard let re = try? NSRegularExpression(pattern: #"\d\s*(?:am|pm|a|p)?\s*(gmt|utc|est|edt|et|cst|cdt|ct|mst|mdt|mt|pst|pdt|pt|cet|cest|bst|jst|ist)\b"#, options: .caseInsensitive),
          let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let r = Range(m.range(at: 1), in: text) else { return nil }
    let ids = ["gmt": "GMT", "utc": "GMT", "est": "America/New_York", "edt": "America/New_York", "et": "America/New_York", "cst": "America/Chicago", "cdt": "America/Chicago", "ct": "America/Chicago",
               "mst": "America/Denver", "mdt": "America/Denver", "mt": "America/Denver", "pst": "America/Los_Angeles", "pdt": "America/Los_Angeles", "pt": "America/Los_Angeles",
               "cet": "Europe/Paris", "cest": "Europe/Paris", "bst": "Europe/London", "jst": "Asia/Tokyo", "ist": "Asia/Kolkata"]
    return ids[text[r].lowercased()].flatMap { TimeZone(identifier: $0) }
}
