import Foundation

/// One way to carry out a key press. The first rule that applies wins.
struct Rule: Codable {
    var when: String?       // regex on the last lines of visible text; skipped if it does not match
    var click: [String]?    // press the first enabled button with one of these labels
    var keys: [String]?     // send key combinations, e.g. "return", "ctrl+c"
    var dictation: Bool?    // Edit > Start Dictation
    var voice: Bool?        // hold Space for Claude Code's own voice input
    var reply: String?      // send this word if the text box is empty
    var answer: String?     // type this word in a terminal, only where something is waiting for words
    var sendDraft: Bool?    // press Return if the text box has text
    var say: String?        // message shown on the Car Thing
}

struct AIApp: Codable {
    var id: String
    var name: String
    var bundleIds: [String]
    var icon: String?       // picture shown on the Car Thing, as a file path
    var overlay: Bool?      // floats above other apps, so never bring it to the front
    var actions: [String: [Rule]]
}

struct Config: Codable {
    var apps: [AIApp]

    /// Takes along the folder from before the project was renamed.
    private static func moved() -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config"), new = home.appendingPathComponent("the-ai-thing")
        let old = home.appendingPathComponent("ai-keys"), f = FileManager.default
        if !f.fileExists(atPath: new.path), f.fileExists(atPath: old.path) {
            if CommandLine.arguments.contains("--self-test") { return old }   // tests change nothing of yours
            do { try f.moveItem(at: old, to: new) } catch { log("could not rename the settings folder: \(error.localizedDescription)"); return old }
        }
        return new
    }
    static let folder = ProcessInfo.processInfo.environment["AITHING_CONFIG"].map { URL(fileURLWithPath: $0) }
        ?? moved()
    static let file = folder.appendingPathComponent("config.json")

    /// The original buttons. Only people who write their own rules have a config.json.
    static func original() throws -> Config {
        guard FileManager.default.fileExists(atPath: file.path) else { return standard }
        return try JSONDecoder().decode(Config.self, from: Data(contentsOf: file))
    }

    static func load() throws -> Config { try Choices.load().applied(to: original()) }

    // "Always allow" and "Allow for this session" are deliberately absent: one tap approves one thing.
    static let yes = ["Allow once", "Allow", "Approve", "Approve once",
                      "Yes", "Yes, allow", "Yes, proceed", "Accept", "Confirm", "Continue", "允许", "批准", "确认", "继续"]
    static let no = ["Deny", "Reject", "Decline", "Don't allow", "No", "Skip", "Cancel", "拒绝", "不允许", "取消"]
    // Claude Code's bottom line changes with what it is doing, so its message box counts too: a line between
    // two long rules, with only indented lines below. At a shell prompt the last line is not indented.
    static let claudeBox = #"\? for shortcuts|shift\+tab to cycle|[⏵⏸]+ [a-z ]+ on ·|↓ to manage|─{20,}\s*\n[\s│|]*[❯›>][^\n]*\n(?:[^\n]*\n){0,8}?─{20,}[─\s]*?(?:\n {2}[^\n]*)*\s*\z"#
    static let claudeCode = "(?i)(\(claudeBox))"
    static let send = ["Send", "Send message", "Send prompt", "Submit", "发送", "发送消息"]
    static let stop = ["Stop response", "Stop generating", "Stop streaming", "Stop", "Interrupt", "停止"]

    static func chat(_ id: String, _ name: String, _ bundle: String) -> AIApp {
        AIApp(id: id, name: name, bundleIds: [bundle], actions: [
            "audio": [Rule(dictation: true)],
            "yes": [Rule(click: yes), Rule(reply: "Yes")],
            "send": [Rule(sendDraft: true)],
            "no": [Rule(click: no), Rule(reply: "No")],
            "stop": [Rule(click: stop), Rule(keys: ["escape"], say: "Sent Esc")],
        ])
    }

    /// Muse saves the current look of your assistant here.
    static let muse: AIApp = {
        var a = chat("muse", "Muse", "com.meta.endo")
        a.icon = "~/Library/Application Support/Hatch/AvatarCache/avatar_image.webp"
        return a
    }()

    static let standard = Config(apps: [
        chat("claude", "Claude", "com.anthropic.claudefordesktop"),
        chat("chatgpt", "ChatGPT", "com.openai.codex"),
        muse,
        AIApp(id: "skydive", name: "Skydive", bundleIds: ["com.openai.codex"], overlay: true, actions: [
            "audio": [Rule(keys: ["ctrl+space"], say: "Opened or hid Skydive")],
            "yes": [Rule(click: yes)],
            "no": [Rule(click: ["Stop Skydive", "Cancel", "Stop"])],
            "stop": [Rule(click: ["Stop Skydive", "Stop"]), Rule(keys: ["escape", "escape"], say: "Sent Esc twice")],
        ]),
        AIApp(id: "terminal", name: "Terminal", bundleIds: ["com.apple.Terminal", "com.googlecode.iterm2"], actions: [
            "audio": [Rule(when: claudeCode, voice: true), Rule(dictation: true)],
            "yes": [
                Rule(when: #"(?m)^[\s│|]*[❯›>]\s*\d\.\s*Yes(?!.*(don.t ask|always|all ))"#, keys: ["return"], say: "Approved"),
                Rule(when: #"(?i)(\(y/n\)|\[y/n\])\W*$"#, keys: ["y", "return"], say: "Answered y"),
                Rule(answer: "yes"),
            ],
            // Never while a numbered choice is showing: there, Return would approve it.
            "send": [Rule(when: #"(?is)\A(?!.*[❯›>]\s*\d\.\s).*("# + claudeBox + "|context left)",
                          keys: ["return"], say: "Sent your message")],
            "no": [
                Rule(when: #"(?m)^[\s│|❯›>]*\d\.\s*(Yes|No)\b"#, keys: ["escape"], say: "Declined"),
                Rule(when: #"(?i)(\(y/n\)|\[y/n\])\W*$"#, keys: ["n", "return"], say: "Answered n"),
                Rule(answer: "no"),
            ],
            "stop": [Rule(when: #"(?i)esc to (interrupt|cancel)"#, keys: ["escape"], say: "Interrupted"),
                     // Not in an idle Claude Code or Codex, where a second Ctrl+C quits.
                     Rule(when: #"(?is)\A(?!.*("# + claudeBox + #"|context left|[❯›>]\s*\d\.\s))"#,
                          keys: ["ctrl+c"], say: "Sent Ctrl+C")],
        ]),
    ] + [("cursor", "Cursor", "com.todesktop.230313mzl4w4u92"), ("devin", "Devin", "com.exafunction.windsurf"),
         ("antigravity", "Antigravity", "com.google.antigravity"), ("vscode", "VS Code", "com.microsoft.VSCode")].map {
        // Editors: only press visible buttons. Typing into them could change code.
        AIApp(id: $0.0, name: $0.1, bundleIds: [$0.2], actions: [
            "audio": [Rule(dictation: true)], "yes": [Rule(click: yes)], "no": [Rule(click: no)], "stop": [Rule(click: stop)],
        ])
    })
}

enum Match {
    /// "Allow once ⌘⏎" -> "allow once". Keeps letters of any language, spaces and apostrophes.
    static func normal(_ s: String) -> String {
        let t = s.lowercased().replacingOccurrences(of: "’", with: "'")
        var words = String(t.map { $0.isLetter || $0 == "'" || $0 == "," ? $0 : " " })
            .split(separator: " ").map(String.init)
        while words.count > 1, let w = words.last, ["enter", "return", "esc", "escape"].contains(w) { words.removeLast() }
        return words.joined(separator: " ")
    }

    /// Index of the best label: labels are in order of preference and must match whole.
    static func best(_ labels: [String], in titles: [String]) -> Int? {
        let t = titles.map(normal)
        for l in labels { if let i = t.firstIndex(of: normal(l)) { return i } }
        return nil
    }

    static func tail(_ s: String, lines: Int = 14) -> String {
        s.suffix(12000).split(whereSeparator: \.isNewline).map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.suffix(lines).joined(separator: "\n")
    }

    static func regex(_ p: String, _ s: String) -> Bool {
        s.range(of: p, options: .regularExpression) != nil
    }
}
