import AppKit
import CoreBluetooth
import ServiceManagement

let logFile: FileHandle? = {
    // Tests must not wipe the running app's log.
    if CommandLine.arguments.contains("--self-test") || CommandLine.arguments.contains("--inspect") || CommandLine.arguments.contains("--update") || CommandLine.arguments.contains("--link") || CommandLine.arguments.contains("--setup-pictures") { return nil }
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
        signs.tidy()
        first = !FileManager.default.fileExists(atPath: Config.folder.appendingPathComponent("secret").path)
        if !first, ProcessInfo.processInfo.environment["AITHING_DRY_RUN"] == nil {
            AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
        log("accessibility allowed: \(AXIsProcessTrusted())")
        if !first { TerminalApp.askPermission() }
        prepareSetup()
        connect()
        if first { setup.show() }
        let c = NSWorkspace.shared.notificationCenter
        c.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in self?.frontChanged() }
        c.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] _ in self?.sendState() }
        c.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            self?.actor.quit((n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier)
            self?.sendState()
        }
        // Asleep counts as locked. Said before the Mac sleeps, because afterwards nothing can be sent.
        c.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.asleep = true; self?.checkLock() }
        c.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.asleep = false; self?.checkLock() }
        for n in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            DistributedNotificationCenter.default().addObserver(forName: .init(n), object: nil, queue: .main) { [weak self] _ in self?.checkLock() }
        }
        locked = Lock.on
        frontChanged()
    }

    /// The first start on this Mac. The setup window then asks macOS for one thing at a time.
    private var first = false
    private let setup = SetupWindow()
    private var terminalAllowed = false, lookingAtTerminal = false

    private func prepareSetup() {
        setup.refresh = { [weak self] m in
            guard let self else { return }
            m.onUSB = USBLink.deviceAddress() != nil
            m.live = self.active != nil || self.elsewhere != nil
            m.overBluetooth = self.active?.name == "bt"
            if m.live { UserDefaults.standard.set(true, forKey: "setup") }
            if self.active == nil, UserDefaults.standard.bool(forKey: "setup") { m.installed = ![self.usb, self.bt].contains { $0?.stranger == true } }
            let now = self.allowedNow()
            if m.allowed != now { m.allowed = now }
        }
        setup.ask = { [weak self] in self?.ask($0) }
        setup.installed = { [weak self] in
            guard let self else { return }
            UserDefaults.standard.set(true, forKey: "setup")
            if self.usb == nil { self.connect() } else if self.elsewhere != nil { self.useHere() }
        }
        setup.closed = { [weak self] in
            guard let self, self.first else { return }
            self.first = false
            self.weather.hold = false
            if self.bt != nil { self.bt?.begin(); if self.weather.permission == .notDetermined { self.weather.ask() } }
        }
    }

    private func allowedNow() -> Allowed {
        var a = Allowed(access: AXIsProcessTrusted(), bluetooth: CBCentralManager.authorization == .allowedAlways, dictation: Allowed.dictationOn,
                        terminal: terminalAllowed, location: [.authorizedAlways, .authorized].contains(weather.permission))
        if #available(macOS 27.3, *) {
            a.asksPerApp = true
            a.apps = aiApps().filter { !AX.allowed($0.bundle) }.map(\.name)
        }
        if !lookingAtTerminal {
            lookingAtTerminal = true
            DispatchQueue.global().async { [weak self] in
                let ok = TerminalApp.permission()
                DispatchQueue.main.async { self?.lookingAtTerminal = false; if ok == 0 || ok == -1743 { self?.terminalAllowed = ok == 0 } }
            }
        }
        return a
    }

    /// The AI apps on this Mac that are pressed with Accessibility. Terminal has a line of its own.
    private func aiApps() -> [(name: String, bundle: String)] {
        actor.config.apps.filter { $0.id != "terminal" }.compactMap { a in
            actor.place(a).flatMap { Bundle(url: $0)?.bundleIdentifier }.map { (a.name, $0) }
        }
    }

    private func ask(_ k: Need.Kind) {
        switch k {
        case .access:
            // The question also puts the app in the list.
            AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            openAccess()
        case .apps: for a in aiApps() where !AX.allowed(a.bundle) { _ = AX.allowed(a.bundle, ask: true) }
        case .bluetooth: if CBCentralManager.authorization == .notDetermined, let bt { bt.begin() } else { openBluetooth() }
        case .dictation: Allowed.settings("com.apple.Keyboard-Settings.extension")
        case .terminal:
            guard let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: TerminalApp.bundle) else { return }
            NSWorkspace.shared.openApplication(at: u, configuration: .init()) { _, _ in
                Thread.sleep(forTimeInterval: 1)
                let refused = TerminalApp.permission() == -1743
                DispatchQueue.main.async {
                    if refused { Allowed.settings("com.apple.preference.security?Privacy_Automation") } else { TerminalApp.askPermission() }
                    if #available(macOS 27.3, *), !AX.allowed(TerminalApp.bundle) { _ = AX.allowed(TerminalApp.bundle, ask: true) }
                }
            }
        case .location: if weather.permission == .notDetermined { weather.ask() } else { Allowed.settings("com.apple.preference.security?Privacy_LocationServices") }
        }
    }
    @objc private func openSetup() { setup.show() }

    private var locked = false, asleep = false
    private func checkLock() {
        let now = asleep || Lock.on
        guard now != locked else { return }
        locked = now
        log(now ? "your Mac is locked" : "your Mac is unlocked")
        if now, actor.listening { _ = actor.stopAudio() }
        sendState()
    }

    private func connect() {
        guard usb == nil else { return }
        let f = Config.folder.appendingPathComponent("secret")
        guard let s = try? String(contentsOf: f, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
              let secret = Data(hex: s), secret.count == 32 else {
            problem = "Not set up yet"
            refresh()
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.connect() }
            return
        }
        problem = nil
        let u = USBLink(name: "usb", secret: secret), b = BluetoothLink(name: "bt", secret: secret, hold: first)
        for l in [u, b] {
            l.onMessage = { [weak self] l, m in self?.handle(l, m) }
            l.onChange = { [weak self] in self?.linkChanged() }
            l.onElsewhere = { [weak self] who in self?.leave(to: who) }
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
        weather.hold = first
        weather.start()
        music.onChange = { [weak self] in self?.sendState() }
        music.start()
        u.tick()
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            u.tick(); b.tick()
            if let self { self.updater.tick(quiet: !self.actor.listening && self.watcher.asking.isEmpty && Date().timeIntervalSince(self.pressed) > 10) }
        }
        // Your Mac's own volume keys change the level too.
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.checkLock()
            if Volume.percent != self.sentVolume { self.sendState() }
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
        if let l = active { updater.up(l.about) } else { updater.down() }
        if active == nil { _ = actor.stopAudio() }
        macs.model.connected = active != nil
        sendState()
        refresh()
    }

    /// The Mac that uses the AI Thing instead of this one. "" when you stopped it here yourself.
    private var elsewhere: String?
    private let macs = MacsWindow()
    private func leave(to who: String) {
        elsewhere = who
        usb?.claim = false; bt?.claim = false
        usb?.paused = true; bt?.paused = true
        sendState()
    }
    @objc private func stopHere() { leave(to: "") }
    @objc private func useHere() {
        elsewhere = nil
        for l in [usb, bt] { l?.claim = true; l?.paused = false }
        usb?.tick(); bt?.tick()
    }
    @objc private func showMacs() { macs.show { [weak self] x in self?.active?.send(["t": "forget", "id": x.id]) } }

    private func handle(_ l: Link, _ m: Message) {
        if let a = KnownMac.list(m) { macs.model.macs = a }
        switch m["t"] as? String {
        case "upd": updater.got(m)
        case "press":
            guard let act = m["act"] as? String, let id = m["id"] as? NSNumber else { return }
            if locked || Lock.on, !Lock.allows(act) { l.send(["t": "result", "id": id, "ok": false, "msg": "Your Mac is locked"]); return }
            pressed = Date()
            let began = Date(), name = actor.title()
            let o = act.hasPrefix("music_") ? music.perform(act) : actor.perform(act)
            if !o.text.isEmpty { last = o.text }
            log("\(act) in \(name) (\(Int(Date().timeIntervalSince(began) * 1000)) ms): \(o.text)")
            l.send(["t": "result", "id": id, "ok": o.ok, "msg": o.text])
            sendState()
        case "target":
            if locked || Lock.on { return }
            if let id = m["app"] as? String {
                actor.pick(id)
                actor.show(id) { [weak self] why in
                    self?.last = why
                    l.send(["t": "result", "id": "pick", "ok": false, "msg": why])
                }
            } else { actor.turn(m["dir"] as? Int ?? 0) }
            sendState()
        case "unsign":
            signs.off((m["n"] as? NSNumber)?.intValue)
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
        if let wall { m["wall"] = wall.key }
        let sign = signs.now
        if let sign { m["sign"] = sign.message.merging(["style": signs.style]) { a, _ in a } }
        if locked {
            // What plays is shown on the fourth key, unless you turned that off. No AI app or name leaves the Mac. The questions stay for the dot on a sign.
            let playing = music.whenLocked(asleep: asleep)
            m["media"] = playing?.song
            m["name"] = "Mac locked"; m["listening"] = false; m["busy"] = ""
            m["asks"] = watcher.asking.isEmpty ? [] : ["locked"]
            m["lock"] = Lock.clock()
            l.send(m)
            if let playing { sendArt(l); if let i = playing.logo { sendIcon(i, l) } }
            return sendOwnPictures(sign, l)
        }
        let app = actor.target()
        // Your assistant's own name, from the Edit Buttons window.
        if let app, let who = assistant(app) {
            m["name"] = who
            m["app"] = app.name
        }
        let person = app?.icon.flatMap(Icon.load)
        if person != nil { m["person"] = true }
        let closed = actor.closedTarget()
        if closed != nil { m["shut"] = true }
        let icon = person ?? closed.flatMap(actor.place).flatMap(Icon.app(at:)) ?? (actor.watched().flatMap { NSRunningApplication(processIdentifier: $0.pid) } ?? NSWorkspace.shared.frontmostApplication).flatMap(Icon.app)
        if let icon { m["icon"] = icon.key }
        // The row of AI apps to swipe to.
        var pictures = [icon]
        m["pick"] = actor.locked ?? "auto"
        m["target"] = app?.id ?? ""
        m["asks"] = watcher.asking.sorted()
        m["apps"] = actor.row().map { a, p -> Message in
            let face = a.icon.flatMap(Icon.load), i = face ?? p.flatMap(Icon.app) ?? actor.place(a).flatMap(Icon.app(at:))
            pictures.append(i)
            var r: Message = ["id": a.id, "name": assistant(a) ?? a.name]
            if let i { r["icon"] = i.key }
            if face != nil { r["person"] = true }
            if p == nil { r["shut"] = true }
            return r
        }
        l.send(m)
        sendArt(l)
        for i in pictures.compactMap({ $0 }) { sendIcon(i, l) }
        sendOwnPictures(sign, l)
    }

    private func sendIcon(_ i: Icon, _ l: Link) {
        guard sentIcons.insert(i.key).inserted else { return }
        l.send(["t": "icon", "key": i.key, "jpg": i.jpeg.base64EncodedString()])
        log("sent a picture (\(i.jpeg.count) bytes)")
    }

    /// The picture of the sign that is up, and your wallpaper.
    private func sendOwnPictures(_ sign: Sign?, _ l: Link) {
        if let k = sign?.pic, sentIcons.insert(k).inserted, let d = signs.jpeg(k) {
            sendParts("pic", k, d, l)
            log("sending the picture for a sign (\(d.count) bytes)")
        }
        if let w = wall, sentIcons.insert(w.key).inserted {
            sendParts("wall", w.key, w.jpeg, l)
            log("sending your wallpaper (\(w.jpeg.count) bytes)")
        }
    }

    private func assistant(_ a: AIApp) -> String? {
        UserDefaults.standard.string(forKey: "assistant.\(a.id)").flatMap { $0.isEmpty ? nil : $0 }
    }

    private func sendArt(_ l: Link) {
        guard let a = music.art, sentArt != a.key, music.message(stays: locked) != nil else { return }
        sentArt = a.key
        sendParts("art", a.key, a.jpeg, l)
    }

    private func sendParts(_ t: String, _ key: String, _ d: Data, _ l: Link) {
        let size = 1800, n = (d.count + size - 1) / size
        for i in 0..<n { l.send(["t": t, "key": key, "i": i, "n": n, "d": Data(d.dropFirst(i * size).prefix(size)).base64EncodedString()]) }
    }

    private var pressed = Date.distantPast
    private lazy var updater: Updater = {
        let u = Updater()
        u.send = { [weak self] in self?.active?.send($0) }
        return u
    }()
    @objc private func update() { if updater.phase == .sending { updater.cancel() } else { updater.start() } }

    private let signs = Signs()
    private lazy var signWindow = SignWindow(signs) { [weak self] in self?.show($0) }
    private func show(_ s: Sign?) {
        if let k = s?.pic { sentIcons.remove(k) }   // the Car Thing deletes a picture with its sign, so send it again
        if let s { signs.show(s) } else { signs.off() }
        sendState()
    }
    /// One line of a sign's menu: which sign, and until when.
    private final class Pick { let sign: Sign, ask: Bool; init(_ s: Sign, ask: Bool = false) { sign = s; self.ask = ask } }
    @objc private func signOff() { show(nil) }
    @objc private func pickSign(_ i: NSMenuItem) {
        guard let p = i.representedObject as? Pick else { return }
        if p.ask { signWindow.words(p.sign.id, ends: true) } else { show(p.sign) }
    }
    @objc private func pickSignStyle(_ i: NSMenuItem) { signs.style = i.representedObject as? String ?? "tubes"; sendState() }
    @objc private func writeSign() { signWindow.words() }
    @objc private func choosePicture() { signWindow.picture() }

    private func endMenu(_ s: Sign) -> NSMenu {
        let m = NSMenu()
        func add(_ t: String, _ p: Pick) -> NSMenuItem {
            let i = m.addItem(withTitle: t, action: #selector(pickSign), keyEquivalent: "")
            i.target = self; i.representedObject = p
            return i
        }
        for (n, (title, end)) in Sign.ends().enumerated() {
            if n == 4 { m.addItem(.separator()) }
            var one = s
            one.until = end; one.sub = ""     // the end time writes the small line
            add(title, Pick(one)).badge = NSMenuItemBadge(string: end.formatted(date: .omitted, time: .shortened))
        }
        _ = add("Until a Date and Time…", Pick(s, ask: true))
        m.addItem(.separator())
        _ = add("Until I Touch It", Pick(s))
        return m
    }

    private func signMenu() -> NSMenu {
        let m = NSMenu(), now = signs.now
        func ends() -> String {
            now?.until.map { ", Ends " + $0.formatted(date: Calendar.current.isDateInToday($0) ? .omitted : .abbreviated, time: .shortened) } ?? ""
        }
        func add(_ t: String, _ a: Selector, on: Bool = false) {
            let i = m.addItem(withTitle: t, action: a, keyEquivalent: "")
            i.target = self; i.state = on ? .on : .off
        }
        func add(_ t: String, _ s: Sign, on: Bool) {
            let i = m.addItem(withTitle: t, action: nil, keyEquivalent: "")
            i.submenu = endMenu(s); i.state = on ? .on : .off
            if on { i.title += ends() }
        }
        add("Off, Show the Buttons", #selector(signOff), on: now == nil)
        m.addItem(.separator())
        for s in Sign.presets { add(Sign.names[s.id] ?? s.id, signs.sign(s.id), on: now?.id == s.id) }
        let own = signs.sign("own")
        if !own.words.isEmpty { add("“\(own.words)”", own, on: now?.id == "own") }
        add("Write or Change a Sign…", #selector(writeSign))
        m.addItem(.separator())
        add("Choose a Picture…" + (now?.id == "pic" ? ends() : ""), #selector(choosePicture), on: now?.id == "pic")
        m.addItem(.separator())
        let styles = NSMenu()
        for (id, name) in Signs.styles {
            let i = styles.addItem(withTitle: name, action: #selector(pickSignStyle), keyEquivalent: "")
            i.target = self; i.representedObject = id; i.state = signs.style == id ? .on : .off
        }
        m.addItem(withTitle: "Sign Style", action: nil, keyEquivalent: "").submenu = styles
        return m
    }

    /// Your own wallpaper. Only ever in memory: it ends with the app, or when you remove it.
    private var wall: Icon?
    private lazy var wallWindow = SignWindow(signs) { _ in }
    private func use(_ w: Icon?) {
        if let old = wall, old.key != w?.key { sentIcons.remove(old.key) }   // the Car Thing drops it too, so send it again next time
        wall = w
        last = w == nil ? "Showing the weather" : active?.name == "bt" ? "Your picture can take half a minute over Bluetooth" : "Showing your picture"
        sendState()
    }
    @objc private func chooseWall() { wallWindow.wallpaper { [weak self] in self?.use($0) } }
    @objc private func removeWall() { use(nil) }

    private func wallMenu() -> NSMenu {
        let m = NSMenu()
        func add(_ t: String, _ a: Selector?, on: Bool = false) {
            let i = m.addItem(withTitle: t, action: a, keyEquivalent: "")
            i.target = self; i.state = on ? .on : .off
        }
        add("Current Weather (Default)", #selector(removeWall), on: wall == nil)
        // An older program on the AI Thing would ignore the picture without a word.
        if updater.menu(over: active?.name).action == nil { add("Choose a Picture…", #selector(chooseWall), on: wall != nil) }
        else { add("Update the AI Thing to Use a Picture", nil) }
        m.addItem(.separator())
        add("Remove Picture", wall == nil ? nil : #selector(removeWall))
        return m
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

    @objc private func songWhenLocked() { Music.showsLocked.toggle(); sendState() }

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
        info(problem ?? (active.map { "Connected over \($0.name == "usb" ? "USB" : "Bluetooth")" } ?? (elsewhere.map { $0.isEmpty ? "Not used on this Mac" : "In use by \($0)" }
            ?? ([usb, bt].contains { $0?.stranger == true } ? "The AI Thing does not know this Mac. Set it up below" : "Looking for the AI Thing"))))
        if elsewhere != nil { add("Use It on This Mac", #selector(useHere)) }
        else if active == nil, [usb, bt].contains(where: { $0?.claim == true }) { info("Not found? On the other Mac, choose Stop Using It on This Mac") }
        if let p = bt?.problem { info(p) }
        info(last)
        let up = updater.menu(over: active?.name)
        if let t = up.info { info(t) }
        if let t = up.action { add(t, #selector(update)) }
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
        menu.addItem(withTitle: "Wallpaper", action: nil, keyEquivalent: "").submenu = wallMenu()
        menu.addItem(withTitle: "Show a Sign", action: nil, keyEquivalent: "").submenu = signMenu()
        add("Show What's Playing When Locked", #selector(songWhenLocked), on: Music.showsLocked)
        add("Edit Buttons…", #selector(edit))
        add("Set Up an AI Thing…", #selector(openSetup))
        if !macs.model.macs.isEmpty { add("Connected Computers…", #selector(showMacs)) }
        if active != nil, macs.model.macs.count > 1 { add("Stop Using It on This Mac", #selector(stopHere)) }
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
            buttons.show(ButtonsModel(base: base, choices: mine, name: { [weak self] in self?.assistant($0) }, rename: { a, n in
                n.isEmpty ? UserDefaults.standard.removeObject(forKey: "assistant.\(a.id)") : UserDefaults.standard.set(n, forKey: "assistant.\(a.id)")
            }) { [weak self] in self?.reload() })
        } catch { last = "Your button settings have a mistake"; log("\(error)") }
    }
    private func reload() {
        do { actor.config = try Config.load(); actor.forgetHidden(); sendState() } catch { last = "Your button settings have a mistake"; log("\(error)") }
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
if CommandLine.arguments.contains("--inspect") { if CommandLine.arguments.contains("overlays") { inspectOverlays() } else { inspect() }; exit(0) }
if CommandLine.arguments.contains("--update") { updateFromCommandLine() }
if let i = CommandLine.arguments.firstIndex(of: "--setup-pictures"), CommandLine.arguments.count > i + 1 { setupPictures(CommandLine.arguments[i + 1]) }
if CommandLine.arguments.contains("--link") { linkFromCommandLine() }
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
