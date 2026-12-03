import SwiftUI
import DueCore

typealias Cat = DueCore.Category

struct CategoryPills: View {
    @Environment(AppModel.self) private var m
    @Namespace private var ns
    /// What the pill bar highlights. It animates on its own; the lists below switch without animating every row.
    @State private var shown: Cat? = nil
    @State private var started = false

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                pill(nil, "All").id("all")
                ForEach(m.categorySpecs.map { Cat($0.name) }) { c in
                    pill(c, c.rawValue).id(c.rawValue)
                        .contextMenu {
                            Button { m.categoryEditor = .edit(c.rawValue) } label: { Label("Edit category…", systemImage: "pencil") }
                            if m.categorySpecs.count > 1 { Button(role: .destructive) { m.categoryEditor = .edit(c.rawValue) } label: { Label("Delete…", systemImage: "trash") } }
                        }
                }
            }
            .padding(.vertical, 2)
        }
        .sensoryFeedback(.selection, trigger: m.tab)
        .onAppear { if !started { shown = m.tab; started = true } }
        .onChange(of: m.tab) { _, new in
            if shown != new { withAnimation(Motion.pop) { shown = new } }
            withAnimation(Motion.soft) { proxy.scrollTo(new?.rawValue ?? "all", anchor: .center) }     // bring a new or changed selection into view
        }
        }
    }

    private func pill(_ c: Cat?, _ label: String) -> some View {
        let on = shown == c
        return Button {
            withAnimation(Motion.pop) { shown = c }
            var tx = Transaction(); tx.disablesAnimations = true
            withTransaction(tx) { m.tab = c }
        } label: {
            HStack(spacing: 7) {
                Circle().fill(c?.color ?? Theme.faint).frame(width: 8, height: 8)
                Text(label).font(.system(size: 13, weight: .medium))
                Text("\(m.count(for: c))").font(.system(size: 12)).opacity(0.65).contentTransition(.numericText())
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .foregroundStyle(on ? Theme.window : Theme.ink)
            .background {
                ZStack {
                    Capsule().fill(Theme.card)
                    if on { Capsule().fill(Theme.ink).matchedGeometryEffect(id: "selected-pill", in: ns) }
                }
            }
            .overlay(Capsule().stroke(Theme.line))
        }
        .buttonStyle(Pressable())
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct MetricHeader: View {
    @Environment(AppModel.self) private var m
    var body: some View {
        let cal = Calendar.current
        let start = cal.startOfDay(for: Date())
        let weekEnd = cal.date(byAdding: .day, value: 7, to: start)!
        let v = m.visible
        let dueWeek = v.filter { $0.kind != .ongoing && !$0.done && !$0.isEvent && ($0.start ?? .distantFuture) < weekEnd }.count
        let dueToday = v.filter { $0.kind != .ongoing && !$0.done && !$0.isEvent && cal.isDateInToday($0.start ?? .distantFuture) }.count
        let events = v.filter { $0.isEvent && ($0.start ?? .distantFuture) >= start && ($0.start ?? .distantFuture) < weekEnd }.count
        let ongoing = v.filter { $0.kind == .ongoing && !$0.done }.count
        VStack(alignment: .leading, spacing: 2) {
            Text(Date().formatted(.dateTime.weekday(.wide).month(.wide).day()).uppercased()).font(.system(size: 10.5, weight: .semibold)).tracking(0.9).foregroundStyle(Theme.faint)
            Text("\(dueWeek) due this week").font(.system(size: 22, weight: .semibold)).tracking(-0.4).contentTransition(.numericText())
            Text("\(dueToday) today · \(events) events · \(ongoing) ongoing").font(.system(size: 12)).foregroundStyle(Theme.muted).contentTransition(.numericText())
        }
        .animation(Motion.soft, value: dueWeek + dueToday * 100 + events * 10_000 + ongoing * 1_000_000)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The one thing to look at first: the next dated item that has not ended, tinted with its category color.
struct NextUpCard: View {
    @Environment(AppModel.self) private var m
    var body: some View {
        let now = Date()
        let upcoming = m.visible.filter { $0.kind != .ongoing && !$0.done && $0.start != nil && ($0.end ?? $0.start!) >= now }.sorted { $0.start! < $1.start! }
        let next = upcoming.first(where: { $0.kind == .timed }) ?? upcoming.first
        if let item = next, let s = item.start {
            let c = item.category.color
            HStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(c).frame(width: 5)
                VStack(alignment: .leading, spacing: 3) {
                    Text("NEXT UP").font(.system(size: 10.5, weight: .bold)).tracking(1.0).foregroundStyle(c)
                    Text(item.title).font(.system(size: 18, weight: .semibold)).tracking(-0.3).lineLimit(2).foregroundStyle(Theme.ink)
                    HStack(spacing: 6) {
                        Text(when(item, s)).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.ink.opacity(0.75))
                        if item.kind == .timed {
                            Text("·").foregroundStyle(Theme.faint)
                            Text(RelativeDateTimeFormatter.short.localizedString(for: s, relativeTo: now)).font(.system(size: 12.5)).foregroundStyle(Theme.muted)
                        }
                    }
                    if let loc = item.location, !loc.isEmpty {
                        Label(loc, systemImage: "mappin.and.ellipse").font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 14).padding(.horizontal, 16)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(LinearGradient(colors: [c.opacity(0.16), c.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(c.opacity(0.28), lineWidth: 1))
            .contentShape(Rectangle()).onTapGesture { m.editing = item }
            .accessibilityElement(children: .combine)
        }
    }
    private func when(_ item: Item, _ s: Date) -> String {
        let day = Fmt.dayLabel(s)
        switch item.kind {
        case .dateOnly: return day + " · all day"
        default: return day + " · " + (item.isEvent ? "" : "due ") + Fmt.time(s)
        }
    }
}

extension RelativeDateTimeFormatter {
    static let short: RelativeDateTimeFormatter = { let f = RelativeDateTimeFormatter(); f.unitsStyle = .short; return f }()
}

struct CheckButton: View {
    let item: Item
    @Environment(AppModel.self) private var m
    var body: some View {
        Button { Task { await m.toggleComplete(item) } } label: {
            Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 19, weight: .regular))
                .foregroundStyle(item.category.color)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: item.done)
                .symbolEffectsRemoved(Motion.reduce)
                .frame(width: 22, height: 22)
                .contentShape(Circle())
        }
        .buttonStyle(Pressable())
        .sensoryFeedback(trigger: item.done) { _, done in done ? .success : .selection }
        .accessibilityLabel(item.done ? "Mark not done" : "Mark done")
    }
}

struct ItemRow: View {
    let item: Item
    @Environment(AppModel.self) private var m
    @State private var hover = false

    var body: some View {
        HStack(spacing: 10) {
            // Something you attend shows a bar while it is ahead of you (there is nothing to tick); once it has ended it gets the circle, so you can clear it.
            if item.isEvent && !endedOneOff {
                RoundedRectangle(cornerRadius: 3).fill(item.category.color).frame(width: 5, height: 16).frame(width: 22)
            } else {
                CheckButton(item: item)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.system(size: 14, weight: .medium)).lineLimit(item.kind == .ongoing ? 3 : 1)
                    .strikethrough(item.done).foregroundStyle(item.done ? Theme.faint : Theme.ink)
                Text(sub).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 6)
            if let url = item.mapsURL {
                Link(destination: url) { Image(systemName: "mappin.and.ellipse").font(.system(size: 12)).foregroundStyle(Theme.muted) }
                    .accessibilityLabel("Open \(item.location ?? "location") in Google Maps")
            }
            if item.kind != .ongoing {
                Text(trailing).font(.system(size: 12)).foregroundStyle(overdueToday ? Theme.hot : Theme.muted)
            }
        }
        .padding(.vertical, 6).padding(.horizontal, 4)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(fill))
        .contentShape(Rectangle())
        .animation(Motion.soft, value: item.done)
        .animation(.easeOut(duration: 1.2), value: m.justAdded)
        .onHover { hover = $0 }
        .onTapGesture { m.editing = item }
        .itemMenu(item)
        .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.97, anchor: .top)), removal: .opacity))
    }

    private var endedOneOff: Bool {
        guard item.repeats == nil, let e = item.end else { return false }
        return e < Date()
    }

    private var fill: Color {
        if m.justAdded == item.id { return item.category.color.opacity(0.2) }
        return hover ? Theme.chip : .clear
    }

    private var overdueToday: Bool {
        guard item.kind == .timed, !item.isEvent, !item.done, let s = item.start else { return false }
        return Calendar.current.isDateInToday(s)
    }

    private var sub: String {
        if item.kind == .ongoing {
            let days = Calendar.current.dateComponents([.day], from: item.createdAt, to: Date()).day ?? 0
            return "\(item.category.rawValue) · " + (item.frequency.map { $0 + " · " } ?? "") + "\(item.nudge?.label ?? "pinned") · " + (days == 0 ? "just added" : "\(days) d") + (item.guessed == true ? " · guessed" : "")
        }
        return item.category.rawValue + (item.repeatLabel.map { " · repeats \($0)" } ?? "") + (detailLine(item).map { " · " + $0 } ?? "") + (item.guessed == true ? " · guessed, tap to check" : "")
    }

    private var trailing: String {
        guard let s = item.start else { return "" }
        switch item.kind {
        case .timed: return (item.isEvent ? Fmt.time(s) : "Due " + Fmt.time(s)) + zoneSuffix(item)
        case .dateOnly: return "All day"
        case .ongoing: return ""
        }
    }
}

