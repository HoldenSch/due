import SwiftUI
import DueCore

struct RootView: View {
    @Environment(AppModel.self) private var m

    var body: some View {
        @Bindable var m = m
        GeometryReader { geo in
            ZStack(alignment: .top) {
                Theme.window.ignoresSafeArea()
                Group { if geo.size.width >= 820 { WideLayout() } else { CompactLayout() } }.id(m.categoryVersion)     // rebuild when categories change
                VStack(spacing: 8) { LoadErrorBanner(); RuleBanner() }.padding(.top, 8).padding(.horizontal, 16)
            }
            // Scroll content runs under the home-indicator strip; keep it clean below the dock.
            .overlay {
                // The top of the strip fades in, so the tab bar's soft shadow is not sliced off by a hard edge.
                VStack(spacing: 0) {
                    LinearGradient(colors: [Theme.window.opacity(0), Theme.window], startPoint: .top, endPoint: .bottom).frame(height: 14)
                    Theme.window.frame(height: geo.safeAreaInsets.bottom)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .ignoresSafeArea().allowsHitTesting(false)
            }
        }
        .sensoryFeedback(.success, trigger: m.savedCount)
        .sensoryFeedback(.impact(weight: .light), trigger: m.askCount)
        .sheet(item: $m.editing) { ItemEditor(item: $0) }
        .sheet(isPresented: $m.showSettings) { SettingsView() }
        .sheet(isPresented: $m.showBulk) { BulkAddSheet() }
        .sheet(isPresented: $m.showWelcome) { WelcomeView() }
        .sheet(item: $m.categoryEditor) { CategoryEditor(target: $0) }
        .preferredColorScheme(m.appearance.scheme)
    }
}

struct RuleBanner: View {
    @Environment(AppModel.self) private var m
    var body: some View {
        if let r = m.ruleSuggestion {
            HStack(spacing: 10) {
                Image(systemName: "brain").foregroundStyle(Theme.palette[1])
                VStack(alignment: .leading, spacing: 1) {
                    Text("Remember this next time?").font(.system(size: 13, weight: .semibold))
                    Text(r.text).font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
                Spacer()
                Button("Not now") { m.ruleSuggestion = nil }.buttonStyle(.plain).font(.system(size: 12.5)).foregroundStyle(Theme.muted)
                Button("Save rule") { m.acceptRule() }.buttonStyle(.plain).font(.system(size: 12.5, weight: .semibold))
                    .padding(.horizontal, 11).padding(.vertical, 5).background(Theme.ink, in: Capsule()).foregroundStyle(Theme.window)
            }
            .padding(12).frame(maxWidth: 560)
            .background { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card).shadow(color: .black.opacity(0.15), radius: 14, y: 6) }
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line))
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

/// Soft fade so scrolling content does not run into the floating dock.
struct DockFade: View {
    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [Theme.window.opacity(0), Theme.window], startPoint: .top, endPoint: .bottom).frame(height: 100)
            Theme.window.frame(height: 56)       // fully opaque below the bar, so nothing shows through or peeks out underneath it
        }
        .allowsHitTesting(false).ignoresSafeArea(edges: .bottom)
    }
}

struct LoadErrorBanner: View {
    @Environment(AppModel.self) private var m
    var body: some View {
        if let e = m.store.loadError {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.hot)
                Text(e).font(.system(size: 12.5)).frame(maxWidth: .infinity, alignment: .leading)
                Button("OK") { m.store.loadError = nil }.buttonStyle(.plain).font(.system(size: 12.5, weight: .semibold))
            }
            .padding(12).frame(maxWidth: 560)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line))
        }
    }
}

struct TopBar: View {
    @Environment(AppModel.self) private var m
    var body: some View {
        HStack(spacing: 12) {
            Text("Due").font(.system(size: 16, weight: .bold)).tracking(-0.3)
            CategoryPills()
                .mask(HStack(spacing: 0) { Color.black; LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 22) })
            if m.categorySpecs.count < CategoryRegistry.maxCount {
                Button { m.categoryEditor = .new } label: {
                    Image(systemName: "plus").font(.system(size: 12, weight: .semibold)).frame(width: 30, height: 30)
                        .background(Theme.card, in: Circle()).overlay(Circle().stroke(Theme.line))
                }
                .buttonStyle(.plain).foregroundStyle(Theme.muted).accessibilityLabel("New category").help("New category")
            }
            Button { m.showSettings = true } label: {
                Image(systemName: "gearshape").font(.system(size: 14)).frame(width: 30, height: 30)
                    .background(Theme.card, in: Circle()).overlay(Circle().stroke(Theme.line))
            }
            .buttonStyle(.plain).foregroundStyle(Theme.ink).accessibilityLabel("Settings")
        }
    }
}

/// Mac and iPad: list on the left, week on the right.
struct WideLayout: View {
    @Environment(AppModel.self) private var m
    var body: some View {
        VStack(spacing: 14) {
            TopBar()
            HStack(alignment: .top, spacing: 14) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 14) {
                            MetricHeader()
                            NextUpCard()
                            OngoingCard(limit: 3)
                            UpcomingCard()
                            CompletedCard()
                        }
                        .padding(.bottom, 220)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: m.justAdded) { _, id in
                        if let id { withAnimation(Motion.soft) { proxy.scrollTo(id, anchor: .center) } }
                    }
                }
                .frame(width: 350)
                WeekCard().frame(maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 20).padding(.top, 14)
        .overlay(alignment: .bottom) { DockFade() }
        .overlay(alignment: .bottom) { CaptureDock() }
    }
}

