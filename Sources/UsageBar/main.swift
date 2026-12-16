import AppKit
import ServiceManagement
import UsageCore

struct AccountState {
    var snapshot: UsageSnapshot?
    var error: String?
    var identity: String?
}

func paceColor(_ p: Pace) -> NSColor {
    switch p {
    case .under: .systemGreen
    case .onTrack: .systemBlue
    case .over: .systemRed
    case .unknown: .tertiaryLabelColor
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var states: [String: AccountState] = [:]
    var refreshing = false
    let refreshEvery: TimeInterval = 5 * 60

    func applicationDidFinishLaunching(_ note: Notification) {
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false  // info rows have no action; keep them at full contrast
        item.menu = menu
        redraw()
        Task { await refresh() }
        Timer.scheduledTimer(withTimeInterval: refreshEvery, repeats: true) { _ in
            Task { @MainActor in await self.refresh() }
        }
        // Pace and countdowns move with the clock even when usage does not.
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in self.redraw() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in await self.refresh() }
        }
    }

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        await withTaskGroup(of: (String, Result<FetchResult, Error>).self) { group in
            for a in accounts {
                let wantIdentity = states[a.id]?.identity == nil
                group.addTask {
                    do { return (a.id, .success(try await fetch(a, wantIdentity: wantIdentity))) }
                    catch { return (a.id, .failure(error)) }
                }
            }
            for await (id, result) in group {
                var s = states[id] ?? AccountState()
                switch result {
                case .success(let r):
                    s.snapshot = r.snapshot
                    s.error = nil
                    if let i = r.identity { s.identity = i }
                case .failure(let e):
                    s.error = e.localizedDescription  // keep the last good snapshot
                }
                states[id] = s
            }
        }
        redraw()
    }

    // MARK: Menu-bar image

    func redraw() {
        let now = Date()
        let digits = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium)
        let labelFont = NSFont.systemFont(ofSize: 10, weight: .bold)
        struct Column { var label: String; var rows: [(String, Pace)]; var dim: Bool }
        let columns: [Column] = accounts.map { a in
            let st = states[a.id]
            guard let snap = st?.snapshot else { return Column(label: a.short, rows: [("–", .unknown), ("–", .unknown)], dim: true) }
            let rows = [snap.fiveHour, snap.weekly].map { w -> (String, Pace) in
                let c = w.current(at: now)
                return (percent(c.usedPercent), c.pace(at: now))
            }
            return Column(label: a.short, rows: rows, dim: st?.error != nil)
        }
        let numWidth: CGFloat = 25, dot: CGFloat = 5, gap: CGFloat = 13, height: CGFloat = 20
        let labelWidths = columns.map { ($0.label as NSString).size(withAttributes: [.font: labelFont]).width }
        let total = zip(columns, labelWidths).reduce(CGFloat(0)) { $0 + $1.1 + 3 + numWidth + 2 + dot } + gap * CGFloat(columns.count - 1)

        let image = NSImage(size: NSSize(width: ceil(total), height: height), flipped: false) { _ in
            var x: CGFloat = 0
            for (col, lw) in zip(columns, labelWidths) {
                let text: NSColor = col.dim ? .tertiaryLabelColor : .labelColor
                (col.label as NSString).draw(at: NSPoint(x: x, y: 4.5),
                    withAttributes: [.font: labelFont, .foregroundColor: NSColor.labelColor.withAlphaComponent(0.7)])
                x += lw + 3
                for (i, row) in col.rows.enumerated() {
                    let y: CGFloat = i == 0 ? 10 : 0
                    let s = row.0 as NSString
                    let w = s.size(withAttributes: [.font: digits]).width
                    s.draw(at: NSPoint(x: x + numWidth - w, y: y), withAttributes: [.font: digits, .foregroundColor: text])
                    let r = NSRect(x: x + numWidth + 2, y: y + 3.5, width: dot, height: dot)
                    if row.1 == .unknown {
                        NSColor.labelColor.withAlphaComponent(0.5).setStroke()
                        let ring = NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5)); ring.lineWidth = 1; ring.stroke()
                    } else {
                        paceColor(row.1).setFill(); NSBezierPath(ovalIn: r).fill()
                    }
                }
                x += numWidth + 2 + dot + gap
            }
            return true
        }
        item.button?.image = image
        item.button?.toolTip = "Top: 5-hour window · Bottom: weekly\nDot: green under pace, blue on pace, red ahead of pace"
    }

    // MARK: Dropdown

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let now = Date()
        let timeFmt = DateFormatter(); timeFmt.dateFormat = "h:mm a"
        let dayFmt = DateFormatter(); dayFmt.dateFormat = "EEE h:mm a"

        func line(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular,
                  color: NSColor = .labelColor, dot: NSColor? = nil, indent: Int = 0) {
            let mi = NSMenuItem(title: text, action: nil, keyEquivalent: "")
            let str = NSMutableAttributedString()
            if let dot {
                str.append(NSAttributedString(string: "● ", attributes: [.foregroundColor: dot, .font: NSFont.systemFont(ofSize: size)]))
            }
            str.append(NSAttributedString(string: text, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight), .foregroundColor: color]))
            mi.attributedTitle = str
            mi.indentationLevel = indent
            menu.addItem(mi)
        }

        for (idx, a) in accounts.enumerated() {
            if idx > 0 { menu.addItem(.separator()) }
            let st = states[a.id]
            line(st?.identity ?? a.name, weight: .semibold)
            guard let snap = st?.snapshot else {
                line(st?.error ?? "Loading…", size: 11, color: .secondaryLabelColor, indent: 1)
                continue
            }
            for (title, raw, fmt) in [("5-hour", snap.fiveHour, timeFmt), ("Weekly", snap.weekly, dayFmt)] {
                let w = raw.current(at: now)
                let pace = w.pace(at: now)
                var head = "\(title)  \(percent(w.usedPercent)) used · \(pace.label)"
                if let e = w.expectedPercent(at: now) { head += " (even pace \(percent(e)))" }
                line(head, dot: paceColor(pace), indent: 1)
                var detail: String
                if let r = w.resetsAt {
                    detail = "resets \(fmt.string(from: r)) · in \(shortDuration(r.timeIntervalSince(now)))"
                    if let p = w.projectedPercent(at: now) { detail += " · on track for \(percent(p))" }
                } else {
                    detail = raw.resetsAt == nil ? "reset time unknown" : "window has reset since last reading"
                }
                line(detail, size: 11, color: .secondaryLabelColor, indent: 2)
            }
            let age = now.timeIntervalSince(snap.fetchedAt)
            let when = age < 86400 ? "\(shortDuration(age)) ago" : DateFormatter.localizedString(from: snap.fetchedAt, dateStyle: .medium, timeStyle: .none)
            var foot = "updated \(when) · \(snap.source)"
            if let e = st?.error { foot += "\n⚠︎ \(e)" }
            for (i, l) in foot.split(separator: "\n").enumerated() {
                line(String(l), size: 10, color: i == 0 ? .tertiaryLabelColor : .systemOrange, indent: 1)
            }
        }

        menu.addItem(.separator())
        let refresh = NSMenuItem(title: "Refresh Now", action: #selector(refreshNow), keyEquivalent: "r")
        refresh.target = self
        menu.addItem(refresh)
        let login = NSMenuItem(title: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(NSMenuItem(title: "Quit UsageBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc func refreshNow() { Task { await refresh() } }

    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { NSSound.beep() }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
