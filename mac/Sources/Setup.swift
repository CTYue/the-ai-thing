import AppKit
import CoreBluetooth
import CoreLocation
import SwiftUI

/// Runs scripts/install-device, which this app carries, so there is one installer for everybody.
enum Installer {
    enum Result: Equatable { case known, new, noNocturne, silent, full, done, failed(String) }

    static func run(check: Bool, line: @escaping (String) -> Void = { _ in }, then: @escaping (Result) -> Void) {
        guard let r = Bundle.main.resourceURL else { return then(.failed("This copy of The AiThing is not complete. Download it again.")) }
        let p = Process(), out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [r.appendingPathComponent("setup/install-device").path] + (check ? ["--check"] : [])
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        env["AITHING_FILES"] = r.appendingPathComponent("device").path
        env["AITHING_CONFIG"] = Config.folder.path
        p.environment = env
        p.standardInput = FileHandle.nullDevice; p.standardOutput = out; p.standardError = err
        DispatchQueue.global().async {
            do { try p.run() } catch { return DispatchQueue.main.async { then(.failed(error.localizedDescription)) } }
            var said = "", last = ""
            while case let d = out.fileHandleForReading.availableData, !d.isEmpty {
                let s = String(decoding: d, as: UTF8.self)
                said += s
                if let l = s.split(separator: "\n").last.map(String.init) { last = l; DispatchQueue.main.async { line(last) } }
            }
            let why = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            let code = p.terminationStatus
            DispatchQueue.main.async {
                if code != 0 { log("setup: \(check ? "check" : "install") ended with \(code): \(why)") }
                then(result(code, said, why, check: check))
            }
        }
    }

    static func result(_ code: Int32, _ out: String, _ err: String, check: Bool) -> Result {
        switch code {
        case 0: check ? (out.contains("known") ? .known : .new) : .done
        case 10, 13: .silent
        case 11: .noNocturne
        case 12: .full
        default: .failed(err.split(separator: "\n").last.map(String.init) ?? "Something went wrong")
        }
    }
}

/// One thing macOS must allow, or that must be switched on.
struct Need: Identifiable, Equatable {
    enum Kind: String { case access, apps, bluetooth, dictation, terminal, location }
    var kind: Kind, name: String, why: String, needed: Bool, ok: Bool
    var button: String, steps: [String], help: String
    var id: String { kind.rawValue }
}

/// What macOS says right now.
struct Allowed: Equatable {
    var access = false, bluetooth = false, dictation = false, terminal = false, location = false
    var apps: [String] = []        // AI apps macOS has not allowed yet
    var asksPerApp = false         // macOS 27.3 and later

    static func settings(_ pane: String) { if let u = URL(string: "x-apple.systempreferences:" + pane) { NSWorkspace.shared.open(u) } }

    static var dictationOn: Bool {
        func on(_ k: String, _ d: String) -> Bool { (CFPreferencesCopyAppValue(k as CFString, d as CFString) as? NSNumber)?.boolValue ?? false }
        CFPreferencesAppSynchronize("com.apple.HIToolbox" as CFString)
        CFPreferencesAppSynchronize("com.apple.assistant.support" as CFString)
        return on("AppleDictationAutoEnable", "com.apple.HIToolbox") || on("Dictation Enabled", "com.apple.assistant.support")
    }

