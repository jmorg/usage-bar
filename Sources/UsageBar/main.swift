import AppKit
import ServiceManagement
import SwiftUI
import UsageCore

struct AccountState {
    var snapshot: UsageSnapshot?
    var error: String?
    var identity: String?
    var rateLimited = false
}

/// The last good reading per account, so a relaunch shows numbers at once instead of a blank bar.
/// "Sat 10 PM" on the hour, "Sat 10:14 PM" otherwise.
struct HourFormatter {
    let withDay: Bool
    func string(from d: Date) -> String {
        let f = DateFormatter()
        let onHour = Calendar.current.component(.minute, from: d) == 0
        f.dateFormat = (withDay ? "EEE " : "") + (onHour ? "h a" : "h:mm a")
        return f.string(from: d)
    }
}

func zip2<A, B>(_ a: A?, _ b: B?) -> (A, B)? { if let a, let b { (a, b) } else { nil } }

struct CachedAccount: Codable { var snapshot: UsageSnapshot; var identity: String? }

let cacheURL: URL = {
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("UsageBar", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("last-readings.json")
}()

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    lazy var item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var states: [String: AccountState] = [:]
    var refreshing = false
    var backoff: TimeInterval = 60
    var retryTask: Task<Void, Never>?
    let refreshEvery: TimeInterval = 5 * 60

    func applicationDidFinishLaunching(_ note: Notification) {
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot") {
            let dir = URL(fileURLWithPath: CommandLine.arguments.dropFirst(i + 1).first ?? "snapshots")
            let cached = CommandLine.arguments.contains("--cached")
            Task { await writeSnapshots(to: dir, cached: cached); exit(0) }
            return
        }
        loadCache()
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
                case .success(let r) where s.snapshot.map({ r.snapshot.fetchedAt < $0.fetchedAt }) ?? false:
                    // A fallback older than what we hold (e.g. Codex's local log when the live
                    // call failed) must not replace a newer reading.
                    s.error = "Couldn't get a live reading · showing the \(HourFormatter(withDay: false).string(from: s.snapshot!.fetchedAt)) reading"
                case .success(let r):
                    s.snapshot = r.snapshot
                    s.error = nil
                    s.rateLimited = false
                    if let i = r.identity { s.identity = i }
                case .failure(let e):
                    s.error = e.localizedDescription  // keep the last good snapshot
                    if let snap = s.snapshot {
                        s.error! += " · showing the \(HourFormatter(withDay: false).string(from: snap.fetchedAt)) reading"
                    }
                    if case FetchError.rateLimited = e { s.rateLimited = true }
                }
                states[id] = s
            }
        }
        saveCache()
        redraw()
        scheduleRetryIfRateLimited()
    }

    /// The usage endpoint rate-limits bursts. Retry after 1, 2, then 4 minutes rather than
    /// waiting for the next 5-minute refresh.
    func scheduleRetryIfRateLimited() {
        guard states.values.contains(where: \.rateLimited) else { backoff = 60; return }
        retryTask?.cancel()
        let delay = backoff
        backoff = min(backoff * 2, 240)
        retryTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            if !Task.isCancelled { await self.refresh() }
        }
    }

    func loadCache() {
        guard let data = try? Data(contentsOf: cacheURL),
              let cached = try? JSONDecoder().decode([String: CachedAccount].self, from: data) else { return }
        for (id, c) in cached where accounts.contains(where: { $0.id == id }) {
            states[id] = AccountState(snapshot: c.snapshot, error: "Showing the last saved reading; refreshing", identity: c.identity)
        }
    }

    func saveCache() {
        let cached = states.compactMapValues { s in s.snapshot.map { CachedAccount(snapshot: $0, identity: s.identity) } }
        if let data = try? JSONEncoder().encode(cached) { try? data.write(to: cacheURL, options: .atomic) }
    }

    // MARK: Menu-bar image
    // Per account: the 5-hour % over the weekly %. Calm by default; a window ahead of pace
    // becomes a red pill, because hue alone is unreadable on a tinted menu bar.

    func redraw() {
        item.button?.image = barImage(now: Date())
        item.button?.toolTip = "Top: 5-hour · Bottom: weekly\n▲ slightly ahead of pace · red pill: runs out before reset"
    }

    func barImage(now: Date) -> NSImage {
        renderBar(barAccounts(), now: now, ink: .labelColor)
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
        let footer = footerText(now: now)
        if !footer.isEmpty {
            out.append(nil)
            out.append(AnyView(PanelFooter(text: footer)))
        }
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
        let plan = st?.snapshot?.plan.map(planDisplayName)
        let title = [isCodex ? "Codex" : "Claude", plan].compactMap { $0 }.joined(separator: " ")
        let email = st?.identity?.replacingOccurrences(of: "Claude · ", with: "")
        let caption = isCodex ? "OpenAI" : (email?.split(separator: "@").last.map(String.init) ?? "")
        let timeFmt = HourFormatter(withDay: false)
        let dayFmt = HourFormatter(withDay: true)
        var rows: [WindowRowModel] = []
        var idle: String?
        var note: String?
        if let snap = st?.snapshot {
            let week = snap.weekly.current(at: now), five = snap.fiveHour.current(at: now)
            if week.resetsAt == nil && five.resetsAt == nil {
                let since = DateFormatter(); since.dateFormat = "MMM d"
                idle = "idle since \(since.string(from: snap.fetchedAt))"
            }
            let windows = snap.hasFiveHour ? [("5h", five, timeFmt), ("Week", week, dayFmt)] : [("Week", week, dayFmt)]
            if !snap.hasFiveHour { note = "No 5-hour limit on this plan" }
            for (name, w, fmt) in windows {
                let out = w.runOutDate(at: now)
                rows.append(WindowRowModel(
                    name: name, window: w,
                    reset: w.resetsAt.map { fmt.string(from: $0) } ?? "—",
                    countdown: w.resetsAt.map { "in \(shortDuration($0.timeIntervalSince(now)))" } ?? "",
                    runOut: out.map { shortDuration($0.timeIntervalSince(now)) },
                    runOutLead: zip2(out, w.resetsAt).map { shortDuration($1.timeIntervalSince($0)) }))
            }
        }
        let warning = st?.error ?? (st?.snapshot == nil ? "Loading…" : note)
        return AnyView(AccountGroup(badge: a.short, title: title, caption: caption, help: email, rows: rows,
                                    idleLine: idle, warning: warning, now: now))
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
