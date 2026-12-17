import AppKit
import SwiftUI
import UsageCore

// `UsageBar --variants <dir>`: renders design candidates side by side. Exploration only.

enum PaceInk {
    // Diverging pair, validated with the dataviz validator (light and dark surfaces, CVD).
    static let under = NSColor(srgbRed: 0x2f / 255, green: 0x7c / 255, blue: 0xf6 / 255, alpha: 1)
    static let over = NSColor(srgbRed: 0xe5 / 255, green: 0x48 / 255, blue: 0x4d / 255, alpha: 1)
}

struct BarAccount { var label: String; var five: UsageWindow; var week: UsageWindow; var stale = false }

enum BarVariant: String, CaseIterable { case numerals, tracks, rings }

func renderBar(_ v: BarVariant, _ accts: [BarAccount], now: Date, ink: NSColor) -> NSImage {
    let labelFont = NSFont.systemFont(ofSize: 10, weight: .bold)
    let digits = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
    let gap: CGFloat = 10, labelGap: CGFloat = 4
    func lw(_ s: String) -> CGFloat { (s as NSString).size(withAttributes: [.font: labelFont]).width }
    func body(_ a: BarAccount) -> CGFloat {
        switch v {
        case .numerals:
            return [a.five, a.week].map { (percent($0.current(at: now).usedPercent) as NSString).size(withAttributes: [.font: digits]).width + 6 }.max()!
        case .tracks: return 22
        case .rings: return 17
        }
    }
    let width = accts.reduce(0) { $0 + lw($1.label) + labelGap + body($1) } + gap * CGFloat(accts.count - 1)
    return NSImage(size: NSSize(width: ceil(width), height: 20), flipped: false) { _ in
        var x: CGFloat = 0
        for a in accts {
            let alpha: CGFloat = a.stale ? 0.45 : 1
            (a.label as NSString).draw(at: NSPoint(x: x, y: 4.5),
                withAttributes: [.font: labelFont, .foregroundColor: ink.withAlphaComponent(0.62 * alpha)])
            x += lw(a.label) + labelGap
            let bw = body(a)
            let wins = [a.five.current(at: now), a.week.current(at: now)]
            switch v {
            case .numerals:
                for (r, w) in wins.enumerated() {
                    let y: CGFloat = r == 0 ? 10 : 0
                    let over = w.pace(at: now) == .over
                    let idle = w.resetsAt == nil
                    let s = percent(w.usedPercent) as NSString
                    let tw = s.size(withAttributes: [.font: digits]).width
                    if over {
                        PaceInk.over.setFill()
                        NSBezierPath(roundedRect: NSRect(x: x + bw - tw - 6, y: y + 0.5, width: tw + 6, height: 10), xRadius: 5, yRadius: 5).fill()
                    }
                    s.draw(at: NSPoint(x: x + bw - tw - 3, y: y - 0.5), withAttributes: [
                        .font: digits, .foregroundColor: over ? .white : ink.withAlphaComponent((idle ? 0.55 : 1) * alpha)])
                }
            case .tracks:
                for (r, w) in wins.enumerated() {
                    let y: CGFloat = r == 0 ? 12 : 4.5
                    let over = w.pace(at: now) == .over
                    ink.withAlphaComponent(0.28 * alpha).setFill()
                    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: bw, height: 3.5), xRadius: 1.75, yRadius: 1.75).fill()
                    if w.usedPercent > 0 {
                        (over ? PaceInk.over : ink.withAlphaComponent(alpha)).setFill()
                        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: max(3.5, bw * min(w.usedPercent, 100) / 100), height: 3.5), xRadius: 1.75, yRadius: 1.75).fill()
                    }
                    if let e = w.expectedPercent(at: now) {
                        ink.withAlphaComponent(alpha).setFill()
                        NSRect(x: x + min(bw - 1, bw * e / 100), y: y - 1.5, width: 1, height: 6.5).fill()
                    }
                }
            case .rings:
                let c = NSPoint(x: x + bw / 2, y: 10)
                for (r, w) in wins.reversed().enumerated() {   // outer = weekly, inner = 5-hour
                    let radius: CGFloat = r == 0 ? 7.2 : 3.6
                    let over = w.pace(at: now) == .over
                    let track = NSBezierPath(); track.appendArc(withCenter: c, radius: radius, startAngle: 0, endAngle: 360)
                    track.lineWidth = 2.2; ink.withAlphaComponent(0.28 * alpha).setStroke(); track.stroke()
                    if w.usedPercent > 0 {
                        let arc = NSBezierPath()
                        arc.appendArc(withCenter: c, radius: radius, startAngle: 90, endAngle: 90 - 360 * min(w.usedPercent, 100) / 100, clockwise: true)
                        arc.lineWidth = 2.2; arc.lineCapStyle = .round
                        (over ? PaceInk.over : ink.withAlphaComponent(alpha)).setStroke(); arc.stroke()
                    }
                    if r == 0, let e = w.expectedPercent(at: now) {
                        let ang = (90 - 360 * e / 100) * .pi / 180
                        let t = NSBezierPath()
                        t.move(to: NSPoint(x: c.x + cos(ang) * (radius - 2.6), y: c.y + sin(ang) * (radius - 2.6)))
                        t.line(to: NSPoint(x: c.x + cos(ang) * (radius + 2.6), y: c.y + sin(ang) * (radius + 2.6)))
                        t.lineWidth = 1; ink.withAlphaComponent(alpha).setStroke(); t.stroke()
                    }
                }
            }
            x += bw + gap
        }
        return true
    }
}

