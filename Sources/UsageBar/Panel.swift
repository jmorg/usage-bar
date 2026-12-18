import SwiftUI
import UsageCore

// The dropdown: per account, a header that matches the menu-bar label, then one row per window:
//   Week  [bar with even-pace tick]  6%   Sat 10 PM
//   5h    [bar ...................]  3%   in 3h 46m
// Quiet when fine. Slightly ahead (5-10 pts) turns the percent orange; ahead (>10) turns it
// red with ▲ and adds when the current rate runs out.

let panelWidth: CGFloat = 352

struct WindowRowModel {
    var name: String
    var window: UsageWindow   // resolved with current(at:)
    var reset: String         // "Sat 10 PM", "1:30 PM"
    var countdown: String     // "in 2d 12h"
    var runOut: String?       // "10:43 AM"
    var runOutLead: String?   // "3h" before the reset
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
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(model.name).font(.system(size: 11)).foregroundStyle(.secondary)
                    .frame(width: 31, alignment: .leading)
                UsageBar(used: w.usedPercent, expected: w.expectedPercent(at: now), heat: heat).frame(height: 6)
                Text(percent(w.usedPercent))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(heat == .hot ? Color(PaceInk.over) : .primary)
                    .frame(width: 40, alignment: .trailing)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(model.reset).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                        .lineLimit(1).fixedSize()
                    Text(model.countdown).font(.system(size: 10).monospacedDigit()).foregroundStyle(.tertiary)
                }
                .frame(width: 86, alignment: .trailing)
            }
            if heat != .calm {
                HStack(spacing: 4) {
                    Image(systemName: heat == .hot ? "exclamationmark.triangle.fill" : "arrowtriangle.up.fill")
                        .font(.system(size: 9)).foregroundStyle(heat.color!)
                    Text(caption(heat)).font(.system(size: 11, weight: heat == .hot ? .semibold : .regular))
                        .foregroundStyle(heat == .hot ? .primary : .secondary)
                }
                .padding(.leading, 39)
            }
        }
    }

    func caption(_ heat: Heat) -> String {
        if heat == .hot, let out = model.runOut { return "Runs out in \(out) · \(model.runOutLead ?? "") before reset" }
        if heat == .hot { return "Ahead of pace" }
        return "Slightly ahead of pace"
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
                    Capsule().fill(heat.color ?? Color(nsColor: .systemGreen))
                        .frame(width: max(6, fill))
                }
                if let e = expected {
                    // Taller and thinner than any fill, so it never reads as usage.
                    Capsule().fill(Color.primary.opacity(0.7))
                        .frame(width: 1.5, height: h + 8)
                        .offset(x: min(w - 1.5, max(0, w * e / 100 - 0.75)))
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