struct SectionTitle: View {
    let icon: String
    let title: String
    var trailing: String? = nil
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: icon).font(.system(size: 13, weight: .medium))
            Text(title).font(.system(size: 13, weight: .semibold))
            Spacer()
            if let trailing { Text(trailing).font(.system(size: 12)).foregroundStyle(Theme.muted).contentTransition(.numericText()) }
        }
    }
}

struct OngoingCard: View {
    var limit: Int? = nil
    @Environment(AppModel.self) private var m
    @State private var expanded = false

    var body: some View {
        let all = m.visible.filter { $0.kind == .ongoing && !$0.done }
        let shown = (limit == nil || expanded) ? all : Array(all.prefix(limit!))
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle(icon: "pin", title: "Ongoing", trailing: "\(all.count)")
            if all.isEmpty {
                Text(m.tab == nil ? "Notes and reminders with no date stay here. Try \"keep in mind: renew passport\"." : "No ongoing notes in \(m.tab!.rawValue).")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).padding(.vertical, 6)
            }
            ForEach(shown) { ItemRow(item: $0) }
            if let limit, all.count > limit {
                Button(expanded ? "Show fewer" : "Show all \(all.count)") { withAnimation(Motion.list) { expanded.toggle() } }
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.palette[0]).buttonStyle(.plain).padding(.vertical, 4)
            }
        }
        .padding(14)
        .card()
        .animation(Motion.list, value: m.visible)
        .animation(Motion.list, value: expanded)
    }
}

