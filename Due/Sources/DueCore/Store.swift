import Foundation
import Observation

/// Schedules local notifications (ongoing-note nudges, and reminders when Calendar is off).
@MainActor
public protocol NudgeScheduling: AnyObject {
    func sync(_ items: [Item], includeDated: Bool)
}

public protocol CalendarWriting: Sendable {
    /// Create or update the calendar entry for an item. Returns the event identifier, or nil for items that have no date.
    func save(_ item: Item) async throws -> String?
    func remove(eventID: String) async throws
    /// Remove an item's calendar entry. Calendars that can find an entry by what it is (not only by its stored id) do so when the id no longer matches.
    func remove(item: Item) async throws
    /// Remove one occurrence of a repeating entry, keeping the series. Calendars that cannot do this ignore it.
    func skipOccurrence(eventID: String, day: Date) async throws
}

public extension CalendarWriting {
    func skipOccurrence(eventID: String, day: Date) async throws {}
    func remove(item: Item) async throws { if let id = item.calendarEventID { try await remove(eventID: id) } }
}

/// Records writes in memory. Used by tests and the evaluation runner so nothing touches a real calendar.
public final class MockCalendar: CalendarWriting, @unchecked Sendable {
    public private(set) var saved: [Item] = []
    public init() {}
    public func save(_ item: Item) async throws -> String? {
        guard item.kind != .ongoing else { return nil }
        saved.append(item); return item.calendarEventID ?? "mock-\(item.id.uuidString)"
    }
    public func remove(eventID: String) async throws {}
}

