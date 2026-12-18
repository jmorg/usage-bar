import AppKit
import UsageCore

// The menu-bar item. Per account: a label, then the 5-hour % over the weekly %, colored like
// TokenEater: green while on or under pace, yellow with ▲ when slightly ahead (5-10 points), and
// a red pill with ▲ when more than 10 points ahead. Red stays a pill because red text measured
// about 1:1 on the owner's tinted bar; the green and yellow were picked by measurement there
// (3.2:1 and 3.0:1, against 3.9:1 for white).

enum PaceInk {
    // Red from a diverging pair validated with the dataviz palette validator (light, dark, CVD).
    static let over = NSColor(srgbRed: 0xe5 / 255, green: 0x48 / 255, blue: 0x4d / 255, alpha: 1)
}

enum BarInk {
    /// Menu-bar text over a dark or tinted bar is light; over a light bar, dark. Each state has both.
    static let fine = dynamic(dark: 0x9CFF8A, light: 0x1A7F37)
    static let ahead = dynamic(dark: 0xFFE066, light: 0x9A6700)

    static func dynamic(dark: Int, light: Int) -> NSColor {
        func c(_ h: Int) -> NSColor {
            NSColor(srgbRed: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255,
                    blue: CGFloat(h & 255) / 255, alpha: 1)
        }
        return NSColor(name: nil) { ap in
            ap.bestMatch(from: [.darkAqua, .aqua, .vibrantDark, .vibrantLight]) == .darkAqua
                || ap.bestMatch(from: [.darkAqua, .aqua, .vibrantDark, .vibrantLight]) == .vibrantDark ? c(dark) : c(light)
        }
    }
}

struct BarAccount {
    var label: String
    var five: UsageWindow
    var week: UsageWindow
    var stale = false    // last refresh failed: the label fades, the numbers keep full contrast
    var noData = false   // nothing read yet: shows "…"
    var hasFive = true   // false on a plan with no 5-hour window: that row shows "–"
}

/// Both windows have no running reading: nothing in use.
func isIdle(_ a: BarAccount, now: Date) -> Bool {
    a.five.current(at: now).resetsAt == nil && a.week.current(at: now).resetsAt == nil
}

private func cell(_ w: UsageWindow, now: Date) -> (text: String, over: Bool, ahead: Bool) {
    let over = w.pace(at: now) == .over
    let ahead = (w.paceDelta(at: now) ?? 0) > 5
    return ((ahead ? "▲" : "") + percent(w.usedPercent), over, ahead && !over)
}

func renderBar(_ accts: [BarAccount], now: Date, ink: NSColor) -> NSImage {
    let labelFont = NSFont.systemFont(ofSize: 10, weight: .bold)
    let digits = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
    let gap: CGFloat = 10, labelGap: CGFloat = 4
    func width(_ s: String, _ f: NSFont) -> CGFloat { (s as NSString).size(withAttributes: [.font: f]).width }
    func placeholder(_ a: BarAccount) -> String? { a.noData ? "…" : isIdle(a, now: now) ? "–" : nil }
    func body(_ a: BarAccount) -> CGFloat {
        if let p = placeholder(a) { return width(p, digits) + 6 }
        return [a.five, a.week].map { width(cell($0.current(at: now), now: now).text, digits) + 6 }.max()!
    }
    let total = accts.reduce(0) { $0 + width($1.label, labelFont) + labelGap + body($1) } + gap * CGFloat(accts.count - 1)

    return NSImage(size: NSSize(width: ceil(total), height: 20), flipped: false) { _ in
        var x: CGFloat = 0
        for a in accts {
            (a.label as NSString).draw(at: NSPoint(x: x, y: 4.5), withAttributes: [
                .font: labelFont, .foregroundColor: ink.withAlphaComponent(a.stale ? 0.3 : 0.62)])
            x += width(a.label, labelFont) + labelGap
            let bw = body(a)
            if let p = placeholder(a) {
                (p as NSString).draw(at: NSPoint(x: x + 3, y: 4.5),
                    withAttributes: [.font: digits, .foregroundColor: ink.withAlphaComponent(0.55)])
            } else {
                for (row, raw) in [a.five, a.week].enumerated() {
                    let w = raw.current(at: now)
                    let y: CGFloat = row == 0 ? 10 : 0
                    if row == 0 && !a.hasFive {
                        let tw = width("–", digits)
                        ("–" as NSString).draw(at: NSPoint(x: x + bw - tw - 3, y: y - 0.5),
                            withAttributes: [.font: digits, .foregroundColor: ink.withAlphaComponent(0.55)])
                        continue
                    }
                    let c = cell(w, now: now)
                    let tw = width(c.text, digits)
                    if c.over {
                        PaceInk.over.setFill()
                        NSBezierPath(roundedRect: NSRect(x: x + bw - tw - 6, y: y + 1, width: tw + 6, height: 9),
                                     xRadius: 4.5, yRadius: 4.5).fill()
                    }
                    let color: NSColor = c.over ? .white
                        : w.resetsAt == nil ? ink.withAlphaComponent(0.55)   // no running window
                        : c.ahead ? BarInk.ahead : BarInk.fine
                    (c.text as NSString).draw(at: NSPoint(x: x + bw - tw - 3, y: y - 0.5),
                                              withAttributes: [.font: digits, .foregroundColor: color])
                }
            }
            x += bw + gap
        }
        return true
    }
}

extension AppDelegate {
    func barAccounts() -> [BarAccount] {
        accounts.map { a in
            let st = states[a.id]
            let blank = UsageWindow(usedPercent: 0, resetsAt: nil, length: UsageWindow.fiveHours)
            return BarAccount(label: a.short, five: st?.snapshot?.fiveHour ?? blank, week: st?.snapshot?.weekly ?? blank,
                              stale: st?.error != nil, noData: st?.snapshot == nil,
                              hasFive: st?.snapshot?.hasFiveHour ?? true)
        }
    }
}
