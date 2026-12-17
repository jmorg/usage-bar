import SwiftUI
import UsageCore

// The dropdown: per account, a header that matches the menu-bar label, then one row per window:
//   Week  [bar with even-pace tick]  6%   Sat 10 PM
//   5h    [bar ...................]  3%   in 3h 46m
// Quiet when fine. Slightly ahead (5-10 pts) turns the percent orange; ahead (>10) turns it
// red with ▲ and adds when the current rate runs out.

let panelWidth: CGFloat = 330

struct WindowRowModel {
    var name: String
    var window: UsageWindow   // resolved with current(at:)
    var reset: String
    var runOut: String?
}

enum Heat { case calm, warm, hot
    init(_ w: UsageWindow, now: Date) {
        guard let d = w.paceDelta(at: now) else { self = .calm; return }
        self = d > 10 ? .hot : d > 5 ? .warm : .calm
    }
    var color: Color? {
        switch self { case .calm: nil; case .warm: .orange; case .hot: Color(PaceInk.over) }
    }
}

struct AccountGroup: View {
    let badge: String
    let title: String
    let caption: String
    let help: String?
    let rows: [WindowRowModel]
    let idleLine: String?
    let warning: String?
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(badge).font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                    .frame(width: 24, alignment: .leading)
                Text(title).font(.system(size: 13, weight: .semibold)).fixedSize()
                if let idleLine { Text(idleLine).font(.system(size: 12)).foregroundStyle(.secondary) }
                Spacer(minLength: 8)
                Text(caption).font(.system(size: 11)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
            }
            .help(help ?? "")
            if idleLine == nil {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, r in WindowRow(model: r, now: now) }
            }
            if let warning {
                Text(warning).font(.system(size: 11)).foregroundStyle(.secondary).padding(.leading, 31)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .frame(width: panelWidth, alignment: .leading)
    }
}

struct WindowRow: View {
    let model: WindowRowModel
    let now: Date

    var body: some View {
        let w = model.window
        let heat = Heat(w, now: now)
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(model.name).font(.system(size: 11)).foregroundStyle(.secondary)
                    .frame(width: 31, alignment: .leading)
                UsageBar(used: w.usedPercent, expected: w.expectedPercent(at: now), heat: heat).frame(height: 6)
                Text((heat == .hot ? "▲ " : "") + percent(w.usedPercent))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(heat.color ?? .primary)
                    .frame(width: 52, alignment: .trailing)
                Text(model.reset).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                    .frame(width: 70, alignment: .trailing)
            }
            if heat == .hot, let out = model.runOut {
                Text("Runs out ~\(out) at this rate").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color(PaceInk.over)).padding(.leading, 39)
            } else if heat == .warm {
                Text("Slightly ahead of pace").font(.system(size: 11)).foregroundStyle(.orange).padding(.leading, 39)
            }
        }
    }
}

/// Fill is usage; the tick is where an even spend would be by now.
struct UsageBar: View {
    let used: Double
    let expected: Double?
    let heat: Heat

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let fill = w * min(used, 100) / 100
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: h / 2).fill(Color.primary.opacity(0.09))
                if used > 0 {
                    RoundedRectangle(cornerRadius: fill < h ? 0 : h / 2)
                        .fill(heat.color ?? Color.primary.opacity(0.5))
                        .frame(width: max(2, fill))
                }
                if let e = expected {
                    RoundedRectangle(cornerRadius: 1).fill(Color.primary.opacity(0.6))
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
