import Foundation

/// What you changed in the Edit Buttons window. Only the differences are kept, in buttons.json,
/// so buttons you left alone still get better with updates.
struct Choices: Codable {
    struct App: Codable { var hidden: Bool?; var actions: [String: [Rule]]? }
    var apps: [String: App] = [:]

    static var file: URL { Config.folder.appendingPathComponent("buttons.json") }

    static func load() throws -> Choices {
        guard FileManager.default.fileExists(atPath: file.path) else { return Choices() }
        return try JSONDecoder().decode(Choices.self, from: Data(contentsOf: file))
    }

    func save() throws {
        try FileManager.default.createDirectory(at: Config.folder, withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try e.encode(self).write(to: Self.file, options: .atomic)
    }

    /// The buttons in use: the originals with your changes on top.
    func applied(to c: Config) -> Config {
        Config(apps: c.apps.compactMap { a in
            guard let mine = apps[a.id] else { return a }
            if mine.hidden == true { return nil }
            var a = a
            for (act, rules) in mine.actions ?? [:] where Self.editable(act, a) { a.actions[act] = Self.safe(act, rules) }
            return a
        })
    }

    mutating func set(_ act: String, _ rules: [Rule]?, app id: String) {
        var a = apps[id] ?? App()
        var all = a.actions ?? [:]
        all[act] = rules
        a.actions = all.isEmpty ? nil : all
        apps[id] = a.actions == nil && a.hidden == nil ? nil : a
    }

    mutating func hide(_ on: Bool, app id: String) {
        var a = apps[id] ?? App()
        a.hidden = on ? true : nil
        apps[id] = a.actions == nil && a.hidden == nil ? nil : a
    }

    /// Terminal rules read the question on screen before they press anything, so they are not for editing.
    static func editable(_ act: String, _ a: AIApp) -> Bool {
        act == "audio" || !(a.actions[act] ?? []).contains { $0.when != nil }
    }

    /// One press approves one thing: no names that approve for good, and no blind key press for Yes.
    static func safe(_ act: String, _ rules: [Rule]) -> [Rule] {
        guard act == "yes" else { return rules }
        return rules.compactMap { r in
            guard r.keys == nil else { return nil }
            var r = r
            if let l = r.click { r.click = l.filter { !lasting($0) } }
            return r
        }
    }

    static func lasting(_ label: String) -> Bool {
        let s = Match.normal(label), words = Set(s.split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init))
        return !words.isDisjoint(with: ["always", "all", "every", "everything", "session", "forever", "permanently", "remember", "auto", "automatically"])
            || ["don't ask", "dont ask", "from now on", "始终", "总是", "永久", "全部", "所有", "会话", "不再"].contains { s.contains($0) }
    }
}
