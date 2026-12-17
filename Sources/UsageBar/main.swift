import AppKit
import ServiceManagement
import SwiftUI
import UsageCore

struct AccountState {
    var snapshot: UsageSnapshot?
    var error: String?
    var identity: String?
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    lazy var item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var states: [String: AccountState] = [:]
    var refreshing = false
    let refreshEvery: TimeInterval = 5 * 60

    func applicationDidFinishLaunching(_ note: Notification) {
        if let i = CommandLine.arguments.firstIndex(of: "--variants") {
            let dir = URL(fileURLWithPath: CommandLine.arguments.dropFirst(i + 1).first ?? "variants")
            Task { await writeVariants(to: dir); exit(0) }
            return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot") {
            let dir = URL(fileURLWithPath: CommandLine.arguments.dropFirst(i + 1).first ?? "snapshots")
            Task { await writeSnapshots(to: dir); exit(0) }
            return
        }
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        item.autosaveName = "UsageBar"  // keeps a ⌘-dragged position across launches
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
    // Per account: a label, then the 5-hour % over the weekly %, each colored by pace.

    func redraw() {
        item.button?.image = barImage(now: Date())
        item.button?.toolTip = "Top: 5-hour · Bottom: weekly\nGreen: under pace · Red: ahead of pace"
    }

    func barImage(now: Date) -> NSImage {
        let digits = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        let labelFont = NSFont.systemFont(ofSize: 10, weight: .bold)
        struct Column { var label: String; var rows: [(String, Pace)]; var stale: Bool }
        let columns: [Column] = accounts.map { a in
            let st = states[a.id]
            guard let snap = st?.snapshot else {
                return Column(label: a.short, rows: [("–", .unknown), ("–", .unknown)], stale: true)
            }
            let rows = [snap.fiveHour, snap.weekly].map { w -> (String, Pace) in
                let c = w.current(at: now)
                return (percent(c.usedPercent), c.pace(at: now))
            }
            return Column(label: a.short, rows: rows, stale: st?.error != nil)
        }
        // Each column is as wide as its own widest number, so the item stays narrow.
        let numWidths = columns.map { c in c.rows.map { ($0.0 as NSString).size(withAttributes: [.font: digits]).width }.max() ?? 0 }
        let labelGap: CGFloat = 4, gap: CGFloat = 11, height: CGFloat = 20
        let labelWidths = columns.map { ($0.label as NSString).size(withAttributes: [.font: labelFont]).width }
        let total = zip(labelWidths, numWidths).reduce(0) { $0 + $1.0 + labelGap + $1.1 } + gap * CGFloat(columns.count - 1)

        let image = NSImage(size: NSSize(width: ceil(total), height: height), flipped: false) { _ in
            var x: CGFloat = 0
            for (i, col) in columns.enumerated() {
                let lw = labelWidths[i], numWidth = numWidths[i]
                let alpha: CGFloat = col.stale ? 0.45 : 1
                (col.label as NSString).draw(at: NSPoint(x: x, y: 4.5), withAttributes: [
                    .font: labelFont, .foregroundColor: NSColor.labelColor.withAlphaComponent(0.6 * alpha)])
                x += lw + labelGap
                for (r, row) in col.rows.enumerated() {
                    let s = row.0 as NSString
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: digits, .foregroundColor: row.1.nsColor.withAlphaComponent(alpha)]
                    let w = s.size(withAttributes: attrs).width
                    s.draw(at: NSPoint(x: x + numWidth - w, y: r == 0 ? 9.5 : -0.5), withAttributes: attrs)
                }
                x += numWidth + gap
            }
            return true
        }
        return image
    }

    // MARK: Dropdown

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for section in dropdownSections(now: Date()) {
            guard let view = section else { menu.addItem(.separator()); continue }
            let host = NSHostingView(rootView: view)
            host.frame.size = host.fittingSize
            let mi = NSMenuItem()
            mi.view = host
            menu.addItem(mi)
        }
        addCommands(to: menu)
    }

    /// The account sections of the dropdown, top to bottom; nil is a separator.
    func dropdownSections(now: Date) -> [AnyView?] {
        var out: [AnyView?] = []
        let timeFmt = DateFormatter(); timeFmt.dateFormat = "h:mm a"
        let dayFmt = DateFormatter(); dayFmt.dateFormat = "EEE h:mm a"

        func add<V: View>(_ view: V) { out.append(AnyView(view)) }

        for (idx, a) in accounts.enumerated() {
            if idx > 0 { out.append(nil) }
            let st = states[a.id]
            let snap = st?.snapshot
            var updated = "loading…"
            if let snap {
                let age = now.timeIntervalSince(snap.fetchedAt)
                updated = age < 60 ? "just now"
                    : age < 86400 ? "\(shortDuration(age)) ago"
                    : DateFormatter.localizedString(from: snap.fetchedAt, dateStyle: .medium, timeStyle: .none)
                if snap.source.hasPrefix("last") { updated += " · local log" }
            }
            add(AccountHeader(title: st?.identity ?? a.name, plan: snap?.plan, updated: updated, warning: st?.error))
            guard let snap else { continue }
            for (title, raw, fmt) in [("5-hour", snap.fiveHour, timeFmt), ("Weekly", snap.weekly, dayFmt)] {
                let w = raw.current(at: now)
                var reset: String
                if let r = w.resetsAt {
                    reset = "Resets \(fmt.string(from: r)) · in \(shortDuration(r.timeIntervalSince(now)))"
                    if let p = w.projectedPercent(at: now) { reset += " · heading for \(percent(p))" }
                } else {
                    reset = raw.resetsAt == nil ? "Reset time unknown" : "Reset since last reading"
                }
                add(WindowRow(title: title, window: w, resetLine: reset, now: now))
            }
        }

        return out
    }

    func addCommands(to menu: NSMenu) {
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
