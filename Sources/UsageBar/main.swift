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
    // Per account: the 5-hour % over the weekly %. Calm by default; a window ahead of pace
    // becomes a red pill, because hue alone is unreadable on a tinted menu bar.

    func redraw() {
        item.button?.image = barImage(now: Date())
        item.button?.toolTip = "Top: weekly · Bottom: 5-hour\nRed pill: ahead of an even pace"
    }

    func barImage(now: Date) -> NSImage {
        var accts = liveBarAccounts()
        for (i, a) in accounts.enumerated() {
            accts[i].stale = states[a.id]?.snapshot == nil || states[a.id]?.error != nil
        }
        return renderBar(.numerals, accts, now: now, ink: .labelColor)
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
        for (i, a) in accounts.enumerated() {
            if i > 0 { out.append(nil) }
            out.append(panel(for: a, now: now))
        }
        out.append(nil)
        out.append(AnyView(PanelFooter(text: footerText(now: now))))
        return out
    }

    func footerText(now: Date) -> String {
        let fetched = accounts.compactMap { a -> Date? in
            guard case .claude = a.kind else { return nil }
            return states[a.id]?.snapshot?.fetchedAt
        }.min()
        guard let f = fetched else { return "" }
        let age = now.timeIntervalSince(f)
        return age < 60 ? "Updated just now" : "Updated \(shortDuration(age)) ago"
    }

    func panel(for a: Account, now: Date) -> AnyView {
        let st = states[a.id]
        let isCodex = { if case .codex = a.kind { true } else { false } }()
        let plan = st?.snapshot?.plan?.capitalized
        let title = [isCodex ? "Codex" : "Claude", plan].compactMap { $0 }.joined(separator: " ")
        let caption = isCodex ? "" : (st?.identity?.replacingOccurrences(of: "Claude · ", with: "") ?? "")
        let timeFmt = DateFormatter(); timeFmt.dateFormat = "h:mm a"
        let dayFmt = DateFormatter(); dayFmt.dateFormat = "EEE h a"
        let runFmt = DateFormatter(); runFmt.dateFormat = "EEE h a"
        var rows: [WindowRowModel] = []
        var idle: String?
        if let snap = st?.snapshot {
            let week = snap.weekly.current(at: now), five = snap.fiveHour.current(at: now)
            if week.resetsAt == nil && five.resetsAt == nil {
                let since = DateFormatter(); since.dateFormat = "MMM d"
                idle = "idle since \(since.string(from: snap.fetchedAt))"
            }
            for (name, w, fmt) in [("Weekly", week, dayFmt), ("5-hour", five, timeFmt)] {
                let reset = w.resetsAt.map { "resets \(fmt.string(from: $0)) · in \(shortDuration($0.timeIntervalSince(now)))" } ?? "no reset pending"
                let out = w.runOutDate(at: now).map { (w.length > 86400 ? runFmt : timeFmt).string(from: $0) }
                rows.append(WindowRowModel(name: name, window: w, reset: reset, runOut: out))
            }
        }
        return AnyView(AccountGroup(title: title, caption: caption, rows: rows, idleLine: idle,
                                    warning: st?.error ?? (st?.snapshot == nil ? "Loading…" : nil), now: now))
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