    func needs(dictationToldOn: Bool) -> [Need] {
        var all = [Need(kind: .access, name: "Accessibility", why: "Presses Yes, No, Stop and Send in your AI apps", needed: true, ok: access, button: "Open Accessibility Settings",
                        steps: ["Click the button below. System Settings opens at **Privacy & Security > Accessibility**.", "Find **The AiThing** in the list and turn its switch on.", "Enter your Mac's password or use Touch ID if asked, then come back here."],
                        help: "Not in the list? Click **+** and choose The AiThing in Applications. Already on, but not green here? Turn it off and on again.")]
        if asksPerApp {
            all.append(Need(kind: .apps, name: "Your AI apps", why: apps.isEmpty ? "macOS asks about each AI app separately" : "Not allowed yet: " + apps.joined(separator: ", "), needed: true, ok: access && apps.isEmpty, button: "Ask for Each App",
                            steps: ["Click the button below.", "macOS asks about each AI app on this Mac, such as Claude or ChatGPT.", "Allow each of them."],
                            help: "Said no by mistake? Click the button again, or change it under **Privacy & Security > Accessibility**. An app you install later asks the first time you press a button for it."))
        }
        all += [Need(kind: .bluetooth, name: "Bluetooth", why: "Works without the cable", needed: true, ok: bluetooth, button: "Ask for Bluetooth",
                     steps: ["Click the button below.", "When macOS asks whether The AiThing may use Bluetooth, choose **Allow**."],
                     help: "No question? The button then opens **Privacy & Security > Bluetooth**. Turn on The AiThing there. Bluetooth itself must be on too."),
                Need(kind: .dictation, name: "Dictation", why: "Turns your voice into text when you press Audio", needed: true, ok: dictation || dictationToldOn, button: "Open Keyboard Settings",
                     steps: ["Click the button below. System Settings opens at **Keyboard**.", "Scroll to **Dictation** and turn it on.", "If macOS asks, choose **Enable**."],
                     help: "This is a feature of your Mac. The AiThing never records or stores your voice."),
                Need(kind: .terminal, name: "Terminal", why: "Answers Claude Code and other programs in Terminal", needed: false, ok: terminal, button: "Ask for Terminal",
                     steps: ["Click the button below. Terminal opens.", "When macOS asks whether The AiThing may control Terminal, choose **Allow**."],
                     help: "Only needed if you use AI in Terminal. You can change it under **Privacy & Security > Automation**."),
                Need(kind: .location, name: "Location", why: "Shows your local weather as the wallpaper", needed: false, ok: location, button: "Ask for Location",
                     steps: ["Click the button below.", "When macOS asks for your location, choose **Allow**."],
                     help: "Your position is rounded to about 10 km before it is used to get the weather. Without it you get a plain wallpaper.")]
        return all
    }
}

/// Where the setup stands. The order of the steps follows from what is true, so the window can be opened at any time.
final class SetupModel: ObservableObject {
    @Published var onUSB = false
    @Published var live = false
    @Published var overBluetooth = false
    @Published var check: Installer.Result?
    @Published var installing: String?         // what it is doing right now
    @Published var problem = ""
    @Published var installed = false           // by this window, or known from before
    @Published var allowed = Allowed()
    @Published var open: Need.Kind?
    @Published var toldDictation = false
    @Published var waited = 0                  // seconds without a Car Thing
    @Published var past = false                // you clicked Continue on the access step

    var needs: [Need] { allowed.needs(dictationToldOn: toldDictation) }
    var left: Int { needs.filter { $0.needed && !$0.ok }.count }
    /// 0 plug in, 1 Nocturne, 2 install, 3 access, 4 charger, 5 done
    var step: Int {
        // Another Car Thing on the cable is a new one, whatever this Mac used before.
        let ready = onUSB && check == .new ? false : live || installed || check == .known
        if installing != nil || !ready { return installing != nil ? 2 : !onUSB ? 0 : check == .new || check == .full || !problem.isEmpty ? 2 : 1 }
        if left > 0 || !past && !overBluetooth { return 3 }
        return overBluetooth ? 5 : 4
    }
    /// The row that is unfolded: the one you chose, or the first that is left.
    var unfolded: Need.Kind? { needs.first { $0.kind == open && !$0.ok }?.kind ?? needs.first { $0.needed && !$0.ok }?.kind }
}

