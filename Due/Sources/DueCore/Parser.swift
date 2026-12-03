import Foundation

/// What the model returns. It copies phrases; it never computes dates.
public struct ModelFields: Codable, Equatable, Sendable {
    public var title: String
    public var category: String
    public var kind: String
    public var event: Bool
    public var datePhrase: String?
    public var timePhrase: String?
    public var durationMin: Int?
    public var remindersMin: [Int]
    public var ambiguous: Bool
    public var nudge: String?

    enum CodingKeys: String, CodingKey {
        case title, category, kind, event, ambiguous, nudge
        case datePhrase = "date_phrase", timePhrase = "time_phrase"
        case durationMin = "duration_min", remindersMin = "reminders_min"
    }
}

public struct Telemetry: Codable, Equatable, Sendable {
    public var model: String
    public var latency: Double
    public var usage: Usage
    public var costUSD: Double
    public var calls: Int
    public var escalated: Bool
    public var escalationReason: String?
}

public struct Question: Equatable, Sendable {
    public enum Ask: String, Sendable { case day, time, text }
    public var prompt: String
    public var ask: Ask
    public var candidates: [Candidate]
    public init(prompt: String, ask: Ask, candidates: [Candidate]) { self.prompt = prompt; self.ask = ask; self.candidates = candidates }
}

public enum Decision: Equatable, Sendable {
    case accept
    case ask(Question)
}

public struct ParseOutcome: Sendable {
    public var input: String
    public var fields: ModelFields
    public var kind: Kind
    public var day: Date?
    public var time: HM?
    public var endTime: HM?
    public var flags: [Flag]
    /// The model said "ambiguous" but no rule did. Shown as a soft hint, not a question.
    public var soft: Bool
    public var telemetry: Telemetry
    public var now: Date
    public var timeZone: TimeZone
    /// The user skipped a question, so part of this outcome is a best guess rather than something they said.
    public var guessed = false
    /// Copied from the parser setting when the outcome is built; makes a vague time word a question.
    public var askVagueTime = false
    /// The zone a time was given in ("3pm PT"); `day` and `time` are already in the device's zone.
    public var sourceZoneID: String? = nil
    /// Where an all-day item ends when it spans days ("dec 3-5").
    public var endDay: Date? = nil
    /// When a timed item ends on a later day than it starts ("sat 9am to sun 9am").
    public var endMoment: Date? = nil

    public var isEvent: Bool { fields.event }
    /// True when the text says it repeats; a repeating item gets a short reminder, not one a day ahead.
    public var kindRepeats: Bool { detectRepeat(input) != nil }

    public var decision: Decision {
        if kind == .ongoing { return .accept }
        for f in flags {
            switch f {
            case .missingDate:
                return .ask(Question(prompt: "What day?", ask: .day, candidates: quickDays()))
            case .weekdayNext(let c), .weekdaySame(let c), .weekend(let c), .pastTime(let c):
                return .ask(Question(prompt: dayPrompt(f), ask: .day, candidates: c))
            case .vagueDay(let t, let c):
                if c.count <= 1 { continue }     // "end of week" has one reasonable reading: no question needed
                return .ask(Question(prompt: "Which day for \"\(t)\"?", ask: .day, candidates: c))
            case .eod(let c):
                return .ask(Question(prompt: "What time is end of day?", ask: .time, candidates: c))
            case .bareTime(let c):
                return .ask(Question(prompt: "AM or PM?", ask: .time, candidates: c))
            case .unparsed(let t):
                return .ask(Question(prompt: "I couldn't read \"\(t)\" as a date. When is it?", ask: .text, candidates: quickDays()))
            case .vagueTime(let t, let c):
                if askVagueTime, !c.isEmpty { return .ask(Question(prompt: "What time for \"\(t)\"?", ask: .time, candidates: c)) }
                continue
            }
        }
        if day == nil { return .ask(Question(prompt: "What day?", ask: .day, candidates: quickDays())) }
        if kind == .timed && time == nil {
            let cs = [HM(9), HM(12), HM(15), HM(18)].map { Candidate(label: formatTime($0), time: $0) }
            return .ask(Question(prompt: "What time?", ask: .time, candidates: cs))
        }
        return .accept
    }

    private func dayPrompt(_ f: Flag) -> String {
        switch f {
        case .weekdayNext: return "Which one did you mean?"
        case .weekdaySame: return "Today or next week?"
        case .weekend: return "Saturday or Sunday?"
        case .pastTime: return "That time has passed today. Tomorrow?"
        default: return "Which day?"
        }
    }

    private func quickDays() -> [Candidate] {
        var c = Calendar(identifier: .gregorian); c.timeZone = timeZone
        let t = c.startOfDay(for: now)
        let f = DateFormatter(); f.calendar = c; f.timeZone = timeZone; f.dateFormat = "EEE MMM d"
        return [("Today", 0), ("Tomorrow", 1)].map { Candidate(label: $0.0, day: c.date(byAdding: .day, value: $0.1, to: t)) }
    }
}

/// When the agent interrupts. `uncertain` asks only when a rule finds a real ambiguity; `never` always guesses with defaults.
public enum AskPolicy: String, Sendable { case uncertain, never }

@MainActor
public final class Parser {
    private let llm: LLM
    private let config: LLMConfig
    public var memory: Memory?
    /// The cached system prompt. Swap to try a variant (see PromptLibrary).
    public var promptText = Parser.basePrompt
    /// When an item has a date but no time: ask for a time (true) or save it as a date-only item (false).
    public var askMissingTime = false
    public var askPolicy: AskPolicy = .uncertain
    /// Read "3/12" as 3 December. The app sets this from the device locale.
    public var dayFirst = false
    /// Tried when the cloud model cannot answer (no key, offline, outage, or silent for `cloudDeadline` seconds). "apple" is the on-device model.
    public var offlineModel: String? = nil
    public var cloudDeadline: TimeInterval = 12
    /// After the cloud fails, go straight to the on-device model for a while instead of waiting out the deadline on every item.
    private var cloudDownUntil = Date.distantPast
    /// The user's own words for what each category means, appended to the user turn (after the cached prefix), e.g. ["Personal": "includes my thesis seminar"].
    public var categoryHints: [String: String] = [:]
    /// Do not ask AM or PM when the hour is one people almost always mean the same way (8 to 11 am, 1 to 5 pm); 6, 7 and 12 are still asked.
    /// Measured over 15 sets: 1.2 points more correct overall, fewer unnecessary questions, silent errors about equal (eval/GENERALIZATION.md).
    /// Ask which hour a vague word means ("evening", "after school") instead of using its default. Off: a measured loss on the labeled sets.
    public var askVagueTime = false
    /// When an hour could be AM or PM and the rules cannot tell, read the sentence (the current time first, then a short model call) instead of asking.
    public var contextAmPm = true
    public var guessConfidentBareHours = true

    public init(llm: LLM, config: LLMConfig, memory: Memory? = nil) {
        self.llm = llm; self.config = config; self.memory = memory
    }

    /// The output schema with the user's current category names as the allowed values.
    public static func makeSchema() -> [String: Any] {
        var s = schema
        if var props = s["properties"] as? [String: Any] {
            props["category"] = ["type": "string", "enum": CategoryRegistry.shared.names]
            s["properties"] = props
        }
        return s
    }

    /// The shipped prompt, or the same prompt with the category sentence and the few-shot category values rewritten for the user's own list.
    func effectivePrompt() -> String {
        let reg = CategoryRegistry.shared
        if reg.isDefault { return promptText }
        let specs = reg.specs, fb = reg.fallback.rawValue
        let list = specs.map { s -> String in
            let h = s.hint.trimmingCharacters(in: .whitespaces)
            return s.name == fb ? "\(s.name) (\(h.isEmpty ? "everything else" : h); also anything that fits no other category)" : "\(s.name) (\(h.isEmpty ? "as the name says" : h))"
        }.joined(separator: ", ")
        let others = specs.map(\.name).filter { $0 != fb }
        var t = promptText.replacingOccurrences(of: Parser.defaultCategoryLine, with: "    - category: one of \(list). Follow the user's past corrections when given.")
        for (old, token) in [("Personal", "@@C0@@"), ("CS2680", "@@C1@@"), ("Recruiting", "@@C2@@")] { t = t.replacingOccurrences(of: "\"category\":\"\(old)\"", with: "\"category\":\"\(token)\"") }
        t = t.replacingOccurrences(of: "@@C0@@", with: fb).replacingOccurrences(of: "@@C1@@", with: others.first ?? fb)
            .replacingOccurrences(of: "@@C2@@", with: others.dropFirst().first ?? others.first ?? fb)
        return t
    }

