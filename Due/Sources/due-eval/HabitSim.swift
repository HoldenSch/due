import Foundation
import DueCore

/// Simulated users with hidden habits work through a stream of sentences. Each sentence is parsed once (the parse does not depend on habits),
/// then every arm turns the same parse into an item, lets the simulated user respond, and learns from what the user typed or changed.
/// Arms: `off` (no habit inference), `suggest` (the shipped design: a tap-to-apply suggestion), `auto` (the suggestion applied without asking).
enum HabitSim {
    struct Arm { var name: String; var mode: String; var minCount = 3; var minShare = 0.6; var editRate = 1.0; var promote = false; var demote = false }

    struct Counts: Codable { var rows = 0, defaultRight = 0, shown = 0, taps = 0, wrongShown = 0, autoApplied = 0, autoBroke = 0, autoFixed = 0, edits = 0, uncorrected = 0, actions = 0, rulesAdded = 0, ruleApplied = 0 }

    @MainActor static func run(rows: [GoldRow], cfg: LLMConfig, tz: TimeZone, now: Date, label: String, out: String, only: [String]?) async {
        // One parse per sentence, with no memory in the prompt, shared by every arm.
        let base = Parser(llm: LLMClient(config: cfg), config: cfg, memory: nil)
        _ = try? await base.parse("warm up", now: now, timeZone: tz)
        var parsed: [ParseOutcome?] = []; var cost = 0.0
        for g in rows {
            let o = try? await base.parse(g.input, now: now, timeZone: tz)
            cost += o?.telemetry.costUSD ?? 0
            // A sentence with no time is saved as an all-day item (kind dateOnly); it is still a row, because the label says it should be timed.
            if let o, case .accept = o.decision, o.kind == .timed || (o.kind == .dateOnly && g.kind == .timed) { parsed.append(o) } else { parsed.append(nil) }
        }
        print("parsed \(parsed.compactMap { $0 }.count)/\(rows.count) as timed and accepted, parse cost $\(String(format: "%.4f", cost))")

        var arms: [Arm] = []
        for er in [1.0, 0.0] {
            let tag = er == 1 ? "edits" : "passive"
            arms.append(Arm(name: "off/\(tag)", mode: "off", editRate: er))
            arms.append(Arm(name: "suggest/\(tag)", mode: "suggest", editRate: er))
            arms.append(Arm(name: "auto/\(tag)", mode: "auto", editRate: er))
            arms.append(Arm(name: "suggest+rule/\(tag)", mode: "suggest", editRate: er, promote: true))
            arms.append(Arm(name: "suggest+rule+demote/\(tag)", mode: "suggest", editRate: er, promote: true, demote: true))
            arms.append(Arm(name: "suggest-min2/\(tag)", mode: "suggest", minCount: 2, editRate: er))
            arms.append(Arm(name: "suggest-share80/\(tag)", mode: "suggest", minShare: 0.8, editRate: er))
            arms.append(Arm(name: "suggest-min5/\(tag)", mode: "suggest", minCount: 5, editRate: er))
        }
        if let only { arms = arms.filter { only.contains($0.name) } }

        var result: [String: [String: Counts]] = [:]     // arm -> stratum ("all" included) -> counts
        var perRow: [[String: Any]] = []
        let savedOff = Ablation.off
        for arm in arms {
            Ablation.off = savedOff
            if arm.mode == "off" { Ablation.off.insert("habits") }
            HabitSettings.current = { var s = HabitSettings(); s.minCount = arm.minCount; s.minShare = arm.minShare; return s }()
            let mem = Memory(url: nil)
            base.memory = mem
            var counts: [String: Counts] = [:]
            for (i, g) in rows.enumerated() {
                guard let o = parsed[i] else { continue }
                var item = base.makeItem(o)
                item.createdAt = now.addingTimeInterval(Double(i) * 86_400)
                let sugs = item.suggestions ?? []; item.suggestions = nil
                var ruleUsed = 0
                if arm.promote, !mem.rules.isEmpty { if item.durationSource == "rule" { ruleUsed += 1 }; if item.remindersSource == "rule" { ruleUsed += 1 } }
                let gd = g.durationMin, gr = g.reminders
                let gt: Int? = g.time.flatMap { t in let p = t.split(separator: ":").compactMap { Int($0) }; return p.count == 2 ? p[0] * 60 + p[1] : nil }
                func minute(_ it: Item) -> Int? { it.start.map { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); return (c.hour ?? 0) * 60 + (c.minute ?? 0) } }
                func timeRight(_ it: Item) -> Bool { gt == nil || (it.kind == .timed && minute(it) == gt) }
                func setTime(_ it: inout Item, _ m: Int, event: Bool) {
                    if let st = it.start, let d = Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: st) { it.start = d; it.kind = .timed; it.isEvent = event }
                }
                var c = Counts(); c.rows = 1; c.ruleApplied = ruleUsed
                let defaultRight = timeRight(item) && (gd == nil || !item.isEvent || item.durationMin == gd) && (gr == nil || Set(item.remindersMin) == Set(gr!))
                if defaultRight { c.defaultRight = 1 }
                switch arm.mode {
                case "suggest":
                    for sg in sugs {
                        c.shown += 1
                        let matches: Bool
                        switch sg.field { case .duration: matches = sg.durationMin == gd; case .time: matches = gt != nil && sg.timeMin == gt; case .reminders: matches = gr != nil && Set(sg.remindersMin ?? []) == Set(gr!) }
                        if matches {
                            switch sg.field {
                            case .duration: item.durationMin = sg.durationMin; item.durationSource = "edited"
                            case .reminders: item.remindersMin = sg.remindersMin ?? []; item.remindersSource = "edited"
                            case .time: setTime(&item, sg.timeMin ?? 0, event: sg.isEvent); if item.isEvent, item.durationMin == nil { item.durationMin = 60 }
                            }
                            c.taps += 1; c.actions += 1
                            if let rule = mem.accept(sg), arm.promote { mem.add(rule: rule); c.rulesAdded += 1 }
                        } else { c.wrongShown += 1; c.actions += 1; mem.dismiss(sg) }
                    }
                case "auto":
                    for sg in sugs {
                        c.autoApplied += 1
                        switch sg.field {
                        case .duration: item.durationMin = sg.durationMin; item.durationSource = "habit"
                        case .reminders: item.remindersMin = sg.remindersMin ?? []; item.remindersSource = "habit"
                        case .time: setTime(&item, sg.timeMin ?? 0, event: sg.isEvent); if item.isEvent, item.durationMin == nil { item.durationMin = 60 }
                        }
                    }
                    let nowRight = timeRight(item) && (gd == nil || !item.isEvent || item.durationMin == gd) && (gr == nil || Set(item.remindersMin) == Set(gr!))
                    if defaultRight && !nowRight { c.autoBroke = 1 }
                    if !defaultRight && nowRight { c.autoFixed = 1 }
                default: break
                }
                // What is still wrong, the user fixes with probability editRate (a user who never edits lives with it).
                let roll = Double((i &* 2_654_435_761) % 1000) / 1000
                func fix(_ wrong: Bool, _ apply: () -> Void) {
                    guard wrong else { return }
                    if roll < arm.editRate { apply(); c.edits += 1; c.actions += 1 } else { c.uncorrected += 1 }
                }
                fix(!timeRight(item)) { setTime(&item, gt ?? 0, event: true); if item.durationMin == nil { item.durationMin = 60 } }
                fix(item.isEvent && gd != nil && item.durationMin != gd) { if arm.demote, item.durationSource == "rule" { mem.noteRuleOverride(old: item, field: .duration) }; item.durationMin = gd; item.durationSource = "edited" }
                fix(gr != nil && Set(item.remindersMin) != Set(gr!)) { if arm.demote, item.remindersSource == "rule" { mem.noteRuleOverride(old: item, field: .reminders) }; item.remindersMin = gr!; item.remindersSource = "edited" }
                mem.observe(item)
                for key in [g.stratum, "all"] { var t = counts[key] ?? Counts(); t.rows += c.rows; t.defaultRight += c.defaultRight; t.shown += c.shown; t.taps += c.taps; t.wrongShown += c.wrongShown; t.autoApplied += c.autoApplied; t.autoBroke += c.autoBroke; t.autoFixed += c.autoFixed; t.edits += c.edits; t.uncorrected += c.uncorrected; t.actions += c.actions; t.rulesAdded += c.rulesAdded; t.ruleApplied += c.ruleApplied; counts[key] = t }
                perRow.append(["arm": arm.name, "i": i, "input": g.input, "stratum": g.stratum, "defaultRight": defaultRight, "shown": c.shown, "taps": c.taps, "wrongShown": c.wrongShown, "autoApplied": c.autoApplied, "autoBroke": c.autoBroke, "edits": c.edits, "uncorrected": c.uncorrected])
            }
            result[arm.name] = counts
        }
        Ablation.off = savedOff; HabitSettings.current = HabitSettings()

        print("\narm                         rows  default-ok  actions/item  shown  taps  wrong-shown  auto-applied  auto-broke  edits  uncorrected")
        for arm in arms {
            let a = result[arm.name]?["all"] ?? Counts()
            print(String(format: "%-26@ %5d  %9.1f%%  %11.2f  %5d  %4d  %11d  %12d  %10d  %5d  %11d", arm.name as NSString, a.rows, 100 * Double(a.defaultRight) / Double(max(a.rows, 1)),
                         Double(a.actions) / Double(max(a.rows, 1)), a.shown, a.taps, a.wrongShown, a.autoApplied, a.autoBroke, a.edits, a.uncorrected))
        }
        let dir = URL(fileURLWithPath: out).appendingPathComponent("\(ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: ""))_\(label)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(result).write(to: dir.appendingPathComponent("habit_stream.json"))
        let lines = perRow.compactMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }.compactMap { String(data: $0, encoding: .utf8) }.joined(separator: "\n")
        try? lines.write(to: dir.appendingPathComponent("habit_rows.jsonl"), atomically: true, encoding: .utf8)
        print("wrote \(dir.path)")
    }
}