struct SetupView: View {
    @ObservedObject var m: SetupModel
    let install: () -> Void, ask: (Need.Kind) -> Void, done: () -> Void
    static let blue = Color(red: 0.04, green: 0.44, blue: 0.88), green = Color(red: 0.12, green: 0.6, blue: 0.29)

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    row(0, "Plug it into this Mac", done: m.live && !m.onUSB ? "Not needed, it is already connected" : m.onUSB ? "Connected over USB" : "Done") { plug }
                    Divider()
                    row(1, "Check for Nocturne", done: "Nocturne is installed") { nocturne }
                    Divider()
                    row(2, "Install and give this Mac a key", done: "Installed") { installer }
                    Divider()
                    row(3, "Allow what it needs", done: "All needed access is allowed", later: "Accessibility, your AI apps, Bluetooth and Dictation, each explained step by step") { access }
                    Divider()
                    row(4, "Move it to a charger", done: "Connected over Bluetooth", later: "It then connects over Bluetooth by itself") { charger }
                }.padding(.horizontal, 26).padding(.top, 8)
            }
            Divider()
            HStack {
                Text(m.step == 5 ? "You are ready. It connects by itself whenever this Mac is near." : "You can open this again from the menu: Set Up an AI Thing…").foregroundStyle(.secondary)
                Spacer()
                Button("Done", action: done).keyboardShortcut(.defaultAction).disabled(m.step < 5)
            }.padding(.horizontal, 26).padding(.vertical, 14)
        }.frame(width: 640, height: 690)
    }

    private func row(_ n: Int, _ title: String, done: String, later: String = "", @ViewBuilder _ body: () -> some View) -> some View {
        let now = m.step == n, ok = m.step > n
        return HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle().fill(ok ? Self.green : now ? Self.blue : Color.primary.opacity(0.12))
                if ok { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.white) }
                else { Text("\(n + 1)").font(.system(size: 14, weight: .bold)).foregroundStyle(now ? .white : .secondary) }
            }.frame(width: 28, height: 28).accessibilityLabel(ok ? "Done" : "Step \(n + 1)")
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).foregroundStyle(ok || now ? .primary : .secondary)
                if now { body() } else if ok { note(done) } else if !later.isEmpty { note(later) }
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 14)
    }

    private func note(_ s: String) -> some View { Text(.init(s)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
    private func wait(_ s: String) -> some View { HStack(spacing: 8) { ProgressView().controlSize(.small); Text(s).foregroundStyle(.secondary) }.padding(.top, 6) }
    private func bullet(_ s: String) -> some View { HStack(alignment: .firstTextBaseline, spacing: 7) { Text("•"); note(s) } }

    @ViewBuilder private var plug: some View {
        note("Use a USB data cable, straight into the Mac and not through a hub. If macOS asks whether The AiThing may find devices on your **local network**, choose **Allow**, because the cable works like a small network.")
        wait("Looking for it…")
        if m.waited > 20 {
            VStack(alignment: .leading, spacing: 5) {
                Text("Not found yet? Check these:").fontWeight(.semibold)
                bullet("**The cable.** Some cables only charge. The screen lights up, but the Mac sees nothing. Try one you have copied files with.")
                bullet("**Nocturne.** A Car Thing that still has Spotify's software is not found. Install Nocturne first. It is free and takes 5 to 10 minutes.")
                bullet("**Local Network.** Under **Privacy & Security > Local Network**, turn on The AiThing.")
                bullet("**Time.** After plugging it in, it needs about a minute to start.")
                HStack {
                    Button("Open Nocturne's Website") { NSWorkspace.shared.open(URL(string: "https://usenocturne.com/install")!) }
                    Button("Open Local Network Settings") { Allowed.settings("com.apple.preference.security?Privacy_LocalNetwork") }
                }.padding(.top, 4)
            }.padding(.top, 10)
        }
    }

    @ViewBuilder private var nocturne: some View {
        switch m.check {
        case .noNocturne:
            note("This Car Thing does not have Nocturne 4.1. It is free software that replaces Spotify's. Its website installs it from your browser in 5 to 10 minutes. Come back here afterwards.")
            Button("Open Nocturne's Website") { NSWorkspace.shared.open(URL(string: "https://usenocturne.com/install")!) }.padding(.top, 6)
        case .silent:
            note("Your Mac sees the Car Thing, but it does not answer. It may still be starting. If this stays, turn on The AiThing under **Privacy & Security > Local Network**.")
            Button("Open Local Network Settings") { Allowed.settings("com.apple.preference.security?Privacy_LocalNetwork") }.padding(.top, 6)
            wait("Trying again…")
        case .failed(let why): note(why); wait("Trying again…")
        default: wait("Checking…")
        }
    }

    @ViewBuilder private var installer: some View {
        if let doing = m.installing {
            note("Keep the cable connected. This takes about a minute.")
            wait(doing)
        } else if m.check == .full {
            note("This AI Thing already has \(KnownMac.most) Macs, which is the most it can have. On the Mac that uses it, choose **Connected Computers…** in the menu and remove one. Then come back here.")
            Button("Try Again", action: install).padding(.top, 6)
        } else {
            note("Takes about a minute. Keep the cable connected. Other Macs you have set up keep working.")
            if !m.problem.isEmpty { Text(m.problem).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            Button(m.problem.isEmpty ? "Install" : "Try Again", action: install).buttonStyle(.borderedProminent).padding(.top, 6)
        }
    }

    @ViewBuilder private var access: some View {
        note(m.left == 0 ? "Everything needed is allowed. The optional ones can wait." : "\(m.left) needed \(m.left == 1 ? "item" : "items") left. Do them one at a time. Each turns green by itself.")
        VStack(spacing: 0) {
            ForEach(m.needs) { n in
                if n.kind != .access { Divider() }
                need(n)
            }
        }
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.1))).padding(.top, 8)
        Button("Continue") { m.past = true }.buttonStyle(.borderedProminent).disabled(m.left > 0).padding(.top, 10)
    }

    private func need(_ n: Need) -> some View {
        let shown = m.unfolded == n.kind
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) { Text(n.name).fontWeight(.semibold); note(n.why) }
                Spacer()
                if n.ok { Label(n.kind == .dictation ? "On" : "Allowed", systemImage: "checkmark").foregroundStyle(Self.green).fontWeight(.semibold) }
                else {
                    Text(n.needed ? "Needed" : "Optional").fontWeight(.semibold).foregroundStyle(n.needed ? Color(red: 0.72, green: 0.4, blue: 0) : .secondary)
                    if !shown { Button("Show How") { m.open = n.kind }.accessibilityLabel("Show how to allow \(n.name)") }
                }
            }
            if shown {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(n.steps.enumerated()), id: \.offset) { i, s in
                        HStack(alignment: .firstTextBaseline, spacing: 7) { Text("\(i + 1).").monospacedDigit(); Text(.init(s)).fixedSize(horizontal: false, vertical: true) }
                    }
                }
                note(n.help)
                HStack {
                    Button(n.button) { m.open = n.kind; ask(n.kind) }.buttonStyle(.borderedProminent)
                    // How macOS stores this may change, and it must never keep you here.
                    if n.kind == .dictation { Button("It Is On") { m.toldDictation = true } }
                }
            }
        }.padding(.horizontal, 15).padding(.vertical, 11)
    }

    @ViewBuilder private var charger: some View {
        note("Unplug it from the Mac and plug it into any charger. It restarts and connects over Bluetooth in a minute or two. There is no pairing in System Settings.")
        wait(m.onUSB ? "Waiting for you to unplug it…" : "Waiting for Bluetooth…")
    }
}

