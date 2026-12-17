import SwiftUI
import UsageCore

// The dropdown: per account, a pace chart of the weekly window and a line per window.

struct AccountPanel: View {
    let title: String
    let provider: String
    let plan: String?
    let snapshot: UsageSnapshot?
    let updated: String
    let warning: String?
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                Spacer(minLength: 8)
                Text([provider, plan?.capitalized].compactMap { $0 }.joined(separator: " ")).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
            }
            if let s = snapshot {
                let week = s.weekly.current(at: now), five = s.fiveHour.current(at: now)
                if week.resetsAt == nil && five.resetsAt == nil {
                    Text("Nothing used since \(DateFormatter.localizedString(from: s.fetchedAt, dateStyle: .medium, timeStyle: .none)). Your full allowance is available.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                } else {
                    PaceChart(window: week, now: now).frame(height: 70)
                    WindowLine(name: "This week", window: week, now: now, dayStyle: true)
                    WindowLine(name: "Next 5 hours", window: five, now: now, dayStyle: false)
                }
            } else if warning == nil {
                Text("Loading…").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            if let warning {
                Text(warning).font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            } else if snapshot != nil {
                Text(updated).font(.system(size: 10)).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .frame(width: 380, alignment: .leading)
    }
}

/// Usage against time across the window. The dashed diagonal is an even spend; the dot is now.
/// A dotted line projects the current rate to the reset. Only measured points are drawn.
struct PaceChart: View {
    let window: UsageWindow
    let now: Date

    var body: some View {
        let f = window.elapsedFraction(at: now) ?? 0
        let used = min(window.usedPercent, 100) / 100
        let proj = min((window.projectedPercent(at: now) ?? window.usedPercent) / 100, 1.15)
        let pace = window.pace(at: now)
        let ink: Color = pace == .over ? Color(PaceInk.over) : pace == .under ? Color(PaceInk.under) : .primary
        Canvas { ctx, size in
            let w = size.width, h = size.height - 14
            func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: w * x, y: h - h * min(y, 1)) }
            // Budget so far: the area under even pace up to now.
            var budget = Path(); budget.move(to: pt(0, 0)); budget.addLine(to: pt(f, f)); budget.addLine(to: pt(f, 0)); budget.closeSubpath()
            ctx.fill(budget, with: .color(.primary.opacity(0.06)))
            var base = Path(); base.move(to: pt(0, 0)); base.addLine(to: pt(1, 0))
            ctx.stroke(base, with: .color(.primary.opacity(0.18)), lineWidth: 1)
            var even = Path(); even.move(to: pt(0, 0)); even.addLine(to: pt(1, 1))
            ctx.stroke(even, with: .color(.primary.opacity(0.3)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            var projection = Path(); projection.move(to: pt(f, used)); projection.addLine(to: pt(1, proj))
            ctx.stroke(projection, with: .color(ink.opacity(0.7)), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.1, 4]))
            var nowLine = Path(); nowLine.move(to: pt(f, 0)); nowLine.addLine(to: CGPoint(x: w * f, y: 0))
            ctx.stroke(nowLine, with: .color(.primary.opacity(0.12)), lineWidth: 1)
            let p = pt(f, used)
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(Color(white: 0.5).opacity(0.001)))
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9)), with: .color(ink))
            let fmt = DateFormatter(); fmt.dateFormat = "EEE"
            if let r = window.resetsAt {
                let start = r.addingTimeInterval(-window.length)
                for d in 0...7 {
                    let t = start.addingTimeInterval(Double(d) * 86400)
                    let x = w * Double(d) / 7
                    let label = d == 7 ? "reset" : fmt.string(from: t)
                    ctx.draw(Text(label).font(.system(size: 9)).foregroundStyle(.tertiary),
                             at: CGPoint(x: min(max(x, 10), w - 14), y: size.height - 5))
                }
            }
            ctx.draw(Text("even pace").font(.system(size: 9)).foregroundStyle(.tertiary), at: CGPoint(x: w * 0.86, y: h * 0.06), anchor: .trailing)
        }
    }
}

struct WindowLine: View {
    let name: String
    let window: UsageWindow
    let now: Date
    let dayStyle: Bool

    var body: some View {
        let pace = window.pace(at: now)
        let delta = window.paceDelta(at: now)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(name).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 78, alignment: .leading)
            Text(percent(window.usedPercent)).font(.system(size: 15, weight: .semibold).monospacedDigit()).frame(width: 38, alignment: .trailing)
            Group {
                if let d = delta {
                    let n = Int(abs(d).rounded())
                    Text(n == 0 ? "on pace" : "\(n) pts \(d < 0 ? "under" : "over")")
                        .foregroundStyle(pace == .over ? Color(PaceInk.over) : pace == .under ? Color(PaceInk.under) : .primary)
                } else { Text("idle").foregroundStyle(.secondary) }
            }
            .font(.system(size: 12, weight: .medium).monospacedDigit()).frame(width: 84, alignment: .leading)
            Spacer(minLength: 4)
            if let r = window.resetsAt {
                let f = DateFormatter()
                let _ = (f.dateFormat = dayStyle ? "EEE h:mm a" : "h:mm a")
                VStack(alignment: .trailing, spacing: 0) {
                    Text("refills \(f.string(from: r))").font(.system(size: 11).monospacedDigit()).fixedSize()
                    Text("in \(shortDuration(r.timeIntervalSince(now)))").font(.system(size: 10).monospacedDigit()).foregroundStyle(.tertiary)
                }
            }
        }
    }
}
