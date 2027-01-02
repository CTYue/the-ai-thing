import AppKit
import ApplicationServices

struct Outcome { var ok: Bool; var text: String }

/// Decides what a press does: which app it is for, and which rule applies.
final class Actor {
    var config: Config
    var asking: (() -> Set<String>)?
    var locked: String?          // app id chosen by a tap; nil follows the front app
    let dryRun = ProcessInfo.processInfo.environment["AITHING_DRY_RUN"] != nil
    init(_ c: Config) { config = c }

    // Shared by the files that add to this class: Sending, Deleting and Recording.
    var pid: pid_t = 0
    var screen: String?      // Terminal's text for the current press
    var program = Program.unknown
    let space = HeldSpace()

    var looked = Date.distantPast, seen = false
    var ear = (at: Date.distantPast, on: false)   // whether an overlay such as Skydive hears you

    // A written message goes only after a second No, and only if it has not changed since the first.
    var doomed: (app: String, text: String, until: Date)?
    var emptiedAt = Date.distantPast

    /// Where the recording's words are going, and what was there before.
    struct Take { var pid: pid_t, was: String, terminal: Bool, box: AXUIElement? }
    var take: Take?

    // Dictation belongs to the app it was started in, even if you switch away.
    var dictating: (app: AXUIElement, name: String, who: Set<pid_t>)?

    func running(_ a: AIApp) -> NSRunningApplication? {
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

    /// Where an app is on this Mac, if it is installed. Looked up again after half a minute.
    private var places: [String: (url: URL?, at: Date)] = [:]
    func place(_ a: AIApp) -> URL? {
        if let p = places[a.id], Date().timeIntervalSince(p.at) < 30 { return p.url }
        let u = a.bundleIds.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
        places[a.id] = (u, Date())
        return u
    }

    /// The row on the Car Thing: every open app, then closed ones while there is room, always in the same order.
    static func row(_ apps: [AIApp], open: Set<String>, installed: (AIApp) -> Bool, room: Int = 7) -> [AIApp] {
        var left = room - apps.filter { open.contains($0.id) }.count
        return apps.filter { a in
            if open.contains(a.id) { return true }
            guard left > 0, installed(a) else { return false }
            left -= 1
            return true
        }
    }
    func row() -> [(app: AIApp, process: NSRunningApplication?)] {
        let now = Dictionary(open().map { ($0.app.id, $0.process) }, uniquingKeysWith: { a, _ in a })
        return Self.row(config.apps, open: Set(now.keys), installed: { place($0) != nil }).map { ($0, now[$0.id]) }
    }

    /// The chosen app, if it is not open or still opening.
    func closedTarget() -> AIApp? { target().flatMap { running($0) == nil ? $0 : nil } }

    /// "auto" follows the front app. A closed app can be chosen too, because the tap opens it.
    func pick(_ id: String) {
        if id == "auto" { locked = nil } else if row().contains(where: { $0.app.id == id }) { locked = id }
    }

    /// Presses must not stay aimed at an app that has just quit. One chosen while it was closed stays chosen.
    func quit(_ bundle: String?) {
        if let bundle, let a = target(), a.id == locked, a.bundleIds.contains(bundle), running(a) == nil { locked = nil }
    }

    /// An app hidden in Edit Buttons cannot stay chosen.
    func forgetHidden() { if let l = locked, !config.apps.contains(where: { $0.id == l }) { locked = nil } }

    /// A tap on an icon opens that app, or brings it to the front with a window if it is open already.
    /// `failed` gets the reason, on the main thread.
    func show(_ id: String, failed: @escaping (String) -> Void) {
        guard !dryRun, let a = row().first(where: { $0.app.id == id }), a.app.overlay != true || a.process == nil else { return }   // an open overlay is always in front
        guard let url = a.process?.bundleURL ?? place(a.app) else { return failed("\(a.app.name) is not on this Mac") }
        let name = a.app.name
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, e in
            guard let e else { return }
            log("could not open \(name): \(e.localizedDescription)")
            DispatchQueue.main.async { failed("Your Mac could not open \(name)") }
        }
    }

