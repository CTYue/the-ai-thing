import AppKit
import ApplicationServices

/// What No deletes: a written message after a second press, or a recording.
extension Actor {
    func doom(_ app: AIApp, _ text: String) -> Outcome {
        doomed = (app.id, text, Date().addingTimeInterval(5))
        return Outcome(ok: true, text: "Press No again to delete your message")
    }
    func doomed(_ app: AIApp, _ text: String) -> Bool {
        defer { doomed = nil }
        return doomed.map { $0.app == app.id && $0.text == text && $0.until > Date() } ?? false
    }

    /// Notes when No emptied the box, so one press too many does not send "No" to the AI.
    func emptied(_ text: String) -> Outcome { emptiedAt = Date(); return Outcome(ok: true, text: text) }
    var justEmptied: Bool { Date().timeIntervalSince(emptiedAt) < 1.5 }

    /// With your message in the box, No is for the message. "Skip" or "Cancel" elsewhere in the window must not take it,
    /// unless the app is really asking for permission.
    static func whileWriting(_ rules: [Rule], buttons: [String]) -> [Rule] {
        if Match.best(Watcher.asks + ["Yes"], in: buttons) != nil { return rules }
        return rules.map { r in
            var r = r
            r.click = r.click?.filter { Match.best(["No", "Skip", "Cancel", "取消"], in: [$0]) == nil }
            return r
        }
    }

    func noRules(_ app: AIApp, _ ax: AXUIElement) -> [Rule] {
        let rules = app.actions["no"] ?? []
        guard rules.contains(where: { $0.reply != nil }), let w = AX.element(ax, kAXFocusedWindowAttribute) else { return rules }
        let seen = AX.scan(in: [w])
        let focused = AX.element(ax, kAXFocusedUIElementAttribute).flatMap { AX.boxRoles.contains(AX.text($0, kAXRoleAttribute)) ? $0 : nil }
        guard let box = focused ?? seen.boxes.last, !AX.draft(box).isEmpty else { return rules }
        return Self.whileWriting(rules, buttons: seen.buttons.flatMap(\.1))
    }

    /// Select all and delete, and if the app ignores that, backspace. Only while the cursor is in that box.
    func empty(_ box: AXUIElement, _ ax: AXUIElement) -> Bool {
        _ = Keys.send(["cmd+a", "delete"])
        if Mic.wait(1, { AX.draft(box).isEmpty }) { return true }
        log("  select all and delete left \(AX.draft(box).count) characters, using backspace")
        for _ in 0..<4 {
            guard hasCursor(box, ax) else { return false }
            Keys.erase(min(AX.draft(box).count + 1, 600))
            if Mic.wait(0.5, { AX.draft(box).isEmpty }) { return true }
        }
        return false
    }

    func hasCursor(_ box: AXUIElement, _ ax: AXUIElement) -> Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
            && AX.element(ax, kAXFocusedUIElementAttribute).map { CFEqual($0, box) } == true
    }

    /// Empties a terminal's message box. Never Esc or Ctrl+C: those would interrupt the AI.
    func clearBox(_ read: () -> String?) -> Bool {
        guard let first = read() else { return false }
        var was = first
        for _ in 0..<40 {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
            if was.isEmpty { return true }
            _ = Keys.send(["ctrl+u", "ctrl+k"])
            usleep(80_000)
            guard let now = read() else { return false }
            // What stays may be the gray suggestion that Claude Code shows in an empty box.
            if now == was { return !first.contains(now) }
            was = now
        }
        return was.isEmpty
    }

    /// Ends the recording and takes its words out again. What you had written before stays.
    func discard() -> Outcome {
        let t = take
        // Claude Code's own way: Esc drops the recording and brings back what was there. Only while it says it is
        // listening, because at any other time Esc interrupts the AI.
        if let t, t.terminal, space.isDown, NSWorkspace.shared.frontmostApplication?.processIdentifier == t.pid,
           TerminalApp.program() == .claude, let s = TerminalApp.text(), Match.regex("(?i)listening", Match.tail(s, lines: 6)) {
            Keys.pid = t.pid
            _ = Keys.send(["escape"])
            _ = stopAudio()
            // An empty box may show a gray suggestion afterwards, so only words we saw there count as left behind.
            let said = Waiting.draft(s) ?? ""
            let gone = Mic.wait(1.5) { TerminalApp.text().flatMap(Waiting.draft).map { $0 == t.was || $0 != said && !$0.hasPrefix(said) } ?? false }
            return gone ? emptied("Threw away your recording") : Outcome(ok: false, text: "Stopped, but your words may still be in the box")
        }
        let o = stopAudio()
        guard o.ok else { return o }
        let kept = Outcome(ok: true, text: "Stopped. Your words are still in the box")
        guard let t, NSWorkspace.shared.frontmostApplication?.processIdentifier == t.pid,
              AX.allowed(NSRunningApplication(processIdentifier: t.pid)?.bundleIdentifier) else { return kept }
        pid = t.pid
        Keys.pid = t.pid
        func read() -> String? {
            if t.terminal { return TerminalApp.text().flatMap { Waiting.choosing($0) ? nil : Waiting.draft($0) } }
            return t.box.map { Waiting.bare(AX.draft($0)) }
        }
        // The last words land a moment after the recording ends.
        var now = read(), steady = Date()
        let end = Date().addingTimeInterval(4)
        while Date() < end, Date().timeIntervalSince(steady) < (now == t.was ? 2.5 : 0.9) {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            let n = read()
            if n != now { now = n; steady = Date() }
        }
        guard let got = now else { return kept }
        if got == t.was { return emptied("Stopped. No words had arrived") }
        if !t.terminal { guard let b = t.box, hasCursor(b, AX.app(t.pid)) else { return kept } }
        let extra = Waiting.added(t.was, got)
        if t.terminal, t.was.isEmpty || extra == nil {
            // Old text that is gone altogether was only the gray suggestion.
            return clearBox(read) ? emptied("Threw away your recording") : kept
        }
        guard extra != nil else { return kept }
        for _ in 0..<6 {
            // Spaces are not counted, so this can fall short but never take too much.
            guard let g = read(), let n = Waiting.added(t.was, g), NSWorkspace.shared.frontmostApplication?.processIdentifier == t.pid else { return kept }
            if n == 0 { return emptied("Threw away your recording") }
            Keys.erase(min(n, 600))
            usleep(200_000)
        }
        return read() == t.was ? emptied("Threw away your recording") : Outcome(ok: false, text: "Some of your words are still in the box")
    }
}
