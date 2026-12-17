import AppKit
import SwiftUI
import UsageCore

// `UsageBar --variants <dir>`: renders the bar treatments side by side and the panel, light and dark.

extension AppDelegate {
    func liveBarAccounts() -> [BarAccount] {
        accounts.map { a in
            let s = states[a.id]?.snapshot
            let blank = UsageWindow(usedPercent: 0, resetsAt: nil, length: UsageWindow.fiveHours)
            return BarAccount(label: a.short, five: s?.fiveHour ?? blank, week: s?.weekly ?? blank, noData: s == nil)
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
                    self.panel(for: a, now: now)
                }
            }
            .frame(width: panelWidth)
            .background(scheme == .dark ? Color(white: 0.16) : Color(white: 0.975))
            .environment(\.colorScheme, scheme)
            let r = ImageRenderer(content: accountsView); r.scale = 2
            if let tiff = r.nsImage?.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: dir.appendingPathComponent("panel-\(name).png"))
            }
        }
    }
}

