import Foundation
import EventKit

/// Writes to a "Due" calendar through EventKit. If a Google account is added in the system Calendar settings,
/// the entries sync to Google Calendar like any other.
public struct CalendarSourceInfo: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var kind: String           // "Google", "iCloud", "Exchange", "Other account", "This Mac only"
    public var syncs: Bool            // false for a calendar that lives only on this Mac
}

public struct CalendarStatus: Equatable, Sendable {
    public var access: Bool
    public var dueCalendarExists: Bool
    public var source: CalendarSourceInfo?
    /// A plain sentence for Settings: where new entries go, and whether they leave this Mac.
    public var summary: String
    public init(access: Bool, dueCalendarExists: Bool, source: CalendarSourceInfo?, summary: String) { self.access = access; self.dueCalendarExists = dueCalendarExists; self.source = source; self.summary = summary }
}

/// What Due stored for one item: a Reminders to-do, a Calendar event, or both (a true reminder has both). Kept in one string:
/// "EID" (event only), "rem:RID" (reminder only) or "rem:RID|EID" (both).
struct StoredRefs {
    var reminder: String?
    var event: String?
    init(_ raw: String?) {
        guard let raw else { return }
        if raw.hasPrefix("rem:") {
            let parts = raw.dropFirst(4).split(separator: "|", maxSplits: 1, omittingEmptySubsequences: true).map(String.init)
            reminder = parts.first; event = parts.count > 1 ? parts[1] : nil
        } else { event = raw }
    }
    var encoded: String? {
        switch (reminder, event) {
        case let (r?, e?): return "rem:\(r)|\(e)"
        case let (r?, nil): return "rem:\(r)"
        case let (nil, e?): return e
        default: return nil
        }
    }
}

public final class EventKitCalendar: CalendarWriting, @unchecked Sendable {
    private let store = EKEventStore()
    public init() {}
    private static let sourceKey = "dueCalendarSource"
    /// The account the "Due" calendar is created in. Never chosen: Google when this device has a Google account, else the system default.
    /// nil means the system default, chosen on purpose.
    public var preferredSourceID: String? {
        get {
            switch UserDefaults.standard.string(forKey: Self.sourceKey) {
            case nil: return googleSource()?.id
            case "__system__": return nil
            case let v?: return v
            }
        }
        set { UserDefaults.standard.set(newValue ?? "__system__", forKey: Self.sourceKey); preferredCalendarID = nil }
    }

    private static let calendarKey = "dueCalendarChoice"
    /// A specific calendar inside the destination account, chosen by the user (nil = automatic: a calendar named "Due", else the main one).
    public var preferredCalendarID: String? {
        get { UserDefaults.standard.string(forKey: Self.calendarKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.calendarKey) }
    }

    /// Calendars in the destination account that Due can write to, for the picker.
    public func writableCalendars() -> [(id: String, title: String)] {
        guard let src = destinationSource() else { return [] }
        return src.calendars(for: .event).filter { $0.allowsContentModifications }.map { ($0.calendarIdentifier, $0.title) }.sorted { $0.title.lowercased() < $1.title.lowercased() }
    }

    /// The Google account in Calendar on this device, if there is one.
    public func googleSource() -> CalendarSourceInfo? { googleSources().first }
    /// Every Google account in Calendar on this device (a person can have several email addresses).
    public func googleSources() -> [CalendarSourceInfo] { store.sources.map(info).filter { $0.kind == "Google" } }

    /// "Due - CS2680", "Due: CS2680", "Due CS2680" all mean the calendar for category "CS2680". Returns nil for anything else (including plain "Due").
    static func categoryName(fromCalendarTitle t: String) -> String? {
        let low = t.trimmingCharacters(in: .whitespaces).lowercased()
        guard low.hasPrefix("due") else { return nil }
        let rest = low.dropFirst(3).trimmingCharacters(in: CharacterSet(charactersIn: " -:–—/·|"))
        return rest.isEmpty ? nil : rest
    }

    /// The account entries go to, as a source.
    private func destinationSource() -> EKSource? {
        if let pid = preferredSourceID, let src = store.sources.first(where: { $0.sourceIdentifier == pid }) { return src }
        return store.defaultCalendarForNewEvents?.source
    }

