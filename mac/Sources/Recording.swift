import AppKit
import ApplicationServices
import CoreAudio

/// Starting and stopping your voice: Claude Code's own, or macOS Dictation.
extension Actor {
    /// True only while a microphone is really on for something The AiThing started.
/// For the light: cheap enough to ask all the time. The full look happens every 2 seconds at most.
    var listening: Bool {
        if space.isDown || overlayHears { return true }
        guard let d = dictating, Mic.anyone else { return false }
        if Date().timeIntervalSince(looked) > 2 { looked = Date(); seen = !d.who.isDisjoint(with: Mic.users) }
        return seen
    }

    /// For a tap: a fresh look, which also notices dictation you started on the Mac.
    var recordingNow: Bool { !Mic.dictation.isEmpty || !(dictating?.who ?? []).isDisjoint(with: Mic.users) }

    func stopAudio() -> Outcome {
        take = nil
        if space.isDown { space.stop(); return Outcome(ok: true, text: "Stopped listening") }
        if let o = hush() { return o }
        return stopDictation()
    }

    func claudeVoice() -> Outcome {
        if space.isDown { return stopAudio() }
        guard ClaudeCode.voiceOn else { return Outcome(ok: false, text: "Type /voice in Claude Code once to turn on voice") }
        let was = screen.flatMap(Waiting.draft)
        space.start(in: pid)
        take = was.map { Take(pid: pid, was: $0, terminal: true, box: nil) }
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

    /// Presses the menu item only if dictation is still on; macOS can end it by itself,
    /// and pressing then would start it again.
    @discardableResult
    /// Says "stopped" only once dictation has let go of the microphone. Until then it still counts as
    /// listening, so the next tap stops it again instead of starting a new one.
    func stopDictation() -> Outcome {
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
    func placeCursor(_ ax: AXUIElement, _ name: String) -> AXUIElement? {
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

    func dictate(_ ax: AXUIElement, _ name: String) -> Outcome {
        guard AXIsProcessTrusted() else { return Outcome(ok: false, text: "Allow The AiThing in Accessibility settings on your Mac") }
        if recordingNow { return stopDictation() }
        dictating = nil
        guard let item = AX.dictationItem(ax) else { return Outcome(ok: false, text: "\(name) has no Dictation menu") }
        // macOS ignores Start Dictation unless the cursor is in a text box.
        var focused = placeCursor(ax, name)
        let was = focused.map { Waiting.bare(AX.draft($0)) } ?? ""
        take = nil
        let others = Mic.users   // a call may be using the microphone too
        for attempt in 1...2 {
            guard AX.press(item) else { break }
            if Mic.wait(1.5, { !Mic.users.subtracting(others).isEmpty }) {
                log("  dictation on (try \(attempt), focus was \(focused.map { AX.text($0, kAXRoleAttribute) } ?? "nothing"))")
                dictating = (ax, name, Mic.users.subtracting(others))
                var p: pid_t = 0
                if let f = focused, AX.boxRoles.contains(AX.text(f, kAXRoleAttribute)), AXUIElementGetPid(ax, &p) == .success {
                    take = Take(pid: p, was: was, terminal: false, box: f)
                }
                looked = Date(); seen = true
                return Outcome(ok: true, text: "Listening in \(name)")
            }
            log("  microphone did not turn on (try \(attempt), focus was \(focused.map { AX.text($0, kAXRoleAttribute) } ?? "nothing"))")
            if attempt == 1 { focused = placeCursor(ax, name) }
        }
        return Outcome(ok: false, text: "Dictation did not start. Click in \(name)'s message box and try again")
    }
}

/// What the microphone button of an overlay such as Skydive says about its voice.
enum Ear: Equatable {
    case off, starting, on, unavailable, hidden
    static let start = ["Speak to Skydive", "Unmute microphone"], mute = ["Mute microphone"], cancel = ["Cancel voice connection"]

    /// `mic` is whether macOS says the app is recording. It decides only when no button is known.
    static func judge(_ buttons: [String], start: [String] = start, mic: Bool) -> Ear {
        if Match.best(mute, in: buttons) != nil { return .on }
        if Match.best(cancel + ["Starting voice"], in: buttons) != nil { return .starting }
        if Match.best(start, in: buttons) != nil { return .off }
        if Match.best(["Voice unavailable"], in: buttons) != nil { return .unavailable }
        return mic ? .on : .hidden
    }
}

/// Talking to an overlay. Its global shortcut ignores keys from other apps, so this presses its microphone button.
extension Actor {
    private func look(_ pid: pid_t, _ start: [String]) -> (ear: Ear, buttons: [(AXUIElement, String)]) {
        let windows = AX.children(AX.app(pid)).filter { AX.text($0, kAXRoleAttribute) == kAXWindowRole }
        let b = AX.buttons(in: windows).flatMap { e in e.1.map { (e.0, $0) } }
        let now = Ear.judge(b.map(\.1), start: start, mic: Mic.users.contains(pid))
        ear = (Date(), now == .on)
        return (now, b)
    }

    private func click(_ names: [String], _ b: [(AXUIElement, String)]) -> Bool {
        Match.best(names, in: b.map(\.1)).map { AX.press(b[$0].0) } ?? false
    }

    private var overlay: (app: AIApp, pid: pid_t, start: [String])? {
        for a in config.apps where a.overlay == true {
            if let n = a.actions["audio"]?.first?.click, let p = running(a) { return (a, p.processIdentifier, n) }
        }
        return nil
    }

    /// For the light. Looks every 2 seconds at most, and only while a microphone is on.
    var overlayHears: Bool {
        guard Mic.anyone else { ear.on = false; return false }
        if Date().timeIntervalSince(ear.at) > 2 {
            ear = (Date(), false)
            if let o = overlay { _ = look(o.pid, o.start) }
        }
        return ear.on
    }

    func talk(_ names: [String], _ app: AIApp, _ proc: NSRunningApplication) -> Outcome {
        let pid = proc.processIdentifier
        var now = look(pid, names)
        if now.ear == .on { return hush() ?? Outcome(ok: true, text: "Stopped listening") }
        if now.ear == .hidden, let url = proc.bundleURL {
            NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, e in
                if let e { log("could not open \(app.name): \(e.localizedDescription)") }
            }
            _ = Mic.wait(2) { now = look(pid, names); return now.ear != .hidden }
            // It may start to listen by itself when it opens. Pressing then would cancel that.
            if now.ear == .off { _ = Mic.wait(0.6) { now = look(pid, names); return now.ear != .off } }
        }
        if now.ear == .off {
            guard click(names, now.buttons) else { return Outcome(ok: false, text: "\(app.name) refused the click") }
            _ = Mic.wait(2.5) { now = look(pid, names); return now.ear == .on || now.ear == .unavailable }
        }
        switch now.ear {
        case .on: return Outcome(ok: true, text: "Listening in \(app.name)")
        case .starting: return Outcome(ok: true, text: "\(app.name) is starting to listen")
        case .unavailable: return Outcome(ok: false, text: "Voice is unavailable in \(app.name)")
        case .hidden: return Outcome(ok: false, text: "\(app.name) did not show its microphone button")
        case .off: return Outcome(ok: false, text: "\(app.name) did not start listening")
        }
    }

    /// Turns off the overlay's microphone, or gives up a voice that is still starting. nil if it does not hear you.
    func hush() -> Outcome? {
        guard let o = overlay else { return nil }
        var now = look(o.pid, o.start)
        guard now.ear == .on || now.ear == .starting else { return nil }
        if click(now.ear == .on ? Ear.mute : Ear.cancel, now.buttons),
           Mic.wait(1.5, { now = look(o.pid, o.start); return now.ear != .on && now.ear != .starting }) {
            return Outcome(ok: true, text: "Stopped listening")
        }
        log("  \(o.app.name): could not mute it. Buttons: \(now.buttons.map(\.1).filter { $0.count < 40 })")
        return Outcome(ok: false, text: "\(o.app.name) is still listening. Press Stop to end it")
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
