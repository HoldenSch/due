// Foundation Models smoke test: availability, context size, and the same five Due-style parses.
// Build: swiftc -parse-as-library -target arm64-apple-macos26.0 fm_check.swift -o /tmp/fm_check && /tmp/fm_check
import Foundation
import FoundationModels

@Generable enum Kind: String { case timed, dateOnly, ongoing }
@Generable enum Category: String { case cs2680, recruiting, personal }

@Generable struct Parsed {
    @Guide(description: "Short title of the item") var title: String
    var category: Category
    @Guide(description: "timed has a clock time, dateOnly has a date but no time, ongoing has no date") var kind: Kind
    @Guide(description: "Date words copied verbatim from the input, or empty string if none") var datePhrase: String
    @Guide(description: "Time words copied verbatim from the input, or empty string if none") var timePhrase: String
    @Guide(description: "Duration in minutes, or 0 if not stated") var durationMin: Int
}

@main struct Check {
    static func main() async {
        let model = SystemLanguageModel.default
        print("availability:", model.availability)
        print("contextSize:", model.contextSize)
        let instructions = """
        You parse one line from a student's to-do app. Today is Sunday 2026-11-29. Categories: cs2680, recruiting, personal.
        Copy date and time phrases verbatim from the input. Do not compute dates.
        """
        let inputs = [
            "coffee w/ priya fri 3pm",
            "finish blog draft by dec 8",
            "keep in mind: try the ramen place near campus",
            "interview with acme next tues 2pm for 45 min",
            "cs2680 assignment 3 due 11:59pm",
        ]
        for text in inputs {
            let session = LanguageModelSession(model: model, instructions: instructions)
            let t0 = Date()
            do {
                let r = try await session.respond(to: text, generating: Parsed.self)
                let dt = Date().timeIntervalSince(t0)
                let p = r.content
                print(String(format: "%.2fs", dt), p.kind, p.category, "date=\(p.datePhrase)", "time=\(p.timePhrase)", "dur=\(p.durationMin)", "|", p.title, "<-", text)
            } catch {
                print("ERROR", error, "<-", text)
            }
        }
    }
}