    /// A calendar the user made for this category ("Due - CS2680") in the destination account, if there is one. This is how each category gets its own color in
    /// Google Calendar: Google does not let other apps create calendars or set an event's color, but a calendar the user made keeps its own color.
    func categoryCalendar(_ category: String) -> EKCalendar? {
        guard let src = destinationSource() else { return nil }
        let want = category.lowercased()
        return src.calendars(for: .event).first { $0.allowsContentModifications && Self.categoryName(fromCalendarTitle: $0.title) == want }
    }

    /// For Settings: where each category's entries will go.
    public func categoryRouting(_ categories: [String]) -> [(category: String, calendar: String)] {
        let fallback = (try? dueCalendar())?.title ?? "your default calendar"
        return categories.map { c in (c, categoryCalendar(c)?.title ?? fallback) }
    }

    private func info(_ s: EKSource) -> CalendarSourceInfo {
        let n = s.title, low = n.lowercased()
        let kind: String
        switch s.sourceType {
        case .local: kind = "This Mac only"
        case .exchange: kind = "Exchange"
        case .mobileMe: kind = "iCloud"
        case .calDAV: kind = low.contains("google") || low.contains("gmail") || low.hasSuffix("@gmail.com") ? "Google" : (low.contains("icloud") ? "iCloud" : "Other account")
        default: kind = "Other account"
        }
        return CalendarSourceInfo(id: s.sourceIdentifier, name: n, kind: kind, syncs: s.sourceType != .local)
    }

    /// Accounts a calendar can be created in (writable, not holidays or birthdays).
    public func sources() -> [CalendarSourceInfo] {
        store.sources.filter { $0.sourceType != .birthdays && $0.sourceType != .subscribed && $0.calendars(for: .event).contains(where: { $0.allowsContentModifications }) || $0.sourceType == .local }.map(info)
    }

    public func status() -> CalendarStatus {
        guard hasAccess else { return CalendarStatus(access: false, dueCalendarExists: false, source: nil, summary: "Calendar access has not been granted. Allow it to see where entries will go.") }
        if let pid = preferredSourceID, let src = store.sources.first(where: { $0.sourceIdentifier == pid }) {
            let i = info(src)
            let hasDue = store.calendars(for: .event).contains { $0.title == "Due" && $0.source.sourceIdentifier == src.sourceIdentifier }
            let s = hasDue ? "Entries go to the Due calendar in your \(i.kind) account (\(i.name)) and sync with it."
                           : "\(i.kind) does not let other apps add calendars, so entries go to your main \(i.kind) calendar (\(i.name)) and sync with it."
            return CalendarStatus(access: true, dueCalendarExists: hasDue, source: i, summary: s)
        }
        if let c = store.calendars(for: .event).first(where: { $0.title == "Due" }) {
            let i = info(c.source)
            let s = i.syncs ? "The Due calendar lives in your \(i.kind) account (\(i.name)), so entries sync with it."
                            : "The Due calendar is stored on this Mac only. It will not appear on your phone or in Google Calendar. Pick an account below to change that."
            return CalendarStatus(access: true, dueCalendarExists: true, source: i, summary: s)
        }
        if let d = store.defaultCalendarForNewEvents {
            let i = info(d.source)
            return CalendarStatus(access: true, dueCalendarExists: false, source: i, summary: "A \"Due\" calendar will be created in your \(i.kind) account (\(i.name)) on the first entry.")
        }
        return CalendarStatus(access: true, dueCalendarExists: false, source: nil, summary: "No calendar account found. Add one in System Settings, Internet Accounts.")
    }

