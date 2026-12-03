import Foundation

/// Speculative parsing. While someone types and pauses, the model call starts in the background so the answer is already there (or already in flight)
/// when they press Enter. It is safe to do speculatively because a parse only reads: nothing is written to the list or the calendar until Enter, and a
/// result is used only when the final text is exactly the text that was parsed. It buys latency with extra calls, so the number of calls is capped and
/// counted: `started` against `hits` is the price of the speed-up.
@MainActor
public final class ParsePrefetcher {
    public private(set) var started = 0
    public private(set) var hits = 0
    public var maxPerSession = 3                       // speculative calls for one sentence, however long the person dithers
    public var pause: Duration = .milliseconds(800)    // how long the text must sit still before a call starts
    public var maxAge: TimeInterval = 45               // an older result is not trusted ("now" has moved on)
    private var timer: Task<Void, Never>?
    private var inflight: Task<ParseOutcome?, Never>?
    private var inflightText = ""
    private var startedAt = Date.distantPast
    private var perSession = 0

    public init() {}

    /// Whether a sentence is worth parsing early: long enough to be a thought, one line, and not measured from the moment of the parse ("in 5 min", "now").
    public static func eligible(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 10, !t.contains("\n") else { return false }
        let low = t.lowercased()
        if Parser.relativeOffset(in: low) != nil { return false }
        if low.range(of: #"\b(?:now|right now|rn|asap)\b"#, options: .regularExpression) != nil { return false }
        return true
    }

    /// Call whenever the text changes. Starts a call once the text has been still for `pause`.
    public func textChanged(_ text: String, parse: @escaping @MainActor (String) async -> ParseOutcome?) {
        timer?.cancel()
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { reset(); return }
        guard Self.eligible(t), perSession < maxPerSession, t != inflightText else { return }
        timer = Task { [weak self] in
            try? await Task.sleep(for: self?.pause ?? .milliseconds(800))
            guard !Task.isCancelled, let self else { return }
            self.perSession += 1; self.started += 1
            self.inflightText = t; self.startedAt = Date()
            self.inflight = Task { await parse(t) }
        }
    }

    /// On Enter: the outcome for exactly this text, waiting for it if it is still in flight; nil when there is none and the caller must parse.
    public func take(_ text: String) async -> ParseOutcome? {
        timer?.cancel()
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t == inflightText, let call = inflight, Date().timeIntervalSince(startedAt) < maxAge else { reset(); return nil }
        let o = await call.value
        if o != nil { hits += 1 }
        reset()
        return o
    }

    /// Forget the current sentence (it was sent, cleared or cancelled). Counts are kept.
    public func reset() { timer?.cancel(); inflight = nil; inflightText = ""; perSession = 0 }
}

/// What one capture cost the person, measured on the device: how long from the first keystroke to the saved entry, how long they waited after Enter,
/// whether the speculative parse was used, and how long a question took to answer. Local only, never sent anywhere.
public struct TimingEntry: Codable, Sendable {
    public var ts: Date
    public var kind: String            // "capture" or "answer"
    public var chars: Int = 0
    public var typedSec: Double = 0    // first keystroke to Enter
    public var waitSec: Double = 0     // Enter to a result on screen (about 0 when the speculative parse was ready)
    public var prefetchHit = false
    public var asked = false
    public var answerSec: Double = 0   // for kind "answer"
    public init(ts: Date = Date(), kind: String) { self.ts = ts; self.kind = kind }
}

public enum TimingLog {
    public static var url: URL { AppPaths.directory.appendingPathComponent("timing.jsonl") }
    public static func append(_ e: TimingEntry) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        guard var d = try? enc.encode(e) else { return }
        d.append(0x0A)
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(d); try? h.close() } else { try? d.write(to: url) }
    }
    public static func load() -> [TimingEntry] {
        guard let t = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return t.split(separator: "\n").compactMap { try? dec.decode(TimingEntry.self, from: Data($0.utf8)) }
    }
    public struct Summary: Sendable { public var captures = 0, hits = 0; public var medianWait = 0.0, medianTyped = 0.0, medianAnswer = 0.0 }
    public static func summary(_ all: [TimingEntry]) -> Summary {
        func med(_ a: [Double]) -> Double { a.isEmpty ? 0 : a.sorted()[a.count / 2] }
        let caps = all.filter { $0.kind == "capture" }
        return Summary(captures: caps.count, hits: caps.filter(\.prefetchHit).count, medianWait: med(caps.map(\.waitSec)), medianTyped: med(caps.map(\.typedSec)),
                       medianAnswer: med(all.filter { $0.kind == "answer" }.map(\.answerSec)))
    }
}
