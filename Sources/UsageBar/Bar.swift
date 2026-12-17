import AppKit
import SwiftUI
import UsageCore

// The menu-bar item. Variant A (numerals) ships; tracks and rings stay for --variants.

enum PaceInk {
    // Diverging pair, validated with the dataviz validator (light and dark surfaces, CVD).
    static let under = NSColor(srgbRed: 0x2f / 255, green: 0x7c / 255, blue: 0xf6 / 255, alpha: 1)
    static let over = NSColor(srgbRed: 0xe5 / 255, green: 0x48 / 255, blue: 0x4d / 255, alpha: 1)
}

struct BarAccount { var label: String; var five: UsageWindow; var week: UsageWindow; var stale = false; var noData = false }

enum BarVariant: String, CaseIterable { case numerals, tracks, rings }

/// Both windows reset since the last reading: nothing in use.
func isIdle(_ a: BarAccount) -> Bool { a.five.resetsAt.map { $0 <= Date() } ?? true && (a.week.resetsAt.map { $0 <= Date() } ?? true) }

func renderBar(_ v: BarVariant, _ accts: [BarAccount], now: Date, ink: NSColor) -> NSImage {
    let labelFont = NSFont.systemFont(ofSize: 10, weight: .bold)
    let digits = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
    let gap: CGFloat = 10, labelGap: CGFloat = 4
    func lw(_ s: String) -> CGFloat { (s as NSString).size(withAttributes: [.font: labelFont]).width }
    func body(_ a: BarAccount) -> CGFloat {
        switch v {
        case .numerals:
            if a.noData || isIdle(a) { return ((a.noData ? "…" : "–") as NSString).size(withAttributes: [.font: digits]).width + 6 }
            return [a.five, a.week].map { ((($0.current(at: now).paceDelta(at: now) ?? 0) > 5 ? "▲" : "") + percent($0.current(at: now).usedPercent) as NSString).size(withAttributes: [.font: digits]).width + 6 }.max()!
        case .tracks: return 22
        case .rings: return 17
        }
    }
    let width = accts.reduce(0) { $0 + lw($1.label) + labelGap + body($1) } + gap * CGFloat(accts.count - 1)
    return NSImage(size: NSSize(width: ceil(width), height: 20), flipped: false) { _ in
        var x: CGFloat = 0
        for a in accts {
            let alpha: CGFloat = 1
            let labelAlpha: CGFloat = a.stale ? 0.3 : 0.62
            (a.label as NSString).draw(at: NSPoint(x: x, y: 4.5),
                withAttributes: [.font: labelFont, .foregroundColor: ink.withAlphaComponent(labelAlpha)])
            x += lw(a.label) + labelGap
            let bw = body(a)
            let wins = [a.five.current(at: now), a.week.current(at: now)]
            switch v {
            case .numerals where a.noData || isIdle(a):
                let s = (a.noData ? "…" : "–") as NSString
                s.draw(at: NSPoint(x: x + 3, y: 4.5), withAttributes: [.font: digits, .foregroundColor: ink.withAlphaComponent(0.55 * alpha)])
            case .numerals:
                for (r, w) in wins.enumerated() {
                    let y: CGFloat = r == 0 ? 10 : 0
                    let over = w.pace(at: now) == .over
                    let warm = !over && (w.paceDelta(at: now) ?? 0) > 5
                    let idle = w.resetsAt == nil
                    let s = ((over || warm ? "▲" : "") + percent(w.usedPercent)) as NSString
                    let tw = s.size(withAttributes: [.font: digits]).width
                    if over {
                        PaceInk.over.setFill()
                        NSBezierPath(roundedRect: NSRect(x: x + bw - tw - 6, y: y + 1, width: tw + 6, height: 9), xRadius: 4.5, yRadius: 4.5).fill()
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

