import Foundation

/// One saved item as evidence about the user's habits. Only values the user supplied count: stated in the sentence or edited afterwards.
/// A value Due filled in itself is never recorded, so inferred defaults cannot reinforce themselves.
public struct HabitObs: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID            // the item's id; an edit replaces the earlier observation
    public var date: Date
    public var category: Category
    public var isEvent: Bool
    public var topic: [String]     // significant title words, people removed, sorted
    public var durationMin: Int?
    public var remindersMin: [Int]?
    /// Minutes after midnight the item started, for timed items the user did not just guess.
    public var startMinute: Int? = nil
}

/// A default Due inferred from past behavior, with the evidence behind it.
public struct HabitGuess: Equatable, Sendable {
    public enum Basis: String, Sendable { case topic, category }
    public var basis: Basis
    public var label: String       // "gym" or "Recruiting events"
    public var key: String
    public var n: Int              // observations that agree
    public var of: Int             // observations considered
}

/// "Usually 45 min for gym (4 of your last 5)": offered after saving, applied only when the user taps it.
public struct HabitSuggestion: Codable, Equatable, Sendable, Identifiable {
    public enum Field: String, Codable, Sendable { case duration, reminders, time }
    public var field: Field
    public var durationMin: Int?
    public var remindersMin: [Int]?
    public var timeMin: Int? = nil
    public var basis: String       // "topic" or "category"
    public var label: String
    public var key: String         // what Settings can forget and what dismissals are counted against
    public var n: Int
    public var of: Int
    public var category: String = ""
    public var isEvent: Bool = true
    public var topic: [String] = []
    public var id: String { field.rawValue + key }

    public var text: String {
        let what: String
        switch field {
        case .duration: what = "\(durationMin ?? 0) min"
        case .reminders: what = (remindersMin ?? []).map { reminderPhrase($0) }.joined(separator: " and ")
        case .time: what = Self.clock(timeMin ?? 0)
        }
        if field == .time { return "Usually \(what) for \(label) (\(n) of your last \(of))" }
        return field == .duration ? "Usually \(what) for \(label) (\(n) of your last \(of))" : "You usually set reminders \(what) for \(label) (\(n) of your last \(of))"
    }
    public var action: String {
        switch field { case .duration: return "Use \(durationMin ?? 0) min"; case .reminders: return "Use these reminders"; case .time: return "Set it to \(Self.clock(timeMin ?? 0))" }
    }
    static func clock(_ m: Int) -> String {
        let h = m / 60, mi = m % 60, h12 = h % 12 == 0 ? 12 : h % 12
        return mi == 0 ? "\(h12) \(h < 12 ? "AM" : "PM")" : String(format: "%d:%02d %@", h12, mi, h < 12 ? "AM" : "PM")
    }
    private func reminderPhrase(_ m: Int) -> String {
        if m <= 0 { return "at the due time" }
        if m % 1440 == 0 { return "\(m / 1440) day\(m == 1440 ? "" : "s") before" }
        if m % 60 == 0 { return "\(m / 60) hour\(m == 60 ? "" : "s") before" }
        return "\(m) min before"
    }
}

public struct HabitSettings: Sendable {
    public var minCount = 3        // a habit needs at least this many examples
    public var minShare = 0.6      // and this share of the examples must agree
    public var window = 25         // only the newest examples count, so a changed habit takes over
    public init() {}
    public nonisolated(unsafe) static var current = HabitSettings()
}

public enum Habits {
    static let stop: Set<String> = ["with", "the", "and", "for", "from", "that", "this", "our", "your", "w/"]

    /// Significant words of a title: lowercased, "1:1" kept as one word, people's names and filler removed.
    public static func topic(_ title: String, people: [String] = []) -> [String] {
        var t = title.lowercased()
        t = t.replacingOccurrences(of: #"\b1\s*[:\-]\s*1\b|\bone[\s-]on[\s-]one\b"#, with: "oneonone", options: .regularExpression)
        let names = Set(people.flatMap { $0.lowercased().split { !$0.isLetter }.map(String.init) })
        let words = t.split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 && !stop.contains($0) && !names.contains($0) }
        return Array(Set(words)).sorted()
    }
    public static func key(_ topic: [String]) -> String { topic.joined(separator: " ") }

    /// Two topics are the same habit when one contains the other ("gym" and "gym session"), never when they only share a word ("call mom", "call dentist").
    static func same(_ a: [String], _ b: [String]) -> Bool {
        guard !a.isEmpty, !b.isEmpty else { return false }
        return Set(a).isSubset(of: Set(b)) || Set(b).isSubset(of: Set(a))
    }

    /// Most common value among the newest examples, if it clears the thresholds.
    static func mode<T: Hashable>(_ vals: [T], _ s: HabitSettings) -> (value: T, n: Int, of: Int)? {
        let v = Array(vals.suffix(s.window))
        guard v.count >= s.minCount else { return nil }
        var counts: [T: Int] = [:]; for x in v { counts[x, default: 0] += 1 }
        guard let best = counts.max(by: { $0.value < $1.value }), best.value >= s.minCount, Double(best.value) / Double(v.count) >= s.minShare else { return nil }
        // A tie for first place is not a habit.
        if counts.values.filter({ $0 == best.value }).count > 1 { return nil }
        return (best.key, best.value, v.count)
    }

