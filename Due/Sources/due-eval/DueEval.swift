import Foundation
import DueCore

/// Run the parsing agent over a labeled CSV and score it (see dataset/SPEC.md for the scoring rule).
///   source ~/.cs2680_env
///   swift run due-eval --gold ../dataset/dev_claude.csv --label base-standard
/// Options: --model --fallback --prompt --ask-missing-time --concurrency N --max-cost USD --limit N --out DIR --verbose
@main struct DueEval {
    @MainActor static func main() async {
        var args = Array(CommandLine.arguments.dropFirst())
        func opt(_ n: String) -> String? { guard let i = args.firstIndex(of: n), i + 1 < args.count else { return nil }; let v = args[i + 1]; args.removeSubrange(i...(i + 1)); return v }
        func flag(_ n: String) -> Bool { if let i = args.firstIndex(of: n) { args.remove(at: i); return true }; return false }
        let goldPath = opt("--gold") ?? "../dataset/dev_claude.csv"
        let label = opt("--label") ?? "run"
        let tz = TimeZone(identifier: opt("--tz") ?? "America/New_York")!
        var cfg = LLMConfig(apiKey: ProcessInfo.processInfo.environment["CS2680_API_KEY"] ?? "")
        if let m = opt("--model") { cfg.primaryModel = m }
        if let m = opt("--fallback") { cfg.fallbackModel = m == "none" ? cfg.primaryModel : m }
        let promptName = opt("--prompt") ?? "base"
        let askTime = flag("--ask-missing-time"), verbose = flag("--verbose")
        let policy = AskPolicy(rawValue: opt("--policy") ?? "uncertain") ?? .uncertain
        let conc = Int(opt("--concurrency") ?? "2") ?? 2
        let maxCost = Double(opt("--max-cost") ?? "1.0") ?? 1.0
        let limit = Int(opt("--limit") ?? "0") ?? 0
        let outBase = opt("--out") ?? "../eval/runs"
        let nowStr = opt("--now") ?? "2026-11-29T10:42"
        let memoryStream = flag("--memory-stream")
        let direct = flag("--direct")
        let askBare = flag("--ask-bare")
        let scheduleOnly = flag("--schedule-only")
        await RequestGate.shared.setRPM(Double(opt("--max-rpm") ?? "50") ?? 50)      // course staff: stay well under 100 requests a minute
        if flag("--injection-guard") { InjectionGuard.enabled = true }
        if let a = opt("--ablate") { Ablation.off = Set(a.split(separator: ",").map(String.init)) }
        // The labeled sets write times as local wall-clock times even when a zone word follows ("5pm PT"); the app converts them. Score the sets on the
        // labelers' convention unless --convert-zones is given; the conversion itself is covered by unit tests (GapTests).
        if !flag("--convert-zones") { Ablation.off.insert("timezone") }
        let categorySpec = opt("--categories")      // "Work:client calls and invoices;Family:kids and school;Home:chores and errands" (last one is the catch-all)
        let replayDir = opt("--replay")
        let dayFirstFlag = flag("--day-first")
        let ignoreCategory = flag("--ignore-category")
        guard !cfg.apiKey.isEmpty || replayDir != nil else { print("Set CS2680_API_KEY (source ~/.cs2680_env)"); exit(2) }
        guard let prompt = PromptLibrary.text(promptName) else { print("unknown prompt \(promptName); have \(PromptLibrary.names)"); exit(2) }
        guard let text = try? String(contentsOfFile: goldPath, encoding: .utf8) else { print("cannot read \(goldPath)"); exit(2) }
        var rows = loadGold(text); if limit > 0 { rows = Array(rows.prefix(limit)) }
        let f = DateFormatter(); f.timeZone = tz; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        guard let now = f.date(from: nowStr) else { print("bad --now"); exit(2) }

        if let heldPath = opt("--memory-heldout") {
            guard let t = try? String(contentsOfFile: heldPath, encoding: .utf8) else { print("cannot read \(heldPath)"); exit(2) }
            await runMemoryHeldout(train: rows, held: loadGold(t), cfg: cfg, tz: tz, now: now, label: label, out: outBase); return
        }
        if flag("--guard-scan") {
            // Which inputs would the injection guard change? On normal sentences the answer should be none.
            var changed = 0
            for g in rows { let r = InjectionGuard.strip(g.input); if r.clean != g.input { changed += 1; print("CHANGED: \(g.input.replacingOccurrences(of: "\n", with: " ⏎ "))\n   -> \(r.clean)\n   removed: \(r.removed)") } }
            print("\(changed) of \(rows.count) inputs changed"); return
        }
        if let ps = opt("--prefetch-sim") { await PrefetchSim.run(rows: rows, cfg: cfg, tz: tz, now: now, pauses: ps.split(separator: ",").compactMap { Double($0) }, n: Int(opt("--n") ?? "30") ?? 30, label: label, out: outBase); return }
        if flag("--habit-stream") { await HabitSim.run(rows: rows, cfg: cfg, tz: tz, now: now, label: label, out: outBase, only: opt("--arms").map { $0.split(separator: ",").map(String.init) }); return }
        if memoryStream { await runMemoryStream(rows: rows, cfg: cfg, tz: tz, now: now, label: label, out: outBase); return }
        if let kStr = opt("--agree"), let k = Int(kStr) {
            let temp = Double(opt("--temperature") ?? "0.8") ?? 0.8
            print("run \(label): \(rows.count) rows, AGREE k=\(k) T=\(temp) model=\(cfg.primaryModel)")
            let recs = await AgreeArm.runAll(rows, cfg: cfg, now: now, tz: tz, k: k, temperature: temp, concurrency: conc, dayFirst: dayFirstFlag)
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
            let dir = URL(fileURLWithPath: outBase).appendingPathComponent("\(stamp)_\(label)")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let lines = recs.compactMap { try? JSONSerialization.data(withJSONObject: $0) }.compactMap { String(data: $0, encoding: .utf8) }.joined(separator: "\n")
            try? lines.write(to: dir.appendingPathComponent("agree.jsonl"), atomically: true, encoding: .utf8)
            print("wrote \(dir.path)"); return
        }
        if direct {
            // Ablation: model-only arm (no resolver, no rules, never asks). Compare with `--policy never`.
            print("run \(label): \(rows.count) rows, DIRECT model=\(cfg.primaryModel)")
            let rs = await DirectArm.runAll(rows, cfg: cfg, now: now, tz: tz, concurrency: conc)
            let s = summarize(rs, label: label)
            print(String(format: "final accuracy %.1f%% (%d/%d)  kind %.1f  category %.1f  date %.1f  time %.1f  cost/item $%.5f  errors %d", s.finalAccuracy * 100, rs.filter { $0.finalCorrect }.count, s.n, s.kindAccuracy * 100, s.categoryAccuracy * 100, s.dateAccuracy * 100, s.timeAccuracy * 100, s.costPerItemUSD, s.errors))
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
            let dir = URL(fileURLWithPath: outBase).appendingPathComponent("\(stamp)_\(label)")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try? enc.encode(s).write(to: dir.appendingPathComponent("summary.json"))
            let lines = rs.compactMap { try? JSONEncoder().encode($0) }.compactMap { String(data: $0, encoding: .utf8) }.joined(separator: "\n")
            try? lines.write(to: dir.appendingPathComponent("results.jsonl"), atomically: true, encoding: .utf8)
            print("wrote \(dir.path)"); return
        }
        if let spec = categorySpec {
            let parts = spec.split(separator: ";").map { $0.split(separator: ":", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) } }
            let specs = parts.enumerated().map { CategorySpec($0.element[0], $0.element.count > 1 ? $0.element[1] : "", $0.offset) }
            CategoryRegistry.shared.specs = specs
            CategoryRegistry.shared.fallbackName = specs.last?.name ?? "Personal"
            print("custom categories: " + specs.map(\.name).joined(separator: ", ") + "; catch-all \(CategoryRegistry.shared.fallbackName)")
        }
        var apple: LLM? = nil
        if cfg.primaryModel == "apple" || cfg.fallbackModel == "apple" {
            apple = makeAppleLLM()
            if apple == nil { print("Apple on-device model is not available here"); exit(2) }
        }
        var llm: LLM = RouterLLM(cloud: LLMClient(config: cfg), apple: apple)
        if let dir = replayDir {
            guard let rep = try? ReplayLLM(resultsFile: dir + "/results.jsonl") else { print("cannot read \(dir)/results.jsonl"); exit(2) }
            print("replaying \(rep.count) saved model outputs from \(dir)"); llm = rep
        }
        let parser = Parser(llm: llm, config: cfg, memory: nil)
        parser.guessConfidentBareHours = !askBare; parser.askVagueTime = flag("--ask-vague"); parser.contextAmPm = !flag("--no-ctx-ampm") && replayDir == nil; parser.dayFirst = dayFirstFlag; parser.promptText = prompt; parser.askMissingTime = askTime; parser.askPolicy = policy
        print("run \(label): \(rows.count) rows, model=\(cfg.primaryModel) fallback=\(cfg.fallbackModel) prompt=\(promptName) askMissingTime=\(askTime) policy=\(policy.rawValue)")
        _ = try? await parser.parse("warm up", now: now, timeZone: tz)   // the proxy answers the first calls slowly; not scored
        let t0 = Date()
        let results = await Evaluator.runAll(rows, parser: parser, now: now, tz: tz, concurrency: conc, maxCost: maxCost, checkCategory: !ignoreCategory, scheduleOnly: scheduleOnly, nowStepMinutes: opt("--now-step-min").flatMap(Double.init) ?? 0)
        let s = summarize(results, label: label)

