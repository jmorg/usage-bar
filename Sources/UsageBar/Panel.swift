import SwiftUI
import UsageCore

// The dropdown: an instrument panel. One group per account, one row per window:
// name · usage bar with an even-pace tick · % · pace in words · reset time.

let panelWidth: CGFloat = 420

struct WindowRowModel {
    var name: String          // "5-hour", "Weekly"
    var window: UsageWindow   // resolved with current(at:)
    var reset: String         // "1:30 PM · 3h 58m"
    var idleNote: String?     // replaces the pace text when the window has no reading
}

struct AccountGroup: View {
    let title: String
    let caption: String
    let rows: [WindowRowModel]
    let warning: String?
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.system(size: 13, weight: .semibold)).fixedSize()
                Text(caption).font(.system(size: 11)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in WindowRow(model: r, now: now) }
            if let warning {
                Text(warning).font(.system(size: 11)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(width: panelWidth, alignment: .leading)
    }
}

struct WindowRow: View {
    let model: WindowRowModel
    let now: Date

    var body: some View {
        let w = model.window
        let pace = w.pace(at: now)
        HStack(spacing: 10) {
            Text(model.name).font(.system(size: 12)).foregroundStyle(.secondary)
                .frame(width: 46, alignment: .leading)
            UsageBar(used: w.usedPercent, expected: w.expectedPercent(at: now), over: pace == .over)
                .frame(height: 6)
            Text(percent(w.usedPercent)).font(.system(size: 12, weight: .semibold).monospacedDigit())
                .frame(width: 36, alignment: .trailing)
            paceText(w, pace).font(.system(size: 11).monospacedDigit())
                .frame(width: 72, alignment: .leading)
            Text(model.reset).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 112, alignment: .trailing)
        }
    }

    @ViewBuilder func paceText(_ w: UsageWindow, _ pace: Pace) -> some View {
        if let note = model.idleNote {
            Text(note).foregroundStyle(.tertiary)
        } else if let d = w.paceDelta(at: now) {
            let n = Int(abs(d).rounded())
            switch pace {
            case .over: Text("▲ \(n)% over").foregroundStyle(Color(PaceInk.over)).fontWeight(.semibold)
            case .under: Text("\(n)% under").foregroundStyle(.secondary)
            default: Text("on pace").foregroundStyle(.primary)
            }
        } else {
            Text("—").foregroundStyle(.tertiary)
        }
    }
}

/// Fill is usage; the tick is where an even spend would be by now.
struct UsageBar: View {
    let used: Double
    let expected: Double?
    let over: Bool

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                if used > 0 {
                    Capsule().fill(over ? Color(PaceInk.over) : Color.primary.opacity(0.55))
                        .frame(width: max(h, w * min(used, 100) / 100))
                }
                if let e = expected {
                    RoundedRectangle(cornerRadius: 1).fill(Color.primary.opacity(0.85))
                        .frame(width: 2, height: h + 6)
                        .offset(x: min(w - 2, max(0, w * e / 100 - 1)))
                }
            }
        }
    }
}

struct PanelFooter: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 10)).foregroundStyle(.tertiary)
            .padding(.horizontal, 16).padding(.vertical, 6)
            .frame(width: panelWidth, alignment: .leading)
    }
}