    /// Looks at the same topic first, then at the whole category and kind.
    public static func infer<T: Hashable>(obs: [HabitObs], topic: [String], category: Category, isEvent: Bool, forgotten: Set<String>,
                                          value: (HabitObs) -> T?, settings s: HabitSettings = .current) -> (T, HabitGuess)? {
        let ordered = obs.sorted { $0.date < $1.date }
        // A topic the user said no to stays quiet; it does not fall back to a category-wide suggestion.
        if !topic.isEmpty, forgotten.contains(key(topic)) { return nil }
        do {
            let same = ordered.filter { $0.isEvent == isEvent && Habits.same($0.topic, topic) }.compactMap(value)
            if let m = mode(same, s) { return (m.value, HabitGuess(basis: .topic, label: key(topic), key: key(topic), n: m.n, of: m.of)) }
        }
        let cat = "cat:\(category.rawValue):\(isEvent)"
        if !forgotten.contains(cat) {
            let inCat = ordered.filter { $0.category == category && $0.isEvent == isEvent }.compactMap(value)
            if let m = mode(inCat, s) { return (m.value, HabitGuess(basis: .category, label: "\(category.rawValue) \(isEvent ? "events" : "deadlines")", key: cat, n: m.n, of: m.of)) }
        }
        return nil
    }
}

public extension Memory {
    var habitsEnabled: Bool { state.habitsOff != true }
    func setHabitsEnabled(_ on: Bool) { state.habitsOff = on ? nil : true; saveNow() }
    var habitObservations: [HabitObs] { state.habits ?? [] }

    /// Record what the user supplied for this item (called when an item is saved or edited).
    func observe(_ item: Item) {
        guard habitsEnabled, item.kind == .timed || item.kind == .dateOnly else { return }
        let stated = { (src: String?) in src == "stated" || src == "edited" }
        let dur = stated(item.durationSource) && item.isEvent ? item.durationMin : nil
        let rem = stated(item.remindersSource) ? item.remindersMin : nil
        var all = state.habits ?? []
        all.removeAll { $0.id == item.id }
        var startMin: Int? = nil
        if item.kind == .timed, item.guessed != true, let st = item.start {
            let c = Calendar.current.dateComponents([.hour, .minute], from: st); startMin = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        }
        if dur != nil || rem != nil || startMin != nil {
            all.append(HabitObs(id: item.id, date: item.createdAt, category: item.category, isEvent: item.isEvent,
                                topic: Habits.topic(item.title, people: item.people ?? []), durationMin: dur, remindersMin: rem, startMinute: startMin))
        }
        state.habits = all; saveNow()
    }
    /// A deleted item teaches nothing (it may have been a mistake).
    func unobserve(_ id: UUID) {
        guard var all = state.habits, all.contains(where: { $0.id == id }) else { return }
        all.removeAll { $0.id == id }; state.habits = all; saveNow()
    }
    func forget(_ key: String) { var f = state.forgotten ?? []; if !f.contains(key) { f.append(key) }; state.forgotten = f; saveNow() }
    func forgetAllHabits() { state.habits = nil; state.forgotten = nil; saveNow() }

    /// Usual length and usual reminders for an item like this, if the history supports one.
    func habitDefaults(title: String, people: [String], category: Category, isEvent: Bool) -> (duration: (Int, HabitGuess)?, reminders: ([Int], HabitGuess)?, time: (Int, HabitGuess)?) {
        guard habitsEnabled, let obs = state.habits, !obs.isEmpty else { return (nil, nil, nil) }
        let topic = Habits.topic(title, people: people), forgotten = Set(state.forgotten ?? [])
        let d = isEvent ? Habits.infer(obs: obs, topic: topic, category: category, isEvent: isEvent, forgotten: forgotten, value: { $0.durationMin }) : nil
        let r = Habits.infer(obs: obs, topic: topic, category: category, isEvent: isEvent, forgotten: forgotten, value: { $0.remindersMin })
        // A usual time only comes from the same topic, never from a whole category ("Personal events" have no usual hour).
        let tg = Habits.infer(obs: obs.filter { !$0.topic.isEmpty }, topic: topic, category: category, isEvent: isEvent, forgotten: forgotten, value: { $0.startMinute })
        let t = tg.flatMap { $0.1.basis == .topic ? $0 : nil }
        return (d, r, t)
    }

