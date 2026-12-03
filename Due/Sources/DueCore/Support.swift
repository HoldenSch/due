import Foundation
import Security

/// Minimal Keychain wrapper for the API key.
public enum KeychainStore {
    private static let service = "due.app.apikey"

    public static func get(_ account: String = "default") -> String? {
        // Developer flag: layout checks and snapshots must not wait on a Keychain permission prompt (a rebuilt app is a new binary to the Keychain).
        if CommandLine.arguments.contains("--no-keychain") { return nil }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    @discardableResult
    public static func set(_ value: String, account: String = "default") -> Bool {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        if value.isEmpty { return true }
        var add = base; add[kSecValueData as String] = Data(value.utf8)
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}

/// One line per parse, for the evaluation (time, tokens, cost, how often Due asks).
public struct ParseLogEntry: Codable, Sendable {
    public var ts: Date
    public var input: String
    public var decision: String        // accept | ask:day | ask:time | ask:text
    public var kind: String
    public var model: String
    public var calls: Int
    public var escalated: Bool
    public var latency: Double
    public var promptTokens: Int
    public var cachedTokens: Int
    public var completionTokens: Int
    public var costUSD: Double
    public var answered: Bool          // the user answered a question
}

public enum ParseLog {
    public static func entry(for o: ParseOutcome, answered: Bool = false) -> ParseLogEntry {
        var dec = "accept"
        if case .ask(let q) = o.decision { dec = "ask:" + q.ask.rawValue }
        return ParseLogEntry(ts: Date(), input: o.input, decision: dec, kind: o.kind.rawValue, model: o.telemetry.model,
                             calls: o.telemetry.calls, escalated: o.telemetry.escalated, latency: o.telemetry.latency,
                             promptTokens: o.telemetry.usage.promptTokens, cachedTokens: o.telemetry.usage.cachedTokens,
                             completionTokens: o.telemetry.usage.completionTokens, costUSD: o.telemetry.costUSD, answered: answered)
    }

    public static func append(_ e: ParseLogEntry, to dir: URL = AppPaths.directory) {
        let url = dir.appendingPathComponent("parses.jsonl")
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        guard var line = try? enc.encode(e) else { return }
        line.append(0x0A)
        if let h = try? FileHandle(forWritingTo: url) { defer { try? h.close() }; _ = try? h.seekToEnd(); try? h.write(contentsOf: line) }
        else { try? line.write(to: url) }
    }
}

public struct ParseStats: Sendable {
    public var parses = 0, asked = 0, escalated = 0
    public var p50 = 0.0, p95 = 0.0, totalCost = 0.0
    public init() {}
    public var questionsPerParse: Double { parses == 0 ? 0 : Double(asked) / Double(parses) }
    public var costPerParse: Double { parses == 0 ? 0 : totalCost / Double(parses) }
}

extension ParseLog {
    /// Summary of everything logged so far. Follow-up answers are not counted as new parses.
    public static func stats(dir: URL = AppPaths.directory) -> ParseStats {
        let url = dir.appendingPathComponent("parses.jsonl")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return ParseStats() }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let entries = text.split(separator: "\n").compactMap { try? dec.decode(ParseLogEntry.self, from: Data($0.utf8)) }.filter { !$0.answered }
        var st = ParseStats()
        st.parses = entries.count
        st.asked = entries.filter { $0.decision.hasPrefix("ask:") }.count
        st.escalated = entries.filter { $0.escalated }.count
        st.totalCost = entries.map(\.costUSD).reduce(0, +)
        let lat = entries.map(\.latency).sorted()
        if !lat.isEmpty { st.p50 = lat[lat.count / 2]; st.p95 = lat[min(lat.count - 1, Int(Double(lat.count - 1) * 0.95))] }
        return st
    }
}
