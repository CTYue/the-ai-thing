import AppKit
import SwiftUI

/// The Edit Buttons window. Every change is saved and used at once.
final class ButtonsModel: ObservableObject {
    @Published var choices: Choices
    @Published var app: String
    @Published var problem = ""
    @Published var panel: PanelState?
    let apps: [AIApp]
    /// The name being typed for your assistant, by app. Saved with Return, Done, or when you leave the app or window.
    @Published var typed: [String: String] = [:]
    private let saved: (AIApp) -> String?
    private let rename: (AIApp, String) -> Void
    private let changed: () -> Void

    init(base: Config, choices: Choices, name: @escaping (AIApp) -> String?, rename: @escaping (AIApp, String) -> Void, changed: @escaping () -> Void) {
        apps = base.apps.filter { a in a.bundleIds.contains { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil } }
        self.choices = choices; saved = name; self.rename = rename; self.changed = changed
        app = apps.first?.id ?? ""
    }

    /// Only an assistant with a face of its own can have a name of its own.
    static func hasName(_ a: AIApp) -> Bool { a.icon != nil }
    static func clean(_ s: String) -> String {
        String(s.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(24)).trimmingCharacters(in: .whitespaces)
    }

    func name(_ a: AIApp) -> String { typed[a.id] ?? saved(a) ?? "" }
    func title(_ a: AIApp) -> String { let n = Self.clean(name(a)); return n.isEmpty ? a.name : n }

    func saveNames() {
        let new = apps.filter { a in typed[a.id].map { Self.clean($0) != saved(a) ?? "" } ?? false }
        for a in new { rename(a, Self.clean(typed[a.id] ?? "")) }
        typed = [:]
        if !new.isEmpty { changed() }
    }

    func update(_ f: (inout Choices) -> Void) {
        var c = choices
        f(&c)
        do { try c.save(); choices = c; problem = ""; changed() } catch { problem = "Could not save: \(error.localizedDescription)" }
    }

    func rules(_ act: String, _ a: AIApp) -> [Rule] {
        choices.apps[a.id]?.actions?[act].map { Choices.safe(act, $0) } ?? a.actions[act] ?? []
    }

    func picture(_ a: AIApp) -> NSImage {
        if let p = a.icon, let i = NSImage(contentsOfFile: (p as NSString).expandingTildeInPath) { return i }
        let u = a.bundleIds.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
        return u.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSImage()
    }
}

struct KeyLook {
    let act: String, name: String, symbol: String, color: Color
    static let all = [KeyLook(act: "audio", name: "Audio", symbol: "mic.fill", color: Color(red: 0.04, green: 0.45, blue: 0.94)),
                      KeyLook(act: "yes", name: "Yes", symbol: "checkmark", color: Color(red: 0.09, green: 0.54, blue: 0.24)),
                      KeyLook(act: "no", name: "No", symbol: "xmark", color: Color(red: 0.85, green: 0.17, blue: 0.15)),
                      KeyLook(act: "stop", name: "Stop", symbol: "stop.fill", color: Color(red: 0.23, green: 0.25, blue: 0.29))]
}

enum Words {
    static func shortcut(_ keys: [String]) -> String {
        let names = ["cmd": "⌘", "ctrl": "⌃", "alt": "⌥", "shift": "⇧", "escape": "Esc", "return": "Return", "space": "Space", "tab": "Tab", "delete": "Delete"]
        return keys.map { $0.split(separator: "+").map { names[String($0)] ?? $0.uppercased() }.joined() }.joined(separator: " ")
    }

    static func describe(_ rules: [Rule], terminal: Bool = false) -> String {
        if terminal { return "Built in: answers what Terminal is asking, or sends a yes or no to Claude Code" }
        guard let r = rules.first else { return "Does nothing" }
        if r.voice == true { return "Starts voice in Claude Code, or Mac dictation elsewhere" }
        if r.dictation == true { return "Starts Mac dictation in the message box" }
        if let k = r.keys { return "Presses \(shortcut(k))" }
        if let w = r.reply { return "Replies “\(w)”" }
        guard let l = r.click, !l.isEmpty else { return rules.count > 1 ? describe(Array(rules.dropFirst())) : "Does nothing" }
        let some = l.prefix(3).map { "“\($0)”" }
        var s = "Presses " + (some.count > 1 ? some.dropLast().joined(separator: ", ") + " or " + some.last! : some[0])
        if rules.count > 1 { s += ". " + fallback(rules[1]) }
        return s
    }