        func p(_ x: Double) -> String { String(format: "%5.1f%%", x * 100) }
        print("")
        print("final accuracy   \(p(s.finalAccuracy))   95% CI [\(p(s.finalCI95[0])), \(p(s.finalCI95[1]))]   (\(results.filter { $0.finalCorrect }.count)/\(s.n))")
        print("strict accuracy  \(p(s.strictAccuracy))   (also asked when a question was expected)")
        print("kind \(p(s.kindAccuracy))  category \(p(s.categoryAccuracy))  date \(p(s.dateAccuracy))  time \(p(s.timeAccuracy))")
        print("questions/item   \(String(format: "%.2f", s.questionsPerItem))   ask recall \(s.askRecall.map(p) ?? "n/a")   ask precision \(s.askPrecision.map(p) ?? "n/a")   unnecessary asks \(p(s.unnecessaryAskRate))   silent errors \(p(s.silentErrorRate))")
        print(String(format: "cost/item $%.5f (total $%.4f)   latency p50 %.2fs p95 %.2fs   escalated %@   errors %d   wall %.1fs", s.costPerItemUSD, s.totalCostUSD, s.latencyP50, s.latencyP95, p(s.escalationRate), s.errors, Date().timeIntervalSince(t0)))
        if let r = s.repeatAccuracy { print(String(format: "repeat rule %.1f%%", r * 100)) }
        if let t = s.titleAccuracy { print(String(format: "title %.1f%%", t * 100)) }
        print("by stratum: " + s.byStratum.sorted { $0.key < $1.key }.map { "\($0.key) \(Int($0.value[0]))/\(Int($0.value[1]))" }.joined(separator: "  "))
        let bad = results.filter { !$0.finalCorrect || ($0.shouldAsk && !$0.asked) || $0.unnecessaryAsk }
        if verbose || !bad.isEmpty {
            print("\nmisses (\(bad.count)):")
            for r in bad {
                let tag = r.error != nil ? "ERR" : (!r.finalCorrect ? "WRONG" : (r.unnecessaryAsk ? "ASKED+" : "NOASK"))
                print("  [\(tag)] \(r.input)\n         model:    \(r.modelFields)\n         expected: \(r.expected)\n         got:      \(r.predicted)\(r.asked ? "   (asked \(r.askType ?? ""))" : "")\(r.error.map { "  \($0)" } ?? "")")
            }
        }

        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
        let dir = URL(fileURLWithPath: outBase).appendingPathComponent("\(stamp)_\(label)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(s).write(to: dir.appendingPathComponent("summary.json"))
        let lines = results.compactMap { try? JSONEncoder().encode($0) }.compactMap { String(data: $0, encoding: .utf8) }.joined(separator: "\n")
        try? lines.write(to: dir.appendingPathComponent("results.jsonl"), atomically: true, encoding: .utf8)
        print("\nwrote \(dir.path)")
    }

