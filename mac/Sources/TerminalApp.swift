import AppKit

/// Apple's Terminal refuses Accessibility, so its text is read with AppleScript instead.
enum TerminalApp {
    static let bundle = "com.apple.Terminal"
    // History, not the visible part, so scrolling up cannot bring back an old question.
    private static func make(_ what: String) -> NSAppleScript? {
        NSAppleScript(source: """
        with timeout of 3 seconds
            tell application "Terminal" to get \(what) of selected tab of front window
        end timeout
        """)
    }
    private static let history = make("history"), visible = make("contents")
    private static var lastError = 0

    static func text(visibleOnly: Bool = false) -> String? {
        var e: NSDictionary?
        guard let r = (visibleOnly ? visible : history)?.executeAndReturnError(&e).stringValue else {
            let n = e?[NSAppleScript.errorNumber] as? Int ?? -1
            if n != lastError { log("  Terminal text: error \(n)"); lastError = n }
            return nil
        }
        lastError = 0
        return r
    }

    /// Asks for permission up front, off the main thread because it waits for the answer.
    static func askPermission() {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty else { return }
        DispatchQueue.global().async {
            let target = NSAppleEventDescriptor(bundleIdentifier: bundle)
            let r = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, true)
            DispatchQueue.main.async { log("Terminal permission: \(r) (0 is allowed)") }
        }
    }
}

/// Holds Space for Claude Code's push-to-talk, the way a finger would.
final class HeldSpace {
    private var timer: Timer?
    private var until = Date()
    var isDown: Bool { timer != nil }

    func start(in pid: pid_t) {
        stop()
        until = Date().addingTimeInterval(60)
        key(down: true, again: false)
        let t = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in
            guard let self else { return }
            // Never type spaces into another app.
            if NSWorkspace.shared.frontmostApplication?.processIdentifier != pid || Date() > self.until { return self.stop() }
            self.key(down: true, again: true)
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        guard let t = timer else { return }
        t.invalidate()
        timer = nil
        key(down: false, again: false)
    }

    private func key(down: Bool, again: Bool) {
        let e = CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: down)
        e?.flags = []
        if again { e?.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        e?.post(tap: .cghidEventTap)
    }
}

enum ClaudeCode {
    static var voiceOn: Bool {
        let f = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
        guard let d = try? Data(contentsOf: f), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let v = j["voice"] as? [String: Any] else { return false }
        return v["enabled"] as? Bool == true && v["mode"] as? String != "tap"
    }
}

/// Finds out whether a terminal is waiting for words. At a shell prompt it is not: "yes" is a command there.
enum Waiting {
    case box        // the message box of Claude Code or Codex
    case question   // a program that ended its last line with a question
    case nothing

    static func at(_ screen: String) -> Waiting {
        let t = Match.tail(screen)
        if choosing(t) { return .nothing }   // Return would accept the marked choice
        if Match.regex(#"(?i)(\? for shortcuts|shift\+tab to cycle|context left)"#, t) { return box(t) == nil ? .nothing : .box }
        return Match.regex(#"(?i)(\?|[(\[]yes/no[^)\]]*[)\]]\s*[?:]?)\s*\z"#, Match.tail(screen, lines: 1)) ? .question : .nothing
    }

    static func choosing(_ screen: String) -> Bool { Match.regex(#"(?m)^[\s│|]*[❯›>]\s*\d\.\s"#, Match.tail(screen)) }

    /// What is written in the message box.
    static func box(_ screen: String) -> String? {
        guard let line = Match.tail(screen).split(separator: "\n").last(where: { Match.regex(#"^[\s│|]*[❯›>]"#, String($0)) }),
              let mark = line.firstIndex(where: { "❯›>".contains($0) }) else { return nil }
        return line[line.index(after: mark)...].trimmingCharacters(in: CharacterSet(charactersIn: "│|").union(.whitespaces))
    }
}
