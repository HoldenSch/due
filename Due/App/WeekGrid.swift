import SwiftUI
import DueCore

/// Week calendar (7 columns) or a single day (1 column). Events are tinted blocks; timed deadlines are ringed pills;
/// date-only deadlines sit in an all-day row above the grid.
struct WeekGrid: View {
    let days: [Date]
    var scrolls = true
    var showHeader = true
    @Environment(AppModel.self) private var m

    private let gutter: CGFloat = 36
    private var hours: Int { 24 - Theme.firstHour }
    private var gridHeight: CGFloat { CGFloat(hours) * Theme.hour }

    var body: some View {
        VStack(spacing: 0) {
            if showHeader { header }
            allDay
            if scrolls {
                ScrollViewReader { proxy in
                    ScrollView { timeline.padding(.bottom, 230) }
                        .onAppear {
                            // Open near the current hour, or at the week's first event if that is earlier.
                            let cal = Calendar.current
                            guard days.contains(where: { cal.isDateInToday($0) }) else { return }
                            var h = cal.component(.hour, from: Date()) - 1
                            for it in m.visible where it.kind == .timed {
                                if let st = it.start, days.contains(where: { cal.isDate($0, inSameDayAs: st) }) { h = min(h, cal.component(.hour, from: st) - 1) }
                            }
                            proxy.scrollTo("h\(min(max(h, Theme.firstHour), 20))", anchor: .top)
                        }
                }
            } else { timeline }
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: gutter, height: 1)
            ForEach(days, id: \.self) { d in
                let today = Calendar.current.isDateInToday(d)
                VStack(spacing: 2) {
                    Text(d.formatted(.dateTime.weekday(days.count == 1 ? .wide : .abbreviated))).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.muted)
                    Text("\(Calendar.current.component(.day, from: d))")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(today ? Theme.window : Theme.ink)
                        .frame(width: 26, height: 26)
                        .background(today ? Theme.ink : .clear, in: Circle())
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, 6)
            }
        }
    }

    private var allDay: some View {
        HStack(alignment: .top, spacing: 0) {
            Text("all day").font(.system(size: 10)).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(Theme.faint).frame(width: gutter - 6, alignment: .trailing).padding(.top, 6).padding(.trailing, 6)
            ForEach(days, id: \.self) { d in
                let todays = m.visible.filter { $0.kind == .dateOnly && $0.occurs(on: d) }
                VStack(spacing: 3) {
                    // A day with many all-day items shows the first few and a count, so the timeline below keeps its room. Everything is still in the list.
                    ForEach(todays.prefix(3)) { DeadlinePill(item: $0) }
                    if todays.count > 3 {
                        Menu {
                            ForEach(Array(todays.dropFirst(3))) { it in Button { m.editing = it } label: { Text(it.title) } }
                        } label: {
                            Text("+\(todays.count - 3) more").font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.muted)
                                .frame(maxWidth: .infinity, minHeight: 18).background(Theme.chip, in: RoundedRectangle(cornerRadius: 6))
                        }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .top)
                .padding(2)
                .frame(minHeight: 28, alignment: .top)
                .overlay(alignment: .leading) { Rectangle().fill(Theme.line).frame(width: 1) }
            }
        }
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private var timeline: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                ForEach(0..<hours, id: \.self) { i in
                    let h = Theme.firstHour + i
                    Text("\(h % 12 == 0 ? 12 : h % 12)\(h < 12 ? "a" : "p")")
                        .font(.system(size: 10)).foregroundStyle(Theme.faint)
                        .frame(width: gutter - 6, height: Theme.hour, alignment: .topTrailing)
                        .offset(y: -6)
                        .id("h\(h)")
                }
            }
            .frame(width: gutter - 6).padding(.trailing, 6)
            ForEach(days, id: \.self) { d in DayColumn(day: d, height: gridHeight) }
        }
        .padding(.top, 10)
    }
}

