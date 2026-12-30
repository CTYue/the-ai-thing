import AppKit
import ApplicationServices
import CoreAudio

struct Outcome { var ok: Bool; var text: String }

/// Reads and presses things in other apps through macOS Accessibility.
enum AX {
    static func get(_ e: AXUIElement, _ a: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
    }
    static func text(_ e: AXUIElement, _ a: String) -> String { get(e, a) as? String ?? "" }
    static func children(_ e: AXUIElement) -> [AXUIElement] { get(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    static func element(_ e: AXUIElement, _ a: String) -> AXUIElement? {
        guard let v = get(e, a), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    static func app(_ pid: pid_t) -> AXUIElement {
        let a = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(a, 0.5)
        return a
    }

    /// Chromium-based apps hide their contents until asked.
    @discardableResult
    static func wake(_ pid: pid_t) -> String {
        let a = app(pid)
        let manual = AXUIElementSetAttributeValue(a, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if manual == .success { return "manual" }
        // Chromium builds that are not Electron listen to this one instead.
        guard get(a, "AXEnhancedUserInterface") != nil else { return "native (\(manual.rawValue))" }
        let e = AXUIElementSetAttributeValue(a, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        return "enhanced (\(manual.rawValue), \(e.rawValue))"
    }

    static func buttons(in roots: [AXUIElement], seconds: Double = 1.5) -> [(AXUIElement, [String])] {
        scan(in: roots, seconds: seconds).buttons
    }

    static let boxRoles = [kAXTextAreaRole, kAXTextFieldRole]

    static func scan(in roots: [AXUIElement], seconds: Double = 1.5) -> (buttons: [(AXUIElement, [String])], boxes: [AXUIElement]) {
        let end = Date().addingTimeInterval(seconds)
        var queue = roots, at = 0, found: [(AXUIElement, [String])] = [], boxes: [AXUIElement] = []
        while at < queue.count, at < 8000, Date() < end {
            let e = queue[at]
            at += 1
            let role = text(e, kAXRoleAttribute)
            if role == kAXTextAreaRole { boxes.append(e) }
            if role == kAXButtonRole {
                guard get(e, kAXEnabledAttribute) as? Bool ?? true else { continue }
                var names = [text(e, kAXTitleAttribute), text(e, kAXDescriptionAttribute)]
                if names.allSatisfy(\.isEmpty) { names = [children(e).map { text($0, kAXValueAttribute) }.joined(separator: " ")] }
                found.append((e, names.filter { !$0.isEmpty }))
            } else {
                queue += children(e)
            }
        }
        return (found, boxes)
    }

    /// What the message box holds, or "" when it is empty or only shows its hint.
    static func draft(_ box: AXUIElement) -> String {
        let v = text(box, kAXValueAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
        return v == text(box, kAXPlaceholderValueAttribute).trimmingCharacters(in: .whitespacesAndNewlines) ? "" : v
    }

    /// AXIsProcessTrusted is true once any app is allowed, so ask about this one.
    static func allowed(_ bundle: String?, ask: Bool = false) -> Bool {
        guard #available(macOS 27.3, *), let bundle else { return AXIsProcessTrusted() }
        return AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": ask, kAXTrustedCheckOptionTargetBundleIdentifier as String: bundle] as CFDictionary)
    }

    static func press(_ e: AXUIElement) -> Bool { AXUIElementPerformAction(e, kAXPressAction as CFString) == .success }

    static func dictationItem(_ app: AXUIElement) -> AXUIElement? {
        guard let bar = element(app, kAXMenuBarAttribute) else { return nil }
        for top in children(bar) {
            for item in children(top).flatMap(children) {
                let t = text(item, kAXTitleAttribute)
                if text(item, kAXIdentifierAttribute).lowercased().contains("dictation")
                    || ["Dictation", "听写", "聽寫"].contains(where: t.contains) { return item }
            }
        }
        return nil
    }
}

enum Keys {
    static let codes: [String: CGKeyCode] = ["return": 36, "escape": 53, "space": 49, "tab": 48, "delete": 51,
        "a": 0, "b": 11, "c": 8, "d": 2, "e": 14, "f": 3, "g": 5, "h": 4, "i": 34, "j": 38, "k": 40, "l": 37, "m": 46,
        "n": 45, "o": 31, "p": 35, "q": 12, "r": 15, "s": 1, "t": 17, "u": 32, "v": 9, "w": 13, "x": 7, "y": 16, "z": 6,
        "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, ".": 47]
    static let flags: [String: CGEventFlags] = ["cmd": .maskCommand, "ctrl": .maskControl, "alt": .maskAlternate, "shift": .maskShift]

    static func parse(_ s: String) -> (CGKeyCode, CGEventFlags)? {
        var f: CGEventFlags = [], parts = s.lowercased().split(separator: "+").map(String.init)
        guard let k = parts.popLast(), let code = codes[k] else { return nil }
        for p in parts { guard let x = flags[p] else { return nil }; f.insert(x) }
        return (code, f)
    }

    /// The app the keys are for. Since macOS 27.3 you allow apps one by one, and keys without an address are dropped.
    static var pid: pid_t = 0

    static func deliver(_ e: CGEvent?) { if pid > 0 { e?.postToPid(pid) } else { e?.post(tap: .cghidEventTap) } }

    static func send(_ all: [String]) -> Bool {
        let parsed = all.compactMap(parse)
        guard parsed.count == all.count else { return false }
        for (code, f) in parsed { post(code, f); usleep(60_000) }
        return true
    }

    static func type(_ s: String) {
        let u = Array(s.utf16)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
            e?.flags = []
            e?.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u)
            deliver(e)
        }
        usleep(120_000)
    }

    private static func post(_ code: CGKeyCode, _ f: CGEventFlags) {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
            e?.flags = f
            deliver(e)
        }
    }
}

final class Actor {
    var config: Config
    var asking: (() -> Set<String>)?
    var locked: String?          // app id chosen with the dial; nil follows the front app
    let dryRun = ProcessInfo.processInfo.environment["AITHING_DRY_RUN"] != nil
    init(_ c: Config) { config = c }

    private func running(_ a: AIApp) -> NSRunningApplication? {
        a.bundleIds.lazy.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }.first
    }

    func frontApp() -> AIApp? {
        guard let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return nil }
        return config.apps.first { $0.overlay != true && $0.bundleIds.contains(id) }
    }

    func target() -> AIApp? { locked.flatMap { id in config.apps.first { $0.id == id } } ?? frontApp() }

    func watched() -> (app: AIApp, pid: pid_t, bundle: String)? {
        guard let a = target(), let p = running(a), let b = p.bundleIdentifier else { return nil }
        return (a, p.processIdentifier, b)
    }

    func title() -> String { target()?.name ?? NSWorkspace.shared.frontmostApplication?.localizedName ?? "Ready" }

    /// The AI apps that are open, in the order the Car Thing shows them.
    func open() -> [(app: AIApp, process: NSRunningApplication)] { config.apps.compactMap { a in running(a).map { (a, $0) } } }

    /// "auto" follows the front app. An app that has just closed is ignored.
    func pick(_ id: String) {
        if id == "auto" { locked = nil } else if open().contains(where: { $0.app.id == id }) { locked = id }
    }

    /// Presses must not stay aimed at an app that is gone.
    func forgetClosed() { if let l = locked, !open().contains(where: { $0.app.id == l }) { locked = nil } }

    func turn(_ dir: Int) {
        if dir == 0 { locked = nil; return }
        let ids: [String?] = [nil] + open().map(\.app.id)
        let i = ids.firstIndex(of: locked) ?? 0
        locked = ids[(i + dir + ids.count) % ids.count]
    }

    func perform(_ act: String) -> Outcome {
        if act == "audio_end" { return dryRun ? Outcome(ok: true, text: "Stopped listening") : stopAudio() }
        // While you are talking, Stop ends the recording and nothing else. The next press stops the AI.
        if act == "stop", !dryRun, space.isDown || recordingNow { return stopAudio() }
        // Another app is asking: show its question first. Only the next Yes or No answers it.
        if act == "yes" || act == "no", !dryRun, let id = asking?().sorted().first, !(asking?().contains(target()?.id ?? "") ?? false),
           let a = open().first(where: { $0.app.id == id }) {
            locked = id
            AX.wake(a.process.processIdentifier)
            a.process.activate()
            return Outcome(ok: true, text: "\(a.app.name) is asking. Read it, then press again")
        }
        guard let app = target() else {
            let name = NSWorkspace.shared.frontmostApplication?.localizedName ?? "This app"
            // Dictation is harmless anywhere; the other keys only act in apps we know.
            guard act == "audio", let p = NSWorkspace.shared.frontmostApplication?.processIdentifier else {
                return Outcome(ok: false, text: "Swipe to pick an AI app")
            }
            return dryRun ? Outcome(ok: true, text: "Dictation in \(name)") : dictate(AX.app(p), name)
        }
        if dryRun { return Outcome(ok: true, text: "\(act) in \(app.name)") }
        guard AXIsProcessTrusted() else { return Outcome(ok: false, text: "Allow The AiThing in Accessibility settings on your Mac") }
        guard let proc = running(app) else { return Outcome(ok: false, text: "\(app.name) is not open") }
        guard AX.allowed(proc.bundleIdentifier, ask: true) else {
            log("  \(app.name): macOS has not allowed The AiThing to control it, asking")
            return Outcome(ok: false, text: "Allow The AiThing to control \(app.name) on your Mac, then press again")
        }
        Keys.pid = proc.processIdentifier
        if app.overlay != true, !proc.isActive {
            AX.wake(proc.processIdentifier)
            proc.activate()
            let end = Date().addingTimeInterval(1.2)
            while !isFront(proc), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
            guard isFront(proc) else { return Outcome(ok: false, text: "Could not bring \(app.name) to the front") }
        }
        let ax = AX.app(proc.processIdentifier)
        pid = proc.processIdentifier
        screen = nil
        if proc.bundleIdentifier == TerminalApp.bundle {
            guard let t = TerminalApp.text() else {
                return Outcome(ok: false, text: "Allow The AiThing to control Terminal: Privacy & Security, Automation")
            }
            screen = t
        }
        if app.overlay != true { waitUntilReadable(ax, proc.processIdentifier, app) }
        for r in app.actions[act] ?? [] { if let o = run(r, app, ax) { return o } }
        return Outcome(ok: false, text: ["yes": "Nothing to approve in \(app.name)", "no": "Nothing to decline in \(app.name)",
                                         "stop": "Nothing to stop in \(app.name)", "send": "Nothing to send in \(app.name)"][act] ?? "Nothing to do in \(app.name)")
    }

    /// Chromium apps build their control list only once asked, which can take a moment.
    private func waitUntilReadable(_ ax: AXUIElement, _ pid: pid_t, _ app: AIApp) {
        guard app.id != "terminal", AX.element(ax, kAXFocusedUIElementAttribute) == nil else { return }
        AX.wake(pid)
        let end = Date().addingTimeInterval(1.5)
        while AX.element(ax, kAXFocusedUIElementAttribute) == nil, Date() < end { usleep(100_000) }
        if Date() >= end { log("  \(app.name): still not showing its controls") }
    }

    private func isFront(_ p: NSRunningApplication) -> Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == p.processIdentifier
    }

    /// nil means the rule does not apply, so try the next one.
    private func run(_ r: Rule, _ app: AIApp, _ ax: AXUIElement) -> Outcome? {
        let box = AX.element(ax, kAXFocusedUIElementAttribute)
        if let w = r.when, !Match.regex(w, Match.tail(screen ?? box.map { AX.text($0, kAXValueAttribute) } ?? "")) { return nil }
        if let labels = r.click {
            // Front window only, so YES cannot approve something you are not looking at.
            let roots = app.overlay == true ? AX.children(ax).filter { AX.text($0, kAXRoleAttribute) == kAXWindowRole }
                : AX.element(ax, kAXFocusedWindowAttribute).map { [$0] } ?? []
            let flat = AX.buttons(in: roots).flatMap { b in b.1.map { (b.0, $0) } }
            guard let i = Match.best(labels, in: flat.map(\.1)) else { return nil }
            return AX.press(flat[i].0) ? Outcome(ok: true, text: r.say ?? "Clicked “\(flat[i].1)” in \(app.name)")
                : Outcome(ok: false, text: "\(app.name) refused the click")
        }
        if let word = r.answer { return answer(word, app, ax) }
        if r.voice == true { return claudeVoice() }
        if r.dictation == true { return dictate(ax, app.name) }
        if r.sendDraft == true || r.reply != nil {
            if dictating != nil { stopDictation(); usleep(700_000) }   // let the last words land
            guard let window = AX.element(ax, kAXFocusedWindowAttribute), let box = messageBox(box, window) else {
                log("  \(app.name): no message box found")
                return nil
            }
            let empty = AX.draft(box).isEmpty
            if let word = r.reply {
                guard empty else { return Outcome(ok: false, text: "There is a message in the box. Press the dial to send it") }
                Keys.type(word)
                return submit(box, window, app) ? Outcome(ok: true, text: "Replied “\(word)” in \(app.name)")
                    : Outcome(ok: false, text: "\(app.name) did not send the reply")
            }
            guard !empty else { return nil }
            return submit(box, window, app) ? Outcome(ok: true, text: "Sent in \(app.name)")
                : Outcome(ok: false, text: "\(app.name) did not send your message")
        }
        if let k = r.keys {
            if k == ["return"], let s = screen, Waiting.at(s) == .box { return sendBox(s, app) }
            return Keys.send(k) ? Outcome(ok: true, text: r.say ?? "Sent \(k.joined(separator: " "))")
                : Outcome(ok: false, text: "Unknown key in config: \(k.joined(separator: " "))")
        }
        return nil
    }

    /// The focused text box, or else the last one in the window, which is where chat apps put it.
    private func messageBox(_ focused: AXUIElement?, _ window: AXUIElement) -> AXUIElement? {
        if let f = focused, AX.boxRoles.contains(AX.text(f, kAXRoleAttribute)) { return f }
        guard let b = AX.scan(in: [window]).boxes.last else { return nil }
        AXUIElementSetAttributeValue(b, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        usleep(100_000)
        return b
    }

    /// Searches outward from the message box, so big windows stay fast and the right Send is found.
    private func sendButton(near box: AXUIElement) -> (AXUIElement, String)? {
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
    private func submit(_ box: AXUIElement, _ window: AXUIElement, _ app: AIApp) -> Bool {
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

    private var pid: pid_t = 0
    private var screen: String?      // Terminal's text for the current press
    private let space = HeldSpace()

    /// True only while a microphone is really on for something The AiThing started.
/// For the light: cheap enough to ask all the time. The full look happens every 2 seconds at most.
    var listening: Bool {
        if space.isDown { return true }
        guard let d = dictating, Mic.anyone else { return false }
        if Date().timeIntervalSince(looked) > 2 { looked = Date(); seen = !d.who.isDisjoint(with: Mic.users) }
        return seen
    }
    private var looked = Date.distantPast, seen = false

    /// For a tap: a fresh look, which also notices dictation you started on the Mac.
    private var recordingNow: Bool { !Mic.dictation.isEmpty || !(dictating?.who ?? []).isDisjoint(with: Mic.users) }

    func stopAudio() -> Outcome {
        if space.isDown { space.stop(); return Outcome(ok: true, text: "Stopped listening") }
        return stopDictation()
    }

    /// Return in a terminal's message box. Says "Sent" only once the box has emptied.
    private func sendBox(_ s: String, _ app: AIApp) -> Outcome {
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
    private func answer(_ word: String, _ app: AIApp, _ ax: AXUIElement) -> Outcome? {
        if dictating != nil { stopDictation(); usleep(700_000) }
        func read() -> String {
            (screen != nil ? TerminalApp.text() : AX.element(ax, kAXFocusedUIElementAttribute).map { AX.text($0, kAXValueAttribute) }) ?? ""
        }
        func front() -> Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
        let now = read()
        switch Waiting.at(now) {
        case .nothing:
            return Waiting.choosing(now) ? nil : Outcome(ok: false, text: "Nothing in \(app.name) is waiting for “\(word)”")
        case .question:
            guard front() else { return nil }
            Keys.type(word)
            return Keys.send(["return"]) ? Outcome(ok: true, text: "Answered “\(word)” in \(app.name)") : nil
        case .box:
            guard front() else { return nil }
            Keys.type(word)
            let end = Date().addingTimeInterval(1.5)
            while Date() < end {
                usleep(120_000)
                let t = read()
                if Waiting.choosing(t) { return Outcome(ok: false, text: "A question just appeared. Read it, then press again") }
                if Waiting.box(t) == word, front() {
                    _ = Keys.send(["return"])
                    return Outcome(ok: true, text: "Sent “\(word)” in \(app.name)")
                }
            }
            // Take our word out again, but only if it arrived: otherwise this would eat what you are typing.
            let was = Waiting.box(now) ?? "", got = Waiting.box(read()) ?? ""
            guard got != was, got.contains(word), !was.contains(word) else {
                return Outcome(ok: false, text: was.isEmpty ? "\(app.name) did not take the word" : "There is a message in the box. Press the dial to send it")
            }
            if front() { _ = Keys.send(Array(repeating: "delete", count: word.count)) }
            return Outcome(ok: false, text: "There is a message in the box. Press the dial to send it")
        }
    }

    private func claudeVoice() -> Outcome {
        if space.isDown { return stopAudio() }
        guard ClaudeCode.voiceOn else { return Outcome(ok: false, text: "Type /voice in Claude Code once to turn on voice") }
        space.start(in: pid)
        let end = Date().addingTimeInterval(2.5)
        while Date() < end {
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))   // keeps Space held and hears a release
            guard space.isDown else { return Outcome(ok: true, text: "Stopped listening") }
            if let t = TerminalApp.text(), Match.regex("(?i)listening", Match.tail(t, lines: 6)) {
                return Outcome(ok: true, text: "Listening in Claude Code")
            }
        }
        space.stop()
        return Outcome(ok: false, text: "Claude Code did not start listening")
    }

    // Dictation belongs to the app it was started in, even if you switch away.
    private var dictating: (app: AXUIElement, name: String, who: Set<pid_t>)?

    /// Presses the menu item only if dictation is still on; macOS can end it by itself,
    /// and pressing then would start it again.
    @discardableResult
    /// Says "stopped" only once dictation has let go of the microphone. Until then it still counts as
    /// listening, so the next tap stops it again instead of starting a new one.
    private func stopDictation() -> Outcome {
        let who = (dictating?.who ?? []).union(Mic.dictation)
        func off(_ seconds: Double) -> Bool { Mic.wait(seconds) { who.isDisjoint(with: Mic.users) } }
        func done() -> Outcome { dictating = nil; return Outcome(ok: true, text: "Stopped listening") }
        if off(0) { return done() }
        // Pressing the menu again, or a simulated Esc, does not end dictation on macOS 27. Leaving the text box does.
        if FocusBreak.run(until: { off(0) }) { log("  dictation ended by leaving the text box"); return done() }
        log("  leaving the text box did not end dictation, switching apps")
        let front = NSWorkspace.shared.frontmostApplication
        NSApp.activate()
        let ended = Mic.wait(1.2) { RunLoop.current.run(until: Date().addingTimeInterval(0.05)); return off(0) }
        front?.activate()
        log("  switching apps \(ended ? "ended it" : "did not end it either")")
        return ended ? done() : Outcome(ok: false, text: "Still listening. Click your mouse to stop")
    }

    /// Puts the cursor in the message box and waits until it is there. An app that has just come to the front
    /// can ignore the first request.
    private func placeCursor(_ ax: AXUIElement, _ name: String) -> AXUIElement? {
        func inBox() -> AXUIElement? {
            AX.element(ax, kAXFocusedUIElementAttribute).flatMap { AX.boxRoles.contains(AX.text($0, kAXRoleAttribute)) ? $0 : nil }
        }
        if let f = inBox() { return f }
        guard let w = AX.element(ax, kAXFocusedWindowAttribute), let b = AX.scan(in: [w]).boxes.last else {
            log("  \(name): no message box found")
            return AX.element(ax, kAXFocusedUIElementAttribute)
        }
        let end = Date().addingTimeInterval(1)
        repeat {
            let code = AXUIElementSetAttributeValue(b, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            usleep(120_000)
            if let f = inBox() { return f }
            if Date() >= end { log("  \(name): the cursor did not go into the message box (\(code.rawValue))") }
        } while Date() < end
        return AX.element(ax, kAXFocusedUIElementAttribute)
    }

    private func dictate(_ ax: AXUIElement, _ name: String) -> Outcome {
        guard AXIsProcessTrusted() else { return Outcome(ok: false, text: "Allow The AiThing in Accessibility settings on your Mac") }
        if recordingNow { return stopDictation() }
        dictating = nil
        guard let item = AX.dictationItem(ax) else { return Outcome(ok: false, text: "\(name) has no Dictation menu") }
        // macOS ignores Start Dictation unless the cursor is in a text box.
        var focused = placeCursor(ax, name)
        let others = Mic.users   // a call may be using the microphone too
        for attempt in 1...2 {
            guard AX.press(item) else { break }
            if Mic.wait(1.5, { !Mic.users.subtracting(others).isEmpty }) {
                log("  dictation on (try \(attempt), focus was \(focused.map { AX.text($0, kAXRoleAttribute) } ?? "nothing"))")
                dictating = (ax, name, Mic.users.subtracting(others))
                looked = Date(); seen = true
                return Outcome(ok: true, text: "Listening in \(name)")
            }
            log("  microphone did not turn on (try \(attempt), focus was \(focused.map { AX.text($0, kAXRoleAttribute) } ?? "nothing"))")
            if attempt == 1 { focused = placeCursor(ax, name) }
        }
        return Outcome(ok: false, text: "Dictation did not start. Click in \(name)'s message box and try again")
    }
}

/// Takes the keyboard focus for a moment with an invisible window. The front app stays in front and gets its cursor back.
enum FocusBreak {
    private final class Panel: NSPanel { override var canBecomeKey: Bool { true } }

    static func run(until done: () -> Bool) -> Bool {
        let p = Panel(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isReleasedWhenClosed = false
        p.alphaValue = 0
        p.level = .statusBar
        p.makeKeyAndOrderFront(nil)
        var ok = false
        let end = Date().addingTimeInterval(1.5)
        repeat { RunLoop.current.run(until: Date().addingTimeInterval(0.05)); ok = done() } while !ok && Date() < end
        p.orderOut(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        return ok
    }
}

/// Which programs are recording right now, as macOS reports it.
enum Mic {
    static func wait(_ seconds: Double, _ ok: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !ok() { if Date() > end { return false }; usleep(50_000) }
        return true
    }

    static var users: Set<pid_t> { Set(recording().map(\.pid)) }

    /// macOS Dictation itself, however it was started.
    static var dictation: Set<pid_t> { Set(recording().filter { $0.id == "com.apple.inputmethod.ironwood" }.map(\.pid)) }

    private static func address(_ s: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    /// One quick question first: is the microphone running at all? Asking about every program is slower.
    static var anyone: Bool {
        var a = address(kAudioHardwarePropertyDefaultInputDevice), d = AudioObjectID(0), v: UInt32 = 0, n = UInt32(4)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &n, &d) == noErr, d != 0 else { return true }
        a = address(kAudioDevicePropertyDeviceIsRunningSomewhere)
        n = 4
        return AudioObjectGetPropertyData(d, &a, 0, nil, &n, &v) != noErr || v != 0
    }

    static func recording(all everyone: Bool = false) -> [(pid: pid_t, id: String)] {
        guard everyone || anyone else { return [] }
        var a = address(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr else { return [] }
        var all = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &all) == noErr else { return [] }
        return all.compactMap { o in
            var on = address(kAudioProcessPropertyIsRunningInput), v: UInt32 = 0, n = UInt32(4)
            guard AudioObjectGetPropertyData(o, &on, 0, nil, &n, &v) == noErr, v != 0 else { return nil }
            var who = address(kAudioProcessPropertyPID), pid: pid_t = 0
            n = 4
            guard AudioObjectGetPropertyData(o, &who, 0, nil, &n, &pid) == noErr else { return nil }
            var name = address(kAudioProcessPropertyBundleID), s: Unmanaged<CFString>?
            n = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            _ = AudioObjectGetPropertyData(o, &name, 0, nil, &n, &s)
            return (pid, (s?.takeRetainedValue() as String?) ?? "")
        }
    }
}

/// Lists control names and text lengths, never what you wrote.
func inspect() {
    for (name, all) in [("quick", false), ("full", true)] {
        let ms = (0..<5).map { _ in let t = Date(); _ = Mic.recording(all: all); return String(Int(Date().timeIntervalSince(t) * 1000)) }
        log("microphone check, \(name): \(ms.joined(separator: ", ")) ms")
    }
    if !NSRunningApplication.runningApplications(withBundleIdentifier: TerminalApp.bundle).isEmpty {
        let t = Date()
        if let s = TerminalApp.text(), let app = Config.standard.apps.first(where: { $0.id == "terminal" }) {
            log("Terminal: read \(s.count) characters in \(Int(Date().timeIntervalSince(t) * 1000)) ms")
            for (act, rules) in app.actions.sorted(by: { $0.key < $1.key }) {
                let r = rules.first { $0.when.map { Match.regex($0, Match.tail(s)) } ?? true }
                log("  \(act) would: \(r.map { $0.say ?? ($0.voice == true ? "Claude Code voice" : "dictation") } ?? "nothing")")
            }
        }
    }
    log("inspect: accessibility allowed: \(AXIsProcessTrusted())")
    for id in ["com.apple.Terminal", "com.meta.endo", "com.openai.codex", "com.anthropic.claudefordesktop"] {
        guard let p = NSRunningApplication.runningApplications(withBundleIdentifier: id).first else { continue }
        let ax = AX.app(p.processIdentifier)
        if id == "com.apple.Terminal" {
            for q in NSRunningApplication.runningApplications(withBundleIdentifier: id) {
                let e = AX.app(q.processIdentifier)
                for name in [kAXRoleAttribute, kAXMenuBarAttribute, kAXWindowsAttribute, kAXFocusedWindowAttribute, kAXFocusedUIElementAttribute] {
                    var v: CFTypeRef?
                    let t = Date(), code = AXUIElementCopyAttributeValue(e, name as CFString, &v)
                    log("  pid \(q.processIdentifier) \(name): \(code.rawValue) in \(Int(Date().timeIntervalSince(t) * 1000)) ms, \((v as? [AnyObject])?.count ?? (v == nil ? 0 : 1)) item(s)")
                }
            }
        }
        let tops = AX.element(ax, kAXMenuBarAttribute).map(AX.children) ?? []
        let edit = tops.first { ["Edit", "编辑"].contains(AX.text($0, kAXTitleAttribute)) }
        log("\(id): \(tops.count) menus, dictation item found: \(AX.dictationItem(ax) != nil), Edit: "
            + (edit.map { AX.children($0).flatMap(AX.children).map { AX.text($0, kAXTitleAttribute) }.filter { !$0.isEmpty }.joined(separator: " | ") } ?? "missing"))
    }
    for a in Config.standard.apps where a.overlay != true && a.id != "terminal" {
        guard let p = a.bundleIds.lazy.flatMap({ NSRunningApplication.runningApplications(withBundleIdentifier: $0) }).first else { continue }
        let how = AX.wake(p.processIdentifier)
        usleep(2_000_000)
        let ax = AX.app(p.processIdentifier)
        let f = AX.element(ax, kAXFocusedUIElementAttribute)
        log("== \(a.name) [\(how)], hidden \(p.isHidden): focus is \(f.map { AX.text($0, kAXRoleAttribute) } ?? "nothing")")
        guard let w = AX.element(ax, kAXFocusedWindowAttribute) ?? AX.element(ax, kAXMainWindowAttribute) else { log("  no window"); continue }
        var r = AX.scan(in: [w], seconds: 4)
        if r.buttons.isEmpty { usleep(3_000_000); r = AX.scan(in: [w], seconds: 4) }
        for b in r.boxes { log("  box with \(AX.draft(b).count) characters") }
        log("  window has \(AX.children(w).count) children, minimized \(AX.get(w, kAXMinimizedAttribute) as? Bool ?? false), subrole \(AX.text(w, kAXSubroleAttribute))")
        if r.buttons.isEmpty {
            func outline(_ e: AXUIElement, _ d: Int) {
                let c = AX.children(e)
                log(String(repeating: " ", count: d * 2 + 2) + AX.text(e, kAXRoleAttribute) + " \(c.count)")
                if d < 9 { c.prefix(4).forEach { outline($0, d + 1) } }
            }
            outline(w, 0)
        }
        let names = r.buttons.flatMap(\.1)
        let known = names.filter { Match.regex("(?i)send|submit|stop|voice|mic|dictat|allow|approve|deny|发送", $0) && $0.count < 40 }
        log("  \(names.count) buttons; relevant: \(known)")
    }
}