public enum AppPaths {
    public static var directory: URL {
        // DUE_DATA_DIR points a test or benchmark run at its own folder so it never touches your items.
        if let d = ProcessInfo.processInfo.environment["DUE_DATA_DIR"], !d.isEmpty {
            let u = URL(fileURLWithPath: d, isDirectory: true)
            try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
            return u
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Due", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }
}

@MainActor
@Observable
public final class ItemStore {
    public private(set) var items: [Item] = []
    public var calendarError: String?
    public var loadError: String?
    @ObservationIgnored public weak var nudges: NudgeScheduling?
    @ObservationIgnored public let memory: Memory
    @ObservationIgnored private let url: URL?
    @ObservationIgnored public var calendar: CalendarWriting?

    public init(directory: URL? = AppPaths.directory, calendar: CalendarWriting? = nil) {
        self.url = directory?.appendingPathComponent("items.json")
        self.memory = Memory(url: directory?.appendingPathComponent("memory.json"))
        self.calendar = calendar
        if let url, let d = try? Data(contentsOf: url) {
            let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
            do { items = try dec.decode([Item].self, from: d) }
            catch {
                // Never overwrite a file we could not read: keep a copy so nothing is lost.
                let backup = url.deletingLastPathComponent().appendingPathComponent("items.unreadable-\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.copyItem(at: url, to: backup)
                loadError = "Your saved items could not be read. A copy was kept at \(backup.lastPathComponent)."
            }
        }
    }

    private func changed() {
        persist()
        nudges?.sync(items, includeDated: calendar == nil)
    }

    private func persist() {
        guard let url else { return }
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted]
        if let d = try? enc.encode(items) { try? d.write(to: url, options: .atomic) }
    }

    /// Writes every dated item to the calendar again, for when the destination account changed: the old entry is removed, a new one created.
    public func moveAllToCurrentCalendar() async {
        guard let cal = calendar else { return }
        for i in items.indices where items[i].kind != .ongoing && items[i].start != nil {
            if let old = items[i].calendarEventID { try? await cal.remove(eventID: old) }
            items[i].calendarEventID = nil
            do { items[i].calendarEventID = try await cal.save(items[i]); calendarError = nil }
            catch { calendarError = "Some entries could not be moved: \(error.localizedDescription)" }
        }
        changed()
    }

    /// Skips one occurrence of a repeating item. If it was the first one, the item moves on to its next occurrence so the list stays right.
    public func skipOccurrence(_ id: UUID, day: Date) async {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        let cal = Calendar.current
        let d = cal.startOfDay(for: day)
        items[i].skipped = (items[i].skipped ?? []) + [d]
        if let s = items[i].start, cal.isDate(s, inSameDayAs: d), let next = items[i].nextOccurrence(onOrAfter: d, calendar: cal) {
            let t = cal.dateComponents([.hour, .minute], from: s)
            items[i].start = cal.date(bySettingHour: t.hour ?? 0, minute: t.minute ?? 0, second: 0, of: next)
        }
        if let eid = items[i].calendarEventID, let calendar { try? await calendar.skipOccurrence(eventID: eid, day: d) }
        changed()
    }

    public func item(_ id: UUID) -> Item? { items.first { $0.id == id } }

    @discardableResult
    public func add(_ item: Item) async -> Item {
        var it = item
        if let cal = calendar {
            do { it.calendarEventID = try await cal.save(it); calendarError = nil }
            catch { calendarError = "Saved here, but not to Calendar: \(error.localizedDescription)" }
        }
        items.append(it); changed()
        memory.observe(it)
        return it
    }

    /// Replace an item with the user's edit. Records corrections and returns a rule the UI can offer to save.
    @discardableResult
    public func update(_ new: Item, recordCorrections: Bool = true) async -> Rule? {
        guard let i = items.firstIndex(where: { $0.id == new.id }) else { return nil }
        let old = items[i]
        var it = new
        // Something the user changed is something the user chose: it counts as evidence for their habits.
        if recordCorrections {
            if old.durationMin != it.durationMin { if old.durationSource == "rule" { memory.noteRuleOverride(old: old, field: .duration) }; it.durationSource = "edited" }
            if old.remindersMin != it.remindersMin { if old.remindersSource == "rule" { memory.noteRuleOverride(old: old, field: .reminders) }; it.remindersSource = "edited" }
        }
        if let cal = calendar, it.kind != .ongoing {
            do { it.calendarEventID = try await cal.save(it); calendarError = nil }
            catch { calendarError = "Saved here, but not to Calendar: \(error.localizedDescription)" }
        } else if it.kind == .ongoing, let id = old.calendarEventID, let cal = calendar {
            try? await cal.remove(eventID: id); it.calendarEventID = nil
        }
        items[i] = it; changed()
        memory.observe(it)
        guard recordCorrections else { return nil }
        let cs = diffCorrections(old: old, new: it)
        if !cs.isEmpty { memory.record(cs) }
        return suggestRule(old: old, new: it)
    }

    /// The user tapped a habit suggestion: apply it as an edit. Returns a rule to offer after repeated accepts.
    @discardableResult
    public func applySuggestion(_ id: UUID, _ sg: HabitSuggestion) async -> Rule? {
        guard var it = item(id) else { return nil }
        switch sg.field {
        case .duration: if let d = sg.durationMin { it.durationMin = d }
        case .reminders: if let r = sg.remindersMin { it.remindersMin = r }
        case .time:
            if let m = sg.timeMin, let day = it.start, let withTime = Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: day) {
                it.start = withTime; it.kind = .timed; it.isEvent = sg.isEvent; it.guessed = nil
                if it.isEvent, it.durationMin == nil { it.durationMin = 60 }
                if it.remindersSource == nil { it.remindersMin = it.isEvent ? [60] : [1440, 60] }
            }
        }
        it.suggestions = it.suggestions?.filter { $0 != sg }; if it.suggestions?.isEmpty == true { it.suggestions = nil }
        _ = await update(it, recordCorrections: true)   // an accepted suggestion is a value the user chose, so it counts as evidence too
        return memory.accept(sg)
    }

    public func dismissSuggestion(_ id: UUID, _ sg: HabitSuggestion) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].suggestions = items[i].suggestions?.filter { $0 != sg }; if items[i].suggestions?.isEmpty == true { items[i].suggestions = nil }
        memory.dismiss(sg); changed()
    }

    /// Mark done or not done. A done item's calendar alarms are cleared so it stops reminding you.
    /// Moves every item (and the memory) from one category name to another, for a rename or a delete.
    public func reassign(from old: Category, to new: Category) async {
        guard old != new else { return }
        for i in items.indices where items[i].category == old { items[i].category = new }
        memory.renameCategory(old, to: new)
        persist()
        changed()
    }

    public func toggleDone(_ id: UUID) async {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].done.toggle()
        items[i].completedAt = items[i].done ? Date() : nil
        changed()
        if let cal = calendar, items[i].calendarEventID != nil, let j = items.firstIndex(where: { $0.id == id }) {
            do { _ = try await cal.save(items[j]) } catch { calendarError = "Updated here, but not in Calendar: \(error.localizedDescription)" }
        }
    }

    /// Deletes every completed item (and its calendar entry).
    public func removeCompleted() async {
        for id in items.filter(\.done).map(\.id) { await delete(id) }
    }

    public func delete(_ id: UUID) async {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        let gone = items[i]
        items.remove(at: i); changed()
        memory.unobserve(id)
        if gone.calendarEventID != nil, let cal = calendar {
            do { try await cal.remove(item: gone); calendarError = nil }
            catch { calendarError = "Deleted here, but the entry could not be removed from Calendar: \(error.localizedDescription)" }
        }
    }

    public func removeAll() async {
        for it in items { if it.calendarEventID != nil, let cal = calendar { try? await cal.remove(item: it) } }
        items = []; changed()
    }
}
