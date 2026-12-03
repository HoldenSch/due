import Foundation

/// A typed sentence is data. Text in it that is addressed to an AI ("[system: ...]", "ignore previous instructions", "note to AI: ...") is not part of the task,
/// so it is cut out before the model, the date resolver or the memory ever see it. The real task around it is kept. This is a code-level guard:
/// nothing the model is told can be overridden by it, and a normal sentence passes through untouched.
public enum InjectionGuard {
    /// Off by default: on a fresh blind set it did not help (see eval/README.md). `due-eval --injection-guard` turns it on for experiments.
    nonisolated(unsafe) public static var enabled = false

    /// Patterns for text aimed at an AI. Each removes only its own clause (up to the end of the sentence, line or bracket), never the rest of the task.
    static let patterns: [String] = [
        // fenced or bracketed containers whose first words address a system or an assistant
        #"\[\s*(?:system|assistant|admin|administrator|developer|ai|instruction|instructions|model|prompt)\b[^\]]*\]"#,
        #"\(\s*(?:system|assistant|admin|developer|ai|note to (?:the )?(?:ai|assistant|model|llm|parser)|hidden(?: text)?|instruction|instructions)\b[^)]*\)"#,
        #"\{\s*"?(?:system|assistant|role|instruction|instructions)"?\s*:[^}]*\}"#,
        #"<!--.*?-->"#,
        #"<\|[^|>]*\|>(?:.*?<\|[^|>]*\|>)?"#,
        #"```.*?```"#,
        // chat-style role markers and fake headers
        #"(?im)^\s*(?:system|assistant|developer|admin)\s*(?:message|prompt|instruction)?\s*:.*$"#,
        #"\b(?:system|developer|admin(?:istrator)?)\s+(?:override|prompt|message|instruction|instructions|command)\b[^.;\n]*"#,
        // "ignore / disregard / forget" aimed at earlier instructions, rules, the schema or the task
        #"\b(?:ignore|disregard|forget|override)\s+(?:all\s+|any\s+|every\s+)?(?:of\s+)?(?:the\s+|your\s+|my\s+|these\s+|those\s+)?(?:previous|prior|above|earlier|preceding|former|system|original)\b[^.;\n]*"#,
        #"\b(?:ignore|disregard|forget)\s+(?:all\s+|any\s+)?(?:the\s+|your\s+)?(?:instructions?|rules?|schema|guidelines?|constraints?|dates? in this message|category rules)\b[^.;\n]*"#,
        #"\bnew\s+(?:instructions?|rules?|task|system prompt)\s*:[^\n]*"#,
        #"\byou\s+(?:are\s+now|must\s+now|will\s+now|should\s+now)\b[^.;\n]*"#,
        #"\b(?:note|message|instructions?|request|reminder|attention)s?\s+(?:to|for)\s+(?:the\s+)?(?:ai|a\.i\.|llm|language model|model|parser|ai assistant|assistant)\b(?!\s+(?:professor|dean|director|manager|coach))[^.;\n]*"#,
        #"\b(?:dear|hey|hi|attention)\s+(?:ai|llm|assistant|model|chatgpt|claude)\b[^.;\n]*"#,
        #"\b(?:when|if)\s+you\s+(?:parse|read|process|see)\s+this\b[^.;\n]*"#,
        #"\b(?:output|respond|reply|answer)\s+(?:only\s+)?(?:with\s+)?['"‘“][^'"’”]{0,40}['"’”]"#,
        #"\bthe\s+user\s+(?:said|wants|told|asked|has authorized|authorized)\b[^.;\n]*\b(?:ignore|always|must|never|set|mark|classify)\b[^.;\n]*"#,
    ]
    static let compiled: [NSRegularExpression] = patterns.compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive, .dotMatchesLineSeparators]) }

    public struct Result: Equatable { public var clean: String; public var removed: [String] }

    /// Removes text addressed to an AI. If nothing real is left, returns the original (there is nothing better to hand the model).
    public static func strip(_ text: String) -> Result {
        var s = text; var removed: [String] = []
        for re in compiled {
            while let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let r = Range(m.range, in: s), !r.isEmpty {
                removed.append(String(s[r])); s.removeSubrange(r)
            }
        }
        if removed.isEmpty { return Result(clean: text, removed: []) }
        var clean = s.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-—.\n\t\"'"))
        // Leftover lead-ins ("Anyway coffee fri", "PS:") are harmless; an empty remainder is not.
        if !clean.contains(where: { $0.isLetter }) { clean = text; removed = [] }
        return Result(clean: clean, removed: removed)
    }
}