    static func fallback(_ r: Rule) -> String {
        "If there is none, " + (r.reply.map { "replies “\($0)”" } ?? "presses \(shortcut(r.keys ?? []))")
    }
}

struct ButtonsView: View {
    @ObservedObject var m: ButtonsModel
    let done: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(m.apps, id: \.id) { a in
                        side(a)
                    }
                }.padding(12)
            }
            .frame(width: 210).background(Color.primary.opacity(0.05))
            Divider()
            if let a = m.apps.first(where: { $0.id == m.app }) { pane(a) } else { Text("No AI apps found on this Mac").frame(maxWidth: .infinity) }
        }
        .frame(width: 800, height: m.apps.contains(where: ButtonsModel.hasName) ? 550 : 470)
        .onDisappear { m.saveNames() }
        .sheet(item: $m.panel) { EditPanel(m: m, s: $0) }
    }

    private func side(_ a: AIApp) -> some View {
        let on = m.app == a.id, hidden = m.choices.apps[a.id]?.hidden == true
        return Button { m.saveNames(); m.app = a.id } label: {
            HStack(spacing: 10) {
                Image(nsImage: m.picture(a)).resizable().scaledToFill().frame(width: 24, height: 24).clipShape(RoundedRectangle(cornerRadius: 6))
                Text(m.title(a))
                Spacer()
                if hidden { Image(systemName: "eye.slash").accessibilityLabel("Not shown") }
            }
            .padding(.horizontal, 10).padding(.vertical, 7).contentShape(Rectangle())
            .foregroundStyle(on ? Color.white : Color.primary)
            .background(on ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain)
    }

    private func pane(_ a: AIApp) -> some View {
        let shown = m.choices.apps[a.id]?.hidden != true
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(m.title(a)).font(.title2.bold())
                Spacer()
                Toggle("Show on the AI Thing", isOn: Binding(get: { shown }, set: { on in m.update { $0.hide(!on, app: a.id) } })).toggleStyle(.switch)
            }
            if ButtonsModel.hasName(a) { nameRow(a).opacity(shown ? 1 : 0.45).disabled(!shown) }
            VStack(spacing: 0) {
                ForEach(KeyLook.all, id: \.act) { k in
                    if k.act != "audio" { Divider() }
                    row(k, a)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 4)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.1)))
            .opacity(shown ? 1 : 0.45).disabled(!shown)
            Text(m.problem.isEmpty ? shown ? "" : "The buttons do nothing in \(m.title(a)) while it is not shown." : m.problem)
                .foregroundStyle(m.problem.isEmpty ? Color.secondary : .red)
            Spacer(minLength: 0)
            HStack {
                Button("Restore Original Buttons") { m.update { $0.apps[a.id] = nil } }.disabled(m.choices.apps[a.id] == nil)
                Spacer()
                Button("Done") { m.saveNames(); done() }.keyboardShortcut(.defaultAction)
            }
        }.padding(22)
    }

    /// The name, next to how it will look on the Car Thing.
    private func nameRow(_ a: AIApp) -> some View {
        HStack(spacing: 14) {
            VStack(spacing: 5) {
                Image(nsImage: a.icon.flatMap(Icon.load).flatMap { NSImage(data: $0.jpeg) } ?? m.picture(a))
                    .resizable().scaledToFill().frame(width: 42, height: 42).clipShape(Circle())
                Text(m.title(a)).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).lineLimit(1).padding(.horizontal, 6)
            }
            .frame(width: 96, height: 78)
            .background(LinearGradient(colors: [Color(red: 0.19, green: 0.31, blue: 0.43), Color(red: 0.11, green: 0.23, blue: 0.2)], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 14))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Name on the AI Thing").font(.headline)
                Text("The picture comes from \(a.name) and follows its changes").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            TextField(a.name, text: Binding(get: { m.name(a) }, set: { m.typed[a.id] = $0 }))
                .textFieldStyle(.roundedBorder).frame(width: 160).accessibilityLabel("Name on the AI Thing").onSubmit { m.saveNames() }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.1)))
    }

    private func row(_ k: KeyLook, _ a: AIApp) -> some View {
        let fixed = !Choices.editable(k.act, a), rules = m.rules(k.act, a)
        return HStack(spacing: 14) {
            Image(systemName: k.symbol).font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                .frame(width: 46, height: 46).background(k.color, in: RoundedRectangle(cornerRadius: 13)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(k.name).font(.headline)
                Text(fixed && k.act == "stop" ? "Built in: sends Esc to Claude Code, or Ctrl+C to other commands" : Words.describe(rules, terminal: fixed)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if !fixed { Button("Change…") { m.panel = PanelState(m, a, k.act) }.accessibilityLabel("Change \(k.name)") }
        }.padding(.vertical, 10)
    }
}

/// The choices for one button in one app, while its panel is open.
/// A plain object, because @State needs all of Xcode to build.
final class PanelState: ObservableObject, Identifiable {
    enum Kind { case original, press, dictation, keys, nothing }
    let app: AIApp, act: String, original: [Rule], backup: Rule?
    @Published var kind: Kind
    @Published var names: [String]
    @Published var keys: [String]
    @Published var also: Bool
    @Published var new = ""
    @Published var note = ""
    @Published var monitor: Any?

    init(_ m: ButtonsModel, _ app: AIApp, _ act: String) {
        self.app = app; self.act = act
        original = app.actions[act] ?? []
        backup = act == "audio" ? nil : original.dropFirst().first
        let now = m.rules(act, app), mine = m.choices.apps[app.id]?.actions?[act] != nil
        names = now.lazy.compactMap(\.click).first ?? (mine ? [] : original.first?.click ?? [])
        keys = mine ? now.first?.keys ?? [] : []
        also = now.contains { $0.click == nil }
        if act == "audio", !mine { kind = .original } else if now.isEmpty { kind = .nothing }
        else if now[0].dictation == true { kind = .dictation }
        else if mine, now.count == 1, let k = now[0].keys, k != backup?.keys { kind = .keys }
        else { kind = .press }
    }

    var canSave: Bool { kind == .keys ? !keys.isEmpty : kind != .press || !names.isEmpty || !new.isEmpty || also && backup != nil }

    func add() {
        let n = String(new.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard !Match.normal(n).isEmpty else { new = ""; return }
        if act == "yes", Choices.lasting(n) { note = "“\(n)” may approve more than one thing, so it cannot be used for Yes."; return }
        if !names.contains(where: { Match.normal($0) == Match.normal(n) }) { names.insert(n, at: 0) }
        new = ""; note = ""
    }

    /// nil means the original button.
    var rules: [Rule]? {
        switch kind {
        case .original: return nil
        case .press:
            if names == original.first?.click ?? [], also == (backup != nil) { return nil }
            return (names.isEmpty ? [] : [Rule(click: names)]) + (also ? backup.map { [$0] } ?? [] : [])
        case .dictation: return [Rule(dictation: true)]
        case .keys: return [Rule(keys: keys)]
        case .nothing: return []
        }
    }

    func record() {
        note = ""
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if let k = Self.name(e.keyCode, e.modifierFlags) { self?.keys = [k] }
            else { self?.note = "Use Esc, or a letter or number together with ⌘, ⌃ or ⌥." }
            self?.stopRecording()
            return nil
        }
    }

    func stopRecording() { if let x = monitor { NSEvent.removeMonitor(x) }; monitor = nil }

    static func name(_ code: UInt16, _ f: NSEvent.ModifierFlags) -> String? {
        guard let k = Keys.codes.first(where: { $0.value == code })?.key else { return nil }
        let all: [(NSEvent.ModifierFlags, String)] = [(.command, "cmd"), (.control, "ctrl"), (.option, "alt"), (.shift, "shift")]
        let mods = all.filter { f.contains($0.0) }.map(\.1)
        // A plain letter or Return would type or send something.
        guard k == "escape" || mods.contains(where: { $0 != "shift" }) else { return nil }
        return (mods + [k]).joined(separator: "+")
    }
}

struct EditPanel: View {
    @ObservedObject var m: ButtonsModel
    @ObservedObject var s: PanelState

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("When I press \(KeyLook.all.first { $0.act == s.act }?.name ?? "") in \(m.title(s.app))").font(.title3.bold())
            kinds
            if s.kind == .press { labels }
            if s.kind == .keys { recorder }
            if s.kind == .press, let b = s.backup { Toggle(Words.fallback(b), isOn: $s.also) }
            hint
            HStack {
                Spacer()
                Button("Cancel") { m.panel = nil }.keyboardShortcut(.cancelAction)
                Button("Save", action: save).keyboardShortcut(.defaultAction).disabled(!s.canSave)
            }
        }.padding(22).frame(width: 520).onDisappear { s.stopRecording() }
    }

    private var kinds: some View {
        Picker("", selection: $s.kind) {
            if s.act == "audio" {
                Text(Words.describe(s.original)).tag(PanelState.Kind.original)
                if s.original.first?.dictation != true { Text("Starts Mac dictation").tag(PanelState.Kind.dictation) }
            } else { Text("Presses a button in the app").tag(PanelState.Kind.press) }
            if s.act != "yes" { Text("Presses a keyboard shortcut").tag(PanelState.Kind.keys) }
            Text("Does nothing").tag(PanelState.Kind.nothing)
        }.pickerStyle(.radioGroup).labelsHidden()
    }

    @ViewBuilder private var hint: some View {
        if !s.note.isEmpty { Text(s.note).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
        else if s.act == "yes" { Text("Names such as “Always allow” cannot be added. One press approves one thing.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
    }

    private var recorder: some View {
        Button(s.monitor != nil ? "Press the keys now…" : s.keys.isEmpty ? "Click to record a shortcut" : Words.shortcut(s.keys) + "   (click to change)") {
            s.monitor == nil ? s.record() : s.stopRecording()
        }.controlSize(.large)
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("It presses the first of these it can see:").foregroundStyle(.secondary)
            ScrollView { VStack(spacing: 0) { ForEach(s.names, id: \.self) { label($0) } } }
                .frame(height: 150).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.12)))
            HStack {
                TextField("Name on the button, exactly as the app shows it", text: $s.new).onSubmit { s.add() }
                Button("Add") { s.add() }.disabled(s.new.isEmpty)
            }
        }
    }

    private func label(_ n: String) -> some View {
        HStack {
            Text(n)
            Spacer()
            Button { s.names.removeAll { $0 == n } } label: { Image(systemName: "minus.circle.fill") }
                .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Remove \(n)")
        }.padding(.horizontal, 10).padding(.vertical, 5)
    }

    private func save() {
        // A name typed but not added yet counts too, unless it is refused.
        if s.kind == .press, !s.new.isEmpty { s.add(); if !s.note.isEmpty { return } }
        m.update { $0.set(s.act, s.rules, app: s.app.id) }
        if m.problem.isEmpty { m.panel = nil } else { s.note = m.problem }
    }
}

