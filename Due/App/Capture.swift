import SwiftUI
import DueCore

/// Summary line for a saved item: "Fri, Dec 4 · 3:00 PM".
func whenSummary(_ it: Item) -> String {
    switch it.kind {
    case .ongoing: return it.frequency ?? "No date · stays visible"
    case .dateOnly:
        let f = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
        var s = it.start.map { $0.formatted(f) } ?? ""
        if let e = it.endDay, let st = it.start, Calendar.current.startOfDay(for: e) > Calendar.current.startOfDay(for: st) { s += " – " + e.formatted(f) }
        return s + " · all day"
    case .timed:
        guard let s = it.start else { return "" }
        return s.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) + " · " + Fmt.time(s) + zoneSuffix(it)
    }
}

/// " (3 PM GMT)" when a time was given in another zone: the same moment, as it reads there.
func zoneSuffix(_ it: Item) -> String {
    guard let id = it.timeZoneID, let z = TimeZone(identifier: id), let s = it.start else { return "" }
    let f = DateFormatter(); f.timeZone = z; f.dateFormat = "h:mm a"
    return " (" + f.string(from: s).replacingOccurrences(of: ":00", with: "") + " " + (z.abbreviation(for: s) ?? id) + ")"
}

/// Small details to show beside an item: where, with whom, how far.
func detailLine(_ it: Item) -> String? {
    var parts: [String] = []
    if let l = it.location { parts.append("at " + l) }
    if let p = it.people, !p.isEmpty { parts.append("with " + p.joined(separator: ", ")) }
    if let t = it.travelMin { parts.append("\(t) min away") }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
}

/// "Reading…" with a slow pulse while the model works. The pulse is driven by the clock, not by a repeating animation:
/// a repeatForever animation keeps a removed view alive, which left stale cards on screen.
struct Reading: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                WaveDots(color: Theme.palette[0], size: 5)
                Text("Reading").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.muted)
            }
            // The shape of the answer that is about to appear: a title, a day, a time.
            HStack(spacing: 6) {
                SkeletonChip(width: 96)
                SkeletonChip(width: 62)
                SkeletonChip(width: 84)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Three dots that rise and fall in a wave. Driven by a timeline, not a repeatForever animation (see above).
struct WaveDots: View {
    var color: Color = Theme.muted
    var size: CGFloat = 5
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: size * 0.8) {
                ForEach(0..<3, id: \.self) { i in
                    let p = Motion.reduce ? 0.6 : (sin(t * 6 - Double(i) * 0.85) + 1) / 2
                    Circle().fill(color).frame(width: size, height: size)
                        .scaleEffect(0.72 + 0.4 * p).opacity(0.4 + 0.6 * p).offset(y: -size * 0.7 * p)
                }
            }
        }
        .frame(height: size * 2.4)
        .accessibilityLabel("Reading")
    }
}

/// A placeholder chip with a soft highlight sliding across it.
struct SkeletonChip: View {
    let width: CGFloat
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let p = Motion.reduce ? 0.5 : (t * 0.8).truncatingRemainder(dividingBy: 1.5) - 0.25     // highlight position, -0.25 ... 1.25 of the width
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.chip)
                .overlay {
                    GeometryReader { g in
                        LinearGradient(colors: [.clear, Theme.card.opacity(0.85), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: g.size.width * 0.55)
                            .offset(x: (p - 0.275) * g.size.width)
                    }
                    .opacity(Motion.reduce ? 0 : 1)
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .frame(width: width, height: 22)
        .accessibilityHidden(true)
    }
}

/// Left-to-right layout that wraps onto a new line instead of clipping.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews).size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let r = arrange(width: bounds.width, subviews)
        for (i, p) in r.points.enumerated() { subviews[i].place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified) }
    }
    private func arrange(width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], size: CGSize) {
        var pts: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxX: CGFloat = 0
        for v in subviews {
            let sz = v.sizeThatFits(.unspecified)
            if x > 0, x + sz.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            pts.append(CGPoint(x: x, y: y)); x += sz.width + spacing; rowH = max(rowH, sz.height); maxX = max(maxX, x - spacing)
        }
        return (pts, CGSize(width: maxX, height: y + rowH))
    }
}

