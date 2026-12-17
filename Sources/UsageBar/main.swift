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
        item.button?.toolTip = "Top: 5-hour · Bottom: weekly\nRed pill: ahead of an even pace"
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
        let claude = accounts.compactMap { a -> Date? in
            guard case .claude = a.kind else { return nil }
            return states[a.id]?.snapshot?.fetchedAt
        }.min()
        var parts: [String] = []
        if let c = claude {
            let age = now.timeIntervalSince(c)
            parts.append(age < 60 ? "Updated just now" : "Updated \(shortDuration(age)) ago")
        }
        if let codex = accounts.first(where: { if case .codex = $0.kind { true } else { false } }),
           let snap = states[codex.id]?.snapshot, snap.source.hasPrefix("last") {
            parts.append("Codex from its last session on this Mac, \(DateFormatter.localizedString(from: snap.fetchedAt, dateStyle: .medium, timeStyle: .none))")
        }
        return parts.joined(separator: ". ")
    }

    func panel(for a: Account, now: Date) -> AnyView {
        let st = states[a.id]
        let isCodex = { if case .codex = a.kind { true } else { false } }()
        let plan = st?.snapshot?.plan?.capitalized
        let title = [isCodex ? "Codex" : "Claude", plan].compactMap { $0 }.joined(separator: " ")
        let caption = isCodex ? "OpenAI" : (st?.identity?.replacingOccurrences(of: "Claude · ", with: "") ?? a.name)
        let timeFmt = DateFormatter(); timeFmt.dateFormat = "h:mm a"
        let dayFmt = DateFormatter(); dayFmt.dateFormat = "EEE h a"
        var rows: [WindowRowModel] = []
        if let snap = st?.snapshot {
            for (name, raw, fmt) in [("5-hour", snap.fiveHour, timeFmt), ("Weekly", snap.weekly, dayFmt)] {
                let w = raw.current(at: now)
                let reset = w.resetsAt.map { "\(fmt.string(from: $0)) · \(shortDuration($0.timeIntervalSince(now)))" } ?? "—"
                rows.append(WindowRowModel(name: name, window: w, reset: reset,
                                           idleNote: w.resetsAt == nil ? "unused" : nil))
            }
        }
        return AnyView(AccountGroup(title: title, caption: caption, rows: rows,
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