final class ButtonsWindow {
    private var window: NSWindow?

    func show(_ m: @autoclosure () -> ButtonsModel) {
        if window?.isVisible != true {
            let v = NSHostingController(rootView: ButtonsView(m: m()) { [weak self] in self?.window?.close() })
            let w = NSWindow(contentViewController: v)
            w.title = "Edit Buttons"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            window = w
        }
        NSApp.comeForward { [weak self] in self?.window?.showInMiddle() }
    }
}

extension NSApplication {
    /// macOS refuses `activate` from an app that has been in the background, even after a click in its own menu.
    /// Its windows then show but ignore clicks and typing. Opening the running app again does bring it forward.
    func comeForward(_ then: @escaping () -> Void) {
        let c = NSWorkspace.OpenConfiguration()
        c.activates = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: c) { _, e in
            DispatchQueue.main.async {
                if let e { log("could not come forward: \(e.localizedDescription)") }
                NSApp.activate(ignoringOtherApps: true)
                then()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if !NSApp.isActive { log("a window is open, but another app is in front") } }
            }
        }
    }
}

extension NSWindow {
    /// In the middle of the screen you are looking at. SwiftUI only settles on a size while it lays out,
    /// so centering before that leaves the window off to one side.
    func showInMiddle() {
        let fresh = !isVisible
        if fresh { middle() }
        makeKeyAndOrderFront(nil)
        if fresh { DispatchQueue.main.async { [weak self] in self?.middle() } }
    }

    func middle() {
        contentView?.layoutSubtreeIfNeeded()
        if let fit = contentViewController?.view.fittingSize, fit.width > 0, fit.height > 0 { setContentSize(fit) }
        let mouse = NSEvent.mouseLocation
        guard let s = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? .main)?.visibleFrame else { return center() }
        setFrameOrigin(NSPoint(x: s.midX - frame.width / 2, y: max(s.minY, s.midY - frame.height / 2)))
    }
}
