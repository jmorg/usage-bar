import SwiftUI
import UsageCore

// The dropdown, organised around pace. Per account, weekly first; per window:
//   name  %  verdict            (the answer: am I on pace?)
//   [bar with an even-pace hairline]
//   resets <time> · in <countdown>   (the other answer: when does it refill?)

let panelWidth: CGFloat = 360

struct WindowRowModel {
    var name: String          // "Weekly", "5-hour"
    var window: UsageWindow   // resolved with current(at:)
    var reset: String         // "resets Sat 10 PM · in 2d 12h"
    var runOut: String?       // "Thu 3 PM", when the current rate runs out before the reset
}

struct AccountGroup: View {
    let title: String
    let caption: String
    let rows: [WindowRowModel]
    let idleLine: String?     // replaces the rows for an account with nothing in use
    let warning: String?
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.system(size: 13, weight: .semibold)).fixedSize()
                if let idleLine {
                    Text(idleLine).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(caption).font(.system(size: 11)).foregroundStyle(.tertiary)
                    .lineLimit(1).truncationMode(.middle)
            }
            if idleLine == nil {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, r in WindowBlock(model: r, now: now) }
            }
            if let warning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 11)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .frame(width: panelWidth, alignment: .leading)
    }
}

struct WindowBlock: View {
    let model: WindowRowModel
    let now: Date

    var body: some View {
        let w = model.window
        let pace = w.pace(at: now)
        let over = pace == .over
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(model.name).font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(width: 58, alignment: .leading)
                Text(percent(w.usedPercent)).font(.system(size: 17, weight: .semibold).monospacedDigit())
                    .frame(width: 52, alignment: .leading)
                verdict(w, pace).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(over ? Color(PaceInk.over) : .primary)
                Spacer(minLength: 0)
            }
            UsageBar(used: w.usedPercent, expected: w.expectedPercent(at: now), over: over)
                .frame(height: 6)
            Text(model.reset).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder func verdict(_ w: UsageWindow, _ pace: Pace) -> some View {
        if let d = w.paceDelta(at: now) {
            let n = Int(abs(d).rounded())
            switch pace {
            case .over:
                Label(model.runOut.map { "\(n) pts ahead · runs out ~\($0)" } ?? "\(n) pts ahead of pace",
                      systemImage: "exclamationmark.triangle.fill")
            case .under:
                Label("\(n) pts under pace", systemImage: "checkmark.circle")
            default:
                Label("On pace", systemImage: "checkmark.circle")
            }
        } else {
            Text("Unused").foregroundStyle(.secondary)
        }
    }
}

/// Fill is usage; the hairline is where an even spend would be by now.
struct UsageBar: View {
    let used: Double
    let expected: Double?
    let over: Bool

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let fill = w * min(used, 100) / 100
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: h / 2).fill(Color.primary.opacity(0.09))
                if used > 0 {
                    // Under a capsule's width, a flat sliver: a rounded nub would overstate it.
                    RoundedRectangle(cornerRadius: fill < h ? 0 : h / 2)
                        .fill(over ? Color(PaceInk.over) : Color.primary.opacity(0.6))
                        .frame(width: max(2, fill))
                }
                if let e = expected {
                    Rectangle().fill(Color.secondary)
                        .frame(width: 1, height: h + 6)
                        .offset(x: min(w - 1, max(0, w * e / 100)))
                }
            }
        }
    }
}

struct PanelFooter: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 10)).foregroundStyle(.tertiary)
            .padding(.horizontal, 18).padding(.vertical, 6)
            .frame(width: panelWidth, alignment: .leading)
    }
}
