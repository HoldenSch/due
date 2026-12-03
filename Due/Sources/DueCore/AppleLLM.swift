import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Sends "apple" to the on-device model and everything else to the cloud client.
public final class RouterLLM: LLM, @unchecked Sendable {
    let cloud: LLM
    let apple: LLM?
    public init(cloud: LLM, apple: LLM?) { self.cloud = cloud; self.apple = apple }
    public func complete(model: String, system: String, user: String, schema: [String: Any]) async throws -> LLMResult {
        if model == "apple" {
            guard let apple else { throw LLMError.badResponse("Apple on-device model is not available on this Mac") }
            return try await apple.complete(model: model, system: system, user: user, schema: schema)
        }
        return try await cloud.complete(model: model, system: system, user: user, schema: schema)
    }
}

/// The on-device model, or nil where it does not exist (older OS, no Apple Intelligence, simulator without it).
public func makeAppleLLM() -> LLM? {
    #if canImport(FoundationModels)
    if #available(macOS 26.0, iOS 26.0, *) {
        if case .available = SystemLanguageModel.default.availability { return AppleLLM() }
    }
    #endif
    return nil
}

#if canImport(FoundationModels)
@available(macOS 26.0, iOS 26.0, *)
@Generable enum AKind: String { case timed, dateOnly, ongoing }
@available(macOS 26.0, iOS 26.0, *)
@Generable enum ACategory: String { case cs2680, recruiting, personal }

@available(macOS 26.0, iOS 26.0, *)
@Generable struct AFields {
    @Guide(description: "Short title without date, time or reminder words") var title: String
    var category: ACategory
    @Guide(description: "timed if a clock time is stated, dateOnly if a date without a time, ongoing if no date") var kind: AKind
    @Guide(description: "True if the user attends something with others or at a set place") var event: Bool
    @Guide(description: "The exact words about the day copied from the input, or an empty string") var datePhrase: String
    @Guide(description: "The exact words about the clock time copied from the input, or an empty string") var timePhrase: String
    @Guide(description: "Length in minutes only if stated, else 0") var durationMin: Int
    @Guide(description: "Minutes before for reminders the user asked for, else an empty list") var remindersMin: [Int]
    @Guide(description: "True if the day or time has two readings") var ambiguous: Bool
    @Guide(description: "For ongoing items: pinned, weekly or monthly. Otherwise an empty string") var nudge: String
}

/// Same fields with a free-text category, used when the user has defined their own category names (a @Generable enum cannot change at run time).
@available(macOS 26.0, iOS 26.0, *)
@Generable struct AFieldsFree {
    @Guide(description: "Short title without date, time or reminder words") var title: String
    @Guide(description: "Exactly one category name from the list in the instructions") var category: String
    @Guide(description: "timed if a clock time is stated, dateOnly if a date without a time, ongoing if no date") var kind: AKind
    @Guide(description: "True if the user attends something with others or at a set place") var event: Bool
    @Guide(description: "The exact words about the day copied from the input, or an empty string") var datePhrase: String
    @Guide(description: "The exact words about the clock time copied from the input, or an empty string") var timePhrase: String
    @Guide(description: "Length in minutes only if stated, else 0") var durationMin: Int
    @Guide(description: "Minutes before for reminders the user asked for, else an empty list") var remindersMin: [Int]
    @Guide(description: "True if the day or time has two readings") var ambiguous: Bool
    @Guide(description: "For ongoing items: pinned, weekly or monthly. Otherwise an empty string") var nudge: String
}

/// Apple's on-device model behind the same interface as the cloud client. Output is guided into the same fields.
@available(macOS 26.0, iOS 26.0, *)
final class AppleLLM: LLM, @unchecked Sendable {
    init() {}
    func complete(model: String, system: String, user: String, schema: [String: Any]) async throws -> LLMResult {
        let t0 = Date()
        let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: system)
        func opt(_ s: String) -> Any { s.trimmingCharacters(in: .whitespaces).isEmpty ? NSNull() : s }
        func kindName(_ k: AKind) -> String { switch k { case .timed: return "timed"; case .dateOnly: return "date_only"; case .ongoing: return "ongoing" } }
        let obj: [String: Any]
        if CategoryRegistry.shared.isDefault {
            let f = try await session.respond(to: user, generating: AFields.self).content
            let cat: String = { switch f.category { case .cs2680: return "CS2680"; case .recruiting: return "Recruiting"; case .personal: return "Personal" } }()
            obj = ["title": f.title, "category": cat, "kind": kindName(f.kind), "event": f.event, "date_phrase": opt(f.datePhrase), "time_phrase": opt(f.timePhrase),
                   "duration_min": f.durationMin > 0 ? f.durationMin : NSNull(), "reminders_min": f.remindersMin, "ambiguous": f.ambiguous,
                   "nudge": f.kind == .ongoing ? opt(f.nudge) : NSNull()]
        } else {
            let f = try await session.respond(to: user, generating: AFieldsFree.self).content
            obj = ["title": f.title, "category": Category.from(f.category).rawValue, "kind": kindName(f.kind), "event": f.event, "date_phrase": opt(f.datePhrase), "time_phrase": opt(f.timePhrase),
                   "duration_min": f.durationMin > 0 ? f.durationMin : NSNull(), "reminders_min": f.remindersMin, "ambiguous": f.ambiguous,
                   "nudge": f.kind == .ongoing ? opt(f.nudge) : NSNull()]
        }
        let data = try JSONSerialization.data(withJSONObject: obj)
        return LLMResult(content: String(data: data, encoding: .utf8) ?? "{}", finishReason: "stop", usage: Usage(), latency: Date().timeIntervalSince(t0), model: "apple")
    }
}
#endif
