import Foundation

// What a request says it will spend, when the agent gave it as fields and not only in its reason. The issuer passes it
// on as the agent wrote it; nothing holds the agent to it.
public struct DeclaredSpend: Codable, Hashable, Sendable {
    public let limitUsd: Double?        // the most it says it will spend
    public let estimateUsd: Double?     // what it expects to spend
    public let services: [String]?      // where: gateway provider names ("runpod", "fal")

    public init(limitUsd: Double?, estimateUsd: Double? = nil, services: [String]? = nil) {
        self.limitUsd = limitUsd; self.estimateUsd = estimateUsd; self.services = services
    }
}

// The three things an approver needs at a glance: which session asks, what for, and what it costs where.
public struct RequestSummary: Hashable, Sendable {
    public struct Spending: Hashable, Sendable {
        public enum Source: Hashable, Sendable { case declared, reason }
        public let usd: Double?             // the most it may cost, by the agent's own word; nil when it named none
        public let expectedUsd: Double?     // what it expects, when that is less than the most
        public let services: [String]       // the services it named, as gateway provider names
        public let source: Source
    }

    public let session: String?             // the agent session behind an environment many sessions share
    public let purpose: String?             // the task in the agent's words, or nil when it gave no reason
    public let spending: Spending?          // nil when the request is not about money

    // `capability` is the capability's name; `gateway` whether the request gives model or media routes, where an amount
    // in the reason is money it will spend rather than, say, the price of a product.
    public init(title: String? = nil, why: String?, note: String?, capability: String?, gateway: Bool, spend: DeclaredSpend? = nil) {
        session = RequestSummary.session(in: note)
        let words = { (text: String?) -> String? in
            guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            return text
        }
        // A note is often only the session's label, which is no reason: "claude session 1a2b3c4d", "mcp".
        let remark = words(note).flatMap { RequestSummary.isLabel($0) ? nil : $0 }
        // A record kept by an older app may hold the note where the reason goes.
        let reason = words(why).flatMap { RequestSummary.isLabel($0) ? nil : $0 } ?? remark
        purpose = words(title) ?? reason

        let read = reason.flatMap(RequestSummary.highestUsd(in:))
        let named = RequestSummary.services(in: reason ?? "")
        if let spend, spend.limitUsd != nil || spend.estimateUsd != nil {
            let most = [spend.limitUsd, spend.estimateUsd].compactMap { $0 }.max()
            spending = Spending(usd: most, expectedUsd: spend.estimateUsd.flatMap { $0 < (most ?? 0) ? $0 : nil },
                                services: spend.services.flatMap { $0.isEmpty ? nil : $0 } ?? named, source: .declared)
        } else if capability?.hasPrefix("spend.") == true || (gateway && read != nil) {
            spending = Spending(usd: read, expectedUsd: nil, services: spend?.services.flatMap { $0.isEmpty ? nil : $0 } ?? named, source: .reason)
        } else {
            spending = nil
        }
    }

    // "claude session 1a2b3c4d" → "1a2b3c4d"; "codex session ?" → nil.
    static func session(in note: String?) -> String? {
        guard let note, let match = matches("^[a-z0-9-]+ session ([A-Za-z0-9_-]{4,40})$", in: note).first else { return nil }
        return match[1]
    }

    static func isLabel(_ note: String) -> Bool {
        note == "mcp" || !matches("^[a-z0-9-]+ session \\S+$", in: note).isEmpty
    }

    // The highest dollar amount a text names. A reason usually gives an estimate and a cap ("about $5, at most $8"), so
    // the highest is the one to approve against; when it is wrong it is wrong on the careful side.
    static func highestUsd(in text: String) -> Double? {
        let number = "([0-9][0-9,]*(?:\\.[0-9]+)?)"
        let scale = "\\s*(k(?![a-z])|m(?![a-z])|thousand|million|千|万|萬)?"
        let patterns = [
            "(?:US)?\\$\\s*\(number)\(scale)",                                              // $5, US$1.5k
            "\\$\\s*[0-9][0-9.,]*\\s*(?:-|–|—|~|～|to|到|至)\\s*\(number)\(scale)",           // the end of $2-5
            "\(number)\(scale)\\s*(?:美元|美金|USD|US dollars?|dollars?|ドル)",                // 5 美元, 3 USD
            "\(number)()\\$(?![0-9])",                                                      // 5$
        ]
        let scales: [String: Double] = ["k": 1_000, "thousand": 1_000, "千": 1_000, "m": 1_000_000, "million": 1_000_000, "万": 10_000, "萬": 10_000]
        return patterns.flatMap { matches($0, in: text) }.compactMap { match -> Double? in
            guard let value = match[1].flatMap({ Double($0.replacingOccurrences(of: ",", with: "")) }) else { return nil }
            return value * (match[2].flatMap { scales[$0.lowercased()] } ?? 1)
        }.max()
    }

    // The paid services a text names, as gateway provider names, in the order it names them.
    static func services(in text: String) -> [String] {
        let words: [(id: String, pattern: String)] = [
            ("openai", "openai|gpt|chatgpt"), ("gemini", "gemini|veo"), ("xai", "xai|grok"), ("deepseek", "deepseek"),
            ("openrouter", "openrouter"), ("anthropic", "anthropic"), ("fal", "fal"), ("ark", "ark|seedance"), ("elevenlabs", "elevenlabs"),
            ("fish", "fish"), ("runpod", "runpod"), ("browseruse", "browser ?use"),
        ]
        return words.compactMap { word -> (String, Int)? in
            guard let regex = try? NSRegularExpression(pattern: "(?<![a-z0-9])(?:\(word.pattern))(?![a-z0-9])", options: .caseInsensitive),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
            return (word.id, match.range.location)
        }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    private static func matches(_ pattern: String, in text: String) -> [[String?]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
        }
    }
}

extension GrantRequest {
    public var summary: RequestSummary {
        RequestSummary(title: title, why: why, note: note, capability: capability?.name, gateway: manifest?.gateway != nil, spend: spend)
    }
}

extension InboxGrant {
    // Before the whole request is read: what the list itself says. A capability's profile is "cap:<name>".
    public var summary: RequestSummary {
        RequestSummary(title: title, why: why, note: note, capability: profile.flatMap { $0.hasPrefix("cap:") ? String($0.dropFirst(4)) : nil }, gateway: false, spend: spend)
    }
}
