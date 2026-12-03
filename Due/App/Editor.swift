import SwiftUI
import DueCore

struct ItemEditor: View {
    @Environment(AppModel.self) private var m
    @Environment(\.dismiss) private var dismiss
    @State private var d: Item
    @State private var day: Date
    @State private var time: Date
    @State private var duration: Int
    private let originalRepeat: Repeat?
    @State private var blockMinutes = 60
    @State private var customAmount = 45
    @State private var customUnit = 1            // minutes per unit: 1, 60, 1440, 10080

    init(item: Item) {
        _d = State(initialValue: item)
        originalRepeat = item.repeats
        let base = item.start ?? Date()
        _day = State(initialValue: base)
        _time = State(initialValue: item.kind == .timed ? base : Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: base) ?? base)
        _duration = State(initialValue: item.durationMin ?? 60)
    }

    private var reminderOptions: [Int] {
        d.kind == .dateOnly ? [-540, 900, 2340, 9540] : [0, 15, 30, 60, 120, 1440, 2880, 10080]
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $d.title)
                    Picker("Category", selection: $d.category) { ForEach(m.categorySpecs.map { Cat($0.name) }) { Text($0.rawValue).tag($0) } }
                    Picker("Type", selection: $d.kind) {
                        Text("Timed").tag(Kind.timed); Text("Date only").tag(Kind.dateOnly); Text("Ongoing").tag(Kind.ongoing)
                    }
                    .pickerStyle(.segmented)
                }
                Section("Location and details") {
                    TextField("Location", text: Binding(get: { d.location ?? "" }, set: { d.location = $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }))
                    if let url = d.mapsURL { Link(destination: url) { Label("Open in Google Maps", systemImage: "mappin.and.ellipse") } }
                    TextField("Details, notes or links", text: Binding(get: { d.details ?? "" }, set: { d.details = $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }), axis: .vertical)
                        .lineLimit(3...10)
                    ForEach(d.detailLinks, id: \.self) { url in Link(destination: url) { Label(url.host() ?? url.absoluteString, systemImage: "link") } }
                }
                if d.kind != .ongoing {
                    Section {
                        DatePicker("Date", selection: $day, displayedComponents: .date)
                        if d.kind == .timed {
                            DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                            Toggle("Something I attend", isOn: Binding(get: { d.isEvent }, set: { d.isEvent = $0; if $0 { d.trueReminder = nil } }))
                            if !d.isEvent {
                                Toggle("Just a reminder (a to-do with an alert at that moment)", isOn: Binding(get: { d.trueReminder == true }, set: { d.trueReminder = $0 ? true : nil; if $0 { d.remindersMin = d.remindersMin.isEmpty ? [0] : d.remindersMin } }))
                            }
                            if d.isEvent { Stepper("Length: \(duration) min", value: $duration, in: 5...720, step: 5) }
                        }
                        Picker("Repeats", selection: $d.repeats) {
                            Text("Never").tag(Repeat?.none)
                            ForEach(Repeat.allCases, id: \.self) { Text($0.label.prefix(1).uppercased() + $0.label.dropFirst()).tag(Repeat?.some($0)) }
                        }
                    }
                    if !d.isEvent, d.start != nil {
                        Section("Plan time for this") {
                            Stepper("Work block: \(blockMinutes) min", value: $blockMinutes, in: 30...480, step: 30)
                            Button("Find free time and add a work block") { Task { if await m.addWorkBlock(for: finalItem(), minutes: blockMinutes) { m.editing = nil } } }
                            Text("Looks for free working hours (9 to 6, weekdays) before this is due and adds a block to your list and calendar.").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Section("Reminders") {
                        if d.remindersMin.isEmpty { Text("None").foregroundStyle(.secondary) }
                        // Every reminder on the item, however it got there, each with its own remove button.
                        ForEach(d.remindersMin, id: \.self) { opt in
                            HStack {
                                Image(systemName: "bell").foregroundStyle(.secondary)
                                Text(reminderLabel(opt, kind: d.kind).capitalizedFirst)
                                Spacer()
                                Button { d.remindersMin.removeAll { $0 == opt } } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.red) }
                                    .buttonStyle(.borderless).accessibilityLabel("Remove reminder")
                            }
                        }
                        Menu {
                            ForEach(reminderOptions.filter { !d.remindersMin.contains($0) }, id: \.self) { opt in
                                Button(reminderLabel(opt, kind: d.kind).capitalizedFirst) { addReminder(opt) }
                            }
                        } label: { Label("Add a reminder", systemImage: "plus.circle.fill") }
                        // Any other amount, as many as you like.
                        Stepper("\(customAmount) \(customUnitName) before", value: $customAmount, in: 1...99)
                        Picker("Unit", selection: $customUnit) { ForEach(customUnits, id: \.1) { Text($0.0).tag($0.1) } }.pickerStyle(.segmented)
                        Button("Add this reminder") { addReminder(customMinutes) }.disabled(d.remindersMin.contains(customMinutes))
                    }
                } else {
                    Section("Keep in view") {
                        Picker("Nudge", selection: Binding(get: { d.nudge ?? .pinned }, set: { d.nudge = $0 })) {
                            ForEach(Nudge.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                    }
                }
                if m.store.item(d.id) != nil {
                    Section {
                        Button("Delete", role: .destructive) { Task { await m.store.delete(d.id); m.editing = nil } }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(m.store.item(d.id) == nil ? "New reminder" : "Edit")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { m.editing = nil } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { Task { await m.saveEdit(finalItem()) } }.disabled(d.title.trimmingCharacters(in: .whitespaces).isEmpty) }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 520)
        #endif
    }

    /// Units for a custom reminder. A day-only item counts in days and weeks, from 9 AM that day.
    private var customUnits: [(String, Int)] { d.kind == .dateOnly ? [("days", 1440), ("weeks", 10080)] : [("minutes", 1), ("hours", 60), ("days", 1440), ("weeks", 10080)] }
    private var customMinutes: Int {
        let unit = customUnits.contains { $0.1 == customUnit } ? customUnit : customUnits[0].1
        let base = customAmount * unit
        return d.kind == .dateOnly ? base - 540 : base          // "3 days before" a day-only item means 9 AM that many days ahead
    }
    private var customUnitName: String { customUnits.first { $0.1 == customUnit }?.0 ?? customUnits[0].0 }
    private func addReminder(_ minutes: Int) {
        if !d.remindersMin.contains(minutes) { d.remindersMin.append(minutes); d.remindersMin.sort(by: >) }
    }

    private func finalItem() -> Item {
        var it = d
        let cal = Calendar.current
        if it.repeats != originalRepeat { it.repeatDays = nil; it.repeatInterval = nil; it.repeatNth = nil; it.repeatUntil = nil }   // a changed repeat drops the old details
        switch it.kind {
        case .ongoing:
            it.start = nil; it.isEvent = false; it.durationMin = nil; it.remindersMin = []; it.repeats = nil; it.trueReminder = nil
            it.nudge = it.nudge ?? .pinned
        case .dateOnly:
            it.start = cal.startOfDay(for: day); it.isEvent = false; it.durationMin = nil; it.nudge = nil; it.trueReminder = nil
            if let e = it.endDay, e < cal.startOfDay(for: day) { it.endDay = nil }
        case .timed:
            let t = cal.dateComponents([.hour, .minute], from: time)
            it.start = cal.date(bySettingHour: t.hour ?? 9, minute: t.minute ?? 0, second: 0, of: cal.startOfDay(for: day))
            it.durationMin = it.isEvent ? duration : (it.trueReminder == true ? Item.reminderMinutes : nil); it.nudge = nil
            if it.isEvent { it.trueReminder = nil }
        }
        return it
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var m
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClear = false
    @State private var stats = ParseStats()
    @State private var notifStatus = ""

    var body: some View {
        @Bindable var m = m
        NavigationStack {
            Form {
                Section("Model") {
                    LabeledContent("API key") { SecureField("", text: $m.config.apiKey, prompt: Text("Paste your key")).multilineTextAlignment(.trailing) }
                    LabeledContent("Base URL") { TextField("", text: $m.config.baseURL).multilineTextAlignment(.trailing) }
                    LabeledContent("Model") { TextField("", text: $m.config.primaryModel).multilineTextAlignment(.trailing) }
                    LabeledContent("Fallback model") { TextField("", text: $m.config.fallbackModel).multilineTextAlignment(.trailing) }
                    Text("The key is stored in the Keychain on this device only.").font(.footnote).foregroundStyle(.secondary)
                }
                Section("Agent") {
                    Toggle("Ask for a time when it is missing", isOn: $m.askMissingTime)
                    Text("Off: a date with no time becomes an all-day item, so Due asks fewer questions.").font(.footnote).foregroundStyle(.secondary)
                    Toggle("Use the on-device model when the cloud is unreachable", isOn: $m.useOnDevice)
                    Text("Needs Apple Intelligence (macOS or iOS 26). Works with no connection or key, but is less accurate than the cloud model.").font(.footnote).foregroundStyle(.secondary)
                    Toggle("Guess AM or PM for common hours", isOn: $m.guessAmPm)
                    Text("On: \"dentist at 9\" is 9 AM and \"meet at 3\" is 3 PM without a question. 6, 7 and 12 are still asked.").font(.footnote).foregroundStyle(.secondary)
                    Toggle("Use the sentence to settle AM or PM", isOn: $m.contextAmPm)
                    Text("On: \"breakfast at 7\" is 7 AM, \"call at 7\" typed this afternoon is 7 PM, and a short model check reads other clues. If nothing tells, Due still asks.").font(.footnote).foregroundStyle(.secondary)
                    Toggle("Ask what time \"evening\" or \"after school\" means", isOn: $m.askVagueTimes)
                    Text("Off: Due uses a default hour for vague times. On: it asks, which catches more wrong guesses and adds a question to about 1 item in 65.").font(.footnote).foregroundStyle(.secondary)
                    Toggle("Show model, timing and cost after each item", isOn: $m.showDiagnostics)
                    Toggle("Parse while I type", isOn: $m.prefetchEnabled)
                    Text("On: when you pause for a moment, Due starts reading the sentence in the background, so the result is often ready the instant you press Enter. It costs extra calls (about a hundredth of a cent each); the counts are below.").font(.footnote).foregroundStyle(.secondary)
                }
                Section("Usage so far") {
                    LabeledContent("Parses", value: "\(stats.parses)")
                    LabeledContent("Questions per parse", value: String(format: "%.2f", stats.questionsPerParse))
                    LabeledContent("Latency, median / 95th", value: String(format: "%.2f s / %.2f s", stats.p50, stats.p95))
                    LabeledContent("Cost per parse", value: String(format: "$%.5f", stats.costPerParse))
                    LabeledContent("Corrections recorded", value: "\(m.store.memory.state.corrections.count)")
                    let t = TimingLog.summary(TimingLog.load())
                    if t.captures > 0 {
                        LabeledContent("Enter to result, median", value: String(format: "%.2f s", t.medianWait))
                        LabeledContent("Parsed while typing was used", value: "\(t.hits) of \(t.captures); \(m.prefetcher.started) background parses started this session")
                        LabeledContent("Typing time, median", value: String(format: "%.1f s", t.medianTyped))
                        if t.medianAnswer > 0 { LabeledContent("Time to answer a question, median", value: String(format: "%.1f s", t.medianAnswer)) }
                    }
                }
                Section("Appearance") {
                    Picker("Theme", selection: $m.appearance) { ForEach(Appearance.allCases) { Text($0.label).tag($0) } }.pickerStyle(.segmented)
                }
                Section("Notifications") {
                    Text(notifStatus.isEmpty ? "Checking…" : notifStatus).font(.footnote).foregroundStyle(.secondary)
                        .task { notifStatus = await m.scheduler.permissionText() }
                    Text("Due raises the alert for every reminder and event reminder itself (an event may also get Calendar's own alert). If these buttons show nothing, check that notifications are allowed for Due in the system settings, and that no Focus is silencing them.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Send a test notification now") { Task { m.notificationReport = await m.scheduler.sendTest() } }
                    Button("Add a test reminder for 1 minute from now") { Task { m.notificationReport = await m.addTestReminder() } }
                    if !m.notificationReport.isEmpty { Text(m.notificationReport).font(.footnote).foregroundStyle(.secondary) }
                }
                Section("Calendar") {
                    if m.eventKit.googleSources().count > 1 {
                        // Several Google accounts on this device: pick which email gets the entries.
                        Menu("Use Google Calendar for everything…") {
                            ForEach(m.eventKit.googleSources()) { g in Button(g.name) { Task { m.googleReport = await m.useGoogleForEverything(sourceID: g.id) } } }
                        }
                    } else {
                        Button("Use Google Calendar for everything") { Task { m.googleReport = await m.useGoogleForEverything() } }
                    }
                    if !m.googleReport.isEmpty { Text(m.googleReport).font(.footnote).foregroundStyle(.secondary) }
                    Toggle("Write dated items to the Due calendar", isOn: $m.calendarEnabled)
                    Text(m.calendarStatus.summary).font(.footnote).foregroundStyle(.secondary)
                    Toggle("Tasks and deadlines go to Reminders", isOn: Binding(get: { m.eventKit.tasksToReminders }, set: { m.eventKit.tasksToReminders = $0; m.refreshCalendarStatus() }))
                    Text("A deadline or a task with a day becomes a to-do in a Due list in the Reminders app, with an alert you can check off. Events, repeating items and multi-day spans stay in Calendar. Reminders sync through iCloud; Google Calendar does not show them.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if m.eventKit.tasksToReminders, !m.eventKit.hasReminderAccess {
                        Button("Allow Reminders access") { Task { _ = await m.eventKit.requestReminderAccess(); m.refreshCalendarStatus() } }
                    }
                    if m.eventKit.hasAccess {
                        Picker("Create entries in", selection: Binding(get: { m.eventKit.preferredSourceID ?? "" }, set: { m.setCalendarSource($0.isEmpty ? nil : $0) })) {
                            Text("System default").tag("")
                            ForEach(m.eventKit.sources()) { Text("\($0.name) (\($0.kind))").tag($0.id) }
                        }
                        if !m.eventKit.writableCalendars().isEmpty {
                            Picker("Calendar", selection: Binding(get: { m.eventKit.preferredCalendarID ?? "" }, set: { m.eventKit.preferredCalendarID = $0.isEmpty ? nil : $0; m.refreshCalendarStatus() })) {
                                Text("Automatic").tag("")
                                ForEach(m.eventKit.writableCalendars(), id: \.id) { Text($0.title).tag($0.id) }
                            }
                        }
                        Text("Only accounts added under iOS Settings, Calendar, Accounts appear in this list. The Google Calendar app keeps its own list of accounts, which Due cannot see; to use another email, add it in iOS Settings (Add Account, Google, Calendars on). A calendar shared with you, or one of your other calendars, shows up in the Calendar menu above.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("Move existing entries to this account") { Task { await m.store.moveAllToCurrentCalendar(); m.refreshCalendarStatus() } }
                        Text("Colors in Google Calendar: Google does not let other apps set an event's color or create calendars, but a calendar you make keeps its own color. In Google Calendar on the web, create calendars named \"Due - CS2680\", \"Due - Recruiting\" and so on (one per category), pick a color for each, then press the move button above. Due files each entry in its category's calendar; without one, it uses your main calendar.")
                            .font(.footnote).foregroundStyle(.secondary)
                        let routing = m.categoryRoutingText
                        if !routing.isEmpty { Text(routing).font(.footnote).foregroundStyle(.secondary) }
                    } else {
                        Button("Allow calendar access") { Task { _ = await m.eventKit.requestAccess(); m.refreshCalendarStatus() } }
                    }
                }
                Section("What Due has learned") {
                    if let eod = m.store.memory.eod {
                        HStack { Text("\"End of day\" means \(formatTime(eod))"); Spacer(); Button("Forget") { m.store.memory.setEOD(nil) }.buttonStyle(.borderless) }
                    }
                    if m.store.memory.rules.isEmpty { Text("No rules yet. Change a reminder or length on an item and Due will offer to remember it.").font(.footnote).foregroundStyle(.secondary) }
                    ForEach(m.store.memory.rules) { r in
                        HStack { Text(r.text); Spacer(); Button("Remove") { m.store.memory.remove(rule: r.id) }.buttonStyle(.borderless) }
                    }
                    Text("\(m.store.memory.state.corrections.count) corrections recorded").font(.footnote).foregroundStyle(.secondary)
                }
                Section("Your habits") {
                    Toggle("Suggest usual lengths and reminders", isOn: Binding(get: { m.store.memory.habitsEnabled }, set: { m.store.memory.setHabitsEnabled($0) }))
                    if m.store.memory.habitsEnabled {
                        let habits = m.store.memory.learnedHabits()
                        if habits.isEmpty { Text("Nothing yet. After you type or change a length or reminder for similar items three times, Due suggests it on the next one. It only suggests; you tap to apply.").font(.footnote).foregroundStyle(.secondary) }
                        ForEach(habits, id: \.text) { h in
                            HStack { VStack(alignment: .leading, spacing: 1) { Text(h.text); Text(h.evidence).font(.footnote).foregroundStyle(.secondary) }
                                Spacer(); Button("Forget") { m.store.memory.forget(h.key) }.buttonStyle(.borderless) }
                        }
                        if !m.store.memory.habitObservations.isEmpty { Button("Forget all habits", role: .destructive) { m.store.memory.forgetAllHabits() } }
                    }
                }
                Section("Data") {
                    Button("Add a sample week") { Task { await m.addSampleWeek() } }
                    Button("Delete all items", role: .destructive) { confirmClear = true }
                }
            }
            .formStyle(.grouped)
            .onAppear { stats = ParseLog.stats(); m.refreshCalendarStatus() }
            .navigationTitle("Settings")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { m.saveConfig(); dismiss() } } }
            .confirmationDialog("Delete every item and its calendar entry?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Delete all", role: .destructive) { Task { await m.store.removeAll() } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 560)
        #endif
    }
}
