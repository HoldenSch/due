import SwiftUI
import UserNotifications
import EventKit
import DueCore

enum CaptureState {
    case idle
    case parsing
    case asking(ParseOutcome, Question)
    case saved(Item)
    case removed(Item)
    case changed(old: Item, new: Item, message: String)
    case notice(String)
    case duplicate(existing: Item, new: Item)
    case pick(verb: String, original: String, [Item])
    case batchDone(added: Int, skipped: Int)
    case error(String)
}

enum PhoneTab: CaseIterable, Hashable { case today, week, ongoing }

/// Light, dark, or follow the system.
enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String { switch self { case .system: return "System"; case .light: return "Light"; case .dark: return "Dark" } }
    var scheme: ColorScheme? { switch self { case .system: return nil; case .light: return .light; case .dark: return .dark } }
}

enum CategoryEditTarget: Identifiable, Equatable {
    case new
    case edit(String)
    var id: String { switch self { case .new: return "new"; case .edit(let n): return "edit-\(n)" } }
}

@MainActor
@Observable
final class AppModel {
    let store: ItemStore
    let eventKit = EventKitCalendar()
    let scheduler = NudgeScheduler()
    private let presenter = NotificationPresenter()

    var config: LLMConfig
    var tab: DueCore.Category? = nil          // nil means All
    var weekOffset = 0
    var phoneTab: PhoneTab = .today
    var showCapturePhone = false
    var showSettings = false
    var showBulk = false
    var focusRequest = 0
    var phoneDay = Calendar.current.startOfDay(for: Date())

