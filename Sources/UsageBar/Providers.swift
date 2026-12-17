import CryptoKit
import Foundation
import UsageCore

enum FetchError: LocalizedError {
    case noCredentials(String)
    case tokenExpired(String)
    case rateLimited
    case http(Int)
    case noData(String)

    var errorDescription: String? {
        switch self {
        case .noCredentials(let s): "No credentials: \(s)"
        case .tokenExpired(let s): "Token expired: \(s) to refresh it"
        case .rateLimited: "Usage endpoint is rate limiting; will retry"
        case .http(let code): "HTTP \(code)"
        case .noData(let s): s
        }
    }
}

struct Account: Identifiable {
    enum Kind {
        /// Claude Code login for a config dir (nil = the default ~/.claude).
        case claude(configDir: String?)
        /// Codex CLI home (holds auth.json and sessions/).
        case codex(home: URL)
    }
    let id: String
    let short: String   // menu-bar label
    let name: String    // menu heading until the account's own profile names it
    let kind: Kind
}

let userHome = FileManager.default.homeDirectoryForCurrentUser

let accounts: [Account] = [
    Account(id: "claude-1", short: "C1", name: "Claude #1", kind: .claude(configDir: nil)),
    Account(id: "claude-2", short: "C2", name: "Claude #2",
            kind: .claude(configDir: userHome.appendingPathComponent(".claude-tac").path)),
    Account(id: "openai", short: "CX", name: "OpenAI · Codex",
            kind: .codex(home: userHome.appendingPathComponent(".codex"))),
]

private let userAgent = "usage-bar/1.0"

/// Claude Code names the Keychain item "Claude Code-credentials" for the default config and
/// "Claude Code-credentials-<first 8 hex of sha256(dir)>" for a CLAUDE_CONFIG_DIR.
func claudeKeychainService(configDir: String?) -> String {
    guard let dir = configDir else { return "Claude Code-credentials" }
    let hex = SHA256.hash(data: Data(dir.utf8)).map { String(format: "%02x", $0) }.joined()
    return "Claude Code-credentials-\(hex.prefix(8))"
}

func claudeRefreshHint(configDir: String?) -> String {
    guard let dir = configDir else { return "run `claude`" }
    return "run `CLAUDE_CONFIG_DIR=\(dir.replacingOccurrences(of: userHome.path, with: "~")) claude`"
}

struct FetchResult {
    var snapshot: UsageSnapshot
    var identity: String?   // e.g. the account's email and plan, as its own profile reports it
}

func fetch(_ account: Account, wantIdentity: Bool) async throws -> FetchResult {
    switch account.kind {
    case .claude(let dir): try await fetchClaude(configDir: dir, wantIdentity: wantIdentity)
    case .codex(let dir): FetchResult(snapshot: try await fetchCodex(home: dir), identity: nil)
    }
}

// MARK: Claude

private func keychainPassword(service: String) throws -> Data {
    // /usr/bin/security is already on the item's access list (Claude Code writes the item with it),
    // so this read does not prompt.
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
    p.arguments = ["find-generic-password", "-s", service, "-w"]
    let out = Pipe()
    p.standardOutput = out
    p.standardError = Pipe()
    try p.run()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    guard p.terminationStatus == 0, !data.isEmpty else { throw FetchError.noCredentials(service) }
    return data
}

private func claudeGET(_ path: String, token: String) async throws -> (Data, Int) {
    var req = URLRequest(url: URL(string: "https://api.anthropic.com\(path)")!)
    req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
    req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
    req.timeoutInterval = 20
    let (data, resp) = try await URLSession.shared.data(for: req)
    return (data, (resp as? HTTPURLResponse)?.statusCode ?? 0)
}

private func fetchClaude(configDir: String?, wantIdentity: Bool) async throws -> FetchResult {
    let hint = claudeRefreshHint(configDir: configDir)
    let raw = try keychainPassword(service: claudeKeychainService(configDir: configDir))
    guard let obj = try JSONSerialization.jsonObject(with: raw) as? [String: Any],
          let oauth = obj["claudeAiOauth"] as? [String: Any],
          let token = oauth["accessToken"] as? String else { throw FetchError.noCredentials(hint) }
    if let ms = oauth["expiresAt"] as? Double, Date(timeIntervalSince1970: ms / 1000) < Date() {
        throw FetchError.tokenExpired(hint)
    }
    let (data, code) = try await claudeGET("/api/oauth/usage", token: token)
    switch code {
    case 200: break
    case 401: throw FetchError.tokenExpired(hint)
    case 429: throw FetchError.rateLimited
    default: throw FetchError.http(code)
    }
    var snap = try parseClaudeUsage(data, now: Date())
    snap.plan = oauth["subscriptionType"] as? String
    var identity: String?
    if wantIdentity, let (p, code) = try? await claudeGET("/api/oauth/profile", token: token), code == 200,
       let prof = try? JSONSerialization.jsonObject(with: p) as? [String: Any],
       let acct = prof["account"] as? [String: Any], let email = acct["email"] as? String {
        identity = "Claude · \(email)"
    }
    return FetchResult(snapshot: snap, identity: identity)
}

// MARK: Codex

private func fetchCodex(home dir: URL) async throws -> UsageSnapshot {
    if let snap = try? await fetchCodexAPI(home: dir) { return snap }
    return try codexFromSessionLogs(home: dir)
}

