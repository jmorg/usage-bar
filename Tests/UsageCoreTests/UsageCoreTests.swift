import Foundation
import Testing
@testable import UsageCore

let now = Date(timeIntervalSince1970: 1_800_000_000)

@Test func paceUsesElapsedShareOfWindow() {
    // Halfway through the week: 50% is even pace.
    let half = now.addingTimeInterval(UsageWindow.week / 2)
    #expect(UsageWindow(usedPercent: 50, resetsAt: half, length: UsageWindow.week).pace(at: now) == .onTrack)
    #expect(UsageWindow(usedPercent: 70, resetsAt: half, length: UsageWindow.week).pace(at: now) == .over)
    #expect(UsageWindow(usedPercent: 20, resetsAt: half, length: UsageWindow.week).pace(at: now) == .under)
    #expect(UsageWindow(usedPercent: 20, resetsAt: nil, length: UsageWindow.week).pace(at: now) == .unknown)
}

@Test func projectionExtrapolatesAndSkipsEarlyWindow() {
    let quarterIn = UsageWindow(usedPercent: 10, resetsAt: now.addingTimeInterval(UsageWindow.week * 0.75), length: UsageWindow.week)
    #expect(abs(quarterIn.projectedPercent(at: now)! - 40) < 0.001)
    let justStarted = UsageWindow(usedPercent: 3, resetsAt: now.addingTimeInterval(UsageWindow.week * 0.99), length: UsageWindow.week)
    #expect(justStarted.projectedPercent(at: now) == nil)
}

@Test func passedResetMeansZeroUsage() {
    let old = UsageWindow(usedPercent: 58, resetsAt: now.addingTimeInterval(-60), length: UsageWindow.week)
    #expect(old.current(at: now) == UsageWindow(usedPercent: 0, resetsAt: nil, length: UsageWindow.week))
}

@Test func parsesClaudeUsageWithMicroseconds() throws {
    let json = #"{"five_hour":{"utilization":5.0,"utilization_precise":4.2,"resets_at":"2026-12-17T02:39:59.906169+00:00"},"seven_day":{"utilization":0.0,"resets_at":"2026-12-21T08:00:00.368375+00:00"}}"#
    let s = try parseClaudeUsage(Data(json.utf8), now: now)
    #expect(s.fiveHour.usedPercent == 4.2)
    #expect(s.fiveHour.resetsAt == parseISODate("2026-12-17T02:39:59Z"))
    #expect(s.weekly.length == UsageWindow.week)
}

@Test func parsesCodexSessionLogBySlotLength() throws {
    let log = """
    {"type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":1.0,"window_minutes":300,"resets_at":1}}}}
    {"type":"event_msg","payload":{"type":"token_count","rate_limits":{"secondary":{"used_percent":43.0,"window_minutes":10080,"resets_at":1794254521},"primary":{"used_percent":4.0,"window_minutes":300,"resets_at":1794081377}}}}
    {"type":"response_item","payload":{}}
    """
    let rl = try #require(lastCodexRateLimits(inJSONL: log))
    let s = try parseCodexRateLimits(rl, fetchedAt: now, source: "log")
    #expect(s.fiveHour.usedPercent == 4)
    #expect(s.weekly.usedPercent == 43)
    #expect(s.weekly.resetsAt == Date(timeIntervalSince1970: 1794254521))
}

@Test func parsesCodexAPI() throws {
    let json = #"{"plan_type":"plus","rate_limit":{"primary_window":{"used_percent":12,"limit_window_seconds":18000,"reset_at":1794081377},"secondary_window":{"used_percent":30,"limit_window_seconds":604800,"reset_after_seconds":100}}}"#
    let s = try parseCodexAPI(Data(json.utf8), now: now)
    #expect(s.fiveHour.usedPercent == 12)
    #expect(s.weekly.resetsAt == now.addingTimeInterval(100))
}

@Test func durations() {
    #expect(shortDuration(2 * 3600 + 13 * 60) == "2h 13m")
    #expect(shortDuration(3 * 86400 + 4 * 3600 + 59) == "3d 4h")
    #expect(shortDuration(30) == "1m")
}

@Test func signedPaceDelta() {
    let half = now.addingTimeInterval(UsageWindow.week / 2)
    let d = UsageWindow(usedPercent: 12, resetsAt: half, length: UsageWindow.week).paceDelta(at: now)
    #expect(d.map(signedPoints) == "−38 pts")
    #expect(signedPoints(12.4) == "+12 pts")
    #expect(signedPoints(0.3) == "even")
}

@Test func runOutDateOnlyWhenBeforeReset() {
    // Halfway through the week at 80%: 100% arrives at 62.5% of the week, before the reset.
    let reset = now.addingTimeInterval(UsageWindow.week / 2)
    let hot = UsageWindow(usedPercent: 80, resetsAt: reset, length: UsageWindow.week)
    let start = reset.addingTimeInterval(-UsageWindow.week)
    #expect(abs(hot.runOutDate(at: now)!.timeIntervalSince(start) - UsageWindow.week * 0.625) < 1)
    #expect(UsageWindow(usedPercent: 30, resetsAt: reset, length: UsageWindow.week).runOutDate(at: now) == nil)
    #expect(UsageWindow(usedPercent: 0, resetsAt: reset, length: UsageWindow.week).runOutDate(at: now) == nil)
}