    var captureText = ""
    /// Parse in the background once the text has been still for a moment, so the answer is ready at Enter (see ParsePrefetcher). Costs extra calls.
    var prefetchEnabled: Bool = (UserDefaults.standard.object(forKey: "prefetch") as? Bool) ?? true { didSet { UserDefaults.standard.set(prefetchEnabled, forKey: "prefetch"); if !prefetchEnabled { prefetcher.reset() } } }
    let prefetcher = ParsePrefetcher()
    private var typingStartedAt: Date?
    private var askShownAt: Date?
    var capture: CaptureState = .idle
    var editing: Item?
    var ruleSuggestion: Rule?
    var justAdded: UUID?
    var savedCount = 0
    var askCount = 0
    var showWelcome = !UserDefaults.standard.bool(forKey: "didWelcome") && !CommandLine.arguments.contains("--sample") && !CommandLine.arguments.contains("--sample-stress") && !CommandLine.arguments.contains("--snapshot")
    var calendarStatus = CalendarStatus(access: false, dueCalendarExists: false, source: nil, summary: "")
    /// Titles of events the item just saved overlaps, shown on the confirmation card.
    var lastConflicts: [String] = []
    var lastTelemetry: Telemetry?
    var showDiagnostics: Bool { didSet { UserDefaults.standard.set(showDiagnostics, forKey: "showDiagnostics") } }
    /// Use Apple's on-device model when the cloud model cannot answer (no key, offline, outage). Weaker, but the app keeps working.
    var useOnDevice: Bool { didSet { UserDefaults.standard.set(useOnDevice, forKey: "useOnDevice") } }
    var guessAmPm: Bool { didSet { UserDefaults.standard.set(guessAmPm, forKey: "guessAmPm") } }
    var contextAmPm: Bool { didSet { UserDefaults.standard.set(contextAmPm, forKey: "contextAmPm") } }
    var askVagueTimes: Bool { didSet { UserDefaults.standard.set(askVagueTimes, forKey: "askVagueTimes") } }
    var askMissingTime: Bool { didSet { UserDefaults.standard.set(askMissingTime, forKey: "askMissingTime") } }
    /// The user's own categories (names, what belongs in each, color). Mirrored into `CategoryRegistry` for the parser.
    var categorySpecs: [CategorySpec]
    /// Where answers that fit no category are filed ("everything else").
    var fallbackCategory: String
    /// Bumped when the list changes so every view that shows a category color or name is rebuilt.
    var categoryVersion = 0
    /// The category editor sheet: a new category, or an existing one by name.
    var categoryEditor: CategoryEditTarget? = nil
    var appearance: Appearance = Appearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "") ?? .system { didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "appearance") } }
    /// Text under the notification checks in Settings.
    var notificationReport = ""
    var googleReport = ""
    var calendarEnabled: Bool { didSet { UserDefaults.standard.set(calendarEnabled, forKey: "calendarEnabled"); applyCalendar() } }

    init() {
        if !CommandLine.arguments.contains("--no-notifications") { UNUserNotificationCenter.current().delegate = presenter }
        let d = UserDefaults.standard
        var cfg = LLMConfig()
        cfg.baseURL = d.string(forKey: "baseURL") ?? cfg.baseURL
        cfg.primaryModel = d.string(forKey: "primaryModel") ?? cfg.primaryModel
        cfg.fallbackModel = d.string(forKey: "fallbackModel") ?? cfg.fallbackModel
        cfg.apiKey = KeychainStore.get() ?? ProcessInfo.processInfo.environment["CS2680_API_KEY"] ?? ""
        config = cfg
        calendarEnabled = d.object(forKey: "calendarEnabled") as? Bool ?? true
        showDiagnostics = d.bool(forKey: "showDiagnostics")
        askMissingTime = d.bool(forKey: "askMissingTime")
        guessAmPm = d.object(forKey: "guessAmPm") as? Bool ?? true
        askVagueTimes = d.object(forKey: "askVagueTimes") as? Bool ?? false
        contextAmPm = d.object(forKey: "contextAmPm") as? Bool ?? true
        useOnDevice = d.object(forKey: "useOnDevice") as? Bool ?? true
        if let data = d.data(forKey: "categorySpecs"), let specs = try? JSONDecoder().decode([CategorySpec].self, from: data), !specs.isEmpty { categorySpecs = specs }
        else { categorySpecs = CategoryRegistry.defaultSpecs }
        fallbackCategory = d.string(forKey: "fallbackCategory") ?? "Personal"
        store = ItemStore()
        CategoryRegistry.shared.specs = categorySpecs
        CategoryRegistry.shared.fallbackName = fallbackCategory
        store.nudges = scheduler
        applyCalendar()
        scheduler.sync(store.items, includeDated: store.calendar == nil)
        warm()      // the proxy answers the first call of a session slowly
    }

    private func applyCalendar() {
        store.calendar = calendarEnabled ? eventKit : nil
        scheduler.sync(store.items, includeDated: store.calendar == nil)
    }

    /// Ask the capture field to take focus (menu shortcut and global hotkey).
    func focusCapture() { showCapturePhone = true; focusRequest += 1 }

    /// Put example text into the capture field (used by the empty state).
    func fill(_ text: String) { captureText = text; showCapturePhone = true }

    func saveConfig() {
        let d = UserDefaults.standard
        d.set(config.baseURL, forKey: "baseURL"); d.set(config.primaryModel, forKey: "primaryModel"); d.set(config.fallbackModel, forKey: "fallbackModel")
        KeychainStore.set(config.apiKey)
    }

    var parser: Parser {
        let apple = useOnDevice ? makeAppleLLM() : nil
        let p = Parser(llm: RouterLLM(cloud: LLMClient(config: config), apple: apple), config: config, memory: store.memory)
        p.offlineModel = apple == nil ? nil : "apple"
        p.askMissingTime = askMissingTime
        p.guessConfidentBareHours = guessAmPm
        p.askVagueTime = askVagueTimes
        p.contextAmPm = contextAmPm
        p.dayFirst = DateResolver.dayFirst(for: .current)   // "3/12" follows the device's date order
        return p
    }

    // MARK: categories

    private func commitCategories() {
        CategoryRegistry.shared.specs = categorySpecs
        if !categorySpecs.contains(where: { $0.name == fallbackCategory }) { fallbackCategory = categorySpecs.last?.name ?? "Personal" }
        CategoryRegistry.shared.fallbackName = fallbackCategory
        if let data = try? JSONEncoder().encode(categorySpecs) { UserDefaults.standard.set(data, forKey: "categorySpecs") }
        UserDefaults.standard.set(fallbackCategory, forKey: "fallbackCategory")
        if let t = tab, !categorySpecs.contains(where: { $0.name == t.rawValue }) { tab = nil }
        categoryVersion += 1
    }

    /// Adds a category with the details given in the editor.
    func createCategory(name: String, hint: String, color: Int, catchAll: Bool) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, categorySpecs.count < CategoryRegistry.maxCount, !categorySpecs.contains(where: { $0.name.lowercased() == n.lowercased() }) else { return }
        categorySpecs.append(CategorySpec(n, hint.trimmingCharacters(in: .whitespacesAndNewlines), color))
        if catchAll { fallbackCategory = n }
        commitCategories()
        withAnimation(Motion.pop) { tab = Category(n) }
    }

    /// Applies the editor's changes to an existing category (rename moves its items, corrections and rules along).
    func updateCategory(_ old: String, name: String, hint: String, color: Int, catchAll: Bool) async {
        setCategory(old, hint: hint.trimmingCharacters(in: .whitespacesAndNewlines), color: color)
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var current = old
        if n != old, !n.isEmpty { await renameCategory(old, to: n); if categorySpecs.contains(where: { $0.name == n }) { current = n } }
        if catchAll { setFallbackCategory(current) }
    }

    func addCategory() {
        guard categorySpecs.count < CategoryRegistry.maxCount else { return }
        var n = categorySpecs.count + 1
        while categorySpecs.contains(where: { $0.name == "Category \(n)" }) { n += 1 }
        let used = Set(categorySpecs.map(\.colorIndex))
        categorySpecs.append(CategorySpec("Category \(n)", "", (0..<Theme.palette.count).first { !used.contains($0) } ?? categorySpecs.count))
        commitCategories()
    }

    func setCategory(_ name: String, hint: String? = nil, color: Int? = nil) {
        guard let i = categorySpecs.firstIndex(where: { $0.name == name }) else { return }
        if let hint { categorySpecs[i].hint = hint }
        if let color { categorySpecs[i].colorIndex = color }
        commitCategories()
    }

    /// Renames a category everywhere: the list, saved items, corrections and rules, and the open tab.
    func renameCategory(_ old: String, to new: String) async {
        let name = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != old, !categorySpecs.contains(where: { $0.name.lowercased() == name.lowercased() }),
              let i = categorySpecs.firstIndex(where: { $0.name == old }) else { return }
        categorySpecs[i].name = name
        if fallbackCategory == old { fallbackCategory = name }
        if tab?.rawValue == old { tab = Category(name) }
        await store.reassign(from: Category(old), to: Category(name))
        commitCategories()
    }

    /// Deletes a category; its items move to the catch-all (or the first other category if this was the catch-all).
    func deleteCategory(_ name: String) async {
        guard categorySpecs.count > 1, let i = categorySpecs.firstIndex(where: { $0.name == name }) else { return }
        let target = name == fallbackCategory ? (categorySpecs.first { $0.name != name }?.name ?? name) : fallbackCategory
        await store.reassign(from: Category(name), to: Category(target))
        categorySpecs.remove(at: i)
        if fallbackCategory == name { fallbackCategory = target }
        commitCategories()
    }

    func setFallbackCategory(_ name: String) { fallbackCategory = name; commitCategories() }

    /// Changes the popover state with an animation. SwiftUI occasionally missed a change that landed within a millisecond
    /// of a re-evaluation of the popover (seen while saving a batch), leaving a stale card on screen. Re-asserting the
    /// value a moment later makes the view catch up.
    private func setCapture(_ c: CaptureState) {
        if case .asking = c { askShownAt = Date() }
        withAnimation(Motion.pop) { capture = c }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            capture = capture
        }
    }

    /// Key that changes whenever the capture popover changes, so SwiftUI can animate between states.
    var captureKey: String {
        switch capture {
        case .idle: return "idle"
        case .parsing: return "parsing"
        case .asking(_, let q): return "asking-\(q.prompt)"
        case .saved(let it): return "saved-\(it.id)"
        case .removed(let it): return "removed-\(it.id)"
        case .changed(_, let n, let msg): return "changed-\(n.id)-\(msg)"
        case .notice(let m): return "notice-\(m)"
        case .duplicate(_, let n): return "duplicate-\(n.id)"
        case .pick(_, let o, _): return "pick-\(o)"
        case .batchDone(let a, let k): return "batch-\(a)-\(k)"
        case .error(let m): return "error-\(m)"
        }
    }

    // MARK: filtering
    var visible: [Item] { store.items.filter { tab == nil || $0.category == tab } }

    func count(for c: DueCore.Category?) -> Int {
        store.items.filter { (c == nil || $0.category == c) && !$0.done }.count
    }

    // MARK: capture
    func submit() async {
        let text = captureText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let cmd = parseCommand(text, items: store.items, now: Date(), timeZone: .current, dayFirst: parser.dayFirst) {
            captureText = ""
            await runCommand(cmd, original: text)
            focusRequest += 1
            return
        }
        if splitItems(text).count > 1 { await submitMany(text); return }
        setCapture(.parsing)
        let enterAt = Date()
        do {
            var hit = false
            let o: ParseOutcome
            if prefetchEnabled, let ready = await prefetcher.take(text) { o = ready; hit = true }
            else { prefetcher.reset(); o = try await parser.parse(text) }
            let waited = Date().timeIntervalSince(enterAt)
            ParseLog.append(ParseLog.entry(for: o))
            lastTelemetry = o.telemetry
            await handle(o)
            var e = TimingEntry(kind: "capture"); e.chars = text.count; e.typedSec = enterAt.timeIntervalSince(typingStartedAt ?? enterAt)
            e.waitSec = waited; e.prefetchHit = hit; if case .asking = capture { e.asked = true }
            TimingLog.append(e)
            typingStartedAt = nil
        } catch {
            setCapture(.error(friendly(error)))
        }
    }

    /// A raw framework error means nothing to the user; say what happened and what to do.
    private func friendly(_ e: Error) -> String {
        let d = e.localizedDescription
        if d.contains("FoundationModels") || d.contains("GenerationError") {
            return "Couldn't reach the cloud model, and the on-device model isn't available here (it needs Apple Intelligence). Check your API key and connection in Settings."
        }
        return d
    }

    // MARK: batch (several tasks pasted at once)
    private var batchActive = false
    private var queue: [ParseOutcome] = []
    private var batchAdded = 0
    private var batchSkipped = 0
    private var batchIDs: [UUID] = []
    var queuedCount: Int { queue.count }

    /// Parse every line in parallel. Unambiguous ones are saved immediately; the rest are asked about one at a time.
    func submitMany(_ text: String) async {
        let lines = splitItems(text)
        guard !lines.isEmpty else { return }
        setCapture(.parsing)
        let results = await parser.parseMany(lines)
        batchActive = true; batchAdded = 0; batchSkipped = 0; batchIDs = []; queue = []
        var firstError: String?
        for r in results {
            switch r {
            case .failure(let e): batchSkipped += 1; firstError = firstError ?? e.localizedDescription
            case .success(let o):
                ParseLog.append(ParseLog.entry(for: o)); lastTelemetry = o.telemetry
                switch o.decision {
                case .accept:
                    let saved = await store.add(parser.makeItem(o))
                    batchAdded += 1; batchIDs.append(saved.id); savedCount += 1; reveal(saved)
                case .ask: queue.append(o)
                }
            }
        }
        // Let SwiftUI finish rendering the items just added before the popover changes: a state change landing
        // in the same instant as a re-evaluation of the popover was being missed.
        try? await Task.sleep(for: .milliseconds(120))
        if batchAdded == 0 && queue.isEmpty, let e = firstError { batchActive = false; setCapture(.error(e)); return }
        advanceBatch()
    }

    private func advanceBatch() {
        if !queue.isEmpty {
            let next = queue.removeFirst()
            if case .ask(let q) = next.decision { askCount += 1; setCapture(.asking(next, q)); return }
        }
        batchActive = false
        setCapture(.batchDone(added: batchAdded, skipped: batchSkipped))
        captureText = ""
        showCapturePhone = false
    }

    func undoBatch() async {
        for id in batchIDs { await store.delete(id) }
        batchIDs = []
        setCapture(.idle)
    }

    @discardableResult
    func save(_ item: Item) async -> Item {
        // Habit suggestions belong to the confirmation card only; the stored item carries none.
        var plain = item; let sugs = plain.suggestions; plain.suggestions = nil
        var saved = await store.add(plain)
        saved.suggestions = sugs
        savedCount += 1
        reveal(saved)
        lastConflicts = conflictLines(for: saved)
        return saved
    }

    /// Other events this one overlaps: items in Due, and busy time on your other calendars (start and end only, never titles).
    func conflictLines(for saved: Item) -> [String] {
        var out = conflicts(for: saved, in: store.items).map(\.title)
        if calendarEnabled, eventKit.hasAccess, saved.kind == .timed, saved.isEvent, let s = saved.start {
            let end = s.addingTimeInterval(Double(saved.durationMin ?? 60) * 60)
            let busy = eventKit.busyIntervals(from: s.addingTimeInterval(-3600), to: end.addingTimeInterval(3600))
            if let first = busyOverlaps(for: saved, busy: busy).first { out.append("another calendar (\(Fmt.time(first.0)) to \(Fmt.time(first.1)))") }
        }
        return out
    }

    func addDuplicateAnyway() async {
        guard case .duplicate(_, let item) = capture else { return }
        let saved = await save(item)
        setCapture(.saved(saved)); captureText = ""; showCapturePhone = false; focusRequest += 1
    }

    /// Tap on "Usually 45 min for gym": applies it as an edit; after repeated accepts the rule banner offers to make it automatic.
    func applySuggestion(_ it: Item, _ sg: HabitSuggestion) async {
        if let rule = await store.applySuggestion(it.id, sg) { ruleSuggestion = rule }
        refreshSavedCard(it.id, removing: sg)
    }

    func dismissSuggestion(_ it: Item, _ sg: HabitSuggestion) {
        store.dismissSuggestion(it.id, sg)
        refreshSavedCard(it.id, removing: sg)
    }

    private func refreshSavedCard(_ id: UUID, removing sg: HabitSuggestion) {
        guard case .saved(let cur) = capture, cur.id == id, var next = store.item(id) else { return }
        let rest = cur.suggestions?.filter { $0 != sg } ?? []
        next.suggestions = rest.isEmpty ? nil : rest
        setCapture(.saved(next))
    }

    func keepExisting() { captureText = ""; setCapture(.idle); focusRequest += 1 }

    /// Choosing one of several matching items for a typed command.
    func pickCandidate(_ item: Item) async {
        guard case .pick(_, let original, _) = capture else { return }
        if let cmd = parseCommand(original, items: [item], now: Date(), timeZone: .current, dayFirst: parser.dayFirst) { await runCommand(cmd, original: original) }
        else { setCapture(.idle) }
    }

    private func handle(_ o: ParseOutcome) async {
        switch o.decision {
        case .accept:
            let item = parser.makeItem(o)
            if let dup = findDuplicate(of: item, in: store.items) {
                if batchActive { batchSkipped += 1; advanceBatch() }
                else { setCapture(.duplicate(existing: dup, new: item)) }
                return
            }
            let saved = await save(item)
            if batchActive {
                batchAdded += 1; batchIDs.append(saved.id); advanceBatch()
            } else {
                setCapture(.saved(saved))
                captureText = ""
                showCapturePhone = false
                focusRequest += 1
            }
        case .ask(let q):
            askCount += 1
            setCapture(.asking(o, q))
        }
    }

    func choose(_ c: Candidate) async {
        guard case .asking(let o, _) = capture else { return }
        logAnswered()
        let o2 = parser.answer(o, with: c)
        ParseLog.append(ParseLog.entry(for: o2, answered: true))
        await handle(o2)
    }

    /// Save the item with a best guess instead of answering. The item is marked so it can be checked later.
    func skipQuestion() async {
        guard case .asking(let o, _) = capture else { return }
        logAnswered()
        let o2 = parser.skip(o)
        ParseLog.append(ParseLog.entry(for: o2, answered: false))
        await handle(o2)
    }

    func answerText(_ s: String) async {
        guard case .asking(let o, let q) = capture else { return }
        logAnswered()
        let o2 = parser.answer(o, text: s)
        // Nothing understood: keep asking.
        if o2.day == o.day && o2.time == o.time { capture = .asking(o, Question(prompt: "I didn't catch that. " + q.prompt, ask: q.ask, candidates: q.candidates)); return }
        ParseLog.append(ParseLog.entry(for: o2, answered: true))
        await handle(o2)
    }

    func cancelCapture() {
        if batchActive { batchSkipped += 1; advanceBatch(); return }     // skip this one, ask the next
        setCapture(.idle)
        focusRequest += 1
    }

    /// Bring a new item into view and flash it, so it is clear where it landed.
    func reveal(_ it: Item) {
        let cal = Calendar.current
        if let s = it.start {
            let days = cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: s)).day ?? 0
            let off = Int((Double(days) / 7).rounded(.down))
            withAnimation(Motion.soft) { weekOffset = off; phoneDay = cal.startOfDay(for: s) }
        }
        if tab != nil && tab != it.category { withAnimation(Motion.pop) { tab = nil } }
        justAdded = it.id
        Task { try? await Task.sleep(for: .seconds(1.8)); if justAdded == it.id { justAdded = nil } }
    }

    /// Cold calls take several seconds. A throwaway parse when the user starts typing warms the connection and the prompt cache.
    private var lastWarm = Date.distantPast
    /// Called on every change of the capture text: remembers when typing began and, if enabled, starts a background parse once the text pauses.
    func captureChanged(_ new: String) {
        let t = new.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { typingStartedAt = nil } else if typingStartedAt == nil { typingStartedAt = Date() }
        guard prefetchEnabled, !config.apiKey.isEmpty else { return }
        switch capture { case .parsing, .asking: return; default: break }
        if t.isEmpty || parseCommand(t, items: store.items, now: Date(), timeZone: .current, dayFirst: DateResolver.dayFirst(for: .current)) != nil || splitItems(t).count > 1 { prefetcher.reset(); return }
        let p = parser
        prefetcher.textChanged(t) { text in try? await p.parse(text) }
    }

    /// How long a question took to answer, for the timing log.
    private func logAnswered() {
        guard let shown = askShownAt else { return }
        askShownAt = nil
        var e = TimingEntry(kind: "answer"); e.answerSec = Date().timeIntervalSince(shown); TimingLog.append(e)
    }

    func warm() {
        guard !config.apiKey.isEmpty, Date().timeIntervalSince(lastWarm) > 90 else { return }
        lastWarm = Date()
        let p = parser
        Task { _ = try? await p.parse("warm up") }
    }

    /// Delete with a short Undo, instead of removing silently.
    func remove(_ item: Item) async {
        await store.delete(item.id)
        setCapture(.removed(item))
    }

    /// Carries out "move dentist to friday", "mark gym done", "cancel the interview".
    func runCommand(_ cmd: ItemCommand, original: String) async {
        switch cmd {
        case .cancel(let it): await remove(it)
        case .done(let it):
            var done = it; done.done = true
            _ = await store.update(done, recordCorrections: false)
            savedCount += 1
            setCapture(.changed(old: it, new: done, message: "Marked done: \(it.title)"))
        case .reschedule(let it, let start, let kind, let label):
            var moved = it; moved.start = start; moved.kind = kind
            _ = await store.update(moved, recordCorrections: false)
            savedCount += 1
            reveal(moved)
            setCapture(.changed(old: it, new: moved, message: "Moved \(it.title) to \(whenSummary(moved))"))
            _ = label
        case .setDuration(let it, let mins):
            var n = it; n.durationMin = mins; n.isEvent = true
            await applyEdit(old: it, new: n, message: "\(it.title) is now \(mins) min", learn: true)
        case .addReminder(let it, let mins):
            var n = it; n.remindersMin = Array(Set(n.remindersMin + [mins])).sorted(by: >)
            await applyEdit(old: it, new: n, message: "Added a reminder to \(it.title)", learn: true)
        case .clearReminders(let it):
            var n = it; n.remindersMin = []
            await applyEdit(old: it, new: n, message: "Cleared reminders on \(it.title)", learn: true)
        case .rename(let it, let name):
            var n = it; n.title = name
            await applyEdit(old: it, new: n, message: "Renamed to \(name)", learn: false)
        case .setCategory(let it, let cat):
            var n = it; n.category = Cat(cat)
            await applyEdit(old: it, new: n, message: "\(it.title) is now in \(cat)", learn: true)
        case .skip(let it, let day):
            await store.skipOccurrence(it.id, day: day)
            savedCount += 1
            setCapture(.notice("Skipped \(it.title) on \(day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))"))
        case .ambiguous(let verb, let candidates, let original):
            setCapture(.pick(verb: verb, original: original, Array(candidates.prefix(4))))
        }
    }

    private func applyEdit(old: Item, new: Item, message: String, learn: Bool) async {
        if let rule = await store.update(new, recordCorrections: learn) { ruleSuggestion = rule }
        savedCount += 1
        setCapture(.changed(old: old, new: new, message: message))
    }

    /// Skip the next occurrence of a repeating item (from its menu).
    func skipNext(_ item: Item) async {
        guard let d = item.nextOccurrence(onOrAfter: Date()) else { return }
        await runCommand(.skip(item, day: d), original: "")
    }

    /// Ticks an item off (or back on). Completing shows a short Undo, since the item leaves the lists.
    func toggleComplete(_ item: Item) async {
        let wasDone = item.done
        await store.toggleDone(item.id)
        guard !wasDone, let now = store.item(item.id) else { return }
        switch capture { case .asking, .parsing, .duplicate, .pick: return; default: break }
        setCapture(.changed(old: item, new: now, message: "Completed \"\(item.title)\""))
    }

    func undoChange() async {
        guard case .changed(let old, _, _) = capture else { return }
        _ = await store.update(old, recordCorrections: false)
        setCapture(.idle)
    }

    /// Finds free working time before a deadline and adds a work block for it.
    @discardableResult
    func addWorkBlock(for item: Item, minutes: Int) async -> Bool {
        guard let due = item.start else { return false }
        let dueMoment = item.kind == .dateOnly ? (Calendar.current.date(byAdding: .day, value: 1, to: due) ?? due) : due
        let busy = (calendarEnabled && eventKit.hasAccess) ? eventKit.busyIntervals(from: Date(), to: dueMoment) : []
        guard let slot = WorkScheduler.findSlot(minutes: minutes, before: dueMoment, items: store.items, now: Date(), busy: busy) else {
            setCapture(.error("No free working time before \"\(item.title)\" is due. Free some time or shorten the block."))
            return false
        }
        var b = Item(title: "Work: \(item.title)", category: item.category, kind: .timed, start: slot, isEvent: true, durationMin: minutes, remindersMin: [15])
        b.workBlockFor = item.id
        let saved = await store.add(b)
        savedCount += 1
        reveal(saved)
        setCapture(.saved(saved))
        return true
    }

    func undoRemoved() async {
        guard case .removed(let it) = capture else { return }
        _ = await store.add(it)
        setCapture(.idle)
    }

    func move(_ item: Item, to cat: Cat) async {
        var it = item; it.category = cat
        _ = await store.update(it)
    }

    /// Clears a confirmation card once it has been on screen long enough, unless something newer replaced it.
    func clearToast(ifKey key: String) {
        guard captureKey == key else { return }
        switch capture { case .saved, .removed, .changed, .notice: setCapture(.idle); default: break }
    }

    func undoSaved() async {
        guard case .saved(let it) = capture else { return }
        await store.delete(it.id)
        captureText = it.sourceText
        setCapture(.idle)
    }

    // MARK: editing
    /// A real reminder one minute ahead, made through the normal path, so the whole chain (Reminders to-do, calendar entry, alert) can be seen working.
    func addTestReminder() async -> String {
        let due = Date().addingTimeInterval(75)
        var it = Item(title: "Due test reminder", category: Category.from(fallbackCategory), kind: .timed, start: due, isEvent: false, durationMin: Item.reminderMinutes, remindersMin: [0], sourceText: "test reminder")
        it.trueReminder = true
        let saved = await save(it)
        let t = DateFormatter(); t.timeStyle = .short
        let where_ = saved.calendarEventID?.hasPrefix("rem:") == true ? "in the Reminders app and on your calendar" : (saved.calendarEventID != nil ? "on your calendar" : "in Due only (Calendar is off)")
        return "Added \"Due test reminder\" for \(t.string(from: due)), \(where_). Due will send a notification then (leave the app or lock the phone to see it as a banner). Delete it afterwards from the list."
    }

    /// A reminder made by hand: opens the editor on a new "just a reminder" an hour ahead; nothing is saved until Save.
    func newReminder() {
        let cal = Calendar.current
        let soon = Date().addingTimeInterval(3600)
        let c = cal.dateComponents([.year, .month, .day, .hour], from: soon)
        var it = Item(title: "", category: Category.from(fallbackCategory), kind: .timed, start: cal.date(from: c), isEvent: false, durationMin: Item.reminderMinutes, remindersMin: [0])
        it.trueReminder = true
        editing = it
    }

    func saveEdit(_ item: Item) async {
        var item = item; item.guessed = nil      // the user has looked at it
        if store.item(item.id) == nil {          // a new item made in the editor
            let saved = await save(item)
            editing = nil; setCapture(.saved(saved)); return
        }
        if let rule = await store.update(item) { ruleSuggestion = rule }
        editing = nil
    }

    func acceptRule() { if let r = ruleSuggestion { store.memory.add(rule: r) }; ruleSuggestion = nil }

    // MARK: week
    var weekDays: [Date] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let start = cal.date(byAdding: .day, value: weekOffset * 7, to: today)!
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
    }

    /// Creates, reads back, updates and deletes three test entries through EventKit. Used by `--selftest-calendar`.
    func selfTestCalendar() async -> String {
        var log: [String] = []
        log.append("authorization status before: \(EKEventStore.authorizationStatus(for: .event).rawValue) (0 not determined, 2 denied, 3 write-only, 4 full)")
        let granted = await eventKit.requestAccess()
        log.append("calendar access granted: \(granted); status after: \(EKEventStore.authorizationStatus(for: .event).rawValue)")
        guard granted else { return log.joined(separator: "\n") }
        let purged = eventKit.purgeSelfTestEntries()
        if purged > 0 { log.append("removed \(purged) leftover self-test entries") }
        let st = eventKit.status()
        log.append("destination: kind=\(st.source?.kind ?? "none") syncs=\(st.source?.syncs.description ?? "n/a") dueCalendarExists=\(st.dueCalendarExists)")
        log.append("accounts available: " + eventKit.sources().map { "\($0.kind)" }.joined(separator: ", "))
        let cal = Calendar.current
        let day = cal.startOfDay(for: cal.date(byAdding: .day, value: 2, to: Date())!)
        func at(_ h: Int) -> Date { cal.date(bySettingHour: h, minute: 0, second: 0, of: day)! }
        var tests: [Item] = [
            Item(title: "[Due self-test] event", category: .recruiting, kind: .timed, start: at(15), isEvent: true, durationMin: 45, remindersMin: [60, 1440]),
            Item(title: "[Due self-test] timed deadline", category: .cs2680, kind: .timed, start: at(17), isEvent: false, remindersMin: [60]),
            Item(title: "[Due self-test] date-only", category: .personal, kind: .dateOnly, start: day, remindersMin: [900, -540]),
            { var i = Item(title: "[Due self-test] true reminder", category: .personal, kind: .timed, start: at(18), isEvent: false, durationMin: Item.reminderMinutes, remindersMin: [0]); i.trueReminder = true; return i }(),
            { var i = Item(title: "[Due self-test] rich event", category: .personal, kind: .timed, start: at(11), isEvent: true, durationMin: 90, remindersMin: [60]); i.location = "Blue Bottle"; i.people = ["Priya"]; i.travelMin = 20; i.timeZoneID = "Europe/London"; return i }(),
            { var i = Item(title: "[Due self-test] twice monthly", category: .personal, kind: .dateOnly, start: day, remindersMin: [900], repeats: .monthly); i.repeatMonthDays = [1, 15]; return i }(),
            { var i = Item(title: "[Due self-test] weekly tue/thu", category: .personal, kind: .timed, start: at(9), isEvent: true, durationMin: 30, repeats: .weekly); i.repeatDays = [3, 5]; i.repeatUntil = day.addingTimeInterval(60 * 86400); return i }(),
            { var i = Item(title: "[Due self-test] span", category: .personal, kind: .dateOnly, start: day); i.endDay = cal.date(byAdding: .day, value: 2, to: day); return i }(),
        ]
        for i in tests.indices {
            do {
                guard let id = try await eventKit.save(tests[i]) else { log.append("FAIL no id for \(tests[i].title)"); continue }
                tests[i].calendarEventID = id
                log.append("saved:   " + (eventKit.describe(eventID: id) ?? "NOT FOUND after save"))
                tests[i].done = true
                _ = try await eventKit.save(tests[i])
                log.append("done:    " + (eventKit.describe(eventID: id) ?? "NOT FOUND"))
                if tests[i].repeats != nil {
                    // skip one occurrence, then check the series survives
                    try await eventKit.skipOccurrence(eventID: id, day: day)
                    log.append(eventKit.describe(eventID: id) != nil ? "skip one occurrence: series still present" : "skip one occurrence: series GONE")
                }
                try await eventKit.remove(eventID: id)
                log.append(eventKit.describe(eventID: id) == nil ? "removed: ok" : "FAIL still present after remove")
            } catch { log.append("FAIL \(tests[i].title): \(error.localizedDescription)") }
        }
        // A calendar named "Due - <Category>" in the destination account receives that category's entries (this is how Google gets one color per category).
        if let r = await eventKit.selfTestCategoryRouting() { log.append(r) }
        let busy = eventKit.busyIntervals(from: day, to: cal.date(byAdding: .day, value: 1, to: day) ?? day)
        log.append("busy intervals read from other calendars on that day: \(busy.count) (start and end only)")
        return log.joined(separator: "\n")
    }

    func finishWelcome() { UserDefaults.standard.set(true, forKey: "didWelcome"); showWelcome = false; focusRequest += 1 }

    func refreshCalendarStatus() { calendarStatus = eventKit.status() }
    /// Which calendar each category's entries go to, in plain words.
    var categoryRoutingText: String {
        guard eventKit.hasAccess else { return "" }
        return eventKit.categoryRouting(categorySpecs.map(\.name)).map { "\($0.category) goes to \"\($0.calendar)\"" }.joined(separator: "\n")
    }

    func setCalendarSource(_ id: String?) { eventKit.preferredSourceID = id; refreshCalendarStatus() }

    /// One step to put everything in Google Calendar: Calendar on, Google as the destination, Reminders off (it does not sync to Google), and
    /// everything already saved moved over. Returns a plain-words result.
    func useGoogleForEverything(sourceID: String? = nil) async -> String {
        if !eventKit.hasAccess, !(await eventKit.requestAccess()) { return "Calendar access was not allowed, so nothing was changed." }
        guard let g = eventKit.googleSources().first(where: { sourceID == nil || $0.id == sourceID }) else {
            return "No Google account is set up in this device's Calendar. Add it first (Settings, Calendar, Accounts, Add Account, Google) and make sure Calendars is on for it, then try again."
        }
        calendarEnabled = true
        eventKit.tasksToReminders = false
        eventKit.preferredSourceID = g.id
        await store.moveAllToCurrentCalendar()
        refreshCalendarStatus()
        let n = store.items.filter { $0.kind != .ongoing && $0.start != nil }.count
        return "Done. \(n) entr\(n == 1 ? "y is" : "ies are") now in your Google calendar (\(g.name)); new ones go there too, deadlines and reminders included. Open Google Calendar and pull to refresh; it can take a minute."
    }

    func addSampleWeek() async {
        for it in SampleData.items() { await store.add(it) }
    }
}