struct Chip: View {
    let text: String
    var tint: Color? = nil
    var dashed = false
    var body: some View {
        Text(text).font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 9).padding(.vertical, 3)
            .foregroundStyle(dashed ? Theme.palette[2] : Theme.ink)
            .background(tint?.opacity(0.18) ?? Theme.chip, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(dashed ? Theme.palette[2] : .clear, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
    }
}

/// What Due understood, and the one question it needs answered, or the saved confirmation with Undo.
struct CapturePopover: View {
    @Environment(AppModel.self) private var m
    @State private var typed = ""
    @FocusState private var typedFocused: Bool

    var body: some View {
        content
            .task(id: m.captureKey) {
                // A confirmation fades away on its own; a question or an error waits for you.
                let key = m.captureKey
                switch m.capture { case .saved, .removed, .changed: break; default: return }
                try? await Task.sleep(for: .seconds(8))
                m.clearToast(ifKey: key)
            }
    }

    @ViewBuilder private var content: some View {
        switch m.capture {
        case .idle:
            EmptyView()
        case .parsing:
            card { Reading() }
        case .error(let msg):
            card {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.hot)
                        Text(msg).font(.system(size: 12.5)).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    // Actions sit under the message so a long message keeps the full card width on a phone.
                    HStack(spacing: 14) {
                        Spacer()
                        Button("Dismiss") { m.cancelCapture() }.buttonStyle(.plain).font(.system(size: 12.5)).foregroundStyle(Theme.muted)
                        if msg.contains("API key") { Button("Settings") { m.cancelCapture(); m.showSettings = true }.buttonStyle(.plain).font(.system(size: 12.5, weight: .semibold)) }
                    }
                }
            }
        case .notice(let message):
            card {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle").foregroundStyle(Theme.ok)
                    Text(message).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                    Spacer()
                    Button { m.cancelCapture() } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)) }.buttonStyle(.plain).foregroundStyle(Theme.muted)
                }
            }
        case .duplicate(let existing, let new):
            card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "doc.on.doc").foregroundStyle(Theme.palette[2])
                        Text("You already have this").font(.system(size: 13, weight: .semibold))
                    }
                    Text("\(existing.title) · \(whenSummary(existing))").font(.system(size: 12.5)).foregroundStyle(Theme.muted).lineLimit(2)
                    HStack(spacing: 8) {
                        Button { m.keepExisting() } label: {
                            Text("Keep the one I have").font(.system(size: 12.5, weight: .medium)).padding(.horizontal, 12).padding(.vertical, 6)
                                .background(Theme.ink, in: Capsule()).foregroundStyle(Theme.window)
                        }.buttonStyle(Pressable())
                        Button { Task { await m.addDuplicateAnyway() } } label: {
                            Text("Add \"\(new.title)\" anyway").font(.system(size: 12.5)).lineLimit(1).padding(.horizontal, 12).padding(.vertical, 6)
                                .overlay(Capsule().stroke(Theme.line)).foregroundStyle(Theme.muted)
                        }.buttonStyle(Pressable())
                    }
                }
            }
        case .pick(let verb, _, let candidates):
            card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Which one should I \(verb)?").font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Button { m.cancelCapture() } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)) }.buttonStyle(.plain).foregroundStyle(Theme.muted)
                    }
                    ForEach(candidates) { it in
                        Button { Task { await m.pickCandidate(it) } } label: {
                            HStack {
                                Text(it.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                Spacer()
                                Text(whenSummary(it)).font(.system(size: 11.5)).foregroundStyle(Theme.muted).lineLimit(1)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(Theme.chip, in: RoundedRectangle(cornerRadius: 10))
                        }.buttonStyle(Pressable()).foregroundStyle(Theme.ink)
                    }
                }
            }
        case .changed(_, _, let message):
            card {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(Theme.ok)
                    Text(message).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                    Spacer()
                    Button("Undo") { Task { await m.undoChange() } }.buttonStyle(.plain).font(.system(size: 12.5, weight: .semibold))
                }
            }
        case .removed(let it):
            card {
                HStack(spacing: 8) {
                    Image(systemName: "trash").foregroundStyle(Theme.muted)
                    Text("Deleted \"\(it.title)\"").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer()
                    Button("Undo") { Task { await m.undoRemoved() } }.buttonStyle(.plain).font(.system(size: 12.5, weight: .semibold))
                }
            }
        case .saved(let it):
            card {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ok)
                        Text("Added").font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Button("Undo") { Task { await m.undoSaved() } }.buttonStyle(.plain).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.muted)
                    }
                    FlowLayout(spacing: 6) {
                        Chip(text: it.title)
                        Chip(text: it.category.rawValue, tint: it.category.color)
                        Chip(text: whenSummary(it))
                        if let d = detailLine(it) { Chip(text: d) }
                        if !it.remindersMin.isEmpty { Chip(text: "Remind " + it.remindersMin.map { reminderLabel($0, kind: it.kind) }.joined(separator: ", ")) }
                    }
                    ForEach(it.suggestions ?? []) { sg in
                        HStack(spacing: 8) {
                            Image(systemName: "lightbulb").font(.system(size: 11)).foregroundStyle(Theme.palette[1])
                            Text(sg.text).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(2)
                            Spacer(minLength: 6)
                            Button("Not for this") { m.dismissSuggestion(it, sg) }.buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(Theme.faint)
                            Button(sg.action) { Task { await m.applySuggestion(it, sg) } }.buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold))
                                .padding(.horizontal, 9).padding(.vertical, 4).background(Theme.ink, in: Capsule()).foregroundStyle(Theme.window)
                        }
                    }
                    if !m.lastConflicts.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(Theme.palette[2])
                            Text("Overlaps " + m.lastConflicts.prefix(2).joined(separator: " and ")).font(.system(size: 12)).foregroundStyle(Theme.muted)
                        }
                    }
                    if let err = m.store.calendarError { Text(err).font(.system(size: 11.5)).foregroundStyle(Theme.hot) }
                    if m.showDiagnostics, let t = m.lastTelemetry {
                        Text(String(format: "%@ · %.2f s · $%.5f · %d of %d tokens cached%@", t.model, t.latency, t.costUSD, t.usage.cachedTokens, t.usage.promptTokens, t.escalated ? " · escalated" : ""))
                            .font(.system(size: 11)).foregroundStyle(Theme.faint)
                    }
                }
            }
            .task(id: it.id) {
                try? await Task.sleep(for: .seconds((it.suggestions ?? []).isEmpty ? 8 : 15))
                if case .saved(let cur) = m.capture, cur.id == it.id { m.cancelCapture() }
            }
        case .batchDone(let added, let skipped):
            card {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ok)
                    Text("Added \(added) item\(added == 1 ? "" : "s")" + (skipped > 0 ? " · \(skipped) skipped" : "")).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button("Undo all") { Task { await m.undoBatch() } }.buttonStyle(.plain).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.muted)
                    Button { m.cancelCapture() } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)) }.buttonStyle(.plain).foregroundStyle(Theme.muted)
                }
            }
            .task(id: m.captureKey) {
                try? await Task.sleep(for: .seconds(10))
                if case .batchDone = m.capture { m.cancelCapture() }
            }
        case .asking(let o, let q):
            card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                Chip(text: o.fields.title)
                                Chip(text: Cat.from(o.fields.category).rawValue, tint: Cat.from(o.fields.category).color)
                            }
                        }
                        Button { m.cancelCapture() } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).frame(width: 22, height: 22) }
                            .buttonStyle(.plain).foregroundStyle(Theme.muted).accessibilityLabel("Cancel")
                    }
                    HStack {
                        Text(q.prompt).font(.system(size: 14, weight: .semibold))
                        if m.queuedCount > 0 { Spacer(); Text("\(m.queuedCount) more after this").font(.system(size: 11.5)).foregroundStyle(Theme.muted) }
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(q.candidates.enumerated()), id: \.element.id) { i, c in
                                Button { Task { await m.choose(c) } } label: {
                                    HStack(spacing: 6) {
                                        Text(c.label).font(.system(size: 12.5, weight: .medium))
                                        #if os(macOS)
                                        if i < 9 { Text("⌘\(i + 1)").font(.system(size: 10, weight: .medium)).opacity(0.5) }
                                        #endif
                                    }
                                    .padding(.horizontal, 12).padding(.vertical, 6)
                                    .background(Theme.ink, in: Capsule()).foregroundStyle(Theme.window)
                                }
                                .buttonStyle(Pressable())
                                .keyboardShortcut(i < 9 ? KeyEquivalent(Character(String(i + 1))) : KeyEquivalent("0"), modifiers: .command)
                            }
                            Button { Task { await m.skipQuestion() } } label: {
                                Text("Skip, save a guess").font(.system(size: 12.5)).padding(.horizontal, 12).padding(.vertical, 6)
                                    .overlay(Capsule().stroke(Theme.line)).foregroundStyle(Theme.muted)
                            }.buttonStyle(Pressable())
                            TextField("or type it", text: $typed).textFieldStyle(.plain).font(.system(size: 12.5))
                                .autocorrectionDisabled()
                                #if os(iOS)
                                .textInputAutocapitalization(.never)
                                #endif
                                .frame(minWidth: 90)
                                .padding(.horizontal, 10).padding(.vertical, 6).background(Theme.chip, in: Capsule())
                                .focused($typedFocused)
                                #if os(macOS)
                                .onAppear { typedFocused = true }       // on iPhone the keyboard would cover the choices, so only the Mac takes focus
                                #endif
                                .onKeyPress(.escape) { m.cancelCapture(); return .handled }
                                // Return with nothing typed takes the first suggestion, so "type, Return, Return" is the fast path.
                                .onSubmit {
                                    let t = typed.trimmingCharacters(in: .whitespaces); typed = ""
                                    if t.isEmpty, let first = q.candidates.first { Task { await m.choose(first) } } else { Task { await m.answerText(t) } }
                                }
                        }
                    }
                }
            }
        }
    }

    private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        c().padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card).shadow(color: .black.opacity(0.18), radius: 18, y: 8) }
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line))
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

