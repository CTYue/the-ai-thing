import AppKit
import CoreBluetooth
import ServiceManagement

let logFile: FileHandle? = {
    // Tests must not wipe the running app's log.
    if CommandLine.arguments.contains("--self-test") || CommandLine.arguments.contains("--inspect") { return nil }
    let u = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/The AiThing.log")
    _ = FileManager.default.createFile(atPath: u.path, contents: nil)   // starts fresh on each launch
    return try? FileHandle(forWritingTo: u)
}()

func log(_ s: String) {
    let d = Data("\(Date().formatted(date: .omitted, time: .standard)) \(s)\n".utf8)
    FileHandle.standardError.write(d)
    logFile?.write(d)
}

final class Delegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var item: NSStatusItem!
    private var usb: USBLink?, bt: BluetoothLink?
    private var actor = Actor(.standard)
    private var problem: String?
    private var last = "No presses yet"

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        reload()
        if ProcessInfo.processInfo.environment["AIKEYS_DRY_RUN"] == nil {
            AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
        log("accessibility allowed: \(AXIsProcessTrusted())")
        TerminalApp.askPermission()
        connect()
        let c = NSWorkspace.shared.notificationCenter
        c.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in self?.frontChanged() }
        for n in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            c.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.actor.forgetClosed(); self?.sendState() }
        }
        frontChanged()
    }

    private func connect() {
        let f = Config.folder.appendingPathComponent("secret")
        guard let s = try? String(contentsOf: f, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
              let secret = Data(hex: s), secret.count == 32 else {
            problem = "Not paired yet: run scripts/install-device"
            refresh()
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.connect() }
            return
        }
        problem = nil
        let u = USBLink(name: "usb", secret: secret), b = BluetoothLink(name: "bt", secret: secret)
        for l in [u, b] {
            l.onMessage = { [weak self] l, m in self?.handle(l, m) }
            l.onChange = { [weak self] in self?.linkChanged() }
        }
        usb = u; bt = b
        watcher.target = { [weak self] in self?.active == nil ? nil : self?.actor.watched() }
        watcher.onChange = { [weak self] in self?.sendState() }
        watcher.open = { [weak self] in
            guard let self, self.active != nil else { return [] }
            return self.actor.open().compactMap { a, p in p.bundleIdentifier.map { (a, p.processIdentifier, $0) } }
        }
        actor.asking = { [weak self] in self?.watcher.asking ?? [] }
        watcher.start()
        weather.onChange = { [weak self] in self?.sendState() }
        weather.start()
        music.onChange = { [weak self] in self?.sendState() }
        music.start()
        u.tick()
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in u.tick(); b.tick() }
        // Your Mac's own volume keys change the level too.
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            if let self, Volume.percent != self.sentVolume { self.sendState() }
        }
        Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { _ in u.beat(); b.beat() }
        // Notice when dictation ends by itself, so the light on the Car Thing goes out.
        Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            guard let self, self.actor.listening != self.shownListening else { return }
            self.sendState()
        }
        refresh()
    }

    private var active: Link? { [usb, bt].compactMap { $0 }.first { $0.live } }

    private func linkChanged() {
        bt?.wanted = usb?.live != true
        sentIcons = active?.has ?? []
        sentArt = nil
        if active == nil { _ = actor.stopAudio() }
        sendState()
        refresh()
    }

    private func handle(_ l: Link, _ m: Message) {
        switch m["t"] as? String {
        case "press":
            guard let act = m["act"] as? String, let id = m["id"] as? NSNumber else { return }
            let began = Date(), name = actor.title()
            let o = act.hasPrefix("music_") ? music.perform(act) : actor.perform(act)
            if !o.text.isEmpty { last = o.text }
            log("\(act) in \(name) (\(Int(Date().timeIntervalSince(began) * 1000)) ms): \(o.text)")
            l.send(["t": "result", "id": id, "ok": o.ok, "msg": o.text])
            sendState()
        case "target":
            if let id = m["app"] as? String { actor.pick(id) } else { actor.turn(m["dir"] as? Int ?? 0) }
            sendState()
        default: break
        }
    }

    private func frontChanged() {
        if let a = NSWorkspace.shared.frontmostApplication, actor.frontApp() != nil { AX.wake(a.processIdentifier) }
        sendState()
    }

    private var sentIcons: Set<String> = []
    private let watcher = Watcher()
    private let weather = Weather()
    private let music = Music()
    private var sentArt: String?
    private var sentVolume: Int?
    private var shownListening = false

    private func sendState() {
        guard let l = active else { return }
        var m: Message = ["t": "state", "name": actor.title(), "auto": actor.locked == nil, "listening": actor.listening, "busy": watcher.busy.rawValue]
        shownListening = actor.listening
        if let w = weather.now { m["scene"] = w.scene; m["sky"] = w.words }
        m["music"] = music.state
        sentVolume = Volume.percent
        if let v = sentVolume { m["vol"] = v }
        if let p = music.message() { m["media"] = p }
        m["look"] = look
        let app = actor.target()
        // Your assistant's own name, e.g. defaults write local.aikeys.mac assistant.muse Name
        if let app, let who = assistant(app) {
            m["name"] = who
            m["app"] = app.name
        }
        let person = app?.icon.flatMap(Icon.load)
        if person != nil { m["person"] = true }
        let icon = person ?? (actor.watched().flatMap { NSRunningApplication(processIdentifier: $0.pid) } ?? NSWorkspace.shared.frontmostApplication).flatMap(Icon.app)
        if let icon { m["icon"] = icon.key }
        // The row of AI apps to swipe to.
        var pictures = [icon]
        m["pick"] = actor.locked ?? "auto"
        m["target"] = app?.id ?? ""
        m["asks"] = watcher.asking.sorted()
        m["apps"] = actor.open().map { a, p -> Message in
            let face = a.icon.flatMap(Icon.load), i = face ?? Icon.app(p)
            pictures.append(i)
            var r: Message = ["id": a.id, "name": assistant(a) ?? a.name]
            if let i { r["icon"] = i.key }
            if face != nil { r["person"] = true }
            return r
        }
        l.send(m)
        sendArt(l)
        for i in pictures.compactMap({ $0 }) where sentIcons.insert(i.key).inserted {
            l.send(["t": "icon", "key": i.key, "jpg": i.jpeg.base64EncodedString()])
            log("sent a picture (\(i.jpeg.count) bytes)")
        }
    }

    private func assistant(_ a: AIApp) -> String? {
        UserDefaults.standard.string(forKey: "assistant.\(a.id)").flatMap { $0.isEmpty ? nil : $0 }
    }

    private func sendArt(_ l: Link) {
        guard let a = music.art, sentArt != a.key, music.message() != nil else { return }
        sentArt = a.key
        let size = 1800, n = (a.jpeg.count + size - 1) / size
        for i in 0..<n {
            l.send(["t": "art", "key": a.key, "i": i, "n": n, "d": Data(a.jpeg.dropFirst(i * size).prefix(size)).base64EncodedString()])
        }
    }

    private static let looks = [("glass", "Glass"), ("light", "Light"), ("round", "Circles"), ("lock", "Lock Screen")]
    private var look: String {
        let v = UserDefaults.standard.string(forKey: "look") ?? ""
        return Self.looks.contains { $0.0 == v } ? v : "glass"
    }
    @objc private func pickLook(_ i: NSMenuItem) {
        UserDefaults.standard.set(i.representedObject as? String, forKey: "look")
        sendState()
    }

    private func refresh() {
        let on = active != nil
        let i = NSImage(systemSymbolName: on ? "keyboard.fill" : "keyboard", accessibilityDescription: on ? "The AiThing connected" : "The AiThing not connected")
        i?.isTemplate = true
        item.button?.image = i
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func info(_ s: String) { menu.addItem(withTitle: s, action: nil, keyEquivalent: "") }
        func add(_ s: String, _ a: Selector, on: Bool = false) {
            let i = menu.addItem(withTitle: s, action: a, keyEquivalent: "")
            i.target = self
            i.state = on ? .on : .off
        }
        info(problem ?? (active.map { "Connected over \($0.name == "usb" ? "USB" : "Bluetooth")" } ?? "Looking for your Car Thing"))
        if let p = bt?.problem { info(p) }
        info(last)
        menu.addItem(.separator())
        if CBCentralManager.authorization == .denied { add("Allow Bluetooth…", #selector(openBluetooth)) }
        if !AXIsProcessTrusted() { add("Allow Accessibility Access…", #selector(openAccess)) }
        let designs = NSMenu()
        for (id, name) in Self.looks {
            let i = designs.addItem(withTitle: name, action: #selector(pickLook), keyEquivalent: "")
            i.target = self
            i.representedObject = id
            i.state = id == look ? .on : .off
        }
        menu.addItem(withTitle: "Screen Design", action: nil, keyEquivalent: "").submenu = designs
        add("Edit Buttons…", #selector(edit))
        add("Open at Login", #selector(login), on: SMAppService.mainApp.status == .enabled)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit The AiThing", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func openAccess() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc private func openBluetooth() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")!)
    }
    private let buttons = ButtonsWindow()
    @objc private func edit() {
        do {
            let base = try Config.original(), mine = try Choices.load()
            buttons.show(ButtonsModel(base: base, choices: mine, title: { [weak self] in self?.assistant($0) ?? $0.name }) { [weak self] in self?.reload() })
        } catch { last = "Your button settings have a mistake"; log("\(error)") }
    }
    private func reload() {
        do { actor.config = try Config.load(); actor.forgetClosed(); sendState() } catch { last = "Your button settings have a mistake"; log("\(error)") }
    }
    @objc private func login() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch { last = error.localizedDescription }
    }
}

extension Data {
    init?(hex: String) {
        guard hex.count % 2 == 0 else { return nil }
        var d = Data(), i = hex.startIndex
        while i < hex.endIndex {
            let j = hex.index(i, offsetBy: 2)
            guard let b = UInt8(hex[i..<j], radix: 16) else { return nil }
            d.append(b)
            i = j
        }
        self = d
    }
}

if CommandLine.arguments.contains("--self-test") { exit(selfTest() ? 0 : 1) }
if CommandLine.arguments.contains("--inspect") { inspect(); exit(0) }
let app = NSApplication.shared
let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
// Never seen, but copy, paste and close need it in the Edit Buttons window.
let edit = NSMenu()
for (t, a, k) in [("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"),
                  ("Select All", #selector(NSText.selectAll(_:)), "a"), ("Close", #selector(NSWindow.performClose(_:)), "w")] {
    edit.addItem(withTitle: t, action: a, keyEquivalent: k)
}
app.mainMenu = NSMenu()
app.mainMenu?.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
app.run()
