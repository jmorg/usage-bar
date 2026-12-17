import Foundation

/// "2h 13m", "3d 4h", "12m"
public func shortDuration(_ seconds: TimeInterval) -> String {
    let s = max(0, Int(seconds))
    let d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60
    if d > 0 { return "\(d)d \(h)h" }
    if h > 0 { return "\(h)h \(m)m" }
    return "\(max(m, s > 0 ? 1 : 0))m"
}

public func percent(_ v: Double) -> String { "\(Int(v.rounded()))%" }

/// "−38 pts", "+12 pts", "even"
public func signedPoints(_ delta: Double) -> String {
    let n = Int(delta.rounded())
    if n == 0 { return "even" }
    return n > 0 ? "+\(n) pts" : "−\(-n) pts"
}