/// The dark pill where you type. Quietly shows what it understands: a rotating example instead of a generic hint, a keycap for the global shortcut,
/// a send button that lights up only when there is something to send, and a soft focus glow.
struct CaptureField: View {
    /// On the phone the bar replaces the tab bar while it is open; with nothing typed, its send button becomes a close button.
    var onClose: (() -> Void)? = nil
    @Environment(AppModel.self) private var m
    @FocusState private var focused: Bool
    @State private var example = 0
    private static let examples = ["dentist thu 3pm, remind me the day before", "pset 6 due fri 11:59pm", "gym every tue and thu 6pm", "coffee w/ priya tmrw 10am",
                                   "renew passport", "call mom sunday at 7pm", "interview with acme dec 9 2pm, remind me 1 day before"]
    private var hasText: Bool { !m.captureText.trimmingCharacters(in: .whitespaces).isEmpty }
    private var parsing: Bool { if case .parsing = m.capture { return true }; return false }
    @Environment(\.colorScheme) private var scheme
    private var glow: Color { Theme.accent }

    var body: some View {
        @Bindable var m = m
        HStack(spacing: 10) {
            Menu {
                Button { m.newReminder() } label: { Label("New reminder…", systemImage: "bell.badge") }
                Button { m.showBulk = true } label: { Label("Add several at once…", systemImage: "list.bullet.rectangle") }
            } label: {
                Image(systemName: "plus").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.barText.opacity(0.85))
                    .frame(width: 30, height: 30).background(Theme.barChip, in: Circle())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            ZStack(alignment: .leading) {
                if m.captureText.isEmpty {
                    Text(Self.examples[example % Self.examples.count])
                        .font(.system(size: 15)).foregroundStyle(Theme.barMuted).lineLimit(1)
                        .id(example).transition(.opacity).allowsHitTesting(false)
                }
                TextField("", text: $m.captureText)
                    .textFieldStyle(.plain).font(.system(size: 15)).foregroundStyle(Theme.barText).tint(glow)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .focused($focused)
                    .onSubmit { Task { await m.submit() } }
                    .submitLabel(.send)
                    .accessibilityLabel("Add a task, a deadline or a note")
            }
            #if os(macOS)
            if !hasText && !parsing {
                Text("⌃⌥Space").font(.system(size: 10.5, weight: .medium, design: .rounded)).foregroundStyle(Theme.barMuted)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(Theme.barLine, lineWidth: 1))
                    .help("Press Control-Option-Space from any app to add a task")
            }
            #endif
            if parsing {
                WaveDots(color: Theme.barText.opacity(0.9), size: 4.5).frame(width: 34, height: 34)
            } else if !hasText, let onClose {
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).frame(width: 34, height: 34)
                        .foregroundStyle(Theme.barMuted).background(Theme.barChip, in: Circle())
                }
                .buttonStyle(Pressable()).accessibilityLabel("Close")
            } else {
                Button { Task { await m.submit() } } label: {
                    Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold)).frame(width: 34, height: 34)
                        .foregroundStyle(hasText ? Theme.sendGlyph : Theme.barMuted)
                        .background(hasText ? Theme.sendOn : Theme.barChip, in: Circle())
                        .scaleEffect(hasText ? 1 : 0.92)
                }
                .buttonStyle(Pressable()).disabled(!hasText).accessibilityLabel("Add")
                .animation(Motion.pop, value: hasText)
            }
        }
        .padding(.leading, 10).padding(.trailing, 9).frame(height: 56)
        .background {
            Capsule().fill(Theme.bar)
                .overlay(Capsule().fill(LinearGradient(colors: [.white.opacity(scheme == .dark ? 0.06 : 0), .clear], startPoint: .top, endPoint: .center)))
                .shadow(color: .black.opacity(scheme == .dark ? 0.28 : 0.10), radius: 22, y: 12)
                .shadow(color: .black.opacity(scheme == .dark ? 0.25 : 0.06), radius: 2, y: 1)
        }
        .overlay(Capsule().strokeBorder(Theme.barLine, lineWidth: 1))
        .overlay(Capsule().strokeBorder(glow.opacity(focused ? 0.55 : 0), lineWidth: 1.5))
        .shadow(color: glow.opacity(focused ? 0.18 : 0), radius: 12)
        .animation(Motion.soft, value: focused)
        .onKeyPress(.escape) { m.cancelCapture(); return .handled }
        .onAppear { focused = true; m.warm() }
        .onChange(of: m.focusRequest) { _, _ in focused = true }
        .onChange(of: m.captureText) { _, new in m.captureChanged(new); if !new.isEmpty { m.warm() } }
        .task {
            // The example changes slowly while the box is empty; nothing moves under Reduce Motion.
            guard !Motion.reduce else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4.5))
                if m.captureText.isEmpty { withAnimation(Motion.soft) { example += 1 } }
            }
        }
    }
}