struct DeadlinePill: View {
    let item: Item
    var lines = 2
    @Environment(AppModel.self) private var m
    var body: some View {
        HStack(spacing: 5) {
            ZStack {
                Circle().strokeBorder(item.category.color, lineWidth: 1.5)
                if item.done { Circle().fill(item.category.color) }
            }.frame(width: 9, height: 9)
            Text(item.title).font(.system(size: 11, weight: .medium)).lineLimit(lines).strikethrough(item.done)
        }
        .foregroundStyle(item.done ? Theme.faint : Theme.ink)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 21, alignment: .leading)
        .background(item.category.color.opacity(m.justAdded == item.id ? 0.35 : 0.14), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(item.category.color.opacity(m.justAdded == item.id ? 1 : 0.4), lineWidth: m.justAdded == item.id ? 2 : 1))
        .animation(.easeOut(duration: 1.0), value: m.justAdded)
        .transition(.scale(scale: 0.9).combined(with: .opacity))
        .contentShape(Rectangle())
        .onTapGesture { m.editing = item }
        .itemMenu(item)
        .help(item.title + (item.start.map { " · " + Fmt.time($0) } ?? ""))
    }
}

private struct DayColumn: View {
    let day: Date
    let height: CGFloat
    @Environment(AppModel.self) private var m

    private func y(_ d: Date) -> CGFloat {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        let mins = (c.hour ?? 0) * 60 + (c.minute ?? 0) - Theme.firstHour * 60
        return min(max(CGFloat(mins) / 60 * Theme.hour, 0), height - 22)
    }

    var body: some View {
        let cal = Calendar.current
        let items = m.visible.filter { $0.kind == .timed && $0.occurs(on: day, calendar: cal) && $0.start != nil }
        // Where each one is drawn (a block spans its length, a deadline is a short pill), then side-by-side lanes for any that overlap.
        let frames: [(top: CGFloat, height: CGFloat)] = items.map { it in
            let s = it.start!
            if it.isEvent, let e = it.end { return (y(s), max(CGFloat(e.timeIntervalSince(s) / 3600) * Theme.hour - 2, 22)) }
            return (y(s) - 10, 22)
        }
        let lanes = Lanes.assign(frames.map { (Double($0.top), Double($0.top + $0.height)) })
        // A crowded hour shows three columns; the rest collapse into one "+N more" block so nothing turns into a sliver.
        let maxLanes = 3
        let hidden = Set(items.indices.filter { lanes[$0].lanes > maxLanes && lanes[$0].lane >= maxLanes - 1 })
        let overflow = Dictionary(grouping: hidden, by: { lanes[$0].cluster })
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    ForEach(0..<(24 - Theme.firstHour), id: \.self) { _ in
                        VStack(spacing: 0) { Rectangle().fill(Theme.line).frame(height: 0.5); Spacer(minLength: 0) }.frame(height: Theme.hour)
                    }
                }
                ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                    if !hidden.contains(i) {
                        let n = min(max(lanes[i].lanes, 1), maxLanes)
                        let laneWidth = (geo.size.width - 4) / CGFloat(n)
                        Group {
                            if it.isEvent, it.end != nil { EventBlock(item: it, height: frames[i].height, narrow: laneWidth < 70) }
                            else { TimedPill(item: it) }
                        }
                        .frame(width: max(laneWidth - 2, 12), height: frames[i].height)
                        .offset(x: 2 + CGFloat(lanes[i].lane) * laneWidth, y: frames[i].top)
                    }
                }
                ForEach(overflow.keys.sorted(), id: \.self) { c in
                    let group: [Int] = overflow[c] ?? []
                    let laneWidth: CGFloat = (geo.size.width - 4) / CGFloat(maxLanes)
                    let top: CGFloat = group.map { frames[$0].top }.min() ?? 0
                    let x: CGFloat = 2 + CGFloat(maxLanes - 1) * laneWidth
                    OverflowChip(count: group.count, items: group.sorted().map { items[$0] }, width: max(laneWidth - 2, 12)).offset(x: x, y: top)
                }
                if cal.isDateInToday(day) {
                    let now = y(Date())
                    Rectangle().fill(Theme.hot).frame(height: 1.5).overlay(alignment: .leading) { Circle().fill(Theme.hot).frame(width: 6, height: 6).offset(x: -3) }.offset(y: now)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
        .overlay(alignment: .leading) { Rectangle().fill(Theme.line).frame(width: 1) }
    }
}