    /// Busy time from every other calendar, as start and end only (no titles), so a new event can be checked against your real day.
    /// All-day entries and entries marked free are ignored; the Due calendar is left out because Due already knows its own items.
    public func busyIntervals(from: Date, to: Date) -> [(Date, Date)] {
        guard hasAccess else { return [] }
        let cals = store.calendars(for: .event).filter { $0.title != "Due" }
        guard !cals.isEmpty else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: cals))
            .filter { !$0.isAllDay && $0.availability != .free && $0.status != .canceled }
            .map { ($0.startDate, $0.endDate) }
    }

    /// Removes one occurrence of a repeating entry (the one that starts on `day`), leaving the rest of the series.
    public func skipOccurrence(eventID: String, day: Date) async throws {
        guard let evID = StoredRefs(eventID).event, let master = store.event(withIdentifier: evID) else { return }
        let cal = Calendar.current
        let start = cal.startOfDay(for: day), end = cal.date(byAdding: .day, value: 1, to: start) ?? start
        let hit = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: [master.calendar]))
            .first { $0.calendarItemIdentifier == master.calendarItemIdentifier || $0.eventIdentifier == master.eventIdentifier }
        if let occ = hit { try store.remove(occ, span: .thisEvent, commit: true) }
    }

    public var hasAccess: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    public var hasReminderAccess: Bool { EKEventStore.authorizationStatus(for: .reminder) == .fullAccess }

    @discardableResult
    public func requestReminderAccess() async -> Bool { (try? await store.requestFullAccessToReminders()) ?? false }

    private static let remindersKey = "dueTasksToReminders"
    /// Tasks and deadlines go to the Reminders app (a checkable to-do with an alert); events stay in Calendar. Off by default: Google Calendar, which Reminders does not sync to, is where Due writes.
    public var tasksToReminders: Bool {
        get { UserDefaults.standard.object(forKey: Self.remindersKey) as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: Self.remindersKey) }
    }

    /// A to-do rather than something you attend: a deadline (timed, not an event) or a task with only a day. Repeating items and
    /// multi-day spans stay in Calendar, which can skip one occurrence and draw a span.
    public func belongsInReminders(_ item: Item) -> Bool {
        guard tasksToReminders, item.repeats == nil, item.start != nil else { return false }
        switch item.kind {
        case .dateOnly: return item.endDay == nil
        case .timed: return !item.isEvent
        case .ongoing: return false
        }
    }

    @discardableResult
    public func requestAccess() async -> Bool {
        (try? await store.requestFullAccessToEvents()) ?? false
    }

    /// A "Due" calendar in this account, created if the account allows it; accounts that refuse (Google over CalDAV does) use their own main calendar.
    private func calendar(in source: EKSource) -> EKCalendar? {
        if let c = store.calendars(for: .event).first(where: { $0.title == "Due" && $0.source.sourceIdentifier == source.sourceIdentifier && $0.allowsContentModifications }) { return c }
        let c = EKCalendar(for: .event, eventStore: store)
        c.title = "Due"; c.source = source
        if (try? store.saveCalendar(c, commit: true)) != nil { return c }
        return source.calendars(for: .event).first(where: { $0.allowsContentModifications })
    }

    private func dueCalendar() throws -> EKCalendar {
        // A calendar the user picked by name, as long as it is still there, writable, and in the chosen account.
        if let cid = preferredCalendarID, let c = store.calendar(withIdentifier: cid), c.allowsContentModifications,
           destinationSource().map({ $0.sourceIdentifier == c.source.sourceIdentifier }) ?? true { return c }
        if let pid = preferredSourceID, let src = store.sources.first(where: { $0.sourceIdentifier == pid }), let c = calendar(in: src) { return c }
        if let c = store.calendars(for: .event).first(where: { $0.title == "Due" && $0.allowsContentModifications }) { return c }
        let c = EKCalendar(for: .event, eventStore: store)
        c.title = "Due"
        c.source = store.defaultCalendarForNewEvents?.source
            ?? store.sources.first(where: { $0.sourceType == .local })
            ?? store.sources.first
        do { try store.saveCalendar(c, commit: true); return c }
        catch {
            // Some account types refuse new calendars: fall back to the default one.
            if let d = store.defaultCalendarForNewEvents { return d }
            throw error
        }
    }

    public func save(_ item: Item) async throws -> String? {
        guard item.kind != .ongoing, item.start != nil else { return nil }
        var refs = StoredRefs(item.calendarEventID)
        // If Reminders access was refused there is no to-do to carry the alert, so the item stays a calendar entry with its own alerts.
        var wantReminder = belongsInReminders(item)
        if wantReminder, !hasReminderAccess, !(await requestReminderAccess()) { wantReminder = false }
        // A true reminder is also a 5-minute entry on the calendar, so it shows up (and syncs) there; its alert comes from the Reminders to-do.
        let wantEvent = !wantReminder || (item.trueReminder == true && item.kind == .timed)
        // An item that changed kind (a deadline made into an event, say) moves: what no longer applies is removed.
        if !wantReminder, let r = refs.reminder { try? await remove(eventID: "rem:" + r); refs.reminder = nil }
        if !wantEvent, let e = refs.event { try? await remove(eventID: e); refs.event = nil }
        if wantReminder { refs.reminder = try await saveReminder(item, existing: refs.reminder) }
        if wantEvent { refs.event = try await saveEvent(item, existing: refs.event, companion: wantReminder) }
        return refs.encoded
    }

    private func saveEvent(_ item: Item, existing: String?, companion: Bool) async throws -> String? {
        guard item.kind != .ongoing, let start = item.start else { return nil }
        if !hasAccess, !(await requestAccess()) { throw NSError(domain: "Due", code: 1, userInfo: [NSLocalizedDescriptionKey: "Calendar access was not granted"]) }
        let ev = existing.flatMap { store.event(withIdentifier: $0) } ?? EKEvent(eventStore: store)
        if let cc = categoryCalendar(item.category.rawValue) { ev.calendar = cc } else { ev.calendar = try dueCalendar() }
        ev.title = item.title
        var notes: [String] = []
        if let d = item.details?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty { notes.append(d); notes.append("") }
        notes.append("Created by Due")
        if let who = item.people, !who.isEmpty { notes.append("With: " + who.joined(separator: ", ")) }
        if let m = item.travelMin { notes.append("Travel time: \(m) min") }
        if let z = item.timeZoneID { notes.append("Time given in \(z)") }
        ev.notes = notes.joined(separator: "\n")
        ev.location = item.location
        if item.kind == .timed, let z = item.timeZoneID.flatMap({ TimeZone(identifier: $0) }) { ev.timeZone = z }
        let dueMoment = start
        switch item.kind {
        case .dateOnly:
            ev.isAllDay = true; ev.startDate = start; ev.endDate = item.endDay ?? start
        case .timed:
            ev.isAllDay = false
            if item.trueReminder == true { ev.startDate = start; ev.endDate = start.addingTimeInterval(Double(Item.reminderMinutes) * 60) }
            else if item.isEvent { ev.startDate = start; ev.endDate = item.end ?? start.addingTimeInterval(3600) }
            else { ev.startDate = start.addingTimeInterval(-900); ev.endDate = start }   // a deadline is drawn as the 15 minutes before it
        case .ongoing: return nil
        }
        // Alarms are relative to the event's start; reminders are relative to the due moment.
        ev.alarms = (item.done || companion) ? [] : item.remindersMin.map { m in
            let alarmTime = dueMoment.addingTimeInterval(-Double(m) * 60)
            return EKAlarm(relativeOffset: alarmTime.timeIntervalSince(ev.startDate))
        }
        if let r = item.repeats {
            let end = item.repeatUntil.map { EKRecurrenceEnd(end: $0) }
            func dow(_ n: Int, week: Int = 0) -> EKRecurrenceDayOfWeek? { EKWeekday(rawValue: n).map { week == 0 ? EKRecurrenceDayOfWeek($0) : EKRecurrenceDayOfWeek($0, weekNumber: week) } }
            func rule(_ f: EKRecurrenceFrequency, _ interval: Int, days: [EKRecurrenceDayOfWeek]? = nil) -> EKRecurrenceRule {
                EKRecurrenceRule(recurrenceWith: f, interval: interval, daysOfTheWeek: days, daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: end)
            }
            let n = max(item.repeatInterval ?? 1, 1)
            let picked = (item.repeatDays ?? []).compactMap { dow($0) }
            switch r {
            case .daily: ev.recurrenceRules = [rule(.daily, n)]
            case .weekdays: ev.recurrenceRules = [rule(.weekly, 1, days: [2, 3, 4, 5, 6].compactMap { dow($0) })]
            case .weekly: ev.recurrenceRules = [rule(.weekly, n, days: picked.isEmpty ? nil : picked)]
            case .biweekly: ev.recurrenceRules = [rule(.weekly, 2, days: picked.isEmpty ? nil : picked)]
            case .monthly:
                if let md = item.repeatMonthDays, !md.isEmpty {
                    ev.recurrenceRules = [EKRecurrenceRule(recurrenceWith: .monthly, interval: 1, daysOfTheWeek: nil, daysOfTheMonth: md.map { NSNumber(value: $0) }, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: end)]
                }
                else if let nth = item.repeatNth, let w = item.repeatDays?.first, let d = dow(w, week: nth) { ev.recurrenceRules = [rule(.monthly, 1, days: [d])] }
                else { ev.recurrenceRules = [rule(.monthly, n)] }
            case .yearly: ev.recurrenceRules = [rule(.yearly, 1)]
            }
        } else {
            ev.recurrenceRules = nil
        }
        try store.save(ev, span: item.repeats == nil ? .thisEvent : .futureEvents, commit: true)
        return ev.eventIdentifier
    }

    // MARK: Reminders

    /// A "Due" list in the chosen account when it has reminder lists, else the system's default list.
    private func reminderList() throws -> EKCalendar {
        if let c = store.calendars(for: .reminder).first(where: { $0.title == "Due" && $0.allowsContentModifications }) { return c }
        let src = preferredSourceID.flatMap { pid in store.sources.first(where: { $0.sourceIdentifier == pid }) }.flatMap { $0.calendars(for: .reminder).isEmpty ? nil : $0 }
            ?? store.defaultCalendarForNewReminders()?.source
        if let src {
            let c = EKCalendar(for: .reminder, eventStore: store); c.title = "Due"; c.source = src
            if (try? store.saveCalendar(c, commit: true)) != nil { return c }
        }
        if let d = store.defaultCalendarForNewReminders() { return d }
        throw NSError(domain: "Due", code: 2, userInfo: [NSLocalizedDescriptionKey: "No Reminders list is available"])
    }

    private func saveReminder(_ item: Item, existing existingID: String?) async throws -> String? {
        guard let start = item.start else { return nil }
        if !hasReminderAccess, !(await requestReminderAccess()) { throw NSError(domain: "Due", code: 1, userInfo: [NSLocalizedDescriptionKey: "Reminders access was not granted"]) }
        let existing = existingID.flatMap { store.calendarItem(withIdentifier: $0) as? EKReminder }
        let r = existing ?? EKReminder(eventStore: store)
        r.calendar = try reminderList()
        r.title = item.title
        var notes = ["Created by Due"]
        if let who = item.people, !who.isEmpty { notes.append("With: " + who.joined(separator: ", ")) }
        if let loc = item.location { notes.append("Where: " + loc) }
        r.notes = notes.joined(separator: "\n")
        let cal = Calendar.current
        r.dueDateComponents = item.kind == .timed ? cal.dateComponents([.year, .month, .day, .hour, .minute], from: start) : cal.dateComponents([.year, .month, .day], from: start)
        // No alarm here: Due raises the notification itself, so there is one alert, not two, and it is the one Settings can test.
        r.alarms = []
        r.isCompleted = item.done
        try store.save(r, commit: true)
        return r.calendarItemIdentifier
    }

    /// One-line description of a stored entry, for the self-test.
    public func describe(eventID: String) -> String? {
        let refs = StoredRefs(eventID)
        var found: [String] = []
        if let rid = refs.reminder, let d = describeReminder(rid) { found.append(d) }
        if let e = refs.event, let d = describeEvent(e) { found.append(d) }
        return found.isEmpty ? nil : found.joined(separator: "  +  ")
    }

    private func describeReminder(_ rid: String) -> String? {
        guard let r = store.calendarItem(withIdentifier: rid) as? EKReminder else { return nil }
        let c = r.dueDateComponents
        let alarms = (r.alarms ?? []).compactMap { $0.absoluteDate.map { ISO8601DateFormatter().string(from: $0) } }
        return "REMINDER \(r.title ?? "") | list=\(r.calendar.title) (\(r.calendar.source.title)) | due=\(c.map { "\($0.year ?? 0)-\($0.month ?? 0)-\($0.day ?? 0) \($0.hour.map(String.init) ?? "(no time)"):\($0.minute.map(String.init) ?? "")" } ?? "none") | completed=\(r.isCompleted) | alarms=\(alarms)"
    }

    private func describeEvent(_ eventID: String) -> String? {
        guard let ev = store.event(withIdentifier: eventID) else { return nil }
        let f = ISO8601DateFormatter()
        let offs = (ev.alarms ?? []).map { Int($0.relativeOffset / 60) }
        let rule = (ev.recurrenceRules ?? []).map { "\($0.frequency.rawValue)/\($0.interval)" + ($0.daysOfTheMonth.map { "/days=\($0)" } ?? "") }
        return "\(ev.title ?? "") | calendar=\(ev.calendar.title) (\(ev.calendar.source.title)) | allDay=\(ev.isAllDay) | \(f.string(from: ev.startDate)) to \(f.string(from: ev.endDate)) | alarm offsets (min from start)=\(offs) | location=\(ev.location ?? "-") | tz=\(ev.timeZone?.identifier ?? "-") | rules=\(rule) | notes=\((ev.notes ?? "").replacingOccurrences(of: "\n", with: " / "))"
    }

    public func remove(eventID: String) async throws {
        let refs = StoredRefs(eventID)
        if let rid = refs.reminder, let r = store.calendarItem(withIdentifier: rid) as? EKReminder { try store.remove(r, commit: true) }
        guard let evID = refs.event else { return }
        guard let ev = store.event(withIdentifier: evID) else { return }
        // A repeating entry is removed as a whole series; removing one occurrence would leave the rest in Calendar.
        try store.remove(ev, span: ev.hasRecurrenceRules ? .futureEvents : .thisEvent, commit: true)
    }

    /// Removes an item's entries. The stored id is tried first; the identifier of an event that has synced with a server (Google) can change, so if it
    /// no longer resolves the entry is found by what it is: same title, same start, in any calendar, and created by Due.
    public func remove(item: Item) async throws {
        guard let stored = item.calendarEventID else { return }
        let refs = StoredRefs(stored)
        let resolves = refs.event.map { store.event(withIdentifier: $0) != nil } ?? true
        try await remove(eventID: stored)
        guard !resolves, let start = item.start else { return }
        let pred = store.predicateForEvents(withStart: start.addingTimeInterval(-86400), end: start.addingTimeInterval(2 * 86400), calendars: nil)
        let lookalikes = store.events(matching: pred).filter {
            $0.title == item.title && abs($0.startDate.timeIntervalSince(start)) < 1000 && ($0.notes ?? "").contains("Created by Due")
        }
        for ev in lookalikes { try store.remove(ev, span: ev.hasRecurrenceRules ? .futureEvents : .thisEvent, commit: true) }
    }

    /// Makes a temporary calendar "Due - SelfTestCat" in the destination account, saves an item of that category, checks it landed there, and removes both.
    public func selfTestCategoryRouting() async -> String? {
        guard hasAccess else { return nil }
        // Try the destination account first, then any other account that lets apps create calendars (Google does not).
        let saved = UserDefaults.standard.string(forKey: Self.sourceKey)
        defer { if let saved { UserDefaults.standard.set(saved, forKey: Self.sourceKey) } else { UserDefaults.standard.removeObject(forKey: Self.sourceKey) } }
        let candidates = [destinationSource()].compactMap { $0 } + store.sources.filter { $0.sourceType != .birthdays && $0.sourceType != .subscribed }
        var made: EKCalendar? = nil
        for src in candidates {
            let c = EKCalendar(for: .event, eventStore: store); c.title = "Due - SelfTestCat"; c.source = src
            if (try? store.saveCalendar(c, commit: true)) != nil { made = c; break }
        }
        guard let cal = made else { return "category routing: no account here lets apps create calendars, so it was not tested (a calendar you create yourself is used the same way)" }
        defer { try? store.removeCalendar(cal, commit: true) }
        UserDefaults.standard.set(cal.source.sourceIdentifier, forKey: Self.sourceKey)
        let it = Item(title: "[Due self-test] routed", category: Category("SelfTestCat"), kind: .timed, start: Date().addingTimeInterval(86400 * 3), isEvent: true, durationMin: 30, remindersMin: [60])
        guard let id = try? await save(it) else { return "category routing: save FAILED" }
        let ev = StoredRefs(id).event.flatMap { store.event(withIdentifier: $0) }
        let landed = ev?.calendar.title == "Due - SelfTestCat"
        try? await remove(eventID: id)
        return "category routing: entry for category SelfTestCat landed in \"\(ev?.calendar.title ?? "?")\" (account \(cal.source.title)) = \(landed)"
    }

    /// Removes leftovers of earlier self-tests (entries whose title starts with "[Due self-test]") from every calendar, a year ahead.
    @discardableResult
    public func purgeSelfTestEntries() -> Int {
        guard hasAccess else { return 0 }
        let now = Date(), end = Calendar.current.date(byAdding: .day, value: 400, to: now) ?? now
        var n = 0
        for ev in store.events(matching: store.predicateForEvents(withStart: now.addingTimeInterval(-86400), end: end, calendars: nil)) where (ev.title ?? "").hasPrefix("[Due self-test]") {
            if (try? store.remove(ev, span: ev.hasRecurrenceRules ? .futureEvents : .thisEvent, commit: true)) != nil { n += 1 }
        }
        return n
    }

    /// Writes one temporary entry to a Google account (if one is set up), reads it back and removes it. Tries a temporary calendar first, then the
    /// account's own writable calendar, which is where the app falls back when an account will not create calendars. Returns a log.
    public func selfTestGoogle() async -> String {
        var log: [String] = []
        var ok = hasAccess
        if !ok { ok = await requestAccess() }
        guard ok else { return "calendar access not granted" }
        guard let g = store.sources.first(where: { info($0).kind == "Google" }) else { return "no Google account found in Calendar" }
        let writable = g.calendars(for: .event).filter { $0.allowsContentModifications }
        log.append("google account found; writable calendars in it: \(writable.count)")
        func probe(_ cal: EKCalendar, label: String) {
            let ev = EKEvent(eventStore: store)
            ev.calendar = cal; ev.title = "[Due self-test] google"; ev.location = "Blue Bottle"; ev.notes = "Created by Due"
            ev.startDate = Calendar.current.date(byAdding: .day, value: 3, to: Calendar.current.startOfDay(for: Date()))!.addingTimeInterval(14 * 3600)
            ev.endDate = ev.startDate.addingTimeInterval(1800)
            ev.alarms = [EKAlarm(relativeOffset: -3600)]
            do {
                try store.save(ev, span: .thisEvent, commit: true)
                let back = store.event(withIdentifier: ev.eventIdentifier)
                log.append("\(label): saved, read back = \(back != nil), location kept = \(back?.location == "Blue Bottle"), alarm kept = \((back?.alarms ?? []).count == 1)")
                if let b = back { try store.remove(b, span: .thisEvent, commit: true) }
                log.append("\(label): removed = \(store.event(withIdentifier: ev.eventIdentifier) == nil)")
            } catch { log.append("\(label): FAILED \(error.localizedDescription)") }
        }
        let tmp = EKCalendar(for: .event, eventStore: store)
        tmp.title = "[Due self-test] calendar"; tmp.source = g
        do {
            try store.saveCalendar(tmp, commit: true)
            log.append("creating a calendar in the Google account: allowed")
            probe(tmp, label: "new calendar")
            try? store.removeCalendar(tmp, commit: true)
            log.append("temporary calendar removed")
        } catch {
            log.append("creating a calendar in the Google account: refused (\(error.localizedDescription)); the app then writes to the account's own calendar")
            if let own = writable.first { probe(own, label: "account's own calendar") } else { log.append("no writable Google calendar") }
        }
        // The app's own write path with Google chosen as the destination (the setting is restored afterwards).
        let previous = preferredSourceID
        preferredSourceID = g.sourceIdentifier
        defer { preferredSourceID = previous }
        var it = Item(title: "[Due self-test] app path", category: .personal, kind: .timed, start: Calendar.current.date(byAdding: .day, value: 3, to: Calendar.current.startOfDay(for: Date()))!.addingTimeInterval(15 * 3600), isEvent: true, durationMin: 45, remindersMin: [60])
        it.location = "Blue Bottle"; it.people = ["Priya"]
        do {
            guard let id = try await save(it) else { log.append("app path: no id"); return log.joined(separator: "\n") }
            let d = describe(eventID: id) ?? "NOT FOUND"
            let inGoogle = store.event(withIdentifier: id)?.calendar.source.sourceIdentifier == g.sourceIdentifier
            log.append("app path with Google chosen: saved = \(d != "NOT FOUND"), in the Google account = \(inGoogle), status: \(status().summary.replacingOccurrences(of: #"\(.*?\)"#, with: "(<account>)", options: .regularExpression))")
            try await remove(eventID: id)
            log.append("app path: removed = \(describe(eventID: id) == nil)")
        } catch { log.append("app path FAILED: \(error.localizedDescription)") }
        return log.joined(separator: "\n")
    }
}