    func turn(_ dir: Int) {
        if dir == 0 { locked = nil; return }
        let ids: [String?] = [nil] + open().map(\.app.id)
        let i = ids.firstIndex(of: locked) ?? 0
        locked = ids[(i + dir + ids.count) % ids.count]
    }

    /// An overlay with nothing set for No, such as Skydive. You can give it something under Edit Buttons.
    static func ignoresNo(_ a: AIApp) -> Bool { a.overlay == true && (a.actions["no"] ?? []).isEmpty }

    func perform(_ act: String) -> Outcome {
        if act == "audio_end" { return dryRun ? Outcome(ok: true, text: "Stopped listening") : stopAudio() }
        let here = target()
        if act == "no", let a = here, Self.ignoresNo(a) { return Outcome(ok: true, text: "No does nothing in \(a.name)") }
        // While you are talking, Stop ends the recording and nothing else. The next press stops the AI.
        // In an overlay such as Skydive, Stop always stops the AI.
        if act == "stop", here?.overlay != true, !dryRun, space.isDown || recordingNow { return stopAudio() }
        // No throws the recording away, unless this app is asking something: then it stops it and answers no.
        if act == "no", !dryRun, space.isDown || recordingNow {
            if let id = target()?.id, asking?().contains(id) == true {
                let o = stopAudio()
                guard o.ok else { return o }
            } else { return discard() }
        }
        if act != "no" { doomed = nil }
        if act == "no", justEmptied, !(asking?().contains(here?.id ?? "") ?? false) { return Outcome(ok: true, text: "Already deleted") }
        // Another app is asking: show its question first. Only the next Yes or No answers it.
        if act == "yes" || act == "no", !dryRun, !(asking?().contains(here?.id ?? "") ?? false),
           let a = open().first(where: { o in asking?().contains(o.app.id) == true && !(act == "no" && Self.ignoresNo(o.app)) }) {
            let id = a.app.id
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
        guard let proc = running(app) else { return Outcome(ok: false, text: "\(app.name) is not open. Tap its icon to open it") }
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
        program = .unknown
        if proc.bundleIdentifier == TerminalApp.bundle {
            guard let t = TerminalApp.text() else {
                return Outcome(ok: false, text: "Allow The AiThing to control Terminal: Privacy & Security, Automation")
            }
            screen = t
            program = TerminalApp.program()
            if act == "send", program == .claude || program == .codex {
                if Waiting.choosing(t) { return Outcome(ok: false, text: "Answer the question with Yes or No") }
                return Waiting.at(t, program) == .box ? sendBox(t, app) : Outcome(ok: false, text: "The message box is not showing")
            }
            // The rules below would take "1. Yes" in your own message for a choice.
            if act == "yes" || act == "no", Waiting.numbered(t), let o = answer(act, app, ax) { return o }
        }
        if app.overlay != true { waitUntilReadable(ax, proc.processIdentifier, app) }
        if act == "audio", app.overlay == true, let names = app.actions[act]?.first?.click { return talk(names, app, proc) }
        for r in act == "no" ? noRules(app, ax) : app.actions[act] ?? [] { if let o = run(r, app, ax) { return o } }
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
        // What is running beats what the screen looks like.
        if program == .prompt, r.voice == true || r.keys == ["return"] || r.keys == ["escape"] { return nil }
        if program == .claude || program == .codex, r.keys == ["ctrl+c"] { return nil }   // twice would quit it
        if r.voice == true, program == .claude { return claudeVoice() }
        if r.voice == true, program == .codex { return nil }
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
                guard empty else {
                    guard word.lowercased() == "no" else { return Outcome(ok: false, text: "There is a message in the box. Press the dial to send it") }
                    let text = AX.draft(box)
                    guard doomed(app, text) else { return doom(app, text) }
                    guard hasCursor(box, ax) else { return Outcome(ok: false, text: "Click in the message box, then press No twice") }
                    return self.empty(box, ax) ? emptied("Deleted your message") : Outcome(ok: false, text: "\(app.name) did not delete your message")
                }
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
}
