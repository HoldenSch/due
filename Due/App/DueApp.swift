import SwiftUI
import DueCore

@main
struct DueApp: App {
    @State private var model = AppModel()
    #if os(macOS)
    @State private var hotKey: HotKey?
    #endif

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .task {
                    #if os(macOS)
                    if hotKey == nil {
                        hotKey = HotKey {
                            NSApp.activate(ignoringOtherApps: true)
                            NSApp.windows.first(where: { $0.canBecomeKey })?.makeKeyAndOrderFront(nil)
                            model.focusCapture()
                        }
                        if CommandLine.arguments.contains("--selftest-hotkey") { print("HOTKEY status \(hotKey?.status ?? -1)"); exit(0) }
                    }
                    #endif
                    // Developer flags: `--no-calendar` skips EventKit, `--sample` seeds a week of items.
                    let args = CommandLine.arguments
                    if args.contains("--no-calendar") { model.store.calendar = nil }
                    if args.contains("--sample"), model.store.items.isEmpty { await model.addSampleWeek() }
                    if args.contains("--show-reading") { model.showCapturePhone = true; model.captureText = "dentist thu 3pm"; model.capture = .parsing }      // a frozen "Reading" state for visual checks
                    if args.contains("--sample-stress"), model.store.items.isEmpty { for it in SampleData.stress() { await model.store.add(it) } }
                    #if os(macOS)
                    if args.contains("--bench-animations") {
                        try? await Task.sleep(for: .seconds(1.5))
                        let r = await model.benchAnimations()
                        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("due-bench.txt")
                        try? r.write(to: url, atomically: true, encoding: .utf8)
                        exit(0)
                    }
                    #endif
                    if args.contains("--selftest-notifications") {
                        let r = await model.scheduler.selfTest()
                        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("due-selftest-notifications.txt")
                        try? r.write(to: url, atomically: true, encoding: .utf8)
                        exit(0)
                    }
                    if let i = args.firstIndex(of: "--selftest-parse"), i + 1 < args.count {
                        // Runs one sentence through the app's own parser (cloud, with the on-device fallback) and writes the result to the sandbox temp folder.
                        var out = ""
                        do {
                            let o = try await model.parser.parse(args[i + 1])
                            let it = model.parser.makeItem(o)
                            out = "model=\(o.telemetry.model) escalated=\(o.telemetry.escalated) reason=\(o.telemetry.escalationReason ?? "-") kind=\(it.kind) title=\(it.title) start=\(it.start.map { "\($0)" } ?? "-") decision=\(o.decision)"
                        } catch { out = "ERROR \(error.localizedDescription)" }
                        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("due-selftest-parse.txt")
                        try? out.write(to: url, atomically: true, encoding: .utf8)
                        print(out); print("SELFTEST \(url.path)")
                        exit(0)
                    }
                    if args.contains("--selftest-google") {
                        let r = await model.eventKit.selfTestGoogle()
                        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("due-selftest-google.txt")
                        try? r.write(to: url, atomically: true, encoding: .utf8)
                        print(r); exit(0)
                    }
                    if args.contains("--selftest-calendar") {
                        let r = await model.selfTestCalendar()
                        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("due-selftest.txt")
                        try? r.write(to: url, atomically: true, encoding: .utf8)
                        print(r); print("SELFTEST \(url.path)")
                        exit(0)
                    }
                    #if os(macOS)
                    if let i = args.firstIndex(of: "--snapshot") {
                        // Developer aid: render the window to a PNG inside the sandbox temp folder and quit.
                        if args.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
                        try? await Task.sleep(for: .seconds(1.2))
                        if let v = NSApp.windows.first?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                            v.cacheDisplay(in: v.bounds, to: rep)
                            if let png = rep.representation(using: .png, properties: [:]) {
                                let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("due-snapshot.png")
                                try? png.write(to: url); print("SNAPSHOT \(url.path)")
                            }
                        }
                        exit(0)
                    }
                    #endif
                }
                #if os(macOS)
                .frame(minWidth: 960, minHeight: 700)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 1120, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Task") { model.focusCapture() }.keyboardShortcut("n")
                Button("Add Several…") { model.showBulk = true }.keyboardShortcut("n", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model.showSettings = true }.keyboardShortcut(",")
            }
            CommandMenu("View") {
                Button("Previous Week") { model.weekOffset -= 1 }.keyboardShortcut("[")
                Button("Next Week") { model.weekOffset += 1 }.keyboardShortcut("]")
                Button("This Week") { model.weekOffset = 0 }.keyboardShortcut("0")
            }
        }
        #endif
    }
}
