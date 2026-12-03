import Foundation

public struct LLMConfig: Codable, Equatable, Sendable {
    public var baseURL: String
    public var apiKey: String
    public var primaryModel: String
    public var fallbackModel: String
    public var userAgent: String
    public init(baseURL: String = "https://api.cs2680.com/v1", apiKey: String = "", primaryModel: String = "standard",
                fallbackModel: String = "expert", userAgent: String = "due-app/0.1") {
        self.baseURL = baseURL; self.apiKey = apiKey; self.primaryModel = primaryModel
        self.fallbackModel = fallbackModel; self.userAgent = userAgent
    }
}

public struct Usage: Codable, Equatable, Sendable {
    public var promptTokens: Int = 0
    public var completionTokens: Int = 0
    public var cachedTokens: Int = 0
    public init(promptTokens: Int = 0, completionTokens: Int = 0, cachedTokens: Int = 0) {
        self.promptTokens = promptTokens; self.completionTokens = completionTokens; self.cachedTokens = cachedTokens
    }
}

public struct LLMResult: Sendable {
    public var content: String
    public var finishReason: String?
    public var usage: Usage
    public var latency: TimeInterval
    public var model: String
    public init(content: String, finishReason: String?, usage: Usage, latency: TimeInterval, model: String) {
        self.content = content; self.finishReason = finishReason; self.usage = usage; self.latency = latency; self.model = model
    }
}

public enum LLMError: Error, LocalizedError {
    case noKey
    case offline
    case http(Int, String)
    case badResponse(String)
    public var errorDescription: String? {
        switch self {
        case .noKey: return "No API key set. Add it in Settings."
        case .offline: return "You appear to be offline. Try again when you have a connection."
        case .http(let c, let m): return "Model request failed (\(c)): \(m)"
        case .badResponse(let m): return "Unexpected model response: \(m)"
        }
    }
}

public protocol LLM: Sendable {
    func complete(model: String, system: String, user: String, schema: [String: Any]) async throws -> LLMResult
}

/// USD per million tokens, from the proxy's /v1/models listing (Nov 2026).
public func costUSD(model: String, usage: Usage) -> Double {
    let table: [String: (Double, Double, Double)] = [
        "starter": (0.01, 0.04, 0.0005), "standard": (0.08, 0.28, 0.004), "expert": (2.0, 10.0, 0.10),
    ]
    guard let p = table[model] else { return 0 }
    let uncached = max(usage.promptTokens - usage.cachedTokens, 0)
    return (Double(uncached) * p.0 + Double(usage.cachedTokens) * p.2 + Double(usage.completionTokens) * p.1) / 1_000_000
}

/// Spaces requests so a batch run cannot exceed a requests-per-minute ceiling (the course proxy serves one replica per model and asked for
/// fewer than 100 a minute). Off (no limit) unless `due-eval` sets it; the app never uses it.
public actor RequestGate {
    public static let shared = RequestGate()
    private var minInterval: TimeInterval = 0
    private var next = Date.distantPast
    public func setRPM(_ rpm: Double) { minInterval = rpm > 0 ? 60 / rpm : 0 }
    public func wait() async {
        guard minInterval > 0 else { return }
        let now = Date(), start = max(now, next)
        next = start.addingTimeInterval(minInterval)
        let d = start.timeIntervalSince(now)
        if d > 0 { try? await Task.sleep(for: .seconds(d)) }
    }
}

public final class LLMClient: LLM, @unchecked Sendable {
    public let config: LLMConfig
    /// Sampling temperature. 0 in the app; raised only by the self-consistency experiment in due-eval.
    public var temperature: Double = 0
    public init(config: LLMConfig) { self.config = config }

    public func complete(model: String, system: String, user: String, schema: [String: Any]) async throws -> LLMResult {
        guard !config.apiKey.isEmpty else { throw LLMError.noKey }
        await RequestGate.shared.wait()
        guard let url = URL(string: config.baseURL + "/chat/completions") else { throw LLMError.badResponse("bad base URL") }
        let body: [String: Any] = [
            "model": model, "max_tokens": 500, "temperature": temperature,
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
            "response_format": ["type": "json_schema", "json_schema": ["name": "item", "strict": true, "schema": schema]],
        ]
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.httpMethod = "POST"
        req.setValue("Bearer " + config.apiKey, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(config.userAgent, forHTTPHeaderField: "User-Agent")   // the proxy's Cloudflare rejects default agents
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let t0 = Date()
        var data = Data(), code = 0
        for attempt in 0..<4 {
            do {
                let (d, resp) = try await URLSession.shared.data(for: req)
                data = d; code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            } catch let e as URLError {
                let offline = [.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff].contains(e.code)
                if offline { throw LLMError.offline }
                if attempt < 3, [.timedOut, .networkConnectionLost, .cannotConnectToHost, .dnsLookupFailed].contains(e.code) { try? await Task.sleep(for: .milliseconds(700 * (attempt + 1))); continue }
                throw e
            }
            if attempt < 3, code == 429 || (500...504).contains(code) { try? await Task.sleep(for: .milliseconds(1000 * (attempt + 1))); continue }
            break
        }
        let latency = Date().timeIntervalSince(t0)
        guard code == 200 else { throw LLMError.http(code, String(data: data.prefix(200), encoding: .utf8) ?? "") }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choice = (obj["choices"] as? [[String: Any]])?.first,
              let msg = choice["message"] as? [String: Any] else { throw LLMError.badResponse("no choices") }
        var usage = Usage()
        if let u = obj["usage"] as? [String: Any] {
            usage.promptTokens = u["prompt_tokens"] as? Int ?? 0
            usage.completionTokens = u["completion_tokens"] as? Int ?? 0
            usage.cachedTokens = u["cached_tokens"] as? Int ?? 0
        }
        return LLMResult(content: msg["content"] as? String ?? "", finishReason: choice["finish_reason"] as? String,
                         usage: usage, latency: latency, model: model)
    }
}
