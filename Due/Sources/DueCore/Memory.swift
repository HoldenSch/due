import Foundation
import Observation

/// One user edit after Due saved an item.
public struct Correction: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID()
    public var date = Date()
    public var input: String
    public var field: String
    public var from: String
    public var to: String
    public var category: Category
    public var isEvent: Bool

    public var promptLine: String {
        "- \"\(input)\": \(field) was \(from), the user changed it to \(to)"
    }
}

/// A reusable preference the user confirmed ("Recruiting events: remind 2 days before").
public struct Rule: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID()
    public var text: String
    public var category: Category?
    public var isEvent: Bool?
    public var remindersMin: [Int]?
    public var durationMin: Int?
    /// Only for items whose title contains this topic ("gym"); nil means the whole category.
    public var topic: [String]? = nil
    /// Made from an accepted habit suggestion (not typed by the user). Such a rule is dropped after the user overrides it twice.
    public var fromHabit: Bool? = nil
    public var overrides: Int? = nil

    public func matches(category c: Category, isEvent e: Bool) -> Bool {
        (category == nil || category == c) && (isEvent == nil || isEvent == e)
    }
}

/// Diff two versions of an item into corrections worth remembering.
public func diffCorrections(old: Item, new: Item) -> [Correction] {
    func mk(_ f: String, _ a: String, _ b: String) -> Correction {
        Correction(input: old.sourceText.isEmpty ? old.title : old.sourceText, field: f, from: a, to: b,
                   category: new.category, isEvent: new.isEvent)
    }
    var out: [Correction] = []
    if old.category != new.category { out.append(mk("category", old.category.rawValue, new.category.rawValue)) }
    if old.kind != new.kind { out.append(mk("kind", old.kind.rawValue, new.kind.rawValue)) }
    if old.isEvent != new.isEvent { out.append(mk("event", "\(old.isEvent)", "\(new.isEvent)")) }
    if old.remindersMin != new.remindersMin {
        out.append(mk("reminders", old.remindersMin.map { "\($0)" }.joined(separator: ",") + " min before",
                      new.remindersMin.map { "\($0)" }.joined(separator: ",") + " min before"))
    }
    if old.durationMin != new.durationMin, new.kind == .timed {
        out.append(mk("duration", "\(old.durationMin.map(String.init) ?? "none") min", "\(new.durationMin.map(String.init) ?? "none") min"))
    }
    return out
}

/// Suggest a reusable rule after a reminder or duration edit. The UI asks the user before saving it.
public func suggestRule(old: Item, new: Item) -> Rule? {
    let kindWord = new.isEvent ? "events" : "deadlines"
    if old.remindersMin != new.remindersMin, !new.remindersMin.isEmpty {
        let labels = new.remindersMin.map { reminderLabel($0, kind: new.kind) }.joined(separator: " and ")
        return Rule(text: "\(new.category.rawValue) \(kindWord): remind \(labels)", category: new.category,
                    isEvent: new.isEvent, remindersMin: new.remindersMin, durationMin: nil)
    }
    if old.durationMin != new.durationMin, let d = new.durationMin, new.isEvent {
        return Rule(text: "\(new.category.rawValue) events last \(d) min", category: new.category,
                    isEvent: true, remindersMin: nil, durationMin: d)
    }
    return nil
}

public struct MemoryState: Codable, Sendable {
    public var corrections: [Correction] = []
    public var rules: [Rule] = []
    /// What "end of day" means to this user, learned from the first time they answered the question (minutes after midnight).
    public var eodMinutes: Int? = nil
    /// What the user typed or edited for each saved item, for passive habit inference (see `Habits`).
    public var habits: [HabitObs]? = nil
    /// Turned off in Settings: nothing is observed or inferred.
    public var habitsOff: Bool? = nil
    /// Topics or categories whose inferred defaults the user asked Due to forget (keys from `HabitObs.topicKey` / category names).
    public var forgotten: [String]? = nil
    public var habitFeedback: [String: HabitFeedback]? = nil
}

@MainActor
@Observable
public final class Memory {
    public internal(set) var state = MemoryState()
    @ObservationIgnored private let url: URL?

    public init(url: URL? = nil) {
        self.url = url
        if let url, let d = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(MemoryState.self, from: d) { state = s }
    }

    func saveNow() { save() }
    private func save() {
        guard let url, let d = try? JSONEncoder().encode(state) else { return }
        try? d.write(to: url, options: .atomic)
    }

    public func record(_ cs: [Correction]) { state.corrections.append(contentsOf: cs); save() }
    public func add(rule: Rule) { state.rules.append(rule); save() }
    public func remove(rule id: UUID) { state.rules.removeAll { $0.id == id }; save() }
    public var rules: [Rule] { state.rules }
    /// A category was renamed or deleted: past corrections and saved rules follow it.
    public func renameCategory(_ old: Category, to new: Category) {
        state.corrections = state.corrections.map { var c = $0; if c.category == old { c.category = new }; return c }
        state.rules = state.rules.map { var r = $0; if r.category == old { r.category = new; r.text = r.text.replacingOccurrences(of: old.rawValue, with: new.rawValue) }; return r }
        save()
    }
    public var eod: HM? { state.eodMinutes.map { HM($0 / 60, $0 % 60) } }
    public func setEOD(_ hm: HM?) { state.eodMinutes = hm?.minutes; save() }

    /// The few past corrections most similar to this input (word overlap), newest first on ties.
    public func relevant(to text: String, limit: Int = 4) -> [Correction] {
        let words = Set(tokens(text))
        let scored = state.corrections.compactMap { c -> (Int, Correction)? in
            let s = words.intersection(tokens(c.input)).count
            return s > 0 ? (s, c) : nil
        }
        return scored.sorted { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1.date > $1.1.date }.prefix(limit).map { $0.1 }
    }

    private func tokens(_ s: String) -> [String] {
        s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 }
    }

    /// Text appended to the user turn (after the cached prefix).
    public func promptBlock(for text: String) -> String {
        var lines: [String] = []
        if !state.rules.isEmpty {
            lines.append("User preferences:")
            lines += state.rules.map { "- " + $0.text }
        }
        let rel = relevant(to: text)
        if !rel.isEmpty {
            lines.append("Past corrections on similar inputs:")
            lines += rel.map { $0.promptLine }
        }
        return lines.joined(separator: "\n")
    }

    public func defaults(category: Category, isEvent: Bool, title: String = "", people: [String] = []) -> (reminders: [Int]?, duration: Int?) {
        var r: [Int]? = nil, d: Int? = nil
        let tt = Habits.topic(title, people: people)
        // Rules for a whole category first, rules for one topic last, so the more specific one wins.
        let applicable = state.rules.filter { rule in
            guard rule.matches(category: category, isEvent: isEvent) else { return false }
            if let t = rule.topic { return Habits.same(t, tt) }
            return true
        }.sorted { ($0.topic == nil ? 0 : 1) < ($1.topic == nil ? 0 : 1) }
        for rule in applicable {
            if let x = rule.remindersMin { r = x }
            if let x = rule.durationMin { d = x }
        }
        return (r, d)
    }
}
