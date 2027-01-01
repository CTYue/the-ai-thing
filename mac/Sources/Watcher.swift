import AppKit

enum Busy: String { case idle = "", working, needs }

/// Watches the open AI apps for questions, and the current one for work: a Stop button means it is working, an approval button means it needs you.
/// Reads control names only, off the main thread because big windows are slow to read.
final class Watcher {
    private let queue = DispatchQueue(label: "theaithing.watcher", qos: .utility)
    private(set) var busy = Busy.idle
    private var watching = "", quiet = 0
    var target: (() -> (app: AIApp, pid: pid_t, bundle: String)?)?
    var onChange: (() -> Void)?

    // Narrower than the YES key: "Continue" and "Accept" also appear on ordinary pages.
    static let asks = ["Allow once", "Allow", "Approve", "Approve once", "Yes, allow", "Yes, proceed", "允许", "批准"]

    static func judge(buttons: [String], stop: [String]) -> Busy {
        if Match.best(asks, in: buttons) != nil { return .needs }
        return Match.best(stop, in: buttons) != nil ? .working : .idle
    }

    /// What in an app means it is working. An overlay such as Skydive shows its Stop button even when it has nothing to do.
    static func stops(_ a: AIApp) -> [String] { a.overlay == true ? [] : (a.actions["stop"] ?? []).flatMap { $0.click ?? [] } }

    static func judge(screen: String, app: AIApp) -> Busy {
        let t = Match.tail(screen)
        if !Waiting.numbered(screen), (app.actions["yes"] ?? []).contains(where: { r in r.when.map { Match.regex($0, t) } ?? false }) { return .needs }
        return Match.regex("(?i)esc to interrupt", t) ? .working : .idle
    }

    func start() { again(after: 1); round(after: 2) }

    /// Ids of every open AI app that is waiting for a Yes or No, in the background too.
    private(set) var asking: Set<String> = []
    var open: (() -> [(app: AIApp, pid: pid_t, bundle: String)])?
    private var windows: [pid_t: [AXUIElement]] = [:]   // used on `queue` only
    private var hinted: Set<String> = []

    /// macOS lists only the windows on the current desktop, but one seen before stays readable from any desktop.
    private func allWindows(_ pid: pid_t) -> [AXUIElement] {
        let ax = AX.app(pid)
        var w = (AX.get(ax, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        if let f = AX.element(ax, kAXFocusedWindowAttribute), !w.contains(where: { CFEqual($0, f) }) { w.append(f) }
        for old in windows[pid] ?? [] where !w.contains(where: { CFEqual($0, old) }) && !AX.text(old, kAXRoleAttribute).isEmpty { w.append(old) }
        windows[pid] = w
        return w
    }

    /// An overlay's windows are panels, which macOS leaves out of the usual list.
    private static func panels(_ pid: pid_t) -> [AXUIElement] { AX.children(AX.app(pid)).filter { AX.text($0, kAXRoleAttribute) == kAXWindowRole } }

    private func round(after s: Double) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { [weak self] in self?.lookAtAll() } }

    private func lookAtAll() {
        let apps = open?() ?? []
        var asks: Set<String> = []
        for a in apps where a.bundle == TerminalApp.bundle {
            if let t = TerminalApp.text(visibleOnly: true), Self.judge(screen: t, app: a.app) == .needs { asks.insert(a.app.id) }
        }
        queue.async { [weak self] in
            guard let self else { return }
            let began = Date()
            self.windows = self.windows.filter { w in apps.contains { $0.pid == w.key } }
            for a in apps where a.bundle != TerminalApp.bundle {
                let overlay = a.app.overlay == true
                if !overlay { AX.wake(a.pid) }
                let names = AX.buttons(in: overlay ? Self.panels(a.pid) : self.allWindows(a.pid), seconds: 1.5).flatMap(\.1)
                if Self.judge(buttons: names, stop: []) == .needs { asks.insert(a.app.id) }
                // Learn wording we do not know yet. Each label is noted once.
                for n in names where n.count < 40 && Match.regex("(?i)\\b(allow|approve|deny)\\b", n) && self.hinted.insert(a.app.id + n).inserted {
                    log("\(a.app.id): saw a button named \(n)")
                }
            }
            let took = Date().timeIntervalSince(began)
            DispatchQueue.main.async {
                if asks != self.asking {
                    log("waiting for an answer: \(asks.isEmpty ? "none" : asks.sorted().joined(separator: ", "))")
                    self.asking = asks
                    self.onChange?()
                }
                self.round(after: max(2, took * 4))
            }
        }
    }

    private func again(after s: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + s) { [weak self] in self?.look() }
    }

    private func look() {
        guard let t = target?() else { settle(.idle, "", now: true); return again(after: 1) }
        if t.bundle == TerminalApp.bundle {
            settle(TerminalApp.text(visibleOnly: true).map { Self.judge(screen: $0, app: t.app) } ?? .idle, t.app.id)
            return again(after: 1)
        }
        let stop = Self.stops(t.app)
        queue.async { [weak self] in
            let began = Date(), ax = AX.app(t.pid)
            let roots = t.app.overlay == true ? Self.panels(t.pid)
                : (AX.element(ax, kAXFocusedWindowAttribute) ?? AX.element(ax, kAXMainWindowAttribute)).map { [$0] } ?? []
            let r = Self.judge(buttons: AX.buttons(in: roots, seconds: 1.5).flatMap(\.1), stop: stop)
            let took = Date().timeIntervalSince(began)
            DispatchQueue.main.async {
                self?.settle(r, t.app.id)
                self?.again(after: max(0.8, took * 3))   // never spend more than a quarter of the time looking
            }
        }
    }

    /// Going quiet needs two looks in a row, so the bar does not flicker between steps.
    private func settle(_ new: Busy, _ id: String, now: Bool = false) {
        if id != watching { watching = id; quiet = 2 }
        quiet = new == .idle ? quiet + 1 : 0
        guard new != busy, new != .idle || quiet >= 2 || now else { return }
        log("\(id.isEmpty ? "no AI app" : id): \(new == .idle ? "idle" : new.rawValue)")
        busy = new
        onChange?()
    }
}
