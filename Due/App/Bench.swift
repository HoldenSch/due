#if os(macOS)
import SwiftUI
import AppKit
import DueCore

/// Counts how long each frame takes on the main thread while the app animates, so smoothness can be measured instead of judged by eye.
/// `Due-macOS --sample --bench-animations` drives the same animations the interface uses and writes the result to the sandbox temp folder.
@MainActor
final class FrameMeter: NSObject {
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private(set) var intervals: [Double] = []     // milliseconds between frames
    let refresh: Int

    init(window: NSWindow) {
        refresh = window.screen?.maximumFramesPerSecond ?? 60
        super.init()
        link = window.displayLink(target: self, selector: #selector(tick(_:)))
        link?.add(to: .main, forMode: .common)
    }

    @objc private func tick(_ l: CADisplayLink) {
        if last > 0 { intervals.append((l.timestamp - last) * 1000) }
        last = l.timestamp
    }

    func reset() { intervals = []; last = 0 }
    func stop() { link?.invalidate() }

    func report(_ name: String) -> String {
        guard !intervals.isEmpty else { return "\(name): no frames" }
        let s = intervals.sorted()
        func p(_ q: Double) -> Double { s[min(s.count - 1, Int(Double(s.count - 1) * q))] }
        let budget = 1000.0 / Double(refresh)
        let late = intervals.filter { $0 > budget * 1.5 }.count
        let worst = s.last ?? 0
        return String(format: "%-18@ frames %4d  p50 %5.1f ms  p95 %5.1f ms  worst %6.1f ms  late(>%.0fms) %3d (%.0f%%)", name as NSString, intervals.count, p(0.5), p(0.95), worst, budget * 1.5, late, 100 * Double(late) / Double(intervals.count))
    }
}

extension AppModel {
    func benchAnimations() async -> String {
        guard let win = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeKey }) else { return "no visible window" }
        let meter = FrameMeter(window: win)
        defer { meter.stop() }
        var out = ["display \(meter.refresh) Hz, window \(Int(win.frame.width))x\(Int(win.frame.height)), items \(store.items.count)"]
        func phase(_ name: String, steps: Int, gapMs: Int, _ body: @escaping (Int) async -> Void) async {
            meter.reset()
            try? await Task.sleep(for: .milliseconds(300))
            meter.reset()
            for i in 0..<steps { await body(i); try? await Task.sleep(for: .milliseconds(gapMs)) }
            out.append(meter.report(name))
        }
        let names = categorySpecs.map { Cat($0.name) }
        await phase("idle", steps: 6, gapMs: 300) { _ in }
        await phase("week arrows", steps: 8, gapMs: 450) { i in self.weekOffset += (i % 2 == 0 ? 1 : -1) }
        await phase("category pills", steps: 8, gapMs: 450) { i in
            var tx = Transaction(); tx.disablesAnimations = true       // what the pill buttons do
            withTransaction(tx) { self.tab = i % 4 == 3 ? nil : names[i % names.count] }
        }
        var tx0 = Transaction(); tx0.disablesAnimations = true; withTransaction(tx0) { tab = nil }
        await phase("toggle done", steps: 6, gapMs: 450) { i in
            if let it = self.store.items.filter({ $0.kind != .ongoing })[safe: i % 3] { await self.store.toggleDone(it.id) }
        }
        let sample = store.items.first(where: { $0.kind == .timed }) ?? Item(title: "Demo", category: .personal, kind: .ongoing)
        await phase("popover cards", steps: 12, gapMs: 500) { i in
            withAnimation(Motion.pop) {
                switch i % 4 {
                case 0: self.capture = .parsing
                case 1: self.capture = .asking(ParseOutcome.demo, Question(prompt: "What day?", ask: .day, candidates: [Candidate(label: "Today"), Candidate(label: "Tomorrow")]))
                case 2: self.capture = .saved(sample)
                default: self.capture = .idle
                }
            }
        }
        withAnimation(Motion.pop) { capture = .idle }
        await phase("add and remove", steps: 6, gapMs: 600) { i in
            if i % 2 == 0 {
                let saved = await self.store.add(Item(title: "Bench item \(i)", category: .personal, kind: .timed, start: Date().addingTimeInterval(Double(3600 * (i + 2))), isEvent: true, durationMin: 30))
                self.reveal(saved)
            } else if let it = self.store.items.first(where: { $0.title.hasPrefix("Bench item") }) { await self.store.delete(it.id) }
        }
        for it in store.items where it.title.hasPrefix("Bench item") { await store.delete(it.id) }
        return out.joined(separator: "\n")
    }
}

private extension Array { subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil } }
#endif