/// Live numbers from the service ChatGPT's own Codex usage page reads, so they include Codex
/// use on the web. Codex renews its access token only when the CLI runs; when it has expired, we
/// renew it the way the CLI does and write the result back to auth.json, which the CLI reads on
/// its next start. We skip renewing while a codex process runs, so the two never race on the
/// single-use refresh token.
private func fetchCodexAPI(home dir: URL) async throws -> UsageSnapshot {
    var tokens = try codexTokens(home: dir)
    // The server expires access tokens well before their JWT `exp` (seen: a token stated valid for
    // ten more days answered 401 token_expired). Renew on the stated expiry or on a 401, once.
    if (tokens["access_token"].flatMap(jwtExpiry) ?? .distantPast) < Date().addingTimeInterval(60) {
        tokens = try await renewCodexTokens(home: dir)
    }
    do {
        return try await codexUsage(tokens)
    } catch FetchError.http(401) {
        return try await codexUsage(try await renewCodexTokens(home: dir))
    }
}

private func codexUsage(_ tokens: [String: String]) async throws -> UsageSnapshot {
    guard let token = tokens["access_token"] else { throw FetchError.noCredentials("auth.json") }
    var req = URLRequest(url: URL(string: "https://chatgpt.com/backend-api/wham/usage")!)
    req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    if let acct = tokens["account_id"] { req.setValue(acct, forHTTPHeaderField: "ChatGPT-Account-Id") }
    req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
    req.timeoutInterval = 20
    let (body, resp) = try await URLSession.shared.data(for: req)
    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
    guard code == 200 else { throw code == 429 ? FetchError.rateLimited : FetchError.http(code) }
    return try parseCodexAPI(body, now: Date())
}

private func codexTokens(home dir: URL) throws -> [String: String] {
    let data = try Data(contentsOf: dir.appendingPathComponent("auth.json"))
    guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          let tokens = obj["tokens"] as? [String: Any] else { throw FetchError.noCredentials("auth.json") }
    return tokens.compactMapValues { $0 as? String }
}

private func codexIsRunning() -> Bool {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
    p.arguments = ["-x", "codex"]
    p.standardOutput = Pipe(); p.standardError = Pipe()
    guard (try? p.run()) != nil else { return false }
    p.waitUntilExit()
    return p.terminationStatus == 0
}

private func renewCodexTokens(home dir: URL) async throws -> [String: String] {
    guard !codexIsRunning() else { throw FetchError.tokenExpired("codex is running; it will renew it") }
    let file = dir.appendingPathComponent("auth.json")
    let raw = try Data(contentsOf: file)
    guard let obj = try JSONSerialization.jsonObject(with: raw) as? [String: Any],
          let refresh = (obj["tokens"] as? [String: Any])?["refresh_token"] as? String
    else { throw FetchError.noCredentials("auth.json") }

    var req = URLRequest(url: URL(string: "https://auth.openai.com/oauth/token")!)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
    req.httpBody = try JSONSerialization.data(withJSONObject: [
        "client_id": "app_EMoamEEZ73f0CkXaXp7hrann",   // Codex CLI's public OAuth client
        "grant_type": "refresh_token",
        "refresh_token": refresh,
        "scope": "openid profile email",
    ])
    req.timeoutInterval = 20
    let (body, resp) = try await URLSession.shared.data(for: req)
    guard (resp as? HTTPURLResponse)?.statusCode == 200,
          let fresh = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
          fresh["access_token"] is String else {
        throw FetchError.tokenExpired("run `codex login`")
    }

    // One backup of the file as Codex last wrote it, before our first write.
    let backup = dir.appendingPathComponent("auth.json.usagebar-backup")
    if !FileManager.default.fileExists(atPath: backup.path) {
        // Holds tokens: owner-only, like auth.json itself.
        FileManager.default.createFile(atPath: backup.path, contents: raw, attributes: [.posixPermissions: 0o600])
    }

    let out = try mergeRenewedCodexAuth(raw, renewal: fresh, now: Date())
    try out.write(to: file, options: .atomic)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    return try codexTokens(home: dir)
}

/// Codex writes a rate_limits snapshot into the session log on every turn.
private func codexFromSessionLogs(home dir: URL) throws -> UsageSnapshot {
    let fm = FileManager.default
    func children(_ u: URL) -> [URL] {
        ((try? fm.contentsOfDirectory(at: u, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { !$0.lastPathComponent.hasPrefix(".") }
    }
    func newestFirst(_ u: URL) -> [URL] { children(u).sorted { $0.lastPathComponent > $1.lastPathComponent } }
    func mtime(_ u: URL) -> Date {
        (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }
    // sessions/YYYY/MM/DD/*.jsonl: walk the newest date folders first.
    for year in newestFirst(dir.appendingPathComponent("sessions")) {
        for month in newestFirst(year) {
            for day in newestFirst(month) {
                let files = children(day).filter { $0.pathExtension == "jsonl" }.sorted { mtime($0) > mtime($1) }
                for file in files {
                    guard let h = try? FileHandle(forReadingFrom: file) else { continue }
                    defer { try? h.close() }
                    let size = (try? h.seekToEnd()) ?? 0
                    try? h.seek(toOffset: size > 2_000_000 ? size - 2_000_000 : 0)
                    guard let tail = try? h.readToEnd(),
                          let rl = lastCodexRateLimits(inJSONL: String(decoding: tail, as: UTF8.self)) else { continue }
                    return try parseCodexRateLimits(rl, fetchedAt: mtime(file), source: "last Codex session")
                }
            }
        }
    }
    throw FetchError.noData("No Codex session with rate limits yet")
}
