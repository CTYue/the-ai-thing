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

    private static let tty = make("tty")

    /// What is running in the front window, as macOS knows it. The screen can look like anything.
    static func program() -> Program {
        guard let t = tty?.executeAndReturnError(nil).stringValue, t.hasPrefix("/dev/tty") else { return .unknown }
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-t", String(t.dropFirst(5)), "-o", "stat=,comm="]
        p.standardOutput = out
        do { try p.run() } catch { log("  could not list programs: \(error.localizedDescription)"); return .unknown }
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return Program.of(String(decoding: d, as: UTF8.self))
    }

    /// Asks for permission up front, off the main thread because it waits for the answer.
    /// 0 is allowed, -1743 is refused. macOS cannot tell while Terminal is closed. Not on the main thread: it can be slow.
    static func permission() -> OSStatus {
        AEDeterminePermissionToAutomateTarget(NSAppleEventDescriptor(bundleIdentifier: bundle).aeDesc, typeWildCard, typeWildCard, false)
    }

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
        Keys.deliver(e)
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

enum Program {
    case claude, codex
    case prompt     // the shell itself, waiting for a command
    case unknown    // something else, or a session on another computer: only the screen can tell

    /// Reads `ps -o stat=,comm=`. A plus marks what is in front; a login shell's name starts with a dash.
    static func of(_ ps: String) -> Program {
        let front = ps.split(separator: "\n").compactMap { l -> String? in
            let p = l.split(separator: " ", maxSplits: 1).map(String.init)
            return p.count == 2 && p[0].contains("+") ? (p[1].trimmingCharacters(in: .whitespaces) as NSString).lastPathComponent : nil
        }
        if front.contains("claude") { return .claude }
        if front.contains("codex") { return .codex }
        return !front.isEmpty && front.allSatisfy { $0.hasPrefix("-") } ? .prompt : .unknown
    }
}

/// Finds out whether a terminal is waiting for words. At a shell prompt it is not: "yes" is a command there.
enum Waiting {
    case box        // the message box of Claude Code or Codex
    case question   // a program that ended its last line with a question
    case nothing

    static func at(_ screen: String, _ program: Program = .unknown) -> Waiting {
        if program == .prompt { return .nothing }
        let t = Match.tail(screen)
        if choosing(t) { return .nothing }   // Return would accept the marked choice
        if Match.regex("(?i)(\(Config.claudeBox)|context left)", t) { return box(t) == nil ? .nothing : .box }
        if program == .claude { return ruled(screen) ? .box : .nothing }
        return Match.regex(#"(?i)(\?|[(\[]yes/no[^)\]]*[)\]]\s*[?:]?)\s*\z"#, Match.tail(screen, lines: 1)) ? .question : .nothing
    }

    /// Your own message can start with a number too, like "3. The last one". It sits right between the box's two
    /// long lines, while a choice always has its question or another choice above it.
    static func numbered(_ screen: String) -> Bool {
        let l = Match.tail(screen, lines: 40).components(separatedBy: "\n")
        guard let i = l.lastIndex(where: isMark), i > 0, isRule(l[i - 1]), l[(i + 1)...].contains(where: isRule) else { return false }
        return Match.regex(#"^[\s│|]*[❯›>]\s*\d\.\s"#, l[i])
    }

    static func choosing(_ screen: String) -> Bool { !numbered(screen) && Match.regex(#"(?m)^[\s│|]*[❯›>]\s*\d\.\s"#, Match.tail(screen)) }

    private static func isMark(_ l: String) -> Bool { Match.regex(#"^[\s│|]*[❯›>]"#, l) }
    private static func isRule(_ l: String) -> Bool { Match.regex(#"─{20,}"#, l) }

    /// Your earlier messages start with the same mark, but only the box has a long line right above it.
    private static func ruled(_ screen: String) -> Bool {
        let l = Match.tail(screen, lines: 40).components(separatedBy: "\n")
        guard let i = l.lastIndex(where: isMark), i > 0 else { return false }
        return isRule(l[i - 1])
    }

    /// Everything written in the message box, without spaces: where a long line wraps depends on the window.
    static func draft(_ screen: String) -> String? {
        let l = Match.tail(screen, lines: 40).components(separatedBy: "\n")
        guard let i = l.lastIndex(where: isMark), let mark = l[i].firstIndex(where: { "❯›>".contains($0) }) else { return nil }
        let rest = l[(i + 1)...].prefix { !isRule($0) && !Match.regex(#"(?i)\? for shortcuts|context left"#, $0) }
        return bare(([String(l[i][l[i].index(after: mark)...])] + rest).joined())
    }

    static func bare(_ s: String) -> String { String(s.filter { !$0.isWhitespace && $0 != "│" && $0 != "|" }) }

    /// How many characters were added in one place. nil if the old text is not all still there.
    static func added(_ was: String, _ now: String) -> Int? {
        let a = Array(was), b = Array(now)
        guard b.count >= a.count else { return nil }
        var i = 0, j = 0
        while i < a.count, a[i] == b[i] { i += 1 }
        while j < a.count - i, a[a.count - 1 - j] == b[b.count - 1 - j] { j += 1 }
        return i + j == a.count ? b.count - a.count : nil
    }

    /// What is written in the first line of the message box.
    static func box(_ screen: String) -> String? {
        guard let line = Match.tail(screen).split(separator: "\n").last(where: { Match.regex(#"^[\s│|]*[❯›>]"#, String($0)) }),
              let mark = line.firstIndex(where: { "❯›>".contains($0) }) else { return nil }
        return line[line.index(after: mark)...].trimmingCharacters(in: CharacterSet(charactersIn: "│|").union(.whitespaces))
    }
}