private struct DayGroup: Identifiable {
    var day: Date
    var items: [Item]
    var id: Date { day }
}

struct UpcomingCard: View {
    @Environment(AppModel.self) private var m

    private var groups: [DayGroup] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let dated = m.visible.filter { i in
            guard i.kind != .ongoing, i.start != nil else { return false }
            return !i.done
        }
        let by = Dictionary(grouping: dated) { cal.startOfDay(for: $0.start!) }
        return by.keys.sorted().map { d in
            DayGroup(day: d, items: by[d]!.sorted { ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture) })
        }
    }

    var body: some View {
        let today = Calendar.current.startOfDay(for: Date())
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(icon: "list.bullet", title: "Upcoming").padding(.bottom, 4)
            if groups.isEmpty {
                if let t = m.tab, !m.store.items.isEmpty {
                    Text("Nothing scheduled in \(t.rawValue).").font(.system(size: 12)).foregroundStyle(Theme.muted).padding(.vertical, 6)
                } else {
                    Text("Nothing scheduled. Type below, or try one:").font(.system(size: 12)).foregroundStyle(Theme.muted).padding(.vertical, 6)
                    VStack(spacing: 8) {
                        ForEach(["coffee w/ priya fri 3pm", "finish blog draft by dec 8", "keep in mind: renew passport"], id: \.self) { ex in
                            Button { m.fill(ex) } label: {
                                Text(ex).font(.system(size: 12.5, weight: .medium)).padding(.horizontal, 11).padding(.vertical, 8)
                                    .frame(maxWidth: .infinity, alignment: .leading).background(Theme.chip, in: RoundedRectangle(cornerRadius: 9))
                            }.buttonStyle(Pressable()).foregroundStyle(Theme.ink)
                        }
                    }
                    .padding(.top, 2)
                }
            }
            ForEach(groups) { g in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if Calendar.current.isDateInToday(g.day) { Circle().fill(Theme.hot).frame(width: 7, height: 7).offset(y: -1) }
                    Text(g.day < today ? "Overdue" : Fmt.dayLabel(g.day)).font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(g.day < today ? Theme.hot : Theme.ink)
                    Text(Fmt.md(g.day)).font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
                .padding(.top, 12).padding(.bottom, 2)
                .transition(.opacity)
                ForEach(g.items) { ItemRow(item: $0) }
            }
        }
        .padding(14)
        .card()
        .animation(Motion.list, value: m.visible)
    }
}