/// iPhone: one view at a time, switched from the bottom bar.
struct CompactLayout: View {
    @Environment(AppModel.self) private var m
    #if os(iOS)
    // Pages 0 and 4 are copies of the last and first real page, so swiping past either end looks like it keeps going; once the swipe settles
    // on a copy, the view jumps (without animation) to the identical real page.
    @State private var page = 1
    private let tabs = PhoneTab.allCases
    private func tab(at i: Int) -> PhoneTab { tabs[((i - 1) % tabs.count + tabs.count) % tabs.count] }
    #endif

    var body: some View {
        VStack(spacing: 12) {
            TopBar()
            MetricHeader()
            #if os(iOS)
            TabView(selection: $page) {
                ForEach(0..<(tabs.count + 2), id: \.self) { i in PhonePage(tab: tab(at: i)).tag(i) }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .onChange(of: page) { _, new in
                if m.phoneTab != tab(at: new) { m.phoneTab = tab(at: new) }
                if new == 0 || new == tabs.count + 1 {
                    let target = new == 0 ? tabs.count : 1
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        var t = Transaction(); t.disablesAnimations = true
                        withTransaction(t) { page = target }
                    }
                }
            }
            // A tap on the bottom bar slides to that page.
            .onChange(of: m.phoneTab) { _, t in
                if tab(at: page) != t { withAnimation(.snappy) { page = (tabs.firstIndex(of: t) ?? 0) + 1 } }
            }
            #else
            PhonePage(tab: m.phoneTab)
            #endif
        }
        .padding(.horizontal, 16)
        .overlay(alignment: .bottom) { DockFade() }
        .overlay(alignment: .bottom) {
            VStack(spacing: 10) {
                CapturePopover()
                // While the capture bar is open it takes the tab bar's place (two stacked pills looked cluttered); its close button hides it again.
                if m.showCapturePhone { CaptureField(onClose: { withAnimation(.snappy) { m.capture = .idle; m.showCapturePhone = false } }).transition(.move(edge: .bottom).combined(with: .opacity)) }
                else { PhoneBar().transition(.opacity) }
            }
            .padding(.horizontal, 12).padding(.bottom, 6)
        }
    }
}

/// One page of the phone layout: its own scroll view, so each page keeps its place while you swipe away and back.
struct PhonePage: View {
    let tab: PhoneTab
    @Environment(AppModel.self) private var m

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 12) {
                    switch tab {
                    case .today:
                        NextUpCard()
                        OngoingCard(limit: 2)
                        UpcomingCard()
                        CompletedCard()
                    case .week:
                        DayStrip()
                        WeekGrid(days: [m.phoneDay], scrolls: false, showHeader: false).padding(12).card()
                    case .ongoing:
                        OngoingCard(limit: nil)
                    }
                }
                .padding(.bottom, 190)
            }
            .scrollIndicators(.hidden)
            .onChange(of: m.justAdded) { _, id in
                if let id { withAnimation(Motion.soft) { proxy.scrollTo(id, anchor: .center) } }
            }
        }
    }
}

struct DayStrip: View {
    @Environment(AppModel.self) private var m
    var body: some View {
        HStack(spacing: 4) {
            Button { m.weekOffset -= 1; m.phoneDay = m.weekDays[0] } label: { Image(systemName: "chevron.left").frame(width: 24, height: 44) }.buttonStyle(.plain)
            ForEach(m.weekDays, id: \.self) { d in
                let on = Calendar.current.isDate(d, inSameDayAs: m.phoneDay)
                Button { m.phoneDay = d } label: {
                    VStack(spacing: 2) {
                        Text(d.formatted(.dateTime.weekday(.narrow))).font(.system(size: 10.5, weight: .medium))
                        Text("\(Calendar.current.component(.day, from: d))").font(.system(size: 15, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 6)
                    .foregroundStyle(on ? Theme.window : Theme.ink)
                    .background(on ? Theme.ink : Theme.card, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
                }
                .buttonStyle(.plain)
            }
            Button { m.weekOffset += 1; m.phoneDay = m.weekDays[0] } label: { Image(systemName: "chevron.right").frame(width: 24, height: 44) }.buttonStyle(.plain)
        }
        .foregroundStyle(Theme.muted)
    }
}

struct PhoneBar: View {
    @Environment(AppModel.self) private var m
    var body: some View {
        HStack {
            HStack(spacing: 4) {
                tab(.today, "list.bullet", "Today")
                tab(.week, "calendar", "Week")
                tab(.ongoing, "pin", "Ongoing")
            }
            Spacer()
            Button { withAnimation(.snappy) { m.showCapturePhone.toggle() } } label: {
                Image(systemName: m.showCapturePhone ? "xmark" : "plus").font(.system(size: 18, weight: .semibold)).frame(width: 44, height: 44)
                    .background(Theme.sendOn, in: Circle()).foregroundStyle(Theme.sendGlyph)
            }
            .buttonStyle(.plain).accessibilityLabel("Add a task")
        }
        .padding(.horizontal, 8).frame(height: 58)
        .background { Capsule().fill(Theme.bar).shadow(color: .black.opacity(0.10), radius: 7, y: 2) }
        .overlay(Capsule().strokeBorder(Theme.barLine, lineWidth: 1))
    }

    private func tab(_ t: PhoneTab, _ icon: String, _ label: String) -> some View {
        Button { withAnimation(.snappy) { m.phoneTab = t } } label: {
            Image(systemName: icon).font(.system(size: 17, weight: .medium)).frame(width: 46, height: 44)
                .background(m.phoneTab == t ? Theme.barChip : .clear, in: Circle())
                .foregroundStyle(m.phoneTab == t ? Theme.barText : Theme.barMuted)
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }
}