/// A week of plausible items so the app is not empty on first launch. Relative to today.
enum SampleData {
    /// A busy, awkward week for layout checks (`--sample-stress`): events at the same time, chains of overlaps, a deadline on top of events,
    /// very short and very long events, long titles, many all-day items on one day, an event that crosses noon, and a repeating item.
    static func stress(now: Date = Date()) -> [Item] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        func at(_ day: Int, _ h: Int, _ m: Int = 0) -> Date { cal.date(bySettingHour: h, minute: m, second: 0, of: cal.date(byAdding: .day, value: day, to: today)!)! }
        func day(_ d: Int) -> Date { cal.date(byAdding: .day, value: d, to: today)! }
        func ev(_ t: String, _ cat: DueCore.Category, _ d: Int, _ h: Int, _ m: Int = 0, _ len: Int, repeats: Repeat? = nil) -> Item {
            Item(title: t, category: cat, kind: .timed, start: at(d, h, m), isEvent: true, durationMin: len, remindersMin: [60], repeats: repeats)
        }
        var out: [Item] = [
            // three at exactly the same time
            ev("CS2680 section", .cs2680, 1, 10, 0, 60), ev("Recruiting coffee chat", .recruiting, 1, 10, 0, 60), ev("Gym", .personal, 1, 10, 0, 60),
            // a chain: A overlaps B, B overlaps C, A does not overlap C
            ev("Standup", .cs2680, 2, 9, 0, 45), ev("Interview prep with the Bain team", .recruiting, 2, 9, 30, 60), ev("Lunch w/ Priya and the whole product lab", .personal, 2, 10, 15, 60),
            // a deadline pill landing inside two events
            ev("Office hours", .cs2680, 3, 14, 0, 120), ev("Info session", .recruiting, 3, 14, 30, 60),
            Item(title: "pset 9 due", category: .cs2680, kind: .timed, start: at(3, 14, 45), remindersMin: [1440, 60]),
            // very short, very long, and an event across noon
            ev("Quick sync", .cs2680, 4, 11, 0, 10), ev("Hackathon, all day with the team and the sponsors and a very long title that has to wrap", .personal, 4, 9, 0, 480), ev("Brunch", .personal, 4, 11, 30, 90),
            // ten starting in the same hour on one day
        ]
        for i in 0..<10 { out.append(ev("Slot \(i + 1)", [.cs2680, .recruiting, .personal][i % 3], 5, 16, i * 5, 45)) }
        // many all-day items on one day
        for i in 0..<7 { out.append(Item(title: "Due: assignment \(i + 1) with a longer name", category: [.cs2680, .recruiting, .personal][i % 3], kind: .dateOnly, start: day(6), remindersMin: [-540])) }
        // a repeating item and a multi-day span
        out.append(ev("Daily standup", .cs2680, 0, 9, 30, 15, repeats: .daily))
        var span = Item(title: "Conference in Boston", category: .recruiting, kind: .dateOnly, start: day(2), remindersMin: [-540]); span.endDay = day(4); out.append(span)
        return out
    }

    static func items(now: Date = Date()) -> [Item] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        func at(_ day: Int, _ h: Int, _ m: Int = 0) -> Date {
            cal.date(bySettingHour: h, minute: m, second: 0, of: cal.date(byAdding: .day, value: day, to: today)!)!
        }
        func day(_ d: Int) -> Date { cal.date(byAdding: .day, value: d, to: today)! }
        return [
            Item(title: "Label 45 test items", category: .cs2680, kind: .timed, start: at(0, 18), remindersMin: [60]),
            Item(title: "CS2680 lecture", category: .cs2680, kind: .timed, start: at(1, 11, 15), isEvent: true, durationMin: 75, remindersMin: [60]),
            Item(title: "Core loop and mock calendar", category: .cs2680, kind: .dateOnly, start: day(1), remindersMin: [900, -540]),
            Item(title: "Interview with Acme", category: .recruiting, kind: .timed, start: at(2, 14), isEvent: true, durationMin: 45, remindersMin: [1440, 60]),
            Item(title: "Gym", category: .personal, kind: .timed, start: at(2, 18), isEvent: true, durationMin: 60, remindersMin: [60], repeats: .weekly),
            Item(title: "Coffee chat with Alex", category: .recruiting, kind: .timed, start: at(4, 10), isEvent: true, durationMin: 30, remindersMin: [60]),
            Item(title: "Pick up laundry", category: .personal, kind: .dateOnly, start: day(4), remindersMin: [-540]),
            Item(title: "Print poster", category: .cs2680, kind: .timed, start: at(5, 17), remindersMin: [1440, 60]),
            Item(title: "Ask Prof. Yang for a recommendation letter", category: .recruiting, kind: .ongoing, nudge: .weekly),
            Item(title: "Renew passport, expires Mar 2027", category: .personal, kind: .ongoing, nudge: .monthly),
            Item(title: "Blog ideas: where Due lost to Todoist", category: .cs2680, kind: .ongoing, nudge: .pinned),
        ]
    }
}
