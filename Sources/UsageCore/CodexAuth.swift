import Foundation

/// Applies a token-renewal response to the contents of ~/.codex/auth.json. Replaces only the
/// tokens the response carries and `last_refresh`; every other key, including `account_id`,
/// `auth_mode` and a null `OPENAI_API_KEY`, is kept as Codex wrote it.
public func mergeRenewedCodexAuth(_ original: Data, renewal: [String: Any], now: Date) throws -> Data {
    guard var obj = try JSONSerialization.jsonObject(with: original) as? [String: Any],
          var tokens = obj["tokens"] as? [String: Any] else { throw ParseError.shape("auth.json has no tokens") }
    guard renewal["access_token"] is String else { throw ParseError.shape("renewal has no access_token") }
    for key in ["id_token", "access_token", "refresh_token"] {
        if let v = renewal[key] as? String { tokens[key] = v }
    }
    obj["tokens"] = tokens
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    obj["last_refresh"] = iso.string(from: now)
    return try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
}
