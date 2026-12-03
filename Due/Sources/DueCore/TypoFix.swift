import Foundation

/// People type fast: "tuesdsay", "toady", "wensday". A date word that is one or two keystrokes off a weekday, today, tomorrow or tonight is corrected before
/// anything reads the sentence (the model, the repeat detector and the date resolver all depend on those words). Only whole words of 5+ letters that start
/// with the same letter are touched, and only when the distance is small for the word's length, so ordinary words are left alone.
public enum TypoFix {
    private static let vocabulary = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "today", "tomorrow", "tonight"]
    /// Real words that sit one letter from a date word.
    private static let realWords: Set<String> = ["sundae", "sundaes"]
    private static let plurals = ["sundays", "mondays", "tuesdays", "wednesdays", "thursdays", "fridays", "saturdays"]

    public static func dateWords(_ text: String) -> String {
        var out = ""; var word = ""
        func flush() { out += fix(word); word = "" }
        for ch in text { if ch.isLetter { word.append(ch) } else { flush(); out.append(ch) } }
        flush()
        return out
    }

    static func fix(_ w: String) -> String {
        let low = w.lowercased()
        guard low.count >= 5, vocabulary.contains(low) == false, plurals.contains(low) == false, !realWords.contains(low) else { return w }
        var best: (String, Int)? = nil
        for v in vocabulary + plurals where v.first == low.first {
            let limit = max(v.count, low.count) >= 8 ? 2 : 1      // longer words allow two slips
            guard abs(v.count - low.count) <= limit else { continue }
            let d = distance(Array(low), Array(v))
            if d <= limit, best == nil || d < best!.1 { best = (v, d) }
        }
        guard let b = best else { return w }
        // keep the original capital at the start
        return w.first!.isUppercase ? b.0.prefix(1).uppercased() + b.0.dropFirst() : b.0
    }

    /// Damerau-Levenshtein (one swap of neighbours counts as one edit).
    static func distance(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }; if b.isEmpty { return a.count }
        var d = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { d[i][0] = i }; for j in 0...b.count { d[0][j] = j }
        for i in 1...a.count { for j in 1...b.count {
            let cost = a[i - 1] == b[j - 1] ? 0 : 1
            d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
            if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1) }
        } }
        return d[a.count][b.count]
    }
}