    public static let schema: [String: Any] = [
        "type": "object",
        "properties": [
            "title": ["type": "string"],
            "category": ["type": "string", "enum": ["CS2680", "Recruiting", "Personal"]],
            "kind": ["type": "string", "enum": ["timed", "date_only", "ongoing"]],
            "event": ["type": "boolean"],
            "date_phrase": ["type": ["string", "null"]],
            "time_phrase": ["type": ["string", "null"]],
            "duration_min": ["type": ["integer", "null"]],
            "reminders_min": ["type": "array", "items": ["type": "integer"]],
            "ambiguous": ["type": "boolean"],
            "nudge": ["type": ["string", "null"], "enum": ["pinned", "weekly", "monthly", NSNull()]],
        ],
        "required": ["title", "category", "kind", "event", "date_phrase", "time_phrase", "duration_min", "reminders_min", "ambiguous", "nudge"],
        "additionalProperties": false,
    ]

    /// Static prefix: identical on every call so the provider can cache it. Per-call context goes in the user turn.
    /// The category sentence of the shipped prompt, kept as one constant so a custom category list can replace exactly this line.
    public nonisolated static let defaultCategoryLine = """
    - category: CS2680 is this course and course work that does not name a different class (assignments, psets, homework, lectures, section, office hours, study groups, the poster, blog post, repo, final project, the Due app). If a different class or subject is named (stats, math, a thesis seminar), it is Personal. Recruiting: jobs, internships, research positions, applications, resumes, interviews and interview prep, career fairs, networking, coffee chats with professionals, recommendation letters. Personal: everything else. Follow the user's past corrections when given.
    """

    public nonisolated static let basePrompt = """
    You turn one line typed into a student's to-do app into JSON.

    Fields:
    - title: the user's own words, short and clean. Remove only the date, time and reminder words. Keep every name, place and detail they typed ("Interview with Acme"); never summarize or rename it.
    \(Parser.defaultCategoryLine)
    - kind: "timed" only if a clock time is stated or clearly implied (noon, tonight, tomorrow morning). "date_only" if it has a date but no time, including a call, meeting or task on a day with no hour. "ongoing" if there is no date and the user wants to keep it in view (notes, ideas, things to remember, someday items). If it is an event the user attends but gives no date, still say "timed" and leave the phrases null.
    - event: true for anything the user does or attends at a set time (meeting, class, interview, call, appointment, dinner, a run, gym, laundry, picking something up). False only for deadlines (due, submit, by) and notes.
    - date_phrase: the exact words about the day, copied from the input ("fri", "next tues", "dec 8", "tmrw"). null if none. Never compute a date yourself.
    - time_phrase: the exact words about the clock time ("3pm", "11:59pm", "eod"). null if none.
    - duration_min: only if the user states a length. Otherwise null.
    - reminders_min: only if the user asks for specific reminders; minutes before ("remind me 2 days before" is [2880]). Otherwise [].
    - ambiguous: true if the day or time could reasonably be read two ways.
    - nudge: for ongoing items only: "weekly" if the user wants to be reminded repeatedly or the text says every week, recurring or regularly; "monthly" for slow background items; otherwise "pinned". null for items with a date.

    Examples:
    input: dentist dec 12 3:30pm -> {"title":"Dentist","category":"Personal","kind":"timed","event":true,"date_phrase":"dec 12","time_phrase":"3:30pm","duration_min":null,"reminders_min":[],"ambiguous":false,"nudge":null}
    input: cs2680 pset 4 due friday -> {"title":"CS2680 pset 4","category":"CS2680","kind":"date_only","event":false,"date_phrase":"friday","time_phrase":null,"duration_min":null,"reminders_min":[],"ambiguous":false,"nudge":null}
    input: ask prof about rec letter sometime -> {"title":"Ask professor about rec letter","category":"Recruiting","kind":"ongoing","event":false,"date_phrase":null,"time_phrase":null,"duration_min":null,"reminders_min":[],"ambiguous":false,"nudge":"weekly"}
    input: team lunch with the lab -> {"title":"Team lunch with the lab","category":"Personal","kind":"timed","event":true,"date_phrase":null,"time_phrase":null,"duration_min":null,"reminders_min":[],"ambiguous":false,"nudge":null}
    input: submit form by 5pm -> {"title":"Submit form","category":"Personal","kind":"timed","event":false,"date_phrase":null,"time_phrase":"5pm","duration_min":null,"reminders_min":[],"ambiguous":false,"nudge":null}
    """

    private func userTurn(_ text: String, now: Date, tz: TimeZone) -> String {
        let f = DateFormatter(); f.timeZone = tz; f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEEE, yyyy-MM-dd HH:mm"
        var s = "Now: \(f.string(from: now)) (\(tz.identifier))\n"
        let hints = categoryHints.filter { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }
        if !hints.isEmpty {
            s += "The user's own notes on categories:\n" + hints.sorted { $0.key < $1.key }.map { "- \($0.key): \($0.value)" }.joined(separator: "\n") + "\n"
        }
        if let block = memory?.promptBlock(for: text), !block.isEmpty { s += block + "\n" }
        // A pasted wall of text would cost tokens and add nothing: the date is nearly always near the start. Cap what the model sees.
        s += "Input: \(text.count > 800 ? String(text.prefix(800)) : text)"
        return s
    }