    /// Everything currently inferred, for the Settings list: (key, description, evidence).
    func learnedHabits() -> [(key: String, text: String, evidence: String)] {
        let obs = habitObservations, forgotten = Set(state.forgotten ?? [])
        var out: [(String, String, String)] = []
        var seen = Set<String>()
        func add<T: Hashable>(_ keyOf: String, _ label: String, _ what: String, _ list: [T], _ fmt: (T) -> String) {
            guard !forgotten.contains(keyOf), let m = Habits.mode(list, HabitSettings.current) else { return }
            let id = keyOf + what; guard seen.insert(id).inserted else { return }
            out.append((keyOf, "\(label): \(what) \(fmt(m.value))", "\(m.n) of your last \(m.of)"))
        }
        let ordered = obs.sorted { $0.date < $1.date }
        var topics = Set<[String]>(); for o in ordered where !o.topic.isEmpty { topics.insert(o.topic) }
        for t in topics.sorted(by: { Habits.key($0) < Habits.key($1) }) {
            for ev in [true, false] {
                let group = ordered.filter { $0.isEvent == ev && Habits.same($0.topic, t) }
                add(Habits.key(t), Habits.key(t), "usually", group.compactMap(\.durationMin)) { "\($0) min" }
                add(Habits.key(t), Habits.key(t), "reminder", group.compactMap(\.remindersMin)) { $0.map { "\($0) min before" }.joined(separator: ", ") }
                if ev { add(Habits.key(t), Habits.key(t), "usually at", group.compactMap(\.startMinute)) { HabitSuggestion.clock($0) } }
            }
        }
        for c in Set(obs.map(\.category)) {
            for ev in [true, false] {
                let key = "cat:\(c.rawValue):\(ev)"
                let group = ordered.filter { $0.category == c && $0.isEvent == ev }
                let label = "\(c.rawValue) \(ev ? "events" : "deadlines")"
                add(key, label, "usually", group.compactMap(\.durationMin)) { "\($0) min" }
                add(key, label, "reminder", group.compactMap(\.remindersMin)) { $0.map { "\($0) min before" }.joined(separator: ", ") }
            }
        }
        return out.map { (key: $0.0, text: $0.1, evidence: $0.2) }
    }
}

/// How the user has answered suggestions for one habit.
public struct HabitFeedback: Codable, Equatable, Sendable {
    public var accepts = 0        // in a row
    public var dismissals = 0
    public var offered = false    // the "always do this?" question has been asked
}

public extension Memory {
    static let acceptsToPromote = 3
    static let dismissalsToDrop = 2

    /// The user tapped a suggestion. After enough consecutive accepts, returns a saved rule to offer ("Always use 45 min for gym?").
    func accept(_ sg: HabitSuggestion) -> Rule? {
        var fb = state.habitFeedback ?? [:]
        var f = fb[sg.key + sg.field.rawValue] ?? HabitFeedback()
        f.accepts += 1
        var rule: Rule? = nil
        if f.accepts >= Memory.acceptsToPromote, !f.offered {
            f.offered = true
            let who = sg.basis == "topic" ? sg.label : sg.label
            switch sg.field {
            case .duration:
                rule = Rule(text: "\(who): \(sg.durationMin ?? 0) min", category: sg.basis == "category" ? Category.from(sg.category) : nil,
                            isEvent: sg.isEvent, remindersMin: nil, durationMin: sg.durationMin, topic: sg.basis == "topic" ? sg.topic : nil, fromHabit: true)
            case .reminders:
                rule = Rule(text: "\(who): \(sg.text.components(separatedBy: " set reminders ").last?.components(separatedBy: " for ").first ?? "your usual reminders")", category: sg.basis == "category" ? Category.from(sg.category) : nil,
                            isEvent: sg.isEvent, remindersMin: sg.remindersMin, durationMin: nil, topic: sg.basis == "topic" ? sg.topic : nil, fromHabit: true)
            case .time: rule = nil      // a clock time is never applied on its own: it stays a suggestion
            }
            if let r = rule, state.rules.contains(where: { $0.text == r.text }) { rule = nil }
        }
        fb[sg.key + sg.field.rawValue] = f; state.habitFeedback = fb; saveNow()
        return rule
    }

    /// The user changed a value that a habit-made rule had filled in. Two overrides and the rule is dropped, so a habit that has changed is not applied for ever.
    /// Rules the user typed or approved from an edit are never dropped this way.
    func noteRuleOverride(old: Item, field: HabitSuggestion.Field) {
        let t = Habits.topic(old.title, people: old.people ?? [])
        for i in state.rules.indices.reversed() {
            let r = state.rules[i]
            guard r.fromHabit == true, r.matches(category: old.category, isEvent: old.isEvent) else { continue }
            if let rt = r.topic, !Habits.same(rt, t) { continue }
            let hit = field == .duration ? (r.durationMin != nil && r.durationMin == old.durationMin) : (r.remindersMin != nil && Set(r.remindersMin!) == Set(old.remindersMin))
            guard hit else { continue }
            state.rules[i].overrides = (r.overrides ?? 0) + 1
            if (state.rules[i].overrides ?? 0) >= 2 { state.rules.remove(at: i) }
        }
        saveNow()
    }

    /// "Not for this": two of these in a row-independent total and the habit is forgotten.
    func dismiss(_ sg: HabitSuggestion) {
        var fb = state.habitFeedback ?? [:]
        var f = fb[sg.key + sg.field.rawValue] ?? HabitFeedback()
        f.dismissals += 1; f.accepts = 0
        fb[sg.key + sg.field.rawValue] = f; state.habitFeedback = fb
        if f.dismissals >= Memory.dismissalsToDrop { forget(sg.key) } else { saveNow() }
    }
}
