import Foundation

public enum ParseError: Error { case shape(String) }

/// Parses ISO-8601 with any number of fractional-second digits (Anthropic sends microseconds).
public func parseISODate(_ s: String) -> Date? {
    let trimmed = s.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f.date(from: trimmed)
}

private func number(_ v: Any?) -> Double? {
    if let d = v as? Double { return d }
    if let i = v as? Int { return Double(i) }
    if let n = v as? NSNumber { return n.doubleValue }
    return nil
}

/// Response of GET https://api.anthropic.com/api/oauth/usage
public func parseClaudeUsage(_ data: Data, now: Date) throws -> UsageSnapshot {
    guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw ParseError.shape("not an object")
    }
    func window(_ key: String, _ length: TimeInterval) throws -> UsageWindow {
        guard let w = obj[key] as? [String: Any],
              let used = number(w["utilization_precise"]) ?? number(w["utilization"]) else {
            throw ParseError.shape("missing \(key)")
        }
        return UsageWindow(usedPercent: used,
                           resetsAt: (w["resets_at"] as? String).flatMap(parseISODate),
                           length: length)
    }
    return UsageSnapshot(fiveHour: try window("five_hour", UsageWindow.fiveHours),
                         weekly: try window("seven_day", UsageWindow.week),
                         fetchedAt: now, source: "Anthropic API")
}

/// A Codex `rate_limits` object, as written to ~/.codex/sessions/**/*.jsonl:
/// {"primary":{"used_percent":4.0,"window_minutes":300,"resets_at":1794081377},"secondary":{...}}
public func parseCodexRateLimits(_ rl: [String: Any], fetchedAt: Date, source: String) throws -> UsageSnapshot {
    var windows: [UsageWindow] = []
    for key in ["primary", "secondary"] {
        guard let w = rl[key] as? [String: Any], let used = number(w["used_percent"]) else { continue }
        let minutes = number(w["window_minutes"]) ?? (key == "primary" ? 300 : 10080)
        windows.append(UsageWindow(usedPercent: used,
                                   resetsAt: number(w["resets_at"]).map { Date(timeIntervalSince1970: $0) },
                                   length: minutes * 60))
    }
    var s = try snapshot(from: windows, fetchedAt: fetchedAt, source: source)
    s.plan = rl["plan_type"] as? String
    return s
}

/// Response of GET https://chatgpt.com/backend-api/wham/usage
/// {"rate_limit":{"primary_window":{"used_percent":..,"limit_window_seconds":..,"reset_at":..},"secondary_window":{..}}}
public func parseCodexAPI(_ data: Data, now: Date) throws -> UsageSnapshot {
    guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          let rl = obj["rate_limit"] as? [String: Any] else { throw ParseError.shape("no rate_limit") }
    var windows: [UsageWindow] = []
    for key in ["primary_window", "secondary_window"] {
        guard let w = rl[key] as? [String: Any], let used = number(w["used_percent"]) else { continue }
        let length = number(w["limit_window_seconds"]) ?? (key == "primary_window" ? UsageWindow.fiveHours : UsageWindow.week)
        var reset = number(w["reset_at"]).map { Date(timeIntervalSince1970: $0) }
        if reset == nil, let after = number(w["reset_after_seconds"]) { reset = now.addingTimeInterval(after) }
        windows.append(UsageWindow(usedPercent: used, resetsAt: reset, length: length))
    }
    var s = try snapshot(from: windows, fetchedAt: now, source: "OpenAI API")
    s.plan = obj["plan_type"] as? String
    return s
}

/// Assigns windows to the 5-hour and weekly slots by their length, not their order.
private func snapshot(from windows: [UsageWindow], fetchedAt: Date, source: String) throws -> UsageSnapshot {
    guard !windows.isEmpty else { throw ParseError.shape("no windows") }
    let sorted = windows.sorted { $0.length < $1.length }
    let short = sorted.first { $0.length < 24 * 3600 }
    let long = sorted.last { $0.length >= 24 * 3600 } ?? UsageWindow(usedPercent: 0, resetsAt: nil, length: UsageWindow.week)
    var snap = UsageSnapshot(fiveHour: short ?? UsageWindow(usedPercent: 0, resetsAt: nil, length: UsageWindow.fiveHours),
                             weekly: long, fetchedAt: fetchedAt, source: source)
    if short == nil { snap.fiveHourLimited = false }
    return snap
}

/// Finds the last `rate_limits` object in a Codex session log.
public func lastCodexRateLimits(inJSONL text: String) -> [String: Any]? {
    for line in text.split(separator: "\n").reversed() where line.contains("\"rate_limits\"") {
        guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let payload = obj["payload"] as? [String: Any],
              let rl = payload["rate_limits"] as? [String: Any] else { continue }
        return rl
    }
    return nil
}

/// Seconds-since-epoch `exp` claim of a JWT, without verifying it.
public func jwtExpiry(_ token: String) -> Date? {
    let parts = token.split(separator: ".")
    guard parts.count >= 2 else { return nil }
    var b64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while b64.count % 4 != 0 { b64 += "=" }
    guard let data = Data(base64Encoded: b64),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let exp = number(obj["exp"]) else { return nil }
    return Date(timeIntervalSince1970: exp)
}

/// "prolite" -> "Pro Lite", "plus" -> "Plus".
public func planDisplayName(_ raw: String) -> String {
    let known = ["prolite": "Pro Lite", "pro": "Pro", "plus": "Plus", "team": "Team", "max": "Max",
                 "enterprise": "Enterprise", "business": "Business", "free": "Free", "edu": "Edu"]
    return known[raw.lowercased()] ?? raw.capitalized
}