    /// Weak models sometimes copy the "Now:" context line into the phrases. A phrase that is not in the input but matches
    /// today's weekday, date or clock time is dropped (the raw-input fallback still recovers real ones).
    func sanitize(_ f: ModelFields, input: String, now: Date, tz: TimeZone) -> ModelFields {
        let low = input.lowercased()
        let fmt = DateFormatter(); fmt.timeZone = tz; fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "EEEE"; let weekday = fmt.string(from: now).lowercased()
        fmt.dateFormat = "yyyy-MM-dd"; let iso = fmt.string(from: now)
        fmt.dateFormat = "HH:mm"; let hm = fmt.string(from: now)
        func lifted(_ p: String?) -> Bool {
            guard let p = p?.lowercased().trimmingCharacters(in: .whitespaces), !p.isEmpty, !low.contains(p) else { return false }
            return p.contains(iso) || p.contains(hm) || p == weekday || p == String(weekday.prefix(3)) || p.hasPrefix(weekday + ",")
        }
        var g = f
        // Small models sometimes write the word instead of leaving the field empty.
        let empties: Set<String> = ["null", "none", "n/a", "na", "nil", "-", "empty", "no date", "no time"]
        if Ablation.on("san-empty"), let d = g.datePhrase, empties.contains(d.trimmingCharacters(in: .whitespaces).lowercased()) { g.datePhrase = nil }
        if Ablation.on("san-empty"), let t = g.timePhrase, empties.contains(t.trimmingCharacters(in: .whitespaces).lowercased()) { g.timePhrase = nil }
        // A length is only real when the text states one. "call dad in 2 hours" is an offset, "dinner for 4" is a head count,
        // and small models invent durations (480 minutes, 5 minutes) for sentences that give none.
        if Ablation.on("san-duration"), g.durationMin != nil {
            let spoken = SpokenNumbers.normalize(low)
            let stripped = spoken.replacingOccurrences(of: #"\bin\s+(?:an?|\d+)\s*(?:hours?|hrs?|minutes?|mins?)\b"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"\b\d+\s*(?:minutes?|mins?|hours?|hrs?)\s*(?:early|before|ahead|prior|beforehand|earlier)\b|\b(?:arrive|arriving|get there|be there|come|show up|check in|boarding)\s+(?:about\s+|around\s+)?\d+\s*(?:minutes?|mins?|hours?|hrs?)\b"#, with: " ", options: .regularExpression)
            let stated = #"\d+(?:\.\d+)?[\s-]*(?:h|hr|hrs|hours?|mins?|minutes?)\b|\b(?:an|one)\s+hour\b|\bhalf an hour\b|\ball day\b|\bovernight\b|\bhour and a half\b|\b(?:one|1) and (?:a )?half\b|\b(?:hour|hr)long\b"#
            if stripped.range(of: stated, options: .regularExpression) == nil { g.durationMin = nil }
        }
        if Ablation.on("san-lifted") { if lifted(f.datePhrase) { g.datePhrase = nil }; if lifted(f.timePhrase) { g.timePhrase = nil } }
        // "remind me to wash my shaker bottle in 5 min": an offset from now is a time, whatever kind the model picked. It is not a note, and a
        // request to be reminded is not a 60-minute event.
        if Ablation.on("relative-offset"), let phrase = Parser.relativeOffset(in: low) {
            let wasNote = g.kind == "ongoing"
            g.kind = "timed"; g.timePhrase = phrase
            if let d = g.datePhrase, d.lowercased().contains(phrase) || phrase.contains(d.lowercased()) { g.datePhrase = nil }
            if wasNote || Parser.isReminderRequest(low) { g.event = false; g.nudge = nil; g.durationMin = nil }
            // "remind me in 1 min": the model sometimes reads the offset as a lead time ("1 minute before"), which would put the alert before the
            // thing is even due and so drop it. A lead time exists only when the sentence says so ("... 10 min before").
            if !g.remindersMin.isEmpty, low.range(of: #"\b(?:before|ahead|early|earlier|prior|in advance|beforehand)\b"#, options: .regularExpression) == nil { g.remindersMin = [] }
        }
        return g
    }

    /// "in 5 min", "in an hour", "in half an hour", "in 2 hours": a short offset from now (not "in 2 weeks", which is a date).
    static func relativeOffset(in low: String) -> String? {
        let spoken = SpokenNumbers.normalize(low)
        let pattern = #"\bin\s+(?:half an hour|(?:an?|\d+(?:\.\d+)?)\s*(?:hours?|hrs?|minutes?|mins?))\b"#
        guard let r = spoken.range(of: pattern, options: .regularExpression) else { return nil }
        return String(spoken[r])
    }

    /// "remind me to ...": the user wants a notification, not a calendar block.
    static func isReminderRequest(_ low: String) -> Bool {
        low.range(of: #"\bremind(?:er)?\s+me\b|\bremind me\b|^reminder[:\s]"#, options: .regularExpression) != nil
    }

    private func decode(_ r: LLMResult) -> ModelFields? {
        guard r.finishReason != "length", let d = r.content.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(ModelFields.self, from: d)
    }

    public func parse(_ rawText: String, now: Date = Date(), timeZone: TimeZone = .current) async throws -> ParseOutcome {
        // Optional (off by default, see eval/README.md "Injection guard"): cut out text addressed to an AI before anything reads it.
        let guarded = InjectionGuard.enabled ? InjectionGuard.strip(rawText).clean : rawText
        // "tuesdsay" and "toady" are corrected to the date words they were meant to be, before the model or the resolver see them.
        let text = Ablation.on("typo-dates") ? TypoFix.dateWords(guarded) : guarded
        // The instructions, schema and examples are the same for every request and come first, so the provider can reuse them from its prefix cache; only the
        // date line, the user's notes and the sentence change, and they come last. `--ablate stable-prefix` (an experiment) moves the date line to the very start,
        // which changes the prefix every minute.
        let stablePrefix = Ablation.on("stable-prefix")
        var user = userTurn(text, now: now, tz: timeZone)
        var nowFirst = ""
        if !stablePrefix, let nl = user.firstIndex(of: "\n") { nowFirst = String(user[...nl]); user = String(user[user.index(after: nl)...]) }
        // Negative control for the caching experiment (`--ablate nonce-guard`): a random first line that no prefix cache can have seen.
        if !Ablation.on("nonce-guard") { nowFirst = "Request id \(UUID().uuidString)\n" + nowFirst }
        var tel = Telemetry(model: config.primaryModel, latency: 0, usage: Usage(), costUSD: 0, calls: 0, escalated: false, escalationReason: nil)
        func account(_ r: LLMResult) {
            tel.latency += r.latency; tel.calls += 1; tel.model = r.model
            tel.usage.promptTokens += r.usage.promptTokens; tel.usage.completionTokens += r.usage.completionTokens
            tel.usage.cachedTokens += r.usage.cachedTokens
            tel.costUSD += costUSD(model: r.model, usage: r.usage)
        }
        func ask(_ model: String) async throws -> (LLMResult, ModelFields?) {
            let r = try await llm.complete(model: model, system: nowFirst + effectivePrompt(), user: user, schema: Parser.makeSchema())
            account(r)
            return (r, decode(r))
        }

        /// The cloud call, abandoned after `cloudDeadline` seconds when there is an on-device model to fall back on.
        func askCloud(_ model: String) async throws -> (LLMResult, ModelFields?) {
            guard offlineModel != nil else { return try await ask(model) }
            let deadline = cloudDeadline
            return try await withThrowingTaskGroup(of: (LLMResult, ModelFields?)?.self) { group in
                group.addTask { @MainActor in try await ask(model) }
                group.addTask { try await Task.sleep(for: .seconds(deadline)); return nil }
                defer { group.cancelAll() }
                if let first = try await group.next(), let value = first { return value }
                throw URLError(.timedOut)
            }
        }
        func cloudUnreachable(_ e: Error?) -> Bool {
            switch e {
            case let l as LLMError: switch l { case .noKey, .offline: return true; case .http(let c, _): return c == 401 || c == 403 || c == 429 || c >= 500; default: return false }
            case is URLError: return true
            default: return false
            }
        }

        var fields: ModelFields? = nil
        var primaryError: Error? = nil
        var usedOffline = false
        if let off = offlineModel, Date() < cloudDownUntil {
            tel.escalated = true; tel.escalationReason = "cloud unreachable, used the on-device model"; usedOffline = true
            (_, fields) = try await ask(off)
        } else {
            do { (_, fields) = try await askCloud(config.primaryModel) } catch { primaryError = error }
            if fields == nil, let off = offlineModel, cloudUnreachable(primaryError) {
                cloudDownUntil = Date().addingTimeInterval(90); usedOffline = true
                tel.escalated = true
                tel.escalationReason = "cloud unavailable (\((primaryError as? LLMError).map { e -> String in if case .http(let c, _) = e { return "HTTP \(c)" }; return e.localizedDescription } ?? "no answer")), used the on-device model"
                (_, fields) = try await ask(off)
            }
        }
        if fields == nil {
            guard config.fallbackModel != config.primaryModel else { throw primaryError ?? LLMError.badResponse("model returned invalid JSON") }
            tel.escalated = true
            tel.escalationReason = primaryError == nil ? "invalid output from \(config.primaryModel)" : "\(config.primaryModel) failed"
            (_, fields) = try await ask(config.fallbackModel)
        }
        guard var f0 = fields else { throw LLMError.badResponse("model returned invalid JSON twice") }
        var f = sanitize(f0, input: text, now: now, tz: timeZone)
        if usedOffline, f.kind == "timed", (f.datePhrase ?? "").isEmpty, (f.timePhrase ?? "").isEmpty, !Parser.looksLikeUndatedEvent(text) {
            // The on-device model often calls a plain note ("tipping norms in uk?") an event with no date. If nothing in the text is a date or time, it is a note.
            let found = DateResolver(now: now, timeZone: timeZone, dayFirst: dayFirst).resolve([text])
            if found.day == nil && found.time == nil { f.kind = "ongoing"; f.event = false }
        }

        var out = build(text, fields: f, now: now, tz: timeZone, tel: tel)
        // The model copied the whole sentence into the date phrase: ask the stronger model once.
        if Parser.copiedSentence(f), !tel.escalated, config.fallbackModel != config.primaryModel {
            tel.escalated = true; tel.escalationReason = "date phrase was the whole sentence"
            if let (_, f2) = try? await ask(config.fallbackModel), let g = f2 {
                f = sanitize(g, input: text, now: now, tz: timeZone)
                out = build(text, fields: f, now: now, tz: timeZone, tel: tel)
            }
        }
        // Escalate once if the primary's phrases could not be read at all.
        if out.flags.contains(where: { if case .unparsed = $0 { return true } else { return false } }),
           !tel.escalated, config.fallbackModel != config.primaryModel, out.kind != .ongoing {
            tel.escalated = true; tel.escalationReason = "unreadable date phrase"
            if let (_, f2) = try? await ask(config.fallbackModel), let g = f2 {
                f = sanitize(g, input: text, now: now, tz: timeZone)
                out = build(text, fields: f, now: now, tz: timeZone, tel: tel)
            }
        }
        // The model says "no date" but the code finds one in the text. Ask the stronger model once; if it still
        // disagrees, trust the code's reading of the raw input.
        if out.kind == .ongoing && !Parser.isIdeaNote(text) {
            let cc = DateResolver(now: now, timeZone: timeZone, dayFirst: dayFirst).resolve([text])
            let found = (cc.day != nil || cc.time != nil) && !cc.flags.contains { if case .unparsed = $0 { return true } else { return false } }
            if found {
                if !tel.escalated, config.fallbackModel != config.primaryModel {
                    tel.escalated = true; tel.escalationReason = "model saw no date, code did"
                    if let (_, f2) = try? await ask(config.fallbackModel), let g = f2 { f = sanitize(g, input: text, now: now, tz: timeZone); out = build(text, fields: f, now: now, tz: timeZone, tel: tel) }
                }
                if out.kind == .ongoing {
                    var g = f
                    g.kind = cc.time != nil ? "timed" : "date_only"
                    g.datePhrase = text
                    out = build(text, fields: g, now: now, tz: timeZone, tel: tel)
                }
            }
        }
        if contextAmPm, Ablation.on("context-ampm"), out.time != nil, out.flags.contains(where: { if case .bareTime = $0 { return true }; return false }) {
            out = await settleAmPm(out, text: text, now: now, tz: timeZone, tel: &tel)
        }
        out.telemetry = tel
        return out
    }

    /// An hour with no am or pm: settle it from the current time, then from what the sentence is about, and ask only if neither decides.
    func settleAmPm(_ o: ParseOutcome, text: String, now: Date, tz: TimeZone, tel: inout Telemetry) async -> ParseOutcome {
        var o = o
        guard case .bareTime(let cands)? = o.flags.first(where: { if case .bareTime = $0 { return true }; return false }), cands.count == 2,
              let am = cands[0].time, let pm = cands[1].time else { return o }
        func pick(_ t: HM) -> ParseOutcome {
            var r = o; r.time = t
            r.flags.removeAll { if case .bareTime = $0 { return true }; return false }
            // the earlier reading may have been flagged as already past today; the chosen one may not be
            var c2 = Calendar(identifier: .gregorian); c2.timeZone = tz
            let nm = (c2.dateComponents([.hour, .minute], from: now).hour ?? 0) * 60 + (c2.dateComponents([.hour, .minute], from: now).minute ?? 0)
            if let d = r.day, !(c2.isDate(d, inSameDayAs: now) && t.minutes <= nm) { r.flags.removeAll { if case .pastTime = $0 { return true }; return false } }
            if r.kind == .dateOnly { r.kind = .timed }
            return r
        }
        // 1. Today, and only one of the two readings is still ahead: that is the one.
        var cal = Calendar(identifier: .gregorian); cal.timeZone = tz
        if let d = o.day, cal.isDate(d, inSameDayAs: now) {
            let nowMin = (cal.dateComponents([.hour, .minute], from: now).hour ?? 0) * 60 + (cal.dateComponents([.hour, .minute], from: now).minute ?? 0)
            let ahead = [am, pm].filter { $0.minutes > nowMin }
            if ahead.count == 1 { return pick(ahead[0]) }
        }
        // 2. Ask the model what the sentence implies. "unsure" or any failure leaves the question for the user.
        let f = DateFormatter(); f.timeZone = tz; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "EEEE yyyy-MM-dd HH:mm"
        let user = "Now: \(f.string(from: now))\nInput: \(text.count > 400 ? String(text.prefix(400)) : text)\nThe time in question: \(formatTime(pm).replacingOccurrences(of: " PM", with: "")) (am or pm?)"
        let schema: [String: Any] = ["type": "object", "properties": ["ampm": ["type": "string", "enum": ["am", "pm", "unsure"]]], "required": ["ampm"], "additionalProperties": false]
        let system = "A clock time in a to-do sentence has no am or pm. Answer am or pm ONLY when the sentence contains a clear clue about the hour: a meal (breakfast, dinner), a commute or flight, a class or shift, a word like morning, night or after work. A plain call, meeting, appointment, gym session or errand gives no clue: answer unsure. A wrong guess is worse than asking, so when in doubt answer unsure."
        guard let r = try? await llm.complete(model: config.primaryModel, system: system, user: user, schema: schema) else { return o }
        tel.calls += 1; tel.latency += r.latency
        tel.usage.promptTokens += r.usage.promptTokens; tel.usage.completionTokens += r.usage.completionTokens; tel.usage.cachedTokens += r.usage.cachedTokens
        tel.costUSD += costUSD(model: r.model, usage: r.usage)
        guard let data = r.content.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let v = obj["ampm"] as? String else { return o }
        switch v { case "am": return pick(am); case "pm": return pick(pm); default: return o }
    }

    /// "dinner", "interview", "meeting"... with no wording that marks a note (idea, look into, maybe, read, remember...).
    static func looksLikeUndatedEvent(_ text: String) -> Bool {
        let t = " " + text.lowercased() + " "
        func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
        let event = #"\b(interview|meeting|appointment|dinner|lunch|brunch|breakfast|coffee chat|coffee with|info session|information session|office hours|party|hang ?out|study group|call with|catch up|check-?in|sync)\b"#
        let note = #"\b(reschedule|cancel|book|confirm|bring|reminder|idea|ideas|remember|keep in mind|look into|research|read|someday|maybe|eventually|try|recipe|recipes|list|notes?|think about|wonder|consider|prepare for|prep for|questions? for|topics? for|follow up on)\b"#
        return has(event) && !has(note)
    }

    static func isIdeaNote(_ text: String) -> Bool {
        text.lowercased().range(of: #"^\s*(?:[\w']+\s+){0,2}ideas?\b"#, options: .regularExpression) != nil
    }

    /// A relative horizon in free text: "in a couple weeks", "in 3 months", "in January", "next month".
    static let horizonPattern = #"\bin\s+(?:an?|one|two|three|four|five|six|\d+|(?:an?\s+)?(?:few|couple(?:\s+of)?)|several)\s+(?:days?|weeks?|months?)\b|\bin\s+(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\b|\bnext\s+(?:month|year)\b"#
    static func copiedSentence(_ f: ModelFields) -> Bool { (f.datePhrase ?? "").split(separator: " ").count >= 7 }

    private func build(_ text: String, fields f: ModelFields, now: Date, tz: TimeZone, tel: Telemetry) -> ParseOutcome {
        var kind = Kind(rawValue: f.kind) ?? .ongoing
        if Ablation.on("event-needs-date"), kind == .ongoing && f.event { kind = .timed }   // something you attend needs a date: ask for it
        // The model often calls "birthday dinner for my roommate" or "informational interview with an alum" a note. A sentence about
        // attending something, with no note-style wording, is an undated event: ask for the day instead of saving it silently.
        if Ablation.on("undated-event"), kind == .ongoing && !Parser.isIdeaNote(text) && Parser.looksLikeUndatedEvent(text) { kind = .timed }
        var datePhrase = (f.datePhrase ?? "").trimmingCharacters(in: .whitespaces)
        var timePhrase = (f.timePhrase ?? "").trimmingCharacters(in: .whitespaces)
        // The model sometimes returns the day number as the time ("sun 6 dec 1800" -> time "6"). A bare number that is already the day of the month is not a time.
        if Ablation.on("daynum-time"), timePhrase.range(of: #"^\d{1,2}$"#, options: .regularExpression) != nil,
           datePhrase.range(of: #"\b"# + timePhrase + #"(?:st|nd|rd|th)?\b.*\b(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)|\b(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s+"# + timePhrase + #"\b"#, options: [.regularExpression, .caseInsensitive]) != nil { timePhrase = "" }
        // A "date phrase" of seven or more words is the model copying the sentence, not a date ("Keep an eye on ... Monday policy").
        // Weekday and ordinal words inside such a sentence are not dates, so treat the item as an undated note.
        let copiedSentence = Ablation.on("copied-sentence") && datePhrase.split(separator: " ").count >= 7
        if copiedSentence { datePhrase = ""; if timePhrase.isEmpty { kind = .ongoing } }
        // The model calls "renew my license in January" or "come back in a few weeks" a note, but the text carries a horizon: take it as a date.
        if Ablation.on("ongoing-horizon"), kind == .ongoing, datePhrase.isEmpty, timePhrase.isEmpty, !Parser.isIdeaNote(text),
           let r = text.range(of: Parser.horizonPattern, options: [.regularExpression, .caseInsensitive]) {
            datePhrase = String(text[r]); kind = .dateOnly
        }
        // "asap" and "urgent" say it is due, with no day given: ask which day instead of filing it as a note.
        if Ablation.on("urgent-ask"), kind == .ongoing, datePhrase.isEmpty, timePhrase.isEmpty, !Parser.isIdeaNote(text),
           text.range(of: #"\b(?:asap|a\.s\.a\.p|urgent(?:ly)?|as soon as possible|right away|immediately)\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
            kind = .dateOnly
        }
        datePhrase = splitUntil(datePhrase).main; timePhrase = splitUntil(timePhrase).main
        let rec = Ablation.on("recurrence") ? detectRecurrence(text) : nil
        let dtext = splitUntil(text).main
        // "twice a week", "3x a day": a count with no fixed time is a habit, kept as a pinned note with its frequency.
        let freq = Ablation.on("frequency") ? detectFrequency(text) : nil
        if freq != nil, datePhrase.isEmpty, timePhrase.isEmpty { kind = .ongoing }
        // "take vitamins every day" is a repeating item with a first date, not a note.
        if Ablation.on("ongoing-repeat"), kind == .ongoing, rec != nil, datePhrase.isEmpty, timePhrase.isEmpty, !Parser.isIdeaNote(text),
           text.range(of: #"\b(?:try(?:ing)? to|should|want to|goal|habit|someday|maybe|idea)\b"#, options: [.regularExpression, .caseInsensitive]) == nil {
            kind = dtext.range(of: #"\d\s*(?::\d{2})?\s*(?:am|pm|a|p)\b|\d:\d{2}|\bnoon\b"#, options: [.regularExpression, .caseInsensitive]) != nil ? .timed : .dateOnly
        }
        let hasPhrase = !datePhrase.isEmpty || !timePhrase.isEmpty
        // The model copied a date or time phrase, so the item is not undated, whatever kind it said.
        if Ablation.on("phrase-promotes"), kind == .ongoing && hasPhrase { kind = timePhrase.isEmpty ? .dateOnly : .timed }
        // "poster idea: ... the dec 7 slot ..." is a note that mentions a date, not something due.
        if Ablation.on("idea-note"), Parser.isIdeaNote(text) { kind = .ongoing }
        let resolver = DateResolver(now: now, timeZone: tz, dayFirst: dayFirst)
        var day: Date? = nil, time: HM? = nil, endTime: HM? = nil
        var flags: [Flag] = []
        if kind != .ongoing {
            var r = hasPhrase ? resolver.resolve([datePhrase.isEmpty ? nil : datePhrase, timePhrase.isEmpty ? nil : timePhrase], context: dtext) : Resolved()
            r.flags.removeAll { if case .unparsed = $0 { return true } else { return false } }
            // The model sometimes drops words ("tonight at 9" becomes just "9"). Fill the gaps from the raw input.
            if Ablation.on("raw-fill"), !copiedSentence && (r.day == nil || r.time == nil) {
                let rr = resolver.resolve([dtext])
                if r.day == nil, let d = rr.day { r.day = d; r.flags += rr.flags.filter { $0.isDayQuestion } }
                if r.time == nil, let t = rr.time { r.time = t; r.end = rr.end; r.flags += rr.flags.filter { !$0.isDayQuestion && !{ if case .unparsed = $0 { return true } else { return false } }($0) } }
            }
            // The model keeps "morning" and drops the hour ("december 5th morning 10"): a specific time in the text beats a vague one.
            if Ablation.on("specific-over-vague"), r.flags.contains(where: { if case .vagueTime = $0 { return true }; return false }), !copiedSentence {
                let rr = resolver.resolve([dtext])
                if rr.time != nil, rr.time != r.time, !rr.flags.contains(where: { if case .vagueTime = $0 { return true }; return false }) {
                    r.time = rr.time; r.end = rr.end
                    r.flags.removeAll { if case .vagueTime = $0 { return true }; return false }
                    r.flags += rr.flags.filter { !$0.isDayQuestion && !{ if case .unparsed = $0 { return true }; return false }($0) }
                }
            }
            // The model often keeps only the start of "10:30am - 11:00am" or "between 2 and 6 pm": take the end from the text.
            if Ablation.on("range-end"), r.time != nil, r.end == nil, !copiedSentence {
                let rr = resolver.resolve([dtext])
                if let e = rr.end, rr.time == r.time { r.end = e }
            }
            day = r.day; time = r.time; endTime = r.end; flags = r.flags
            if day == nil {
                flags.removeAll { $0.isDayQuestion }
                flags.append(hasPhrase && time == nil ? .unparsed([datePhrase, timePhrase].filter { !$0.isEmpty }.joined(separator: " ")) : .missingDate)
            }
            if Ablation.on("repeat-start"), let rec {
                // "gym every tuesday" needs no first date question: start at the next occurrence. Daily and weekday items start today (or
                // tomorrow when the time has passed). A weekly, monthly or yearly item with no day at all is asked about.
                flags.removeAll { if case .weekdaySame = $0 { return true }; return false }
                var c = Calendar(identifier: .gregorian); c.timeZone = tz
                let today0 = c.startOfDay(for: now)
                let nowMin = (c.dateComponents([.hour, .minute], from: now).hour ?? 0) * 60 + (c.dateComponents([.hour, .minute], from: now).minute ?? 0)
                let passed = time.map { $0.minutes <= nowMin } ?? false
                if rec.repeats == .weekly || rec.repeats == .biweekly, let set = rec.days, set.count > 1 {
                    // several weekdays: the first date is the nearest listed day, today only if the time has not passed
                    for k in 0..<8 {
                        let d = c.date(byAdding: .day, value: k, to: today0) ?? today0
                        if set.contains(c.component(.weekday, from: d)) && !(k == 0 && passed) { day = d; break }
                    }
                    flags.removeAll { $0.isDayQuestion }
                } else if rec.repeats == .monthly, let md = rec.monthDays, !md.isEmpty {
                    var found: Date? = nil
                    for off in 0..<95 where found == nil {
                        guard let d = c.date(byAdding: .day, value: off, to: today0) else { break }
                        let dom = c.component(.day, from: d), len = c.range(of: .day, in: .month, for: d)?.count ?? 30
                        if (md.contains(dom) || (md.contains(-1) && dom == len)) && !(off == 0 && passed) { found = d }
                    }
                    if let f = found { day = f; flags.removeAll { $0.isDayQuestion } }
                } else if rec.repeats == .monthly, let nth = rec.nth, let wd = rec.days?.first {
                    var found: Date? = nil
                    for mo in 0..<3 where found == nil {
                        guard let base = c.date(byAdding: .month, value: mo, to: today0) else { break }
                        var comps = c.dateComponents([.year, .month], from: base)
                        let len = c.range(of: .day, in: .month, for: base)?.count ?? 30
                        let days = (1...len).compactMap { dd -> Date? in comps.day = dd; return c.date(from: comps) }.filter { c.component(.weekday, from: $0) == wd }
                        let cand = nth > 0 ? (nth <= days.count ? days[nth - 1] : nil) : days.last
                        if let cd = cand, cd > today0 || (cd == today0 && !passed) { found = cd }
                    }
                    if let f = found { day = f; flags.removeAll { $0.isDayQuestion } }
                } else if day == nil {
                    if rec.repeats == .daily || rec.repeats == .weekdays {
                        flags.removeAll { if case .missingDate = $0 { return true }; return false }
                        var d = today0
                        if passed { d = c.date(byAdding: .day, value: 1, to: d) ?? d }
                        if rec.repeats == .weekdays { while [1, 7].contains(c.component(.weekday, from: d)) { d = c.date(byAdding: .day, value: 1, to: d) ?? d } }
                        day = d
                    }
                    // weekly, biweekly, monthly, yearly with no day: keep the question
                } else {
                    flags.removeAll { if case .missingDate = $0 { return true }; return false }
                    // "every tuesday 12:30pm" typed on a Tuesday afternoon: today's slot is gone, so the series starts next week. Not a question about tomorrow.
                    if passed, let d = day, c.isDate(d, inSameDayAs: today0), rec.repeats == .weekly || rec.repeats == .biweekly {
                        day = c.date(byAdding: .day, value: 7, to: d)
                        flags.removeAll { if case .pastTime = $0 { return true }; return false }
                    }
                }
            }
            if time != nil && kind == .dateOnly { kind = .timed }
            if time == nil && kind == .timed && !askMissingTime { kind = .dateOnly }
        }
        if Ablation.on("eod-memory"), let eod = memory?.eod, flags.contains(where: { if case .eod = $0 { return true }; return false }) {
            time = eod; flags.removeAll { if case .eod = $0 { return true }; return false }   // the user already told us what end of day means
        }
        // "by end of day" means 11:59 PM unless the user has said otherwise (their remembered answer wins, above); it is not worth a question.
        // Only the plain phrase "end of (the) day": "eod" and "COB" are office jargon that often mean 5 PM, so those still ask.
        if Ablation.on("eod-default"), flags.contains(where: { if case .eod = $0 { return true }; return false }),
           text.lowercased().range(of: #"\bend of (?:the )?day\b"#, options: .regularExpression) != nil {
            time = HM(23, 59); flags.removeAll { if case .eod = $0 { return true }; return false }
        }
        if guessConfidentBareHours, let t = time {
            let h = t.h
            if (8...11).contains(h) || (13...17).contains(h) { flags.removeAll { if case .bareTime = $0 { return true }; return false } }
        }
        if askPolicy == .never {
            // Guess instead of asking: take each rule's default reading; with no date at all, keep it as a note.
            flags = []
            if day == nil && kind != .ongoing { kind = .ongoing }
        }
        // "sat 9am to sun 9am" ends on another day; "dec 3-5" spans days.
        var endMoment: Date? = nil, endDay: Date? = nil
        if Ablation.on("multiday"), rec == nil, let d = day {
            if kind == .timed, let t = time, let e = Parser.crossDayEnd(in: dtext, resolver: resolver, startDay: d, startTime: t) { endMoment = e }
            else if kind == .dateOnly, let e = Parser.dayRangeEnd(in: dtext, resolver: resolver, startDay: d) { endDay = e }
        }
        // A time given in another zone ("3pm PT") is converted to this device's zone; the zone is remembered for the calendar entry.
        var sourceZoneID: String? = nil
        if Ablation.on("timezone"), kind == .timed, let d = day, let t = time, let z = detectSourceZone(text) {
            var cal = Calendar(identifier: .gregorian); cal.timeZone = tz
            var srcCal = Calendar(identifier: .gregorian); srcCal.timeZone = z
            var comps = cal.dateComponents([.year, .month, .day], from: d); comps.hour = t.h; comps.minute = t.m
            if let inst = srcCal.date(from: comps) {
                let deltaSec = tz.secondsFromGMT(for: inst) - z.secondsFromGMT(for: inst)
                if deltaSec != 0 {
                    let total = t.minutes + deltaSec / 60
                    let shift = Int((Double(total) / 1440).rounded(.down)), mins = ((total % 1440) + 1440) % 1440
                    day = cal.date(byAdding: .day, value: shift, to: d) ?? d
                    time = HM(mins / 60, mins % 60)
                    if let e = endTime { endTime = HM((((e.minutes + deltaSec / 60) % 1440 + 1440) % 1440) / 60, (((e.minutes + deltaSec / 60) % 1440 + 1440) % 1440) % 60) }
                    sourceZoneID = z.identifier
                }
            }
        }
        let soft = f.ambiguous && flags.isEmpty
        var outcome = ParseOutcome(input: text, fields: f, kind: kind, day: day, time: time, endTime: endTime, flags: flags, soft: soft,
                                   telemetry: tel, now: now, timeZone: tz)
        outcome.askVagueTime = askVagueTime
        outcome.sourceZoneID = sourceZoneID
        outcome.endMoment = endMoment; outcome.endDay = endDay
        return outcome
    }

    /// Apply a chosen candidate (a tap on a question button).
    public func answer(_ o: ParseOutcome, with c: Candidate) -> ParseOutcome {
        var o = o
        if let d = c.day {
            o.day = d
            o.flags.removeAll { if case .unparsed = $0 { return true }; return $0.isDayQuestion }
        }
        if let t = c.time {
            if o.flags.contains(where: { if case .eod = $0 { return true }; return false }) { memory?.setEOD(t) }
            o.time = t
            o.flags.removeAll { if case .bareTime = $0 { return true }; if case .eod = $0 { return true }; if case .vagueTime = $0 { return true }; return false }
        }
        if o.time != nil && o.kind == .dateOnly { o.kind = .timed }
        return o
    }

    /// Apply a typed answer such as "friday" or "6pm".
    public func answer(_ o: ParseOutcome, text: String) -> ParseOutcome {
        let r = DateResolver(now: o.now, timeZone: o.timeZone, dayFirst: dayFirst).resolve([text])
        var c = Candidate(label: text)
        c.day = r.day; c.time = r.time
        // "tonight" or "morning" in an answer to a day question must not overwrite a time the user already gave.
        let timeWasOpen = o.flags.contains { if case .bareTime = $0 { return true }; if case .eod = $0 { return true }; if case .vagueTime = $0 { return true }; return false }
        if o.time != nil && !timeWasOpen { c.time = nil }
        if c.day == nil && c.time == nil { return o }
        return answer(o, with: c)
    }

    /// An end on a later day: "sat 9am to sun 9am", "fri 8pm until sat 2am", "dec 5 6pm to dec 6 10am".
    static func crossDayEnd(in text: String, resolver: DateResolver, startDay: Date, startTime: HM) -> Date? {
        let months = "(?:jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*"
        let wd = "(?:sun|mon|tue|tues|wed|thu|thur|thurs|fri|sat)[a-z]*"
        let pattern = #"(?:\bto\b|\buntil\b|\bthrough\b|\bthru\b|\btill\b|–|—|-)\s*((?:next\s+day|tomorrow)|"# + wd + #"(?:\s+"# + months + #"\.?\s*\d{1,2}(?:st|nd|rd|th)?)?|"# + months + #"\.?\s*\d{1,2}(?:st|nd|rd|th)?)\s*(?:at\s+|@\s*)?(\d{1,2}(?::\d{2})?\s*(?:am|pm|a\.m\.|p\.m\.)|noon|midnight)"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let dr = Range(m.range(at: 1), in: text), let tr = Range(m.range(at: 2), in: text) else { return nil }
        var dayPhrase = String(text[dr]).lowercased()
        let start = resolver.combine(day: startDay, time: startTime)
        var endDayDate: Date?
        if dayPhrase == "next day" || dayPhrase == "tomorrow" { endDayDate = resolver.calendar.date(byAdding: .day, value: 1, to: startDay) }
        else {
            // a weekday or date is read relative to the START, not to today
            let startResolver = DateResolver(now: startDay, timeZone: resolver.calendar.timeZone, dayFirst: resolver.dayFirst)
            if dayPhrase.range(of: "^" + wd + "$", options: .regularExpression) != nil { dayPhrase = "next " + dayPhrase; if let r = startResolver.resolve([dayPhrase]).day { endDayDate = r } }
            else { endDayDate = resolver.resolve([dayPhrase]).day }
        }
        let t = resolver.resolve([String(text[tr])]).time
        guard let ed = endDayDate, let et = t else { return nil }
        let end = resolver.combine(day: ed, time: et)
        return end > start ? end : nil
    }

    /// An all-day span: "dec 3-5", "dec 3 to dec 5", "3-5 dec".
    static func dayRangeEnd(in text: String, resolver: DateResolver, startDay: Date) -> Date? {
        let months = "(?:jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*"
        let p1 = #"\b("# + months + #")\.?\s*(\d{1,2})(?:st|nd|rd|th)?\s*(?:-|–|to|through|thru|until)\s*(?:("# + months + #")\.?\s*)?(\d{1,2})(?:st|nd|rd|th)?\b(?!\s*(?:am|pm|a\b|p\b|:))"#
        let p2 = #"\b(\d{1,2})(?:st|nd|rd|th)?\s*(?:-|–|to|through|thru)\s*(\d{1,2})(?:st|nd|rd|th)?\s+("# + months + #")\b"#
        let low = text
        var phrase: String? = nil
        if let re = try? NSRegularExpression(pattern: p1, options: .caseInsensitive), let m = re.firstMatch(in: low, range: NSRange(low.startIndex..., in: low)),
           let m1 = Range(m.range(at: 1), in: low), let d2 = Range(m.range(at: 4), in: low) {
            let mo = Range(m.range(at: 3), in: low).map { String(low[$0]) } ?? String(low[m1])
            phrase = "\(mo) \(low[d2])"
        } else if let re = try? NSRegularExpression(pattern: p2, options: .caseInsensitive), let m = re.firstMatch(in: low, range: NSRange(low.startIndex..., in: low)),
                  let d2 = Range(m.range(at: 2), in: low), let mo = Range(m.range(at: 3), in: low) {
            phrase = "\(low[d2]) \(low[mo])"
        }
        guard let ph = phrase, let e = resolver.resolve([ph]).day else { return nil }
        // the end belongs to the same stretch as the start: if it came out before it, it is next year
        var end = e
        if end < startDay, let ny = resolver.calendar.date(byAdding: .year, value: 1, to: end) { end = ny }
        return end > startDay ? end : nil
    }

    /// A model that summarizes ("Book: GC -> Antigua (just me) and Atitlan -> GC (all of us) today at 1:30pm" became "Shuttles") throws away what the
    /// user typed. If the title keeps under half of the sentence's own words (once the date, time and reminder words are taken out), use the sentence
    /// itself as the title instead. Short sentences are left alone: there is little to lose, and a rewording like "prof" to "professor" is fine.
    public static func guardTitle(_ title: String, input: String, datePhrase: String?, timePhrase: String?) -> String {
        var rest = input
        for ph in [datePhrase, timePhrase].compactMap({ $0 }).filter({ !$0.isEmpty }) {
            rest = rest.replacingOccurrences(of: #"(?:\s*(?:\bat\b|\bon\b|\bby\b|@))?\s*"# + NSRegularExpression.escapedPattern(for: ph), with: " ", options: [.regularExpression, .caseInsensitive])
        }
        rest = rest.replacingOccurrences(of: #"[,.;]?\s*\bremind(?:er)?\s+me\b.*$"#, with: "", options: [.regularExpression, .caseInsensitive])
        rest = rest.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-–—."))
        let stop: Set<String> = ["a", "an", "the", "and", "of", "to", "for", "with", "w", "me", "my", "us", "just", "all", "on", "at", "in", "by", "is", "it", "up", "out", "i", "or", "so"]
        func tokens(_ s: String) -> [String] {
            s.lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init).filter { !stop.contains($0) }
        }
        let content = tokens(rest), kept = tokens(title)
        guard content.count >= 4, rest.contains(where: { $0.isLetter }) else { return title }
        let covered = content.filter { c in kept.contains { t in t.hasPrefix(String(c.prefix(4))) || c.hasPrefix(String(t.prefix(4))) } }.count
        return Double(covered) / Double(content.count) >= 0.5 ? title : rest
    }

    /// Small models often copy the schedule into the title ("Call grandma every sun 5pm"). The schedule lives in its own fields, so take it out of the title.
    /// Conservative: only recognizable repeat, clock-time and "until" fragments are removed, and never the whole title.
    public static func cleanTitle(_ title: String, repeating: Bool) -> String {
        var t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let wd = "(?:sun|mon|tue|tues|wed|thu|thur|thurs|fri|sat)[a-z]*"
        var patterns = [
            #"\s*\b(?:every|each)\s+(?:other\s+)?(?:day|weekday|weekdays|week|month|year|morning|afternoon|evening|night|nite|weekend|"# + wd + #")\b(?:\s+(?:morning|mornin|afternoon|evening|night|nite|noon))?"#,
            #"\s*\b(?:until|till)\b.*$"#,
            #"\s*\b\d{1,2}(?::\d{2})?\s*(?:am|pm|a\.m\.|p\.m\.)(?=\W|$)"#,
            #"\s*\b(?:mwf|tth)\b"#,
            #"\s*\bdue\s*$"#,
        ]
        if repeating { patterns.append(#"\s*\b(?:on\s+)?(?:sun|mon|tues?|wed|thu(?:rs?)?|fri|sat)[a-z]*s?\s+(?:morning|mornin|afternoon|evening|night|nite)\b"#) }
        if repeating { patterns.append(#"\s*\b(?:daily|weekly|monthly|biweekly|bi-weekly|yearly|annually|nightly|everyday|quarterly)\b"#) }
        if repeating { patterns.append(#"\s*\b(?:twice|once|\d+x|\d+\s*times|three times)\s+(?:a|per|each|every)\s+(?:day|week|month|year)\b"#) }
        var out = t
        for p in patterns { out = out.replacingOccurrences(of: p, with: "", options: [.regularExpression, .caseInsensitive]) }
        // Texting shorthand that a calendar title should spell out.
        if Ablation.on("title-abbrev") {
            let short: [(String, String)] = [("mtgs", "meetings"), ("mtg", "meeting"), ("bday", "birthday"), ("appts", "appointments"), ("appt", "appointment"), ("hrs", "hours"), ("xmas", "Christmas"),
                                              ("abt", "about"), ("mgr", "manager"), ("hw", "homework"), ("w/", "with"), ("govt", "government")]
            for (a, b) in short {
                let pat = a.hasSuffix("/") ? #"(?<![A-Za-z])"# + NSRegularExpression.escapedPattern(for: a) : #"\b"# + a + #"\b"#
                out = out.replacingOccurrences(of: pat, with: b, options: [.regularExpression, .caseInsensitive])
            }
        }
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-–—"))
        guard out.contains(where: { $0.isLetter }) else { return t }
        t = out
        // A course code typed in lowercase ("cs2680 midterm") is shown as a code, not as "Cs2680".
        if let r = t.range(of: #"^[a-z]{2,4}[0-9]{2,4}[a-z]?\b"#, options: .regularExpression) { t = t[r].uppercased() + t[r.upperBound...] }
        else if let f = t.first, f.isLowercase { t = f.uppercased() + t.dropFirst() }
        return t
    }

    /// "Save it anyway": settle whatever is still open with the least risky reading and mark the result as a guess.
    /// A question with candidates takes its first candidate. A missing time becomes an all-day item, and a missing
    /// day becomes a pinned note, so Due never invents a clock time or a date the user did not give.
    public func skip(_ o: ParseOutcome) -> ParseOutcome {
        var o = o
        for _ in 0..<6 {
            guard case .ask(let q) = o.decision else { break }
            let flagsBefore = o.flags.count, kindBefore = o.kind, dayBefore = o.day, timeBefore = o.time
            let hasCandidate = q.candidates.first(where: { $0.day != nil || $0.time != nil })
            switch q.ask {
            case .time:
                let flaggedTime = o.flags.contains { if case .bareTime = $0 { return true }; if case .eod = $0 { return true }; return false }
                if flaggedTime, let c = hasCandidate { o = answer(o, with: c) }
                else if o.time == nil && o.kind == .timed { o.kind = .dateOnly }     // no clock time was given: keep the day, drop the time
                else if let c = hasCandidate { o = answer(o, with: c) }
            case .day, .text:
                if o.day == nil {
                    o.kind = .ongoing; o.flags.removeAll()    // no date was given: keep it in view as a note
                } else if let c = hasCandidate { o = answer(o, with: c) }
            }
            if o.flags.count == flagsBefore && o.kind == kindBefore && o.day == dayBefore && o.time == timeBefore {
                o.flags.removeAll()             // nothing moved: stop asking, keep what we have
            }
        }
        o.guessed = true
        return o
    }

    /// Turn an accepted outcome into an item, filling defaults from the user's rules.
    public func makeItem(_ o: ParseOutcome) -> Item {
        let f = o.fields
        let cat = Category.from(f.category)
        let modelTitle = Ablation.on("title-guard") ? Parser.guardTitle(f.title, input: o.input, datePhrase: f.datePhrase, timePhrase: f.timePhrase) : f.title
        var item = Item(title: Ablation.on("clean-title") ? Parser.cleanTitle(modelTitle, repeating: detectRecurrence(o.input) != nil) : modelTitle.trimmingCharacters(in: .whitespaces), category: cat, kind: o.kind, sourceText: o.input)
        if o.guessed { item.guessed = true }
        let resolver = DateResolver(now: o.now, timeZone: o.timeZone, dayFirst: dayFirst)
        switch o.kind {
        case .ongoing:
            item.nudge = Nudge(rawValue: f.nudge ?? "") ?? .pinned
            if Ablation.on("frequency") { item.frequency = detectFrequency(o.input) }
        case .dateOnly:
            item.start = o.day
            if let e = o.endDay { item.endDay = e }
        case .timed:
            if let d = o.day, let t = o.time { item.start = resolver.combine(day: d, time: t) }
            // Something with a stated length or an end time occupies the calendar, so it is an event.
            item.isEvent = f.event || (f.durationMin ?? 0) > 0 || o.endTime != nil || o.endMoment != nil
        }
        if o.kind != .ongoing, Ablation.on("recurrence"), let rec = detectRecurrence(o.input) {
            item.repeats = rec.repeats; item.repeatDays = rec.days; item.repeatInterval = rec.interval; item.repeatNth = rec.nth; item.repeatMonthDays = rec.monthDays
            if let u = rec.untilPhrase, let d = resolver.resolve([u]).day { item.repeatUntil = d.addingTimeInterval(86_399) }
        }
        let rule: (reminders: [Int]?, duration: Int?) = memory?.defaults(category: cat, isEvent: item.isEvent, title: item.title, people: detectExtras(o.input).people) ?? (nil, nil)
        if item.kind == .timed && item.isEvent {
            var fromRange: Int? = nil
            if let t = o.time, let e = o.endTime, e.minutes != t.minutes { fromRange = e.minutes > t.minutes ? e.minutes - t.minutes : e.minutes + 1440 - t.minutes }
            item.durationMin = fromRange ?? f.durationMin ?? rule.duration ?? 60
            if let em = o.endMoment, let st = item.start, em > st { item.durationMin = Int(em.timeIntervalSince(st) / 60); item.durationSource = "stated" }
            else if fromRange != nil || f.durationMin != nil { item.durationSource = "stated" }
            else if rule.duration != nil { item.durationSource = "rule" }
        }
        if !f.remindersMin.isEmpty {
            // "3 days before" a date-only item means 9 AM that many days ahead, not midnight.
            item.remindersMin = o.kind == .dateOnly ? f.remindersMin.map { $0 > 0 && $0 % 1440 == 0 ? $0 - 540 : $0 } : f.remindersMin
            item.remindersSource = "stated"
        }
        else if let r = rule.reminders { item.remindersMin = r; item.remindersSource = "rule" }
        else {
            switch item.kind {
            case .timed: item.remindersMin = (item.isEvent || o.kindRepeats) ? [60] : [1440, 60]
            case .dateOnly: item.remindersMin = [900, -540]
            case .ongoing: item.remindersMin = []
            }
        }
        // A habit is only ever suggested, never applied: the item keeps its default until the user taps the suggestion.
        if Ablation.on("habits"), let mem = memory, item.kind != .ongoing {
            let h = mem.habitDefaults(title: item.title, people: detectExtras(o.input).people, category: cat, isEvent: item.isEvent)
            var sug: [HabitSuggestion] = []
            if item.durationSource == nil, let d = h.duration, d.0 != item.durationMin {
                sug.append(HabitSuggestion(field: .duration, durationMin: d.0, remindersMin: nil, basis: d.1.basis.rawValue, label: d.1.label, key: d.1.key, n: d.1.n, of: d.1.of, category: cat.rawValue, isEvent: item.isEvent, topic: Habits.topic(item.title, people: detectExtras(o.input).people)))
            }
            if item.remindersSource == nil, let r = h.reminders, Set(r.0) != Set(item.remindersMin) {
                sug.append(HabitSuggestion(field: .reminders, durationMin: nil, remindersMin: r.0, basis: r.1.basis.rawValue, label: r.1.label, key: r.1.key, n: r.1.n, of: r.1.of, category: cat.rawValue, isEvent: item.isEvent, topic: Habits.topic(item.title, people: detectExtras(o.input).people)))
            }
            // "gym tomorrow": no time given, so it was saved as an all-day item. If the user usually does this at one hour, offer it.
            if item.kind == .dateOnly, o.time == nil, f.kind == "timed",
               let t = mem.habitDefaults(title: item.title, people: detectExtras(o.input).people, category: cat, isEvent: f.event).time {
                sug.append(HabitSuggestion(field: .time, durationMin: nil, remindersMin: nil, timeMin: t.0, basis: t.1.basis.rawValue, label: t.1.label, key: t.1.key, n: t.1.n, of: t.1.of,
                                           category: cat.rawValue, isEvent: f.event, topic: Habits.topic(item.title, people: detectExtras(o.input).people)))
            }
            if !sug.isEmpty { item.suggestions = sug }
        }
        item.timeZoneID = o.sourceZoneID
        // Where, with whom, and how long it takes to get there, read from the text.
        if Ablation.on("extras"), item.kind != .ongoing {
            let ex = detectExtras(o.input)
            if let loc = ex.location { item.location = loc
                let cleaned = item.title.replacingOccurrences(of: #"\s*(?:@|\bat\b)\s+"# + NSRegularExpression.escapedPattern(for: loc) + #"\b"#, with: "", options: [.regularExpression, .caseInsensitive]).trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-"))
                if cleaned.contains(where: { $0.isLetter }) { item.title = cleaned }
            }
            if item.isEvent, !ex.people.isEmpty { item.people = ex.people }
            if item.kind == .timed, let tm = ex.travelMin { item.travelMin = tm; if !item.remindersMin.contains(tm + 5) { item.remindersMin.append(tm + 5); item.remindersMin.sort(by: >) } }
        }
        // A true reminder ("remind me to ...") is a short moment on the calendar, with its alert at that moment.
        if Ablation.on("true-reminder"), item.kind == .timed, !item.isEvent, Parser.isReminderRequest(o.input.lowercased()) {
            item.trueReminder = true; item.durationMin = Item.reminderMinutes
        }
        // "remind me to wash the bottle in 5 min": the notification belongs at that moment, not an hour before it.
        if Ablation.on("remind-at-time"), item.kind == .timed, !item.isEvent, item.remindersSource == nil, rule.reminders == nil,
           Parser.isReminderRequest(o.input.lowercased()) || Parser.relativeOffset(in: o.input.lowercased()) != nil {
            item.remindersMin = [0]
        }
        // A reminder that would already have fired can never be delivered. Drop it.
        if let due = item.start {
            item.remindersMin = item.remindersMin.filter { due.addingTimeInterval(-Double($0) * 60) > o.now }
        }
        return item
    }
}

public extension ParseOutcome {
    /// A fixed outcome for interface benchmarks and previews. Not produced by any model.
    static var demo: ParseOutcome {
        let f = ModelFields(title: "Demo", category: "Personal", kind: "timed", event: true, datePhrase: nil, timePhrase: nil, durationMin: nil, remindersMin: [], ambiguous: false, nudge: nil)
        return ParseOutcome(input: "demo", fields: f, kind: .timed, day: nil, time: nil, endTime: nil, flags: [.missingDate], soft: false,
                            telemetry: Telemetry(model: "demo", latency: 0, usage: Usage(), costUSD: 0, calls: 0, escalated: false, escalationReason: nil), now: Date(), timeZone: .current)
    }
}