/// Right-click or long-press menu shared by every place an item appears.
struct ItemMenu: ViewModifier {
    let item: Item
    @Environment(AppModel.self) private var m
    func body(content: Content) -> some View {
        content.contextMenu {
            Button { Task { await m.toggleComplete(item) } } label: { Label(item.done ? "Mark not done" : "Mark done", systemImage: item.done ? "arrow.uturn.backward" : "checkmark.circle") }
            Button { m.editing = item } label: { Label("Edit…", systemImage: "pencil") }
            if item.repeats != nil, item.start != nil { Button { Task { await m.skipNext(item) } } label: { Label("Skip next occurrence", systemImage: "forward.end") } }
            Menu {
                ForEach(m.categorySpecs) { s in Button(s.name) { Task { await m.move(item, to: Cat(s.name)) } } }
            } label: { Label("Move to", systemImage: "folder") }
            Divider()
            Button(role: .destructive) { Task { await m.remove(item) } } label: { Label("Delete", systemImage: "trash") }
        }
    }
}
extension View { func itemMenu(_ item: Item) -> some View { modifier(ItemMenu(item: item)) } }


/// Finished items live here, out of the way: a quiet line under the lists that opens on request.
struct CompletedCard: View {
    @Environment(AppModel.self) private var m
    @State private var open = false
    @State private var confirmClear = false

    var body: some View {
        let done = m.visible.filter(\.done).sorted { ($0.completedAt ?? $0.start ?? .distantPast) > ($1.completedAt ?? $1.start ?? .distantPast) }
        if !done.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Button { withAnimation(Motion.list) { open.toggle() } } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "checkmark.circle").font(.system(size: 13, weight: .medium))
                        Text("Completed").font(.system(size: 13, weight: .semibold))
                        Text("\(done.count)").font(.system(size: 12)).foregroundStyle(Theme.muted).contentTransition(.numericText())
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.faint).rotationEffect(.degrees(open ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(open ? Theme.ink : Theme.muted)
                .accessibilityLabel(open ? "Hide completed items" : "Show \(done.count) completed items")
                if open {
                    ForEach(done.prefix(40)) { ItemRow(item: $0) }
                    HStack {
                        if done.count > 40 { Text("Showing the latest 40").font(.system(size: 11.5)).foregroundStyle(Theme.faint) }
                        Spacer()
                        Button("Clear completed…") { confirmClear = true }.buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.hot)
                    }
                    .padding(.top, 4)
                }
            }
            .padding(open ? 14 : 4)
            .modifier(CompletedChrome(open: open))
            .confirmationDialog("Delete all \(done.count) completed items and their calendar entries?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Delete completed", role: .destructive) { Task { await m.store.removeCompleted() } }
            }
            .animation(Motion.list, value: done.map(\.id))
        }
    }
}

private struct CompletedChrome: ViewModifier {
    let open: Bool
    func body(content: Content) -> some View { if open { content.card() } else { content.padding(.horizontal, 10) } }
}
