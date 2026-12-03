import Foundation

/// The interval an item occupies on a given day, counting repeats: events only (a deadline is a point, a note has no time).
func interval(of item: Item, on day: Date, calendar cal: Calendar) -> (Date, Date)? {
    guard item.kind == .timed, item.isEvent, let s = item.start, !item.done, item.occurs(on: day, calendar: cal) else { return nil }
    let t = cal.dateComponents([.hour, .minute], from: s)
    guard let st = cal.date(bySettingHour: t.hour ?? 0, minute: t.minute ?? 0, second: 0, of: cal.startOfDay(for: day)) else { return nil }
    return (st, st.addingTimeInterval(Double(item.durationMin ?? 60) * 60))
}

/// Busy stretches on other calendars (start and end only) that overlap this event.
public func busyOverlaps(for item: Item, busy: [(Date, Date)]) -> [(Date, Date)] {
    guard item.kind == .timed, item.isEvent, let s = item.start else { return [] }
    let e = s.addingTimeInterval(Double(item.durationMin ?? 60) * 60)
    return busy.filter { s < $0.1 && $0.0 < e }
}

private let dupStop: Set<String> = ["the", "a", "an", "my", "to", "with", "w", "for", "of", "and"]
private func dupTokens(_ s: String) -> Set<String> {
    Set(s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { !dupStop.contains($0) })
}

/// An open item that is the same thing at the same time: nearly the same words, and the same day and time (or both undated).
public func findDuplicate(of item: Item, in items: [Item], calendar cal: Calendar = .current) -> Item? {
    // A reminder is cheap to repeat ("remind me to stretch in 5 min", again in ten): never blocked as a duplicate.
    if item.trueReminder == true { return nil }
    let a = dupTokens(item.title)
    guard !a.isEmpty else { return nil }
    return items.first { o in
        guard o.id != item.id, !o.done, o.kind == item.kind || (o.kind != .ongoing && item.kind != .ongoing) else { return false }
        let b = dupTokens(o.title)
        guard !b.isEmpty, Double(a.intersection(b).count) / Double(max(a.count, b.count)) >= 0.8 else { return false }
        switch (o.start, item.start) {
        case (nil, nil): return true
        case let (x?, y?):
            if o.kind == .timed && item.kind == .timed { return abs(x.timeIntervalSince(y)) < 60 }
            return cal.isDate(x, inSameDayAs: y)
        default: return false
        }
    }
}

/// Events that overlap this one. An all-day item, a deadline or a note never conflicts.
public func conflicts(for item: Item, in items: [Item], calendar cal: Calendar = .current) -> [Item] {
    guard item.kind == .timed, item.isEvent, let s = item.start else { return [] }
    let day = cal.startOfDay(for: s)
    let mine = (s, s.addingTimeInterval(Double(item.durationMin ?? 60) * 60))
    return items.filter { $0.id != item.id }.filter { other in
        guard let o = interval(of: other, on: day, calendar: cal) else { return false }
        return mine.0 < o.1 && o.0 < mine.1
    }
}

/// Finds a free stretch of working hours before a deadline for a block of focused work.
public enum WorkScheduler {
    /// The earliest start (on a 30 minute grid, inside `hours`) at least `minLead` after `now`, on a weekday, with no overlap with an event,
    /// whose end is no later than `due`. Nil when nothing fits.
    public static func findSlot(minutes: Int, before due: Date, items: [Item], now: Date = Date(), hours: ClosedRange<Int> = 9...18, minLead: TimeInterval = 1800, busy: [(Date, Date)] = [], calendar cal: Calendar = .current) -> Date? {
        guard minutes >= 15, due > now else { return nil }
        var day = cal.startOfDay(for: now)
        let lastDay = cal.startOfDay(for: due)
        let need = TimeInterval(minutes * 60)
        while day <= lastDay {
            let wd = cal.component(.weekday, from: day)
            if wd != 1 && wd != 7 {
                var t = cal.date(bySettingHour: hours.lowerBound, minute: 0, second: 0, of: day) ?? day
                let close = cal.date(bySettingHour: hours.upperBound, minute: 0, second: 0, of: day) ?? day
                while t.addingTimeInterval(need) <= close {
                    let end = t.addingTimeInterval(need)
                    if t >= now.addingTimeInterval(minLead), end <= due {
                        let busy_ = items.contains { o in
                            guard let iv = interval(of: o, on: day, calendar: cal) else { return false }
                            return t < iv.1 && iv.0 < end
                        }
                        let elsewhere = busy.contains { t < $0.1 && $0.0 < end }
                        if !busy_ && !elsewhere { return t }
                    }
                    t = t.addingTimeInterval(1800)
                }
            }
            guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return nil
    }
}
