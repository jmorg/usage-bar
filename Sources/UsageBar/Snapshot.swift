import AppKit
import SwiftUI
import UsageCore

/// `UsageBar --snapshot <dir>`: fetch once, render the menu-bar item and the dropdown to PNGs
/// in light and dark, and exit. Lets a change be checked without the screen or a click.
extension AppDelegate {
    /// With `cached`, renders the readings the running app last saved instead of fetching:
    /// the usage endpoint rate-limits bursts, and a render loop should not cause one.
    func writeSnapshots(to dir: URL, cached: Bool = false) async {
        if cached { loadCache(); for k in states.keys { states[k]?.error = nil } } else { await refresh() }
        let now = Date()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        await render(to: dir, suffix: "", now: now)
        // Demo state, not real data: account 1 ahead of pace on both windows.
        let real = states
        if let id = accounts.first?.id {
            var s = states[id] ?? AccountState()
            let blank = UsageWindow(usedPercent: 0, resetsAt: nil, length: UsageWindow.week)
            var snap = s.snapshot ?? UsageSnapshot(fiveHour: blank, weekly: blank, fetchedAt: now, source: "demo", plan: "max")
            s.error = nil
            snap.fiveHour = UsageWindow(usedPercent: 64, resetsAt: now.addingTimeInterval(3.4 * 3600), length: UsageWindow.fiveHours)
            snap.weekly = UsageWindow(usedPercent: 71, resetsAt: now.addingTimeInterval(2.6 * 86400), length: UsageWindow.week)
            s.snapshot = snap; states[id] = s
            await render(to: dir, suffix: "-demo-over", now: now)
        }
        states = real
    }

    func render(to dir: URL, suffix: String, now: Date) async {
        for (name0, appearance, scheme) in [("dark", NSAppearance.Name.darkAqua, ColorScheme.dark),
                                            ("light", .aqua, .light)] {
            let name = name0 + suffix
            NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
                let bar = barImage(now: now)
                let scale: CGFloat = 3
                let size = NSSize(width: bar.size.width + 16, height: 24)
                let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale),
                    pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                rep.size = size
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                (scheme == .dark ? NSColor(white: 0.15, alpha: 1) : NSColor(white: 0.93, alpha: 1)).setFill()
                NSRect(origin: .zero, size: size).fill()
                bar.draw(at: NSPoint(x: 8, y: 2), from: .zero, operation: .sourceOver, fraction: 1)
                NSGraphicsContext.restoreGraphicsState()
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: dir.appendingPathComponent("bar-\(name).png"))
            }
            let sections = dropdownSections(now: now)
            let panel = VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(sections.enumerated()), id: \.offset) { _, v in
                    if let v { v } else { Divider().padding(.horizontal, 14) }
                }
            }
            .padding(.vertical, 8)
            .background(scheme == .dark ? Color(white: 0.17) : Color(white: 0.96))
            .environment(\.colorScheme, scheme)
            let r = ImageRenderer(content: panel)
            r.scale = 2
            if let img = r.nsImage, let tiff = img.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: dir.appendingPathComponent("dropdown-\(name).png"))
            }
        }
    }
}
