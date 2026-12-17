import SwiftUI
import UsageCore

/// Colors for the bar and the dropdown. "On pace" is the ordinary text color: color only
/// flags a window you are under-using (green) or burning too fast (red).
extension Pace {
    var color: Color {
        switch self {
        case .under: .green
        case .onTrack: .primary
        case .over: .red
        case .unknown: .secondary
        }
    }
    var nsColor: NSColor {
        switch self {
        case .under: .systemGreen
        case .onTrack: .labelColor
        case .over: .systemRed
        case .unknown: .labelColor.withAlphaComponent(0.6)
        }
    }
}

let dropdownWidth: CGFloat = 400

struct AccountHeader: View {
    let title: String
    let plan: String?
    let updated: String
    let warning: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                if let plan {
                    Text(plan.uppercased())
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(Color.accentColor.opacity(0.25)))
                        .fixedSize()
                }
                Spacer(minLength: 8)
                Text(updated).font(.system(size: 10)).foregroundStyle(.tertiary).fixedSize()
            }
            if let warning {
                Text("⚠︎ \(warning)").font(.system(size: 10)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 2)
        .frame(width: dropdownWidth, alignment: .leading)
    }
}

struct WindowRow: View {
    let title: String
    let window: UsageWindow      // already resolved with current(at:)
    let resetLine: String
    let now: Date

    var body: some View {
        let pace = window.pace(at: now)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                Text(percent(window.usedPercent))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                Text(window.paceDelta(at: now).map(signedPoints) ?? (window.usedPercent == 0 ? "idle" : "pace unknown"))
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(pace.color)
                    .frame(minWidth: 58, alignment: .trailing)
            }
            PaceBar(used: window.usedPercent, expected: window.expectedPercent(at: now), color: pace.color)
                .frame(height: 6)
            Text(resetLine).font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14).padding(.vertical, 4)
        .frame(width: dropdownWidth, alignment: .leading)
    }
}

/// Fill is usage; the tick is where an even spend would be by now.
struct PaceBar: View {
    let used: Double
    let expected: Double?
    let color: Color

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule().fill(color == .primary ? Color.accentColor : color)
                    .frame(width: used <= 0 ? 0 : max(g.size.height, w * min(used, 100) / 100))
                if let e = expected {
                    Rectangle().fill(Color.primary.opacity(0.75))
                        .frame(width: 2, height: g.size.height + 4)
                        .offset(x: min(w - 2, max(0, w * e / 100 - 1)))
                }
            }
        }
    }
}