extension AppDelegate {
    func liveBarAccounts() -> [BarAccount] {
        accounts.map { a in
            let s = states[a.id]?.snapshot
            let blank = UsageWindow(usedPercent: 0, resetsAt: nil, length: UsageWindow.fiveHours)
            return BarAccount(label: a.short, five: s?.fiveHour ?? blank, week: s?.weekly ?? blank)
        }
    }

    func writeVariants(to dir: URL) async {
        await refresh()
        let now = Date()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let live = liveBarAccounts()
        // Demo state, not real data: C1 burning its 5-hour window fast, weekly slightly ahead.
        var demo = live
        demo[0].five = UsageWindow(usedPercent: 64, resetsAt: now.addingTimeInterval(3.4 * 3600), length: UsageWindow.fiveHours)
        demo[0].week = UsageWindow(usedPercent: 71, resetsAt: now.addingTimeInterval(2.6 * 86400), length: UsageWindow.week)

        let menuBlue = NSColor(srgbRed: 76 / 255, green: 134 / 255, blue: 178 / 255, alpha: 1)
        let backgrounds: [(String, NSColor, NSColor)] = [
            ("your bar", menuBlue, .white), ("dark bar", NSColor(white: 0.13, alpha: 1), .white),
            ("light bar", NSColor(white: 0.92, alpha: 1), NSColor(white: 0.1, alpha: 1))]
        let titleFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let noteFont = NSFont.systemFont(ofSize: 10)
        let colW: CGFloat = 200, rowH: CGFloat = 44, left: CGFloat = 96, top: CGFloat = 40
        let size = NSSize(width: left + colW * 2 * CGFloat(backgrounds.count) + 20,
                          height: top + rowH * CGFloat(BarVariant.allCases.count) + 16)
        let scale: CGFloat = 2
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill(); NSRect(origin: .zero, size: size).fill()
        for (bi, bg) in backgrounds.enumerated() {
            for (di, label) in ["live", "demo: C1 ahead"].enumerated() {
                let x = left + CGFloat(bi * 2 + di) * colW
                ("\(bg.0) · \(label)" as NSString).draw(at: NSPoint(x: x + 8, y: size.height - 24),
                    withAttributes: [.font: noteFont, .foregroundColor: NSColor.darkGray])
            }
        }
        for (vi, v) in BarVariant.allCases.enumerated() {
            let y = size.height - top - rowH * CGFloat(vi + 1)
            ("\(["A", "B", "C"][vi])  \(v.rawValue)" as NSString).draw(at: NSPoint(x: 10, y: y + 14),
                withAttributes: [.font: titleFont, .foregroundColor: NSColor.black])
            for (bi, bg) in backgrounds.enumerated() {
                for (di, set) in [live, demo].enumerated() {
                    let x = left + CGFloat(bi * 2 + di) * colW
                    bg.1.setFill(); NSRect(x: x + 4, y: y + 6, width: colW - 8, height: 30).fill()
                    let img = renderBar(v, set, now: now, ink: bg.2)
                    img.draw(at: NSPoint(x: x + 14, y: y + 11), from: .zero, operation: .sourceOver, fraction: 1)
                }
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("bar-variants.png"))

        for (name, scheme) in [("dark", ColorScheme.dark), ("light", .light)] {
            let accountsView = VStack(spacing: 0) {
                ForEach(Array(accounts.enumerated()), id: \.offset) { i, a in
                    if i > 0 { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1).padding(.horizontal, 18) }
                    let st = self.states[a.id]
                    AccountPanel(title: st?.identity?.replacingOccurrences(of: "Claude · ", with: "") ?? (a.name.hasPrefix("OpenAI") ? "Codex" : a.name),
                                 provider: a.name.hasPrefix("OpenAI") ? "OpenAI" : "Claude",
                                 plan: st?.snapshot?.plan, snapshot: st?.snapshot, now: now)
                }
            }
            .frame(width: 380)
            .background(scheme == .dark ? Color(white: 0.16) : Color(white: 0.975))
            .environment(\.colorScheme, scheme)
            let r = ImageRenderer(content: accountsView); r.scale = 2
            if let tiff = r.nsImage?.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: dir.appendingPathComponent("panel-\(name).png"))
            }
        }
    }
}

// MARK: Dropdown concept: one pace chart per account, the window drawn as time.

struct AccountPanel: View {
    let title: String
    let provider: String
    let plan: String?
    let snapshot: UsageSnapshot?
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
            } else {
                Text("Loading…").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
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