final class SetupWindow: NSObject, NSWindowDelegate {
    let model = SetupModel()
    private var window: NSWindow?, timer: Timer?, busy = false, wasSeen = false, nextCheck = Date.distantPast
    /// Fills in what the app knows about its connections and permissions.
    var refresh: (SetupModel) -> Void = { _ in }
    var ask: (Need.Kind) -> Void = { _ in }
    var installed: () -> Void = {}
    var closed: () -> Void = {}

    func show() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SetupView(m: model, install: { [weak self] in self?.install() }, ask: { [weak self] in self?.ask($0) }, done: { [weak self] in self?.window?.close() })))
            w.title = "Set Up Your AI Thing"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            window = w
        }
        if window?.isVisible != true { model.past = false; model.waited = 0; model.check = nil; model.problem = ""; nextCheck = .distantPast }
        tick()
        if timer == nil { timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() } }
        NSApp.comeForward { [weak self] in self?.window?.showInMiddle() }
    }

    func windowWillClose(_ n: Notification) { timer?.invalidate(); timer = nil; closed() }

    private func tick() {
        refresh(model)
        if model.onUSB != wasSeen { wasSeen = model.onUSB; if model.installing == nil { model.check = nil; model.problem = "" }; nextCheck = .distantPast }
        model.waited = model.onUSB ? 0 : model.waited + 1
        // The answer of a check stays until the cable is moved, except when it did not work.
        guard model.onUSB, !busy, model.installing == nil, model.check != .known, model.check != .new, model.check != .full, Date() > nextCheck else { return }
        busy = true
        Installer.run(check: true) { [weak self] r in
            guard let self else { return }
            self.busy = false
            self.nextCheck = Date().addingTimeInterval(4)
            if self.model.onUSB { self.model.check = r }
        }
    }

    private func install() {
        guard model.installing == nil, !busy else { return }
        model.problem = ""; model.installing = "Starting…"
        log("setup: installing")
        Installer.run(check: false, line: { [weak self] in self?.model.installing = $0 }) { [weak self] r in
            guard let self else { return }
            self.model.installing = nil
            switch r {
            case .done:
                log("setup: installed")
                self.model.check = .known; self.model.installed = true
                self.installed()
            case .full: self.model.check = .full
            case .failed(let why): self.model.check = .new; self.model.problem = why
            default: self.model.check = .new; self.model.problem = "The Car Thing stopped answering. Check the cable and try again."
            }
        }
    }
}