/// Floating capture area for wide layouts.
struct CaptureDock: View {
    @Environment(AppModel.self) private var m
    var body: some View {
        VStack(spacing: 10) {
            CapturePopover()
            CaptureField()
        }
        .animation(Motion.pop, value: m.captureKey)
        .frame(maxWidth: 560)
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }
}


/// Paste a list: one task per line (bullets and numbers are fine).
struct BulkAddSheet: View {
    @Environment(AppModel.self) private var m
    @State private var text = ""
    private var items: [String] { splitItems(text) }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                Text("One task per line. Bullets, numbers and semicolons are fine. Due adds what is clear and asks about the rest.")
                    .font(.footnote).foregroundStyle(.secondary)
                TextEditor(text: $text).font(.system(size: 14)).scrollContentBackground(.hidden).autocorrectionDisabled()
                    .padding(8).frame(minHeight: 200).background(Theme.chip, in: RoundedRectangle(cornerRadius: 12))
                Text(items.isEmpty ? "Nothing yet" : "\(items.count) item\(items.count == 1 ? "" : "s")").font(.footnote).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(16)
            .navigationTitle("Add several")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { m.showBulk = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add \(items.count)") { let t = text; m.showBulk = false; Task { await m.submitMany(t) } }
                        .disabled(items.isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 360)
        #endif
    }
}
