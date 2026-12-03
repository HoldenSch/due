import Foundation
import DueCore

/// Answers from the model outputs saved in an earlier run's results.jsonl (`modelFields`), so the code around the model (resolver, rules,
/// guards) can be re-scored with no API call. The saved line has kind, event, date and time phrases, category and the ambiguous flag; it does not
/// have the title, duration or reminders, so replays are scored with `--schedule-only`.
final class ReplayLLM: LLM, @unchecked Sendable {
    private var byInput: [String: String] = [:]

    init(resultsFile: String) throws {
        let text = try String(contentsOfFile: resultsFile, encoding: .utf8)
        let re = try NSRegularExpression(pattern: #"^kind=(\S+) event=(\S+) date=(.*) time=(.*) cat=(\S+) amb=(\S+)$"#)
        for line in text.split(separator: "\n") {
            guard let o = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let input = o["input"] as? String, let mf = o["modelFields"] as? String,
                  let m = re.firstMatch(in: mf, range: NSRange(mf.startIndex..., in: mf)) else { continue }
            func g(_ i: Int) -> String { (mf as NSString).substring(with: m.range(at: i)) }
            func q(_ s: String) -> Any { s == "-" || s == "null" || s.isEmpty ? NSNull() : s }
            let obj: [String: Any] = ["title": "Item", "category": g(5), "kind": g(1), "event": g(2) == "true", "date_phrase": q(g(3)), "time_phrase": q(g(4)),
                                      "duration_min": NSNull(), "reminders_min": [Int](), "ambiguous": g(6) == "true", "nudge": NSNull()]
            if let d = try? JSONSerialization.data(withJSONObject: obj), let s = String(data: d, encoding: .utf8) { byInput[input] = s; byInput[TypoFix.dateWords(input)] = s }   // the parser corrects date-word typos before asking the model, so match the corrected sentence too
        }
    }

    var count: Int { byInput.count }

    func complete(model: String, system: String, user: String, schema: [String: Any]) async throws -> LLMResult {
        guard let r = user.components(separatedBy: "Input: ").last, let content = byInput[r] else { throw LLMError.badResponse("no saved output for this input") }
        return LLMResult(content: content, finishReason: "stop", usage: Usage(), latency: 0, model: model)
    }
}
