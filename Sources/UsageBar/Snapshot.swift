import AppKit
import SwiftUI

/// `UsageBar --snapshot <dir>`: fetch once, render the menu-bar item and the dropdown to PNGs
/// in light and dark, and exit. Lets a change be checked without the screen or a click.
extension AppDelegate {
    func writeSnapshots(to dir: URL) async {
        await refresh()
        let now = Date()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, appearance, scheme) in [("dark", NSAppearance.Name.darkAqua, ColorScheme.dark),
                                           ("light", .aqua, .light)] {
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
