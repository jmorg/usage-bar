import Foundation

/// One rate-limit window (the 5-hour or the weekly one) as a provider reported it.
public struct UsageWindow: Equatable, Sendable, Codable {
    public var usedPercent: Double
    public var resetsAt: Date?
    public var length: TimeInterval

    public init(usedPercent: Double, resetsAt: Date?, length: TimeInterval) {
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
        self.length = length
    }

    public static let fiveHours: TimeInterval = 5 * 3600
    public static let week: TimeInterval = 7 * 24 * 3600

    /// A snapshot whose reset time has passed describes a window that is over:
    /// usage is back to zero and the next reset is unknown until the provider reports again.
    public func current(at now: Date) -> UsageWindow {
        guard let r = resetsAt, r <= now else { return self }
        return UsageWindow(usedPercent: 0, resetsAt: nil, length: length)
    }

    /// Fraction of the window that has elapsed, 0...1, or nil when the reset time is unknown.
    public func elapsedFraction(at now: Date) -> Double? {
        guard let r = resetsAt else { return nil }
        let start = r.addingTimeInterval(-length)
        return min(1, max(0, now.timeIntervalSince(start) / length))
    }

    /// Usage you would have reached by now if you spent evenly across the window.
    public func expectedPercent(at now: Date) -> Double? {
        elapsedFraction(at: now).map { $0 * 100 }
    }

    /// Usage at reset if you keep spending at the rate so far. Nil in the first 5% of a window,
    /// where a straight-line projection is mostly noise.
    public func projectedPercent(at now: Date) -> Double? {
        guard let f = elapsedFraction(at: now), f >= 0.05 else { return nil }
        return usedPercent / f
    }

    /// Points above (+) or below (-) an even spend; nil when the reset time is unknown.
    public func paceDelta(at now: Date) -> Double? {
        expectedPercent(at: now).map { usedPercent - $0 }
    }

    /// When usage reaches 100% if spending continues at the rate so far; nil if that is after
    /// the reset (you will not run out) or there is no rate yet.
    public func runOutDate(at now: Date) -> Date? {
        guard let r = resetsAt, usedPercent > 0 else { return nil }
        let start = r.addingTimeInterval(-length)
        let elapsed = now.timeIntervalSince(start)
        guard elapsed > 0 else { return nil }
        let t = start.addingTimeInterval(elapsed * 100 / usedPercent)
        return t < r ? max(t, now) : nil
    }

    public func pace(at now: Date) -> Pace {
        paceDelta(at: now).map { Pace(delta: $0) } ?? .unknown
    }
}

public enum Pace: Equatable, Sendable {
    case under, onTrack, over, unknown

    /// Within 10 points of an even spend counts as on pace.
    public init(delta: Double, band: Double = 10) {
        if delta > band { self = .over }
        else if delta < -band { self = .under }
        else { self = .onTrack }
    }

    public var label: String {
        switch self {
        case .under: "under pace"
        case .onTrack: "on pace"
        case .over: "ahead of pace"
        case .unknown: "pace unknown"
        }
    }
}

public struct UsageSnapshot: Equatable, Sendable, Codable {
    public var fiveHour: UsageWindow
    public var weekly: UsageWindow
    public var fetchedAt: Date
    public var source: String
    public var plan: String?
    /// False when the plan reports no 5-hour window at all (e.g. a weekly-only plan).
    /// Optional so readings saved before this field existed still decode.
    public var fiveHourLimited: Bool?
    public var hasFiveHour: Bool { fiveHourLimited ?? true }

    public init(fiveHour: UsageWindow, weekly: UsageWindow, fetchedAt: Date, source: String, plan: String? = nil) {
        self.plan = plan
        self.fiveHour = fiveHour
        self.weekly = weekly
        self.fetchedAt = fetchedAt
        self.source = source
    }
}