/// "+4 more": the events of a crowded hour that did not get a column. Tap (or click) lists them; choosing one opens it. The Upcoming list has them all too.
private struct OverflowChip: View {
    let count: Int
    let items: [Item]
    let width: CGFloat
    @Environment(AppModel.self) private var m
    var body: some View {
        Menu {
            ForEach(items) { it in
                Button { m.editing = it } label: { Text(it.start.map { "\(it.title) · \(Fmt.time($0))" } ?? it.title) }
            }
        } label: {
            Text("+\(count) more")
                .font(.system(size: 9.5, weight: .semibold)).foregroundStyle(Theme.muted)
                .minimumScaleFactor(0.8).lineLimit(2)
                .frame(width: width, height: 30)
                .background(Theme.chip, in: RoundedRectangle(cornerRadius: 6))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("\(count) more events")
    }
}

private struct EventBlock: View {
    let item: Item
    let height: CGFloat
    /// Several events share the hour, so this one is a thin column: smaller type, tighter padding, more lines, no time line.
    var narrow = false
    @Environment(AppModel.self) private var m
    @State private var hover = false
    var body: some View {
        // Short blocks give the whole space to the title; tall ones add the time underneath.
        VStack(alignment: .leading, spacing: 1) {
            Text(item.title).font(.system(size: narrow ? 9.5 : 11, weight: .medium)).lineLimit(narrow ? min(4, max(1, Int((height - 6) / 12))) : (height >= 32 ? 2 : 1))
                .minimumScaleFactor(narrow ? 0.85 : 1).multilineTextAlignment(.leading)
            if !narrow, height >= 46, let s = item.start { Text(Fmt.time(s)).font(.system(size: 10)).foregroundStyle(Theme.muted) }
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, narrow ? 3 : 6).padding(.vertical, narrow ? 2 : 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(item.category.color.opacity(m.justAdded == item.id ? 0.4 : 0.18), in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(item.category.color.opacity(m.justAdded == item.id ? 1 : 0.45), lineWidth: m.justAdded == item.id ? 2 : 1))
        .animation(.easeOut(duration: 1.0), value: m.justAdded)
        .transition(.scale(scale: 0.92, anchor: .top).combined(with: .opacity))
        .brightness(hover ? -0.03 : 0).scaleEffect(hover ? 1.015 : 1)
        .animation(Motion.pop, value: hover)
        .onHover { hover = $0 }
        .contentShape(Rectangle())
        .onTapGesture { m.editing = item }
        .itemMenu(item)
        .help(item.title + (item.start.map { " · " + Fmt.time($0) } ?? ""))
    }
}

private struct TimedPill: View {
    let item: Item
    var body: some View { DeadlinePill(item: item, lines: 1).frame(height: 22) }
}

struct WeekCard: View {
    @Environment(AppModel.self) private var m
    var body: some View {
        let days = m.weekDays
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                SectionTitle(icon: "calendar", title: m.weekOffset == 0 ? "This week" : (m.weekOffset == 1 ? "Next week" : "Week of \(Fmt.md(days[0]))"),
                             trailing: "\(Fmt.md(days[0])) – \(Fmt.md(days[6]))")
                navButton("chevron.left") { m.weekOffset -= 1 }
                navButton("chevron.right") { m.weekOffset += 1 }
            }
            WeekGrid(days: days)
        }
        .padding(14)
        .card()
    }

    private func navButton(_ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 11, weight: .semibold)).frame(width: 26, height: 26)
                .background(Theme.chip, in: Circle())
        }
        .buttonStyle(.plain)
    }
}