/// `--setup-pictures FOLDER` draws the window in each step, without showing it. For checks and the README.
func setupPictures(_ folder: String) -> Never {
    _ = NSApplication.shared
    func draw(_ name: String, _ change: (SetupModel) -> Void) {
        let m = SetupModel()
        m.allowed.asksPerApp = true; m.allowed.apps = ["Claude", "ChatGPT"]
        change(m)
        let v = NSHostingView(rootView: SetupView(m: m, install: {}, ask: { _ in }, done: {}))
        v.frame = NSRect(x: 0, y: 0, width: 640, height: 690)
        let w = NSWindow(contentRect: v.frame, styleMask: [.titled], backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: .aqua); w.backgroundColor = .windowBackgroundColor; w.contentView = v
        v.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        guard let b = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1280, pixelsHigh: 1380, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
        b.size = v.bounds.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: b)
        NSColor(calibratedWhite: 0.96, alpha: 1).setFill(); v.bounds.fill()
        NSGraphicsContext.restoreGraphicsState()
        v.cacheDisplay(in: v.bounds, to: b)
        do { try b.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png")) } catch { print(error); exit(1) }
    }
    draw("1-plug") { $0.waited = 30 }
    draw("2-nocturne") { $0.onUSB = true; $0.check = .noNocturne }
    draw("3-install") { $0.onUSB = true; $0.check = .new }
    draw("4-access") { $0.onUSB = true; $0.check = .known }
    draw("5-charger") { $0.check = .known; $0.installed = true; $0.past = true; $0.allowed = Allowed(access: true, bluetooth: true, dictation: true) }
    draw("6-done") { $0.live = true; $0.overBluetooth = true; $0.allowed = Allowed(access: true, bluetooth: true, dictation: true) }
    exit(0)
}