    /// A simulated user with hidden preferences works through a stream of items. After each one the user corrects
    /// whatever differs from the preference; with memory on, those corrections (and accepted rules) feed the next prompts.
    @MainActor static func runMemoryStream(rows: [GoldRow], cfg: LLMConfig, tz: TimeZone, now: Date, label: String, out: String) async {
        var perItem: [String: [Int]] = ["off": [], "on": []]
        for mode in ["off", "on"] {
            let mem = Memory(url: nil)
            let parser = Parser(llm: LLMClient(config: cfg), config: cfg, memory: mode == "on" ? mem : nil)
            _ = try? await parser.parse("warm up", now: now, timeZone: tz)
            for g in rows {
                guard let o = try? await parser.parse(g.input, now: now, timeZone: tz), case .accept = o.decision else { perItem[mode]!.append(-1); continue }
                let item = parser.makeItem(o)
                var fixed = item
                if !g.categories.contains(item.category) { fixed.category = g.categories[0] }
                if let r = g.reminders, Set(item.remindersMin) != Set(r) { fixed.remindersMin = r }
                if let d = g.durationMin, item.isEvent, item.durationMin != d { fixed.durationMin = d }
                let cs = diffCorrections(old: item, new: fixed)
                perItem[mode]!.append(cs.count)
                if mode == "on" {
                    mem.record(cs)
                    if let rule = suggestRule(old: item, new: fixed), !mem.rules.contains(where: { $0.text == rule.text }) { mem.add(rule: rule) }
                }
            }
            print("mode \(mode): corrections per block of 10 items: " + stride(from: 0, to: perItem[mode]!.count, by: 10).map { i in
                let blk = perItem[mode]![i..<min(i + 10, perItem[mode]!.count)].filter { $0 >= 0 }
                return String(format: "%.2f", Double(blk.reduce(0, +)) / Double(max(blk.count, 1)))
            }.joined(separator: "  ") + String(format: "   total %d, rules learned %d", perItem[mode]!.filter { $0 > 0 }.reduce(0, +), mode == "on" ? mem.rules.count : 0))
        }
        let dir = URL(fileURLWithPath: out).appendingPathComponent("\(ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: ""))_\(label)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let json = try? JSONSerialization.data(withJSONObject: perItem, options: [.prettyPrinted, .sortedKeys])
        try? json?.write(to: dir.appendingPathComponent("memory_stream.json"))
        print("wrote \(dir.path)")
    }

    /// Does the corrections log help on items the user has not typed yet? Learn from the training stream (the simulated user corrects every
    /// deviation, accepted rules are saved), then freeze the memory and score the held-out rows with it on and off. Rows are never added to memory.
    @MainActor static func runMemoryHeldout(train: [GoldRow], held: [GoldRow], cfg: LLMConfig, tz: TimeZone, now: Date, label: String, out: String) async {
        let mem = Memory(url: nil)
        let learner = Parser(llm: LLMClient(config: cfg), config: cfg, memory: mem)
        _ = try? await learner.parse("warm up", now: now, timeZone: tz)
        for g in train {
            guard let o = try? await learner.parse(g.input, now: now, timeZone: tz), case .accept = o.decision else { continue }
            let item = learner.makeItem(o)
            var fixed = item
            if !g.categories.contains(item.category) { fixed.category = g.categories[0] }
            if let r = g.reminders, Set(item.remindersMin) != Set(r) { fixed.remindersMin = r }
            if let d = g.durationMin, item.isEvent, item.durationMin != d { fixed.durationMin = d }
            let cs = diffCorrections(old: item, new: fixed)
            mem.record(cs)
            if let rule = suggestRule(old: item, new: fixed), !mem.rules.contains(where: { $0.text == rule.text }) { mem.add(rule: rule) }
        }
        print("learned \(mem.rules.count) rules from \(train.count) training items: " + mem.rules.map(\.text).joined(separator: " | "))
        var result: [String: Any] = ["rules": mem.rules.map(\.text), "n": held.count]
        for mode in ["off", "on"] {
            let parser = Parser(llm: LLMClient(config: cfg), config: cfg, memory: mode == "on" ? mem : nil)
            var rs: [RowResult] = []
            for g in held { rs.append(await Evaluator.run(g, parser: parser, now: now, tz: tz)) }
            let ok = rs.filter { $0.finalCorrect }.count
            func f(_ k: KeyPath<RowResult, Bool>) -> Int { rs.filter { $0[keyPath: k] }.count }
            print("memory \(mode): \(ok)/\(rs.count) exact   category \(f(\.categoryOK))  duration \(f(\.durationOK))  reminders \(f(\.remindersOK))")
            result[mode] = ["exact": ok, "category": f(\.categoryOK), "duration": f(\.durationOK), "reminders": f(\.remindersOK), "cost": rs.map(\.costUSD).reduce(0, +)]
            let lines = rs.compactMap { try? JSONEncoder().encode($0) }.compactMap { String(data: $0, encoding: .utf8) }.joined(separator: "\n")
            try? lines.write(toFile: out + "/.tmp_heldout_\(mode).jsonl", atomically: true, encoding: .utf8)
        }
        let dir = URL(fileURLWithPath: out).appendingPathComponent("\(ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: ""))_\(label)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for mode in ["off", "on"] { try? FileManager.default.moveItem(at: URL(fileURLWithPath: out + "/.tmp_heldout_\(mode).jsonl"), to: dir.appendingPathComponent("results_\(mode).jsonl")) }
        try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(to: dir.appendingPathComponent("memory_heldout.json"))
        print("wrote \(dir.path)")
    }
}
