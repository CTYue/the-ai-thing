import AppKit
import ApplicationServices

/// Sending your message, and answering with a word.
extension Actor {
    /// The focused text box, or else the last one in the window, which is where chat apps put it.
    func messageBox(_ focused: AXUIElement?, _ window: AXUIElement) -> AXUIElement? {
        if let f = focused, AX.boxRoles.contains(AX.text(f, kAXRoleAttribute)) { return f }
        guard let b = AX.scan(in: [window]).boxes.last else { return nil }
        AXUIElementSetAttributeValue(b, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        usleep(100_000)
        return b
    }

    /// Searches outward from the message box, so big windows stay fast and the right Send is found.
    func sendButton(near box: AXUIElement) -> (AXUIElement, String)? {
        let end = Date().addingTimeInterval(1.2)
        var at = box
        for _ in 0..<8 {
            guard Date() < end, let up = AX.element(at, kAXParentAttribute), AX.text(up, kAXRoleAttribute) != kAXWindowRole else { return nil }
            at = up
            let flat = AX.buttons(in: [up], seconds: 0.5).flatMap { b in b.1.map { (b.0, $0) } }
            if let i = Match.best(Config.send, in: flat.map(\.1)) { return flat[i] }
        }
        return nil
    }

    /// Tries each way to send until the box empties, and never claims success without seeing that.
    func submit(_ box: AXUIElement, _ window: AXUIElement, _ app: AIApp) -> Bool {
        let before = AX.draft(box).count
        func sent(_ how: String) -> Bool {
            let end = Date().addingTimeInterval(0.9)
            repeat {
                usleep(80_000)
                if AX.draft(box).count < max(1, before / 2) { log("  \(app.name): sent with \(how)"); return true }
            } while Date() < end
            log("  \(app.name): \(how) did not send (box had \(before) characters, now \(AX.draft(box).count))")
            return false
        }
        if let (button, label) = sendButton(near: box) {
            if AX.press(button), sent("the \(label) button") { return true }
        } else { log("  \(app.name): no Send button by name") }
        for k in ["return", "cmd+return"] where Keys.send([k]) && sent(k) { return true }
        return false
    }

    /// Return in a terminal's message box. Says "Sent" only once the box has emptied.
    func sendBox(_ s: String, _ app: AIApp) -> Outcome {
        guard Waiting.box(s) != "" else { return Outcome(ok: false, text: "Nothing to send in \(app.name)") }
        _ = Keys.send(["return"])
        let end = Date().addingTimeInterval(1.5)
        while Date() < end {
            usleep(120_000)
            if let t = TerminalApp.text(), Waiting.box(t) ?? "" == "" { return Outcome(ok: true, text: "Sent your message") }
        }
        return Outcome(ok: false, text: "\(app.name) did not send your message")
    }

    /// Types a word into a terminal. Return follows only if the box then holds that word and nothing else.
    func answer(_ word: String, _ app: AIApp, _ ax: AXUIElement) -> Outcome? {
        if dictating != nil { stopDictation(); usleep(700_000) }
        func read() -> String {
            (screen != nil ? TerminalApp.text() : AX.element(ax, kAXFocusedUIElementAttribute).map { AX.text($0, kAXValueAttribute) }) ?? ""
        }
        func front() -> Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
        let now = read()
        switch Waiting.at(now, program) {
        case .nothing:
            if program == .prompt { return Outcome(ok: false, text: "\(app.name) is at a normal prompt. Nothing to answer") }
            if program == .claude, !Waiting.choosing(now) { return Outcome(ok: false, text: "Claude Code is not showing its message box") }
            return Waiting.choosing(now) ? nil : Outcome(ok: false, text: "Nothing in \(app.name) is waiting for “\(word)”")
        case .question:
            guard front() else { return nil }
            Keys.type(word)
            return Keys.send(["return"]) ? Outcome(ok: true, text: "Answered “\(word)” in \(app.name)") : nil
        case .box:
            guard front() else { return nil }
            let was = Waiting.draft(now) ?? ""
            if word == "no", doomed(app, was) {
                return clearBox { let t = read(); return Waiting.choosing(t) ? nil : Waiting.draft(t) }
                    ? Outcome(ok: true, text: "Deleted your message") : Outcome(ok: false, text: "\(app.name) did not delete all of your message")
            }
            Keys.type(word)
            let end = Date().addingTimeInterval(1.5)
            while Date() < end {
                usleep(120_000)
                let t = read()
                if Waiting.choosing(t) { return Outcome(ok: false, text: "A question just appeared. Read it, then press again") }
                if Waiting.draft(t) == word, front() {
                    _ = Keys.send(["return"])
                    return Outcome(ok: true, text: "Sent “\(word)” in \(app.name)")
                }
                if !was.isEmpty, Waiting.added(was, Waiting.draft(t) ?? "") == word.count { break }   // it joined your message
            }
            // Take our word out again, but only if it arrived: otherwise this would eat what you are typing.
            guard !was.isEmpty, Waiting.added(was, Waiting.draft(read()) ?? "") == word.count else {
                return Outcome(ok: false, text: "“\(word)” did not arrive in \(app.name). macOS may have blocked it")
            }
            if front() { Keys.erase(word.count) }
            guard word == "no", Mic.wait(0.6, { Waiting.draft(read()) == was }) else {
                return Outcome(ok: false, text: "There is a message in the box. Press the dial to send it")
            }
            return doom(app, was)
        }
    }
}
