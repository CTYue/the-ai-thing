import CryptoKit
import Foundation

/// The version of the Car Thing's program that came with this app.
struct Package {
    struct Info: Codable { var code: String, web: String, version: Int? = nil }
    struct Part { var kind: String, data: Data, sha: String }
    var info: Info, app: Part, web: Part

    static let folder = ProcessInfo.processInfo.environment["AITHING_PACKAGE"].map { URL(fileURLWithPath: $0) }
        ?? Bundle.main.resourceURL?.appendingPathComponent("device")

    static func load() -> Package? {
        guard let f = folder else { return nil }
        func part(_ kind: String) throws -> Part {
            let d = try Data(contentsOf: f.appendingPathComponent(kind))
            return Part(kind: kind, data: d, sha: SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined())
        }
        do {
            return Package(info: try JSONDecoder().decode(Info.self, from: Data(contentsOf: f.appendingPathComponent("info.json"))), app: try part("app"), web: try part("web"))
        } catch { log("update: no package for the AI Thing (\(error.localizedDescription))"); return nil }
    }

    /// Only the screen files when the program itself is the same. nil if there is nothing new.
    func needed(code: String, web: String) -> Part? { code != info.code ? app : web != info.web ? self.web : nil }
}

/// Sends a new version to the Car Thing in the background, over USB or Bluetooth. It goes on after a lost connection.
final class Updater {
    enum Phase: Equatable { case idle, sending, ready, restarting, failed(String) }
    private(set) var phase = Phase.idle
    private(set) var at = 0
    private let package: Package?
    private let store: UserDefaults
    private var part: Package.Part?
    private var next = 0, heard = Date(), damaged = 0
    private var known = false, connected = false
    /// The Car Thing got its version from another Mac with a newer app. Never put an older one back.
    private var newer = false
    var send: (Message) -> Void = { _ in }
    static let chunk = 1800, window = 4 * chunk

    init(_ p: Package? = Package.load(), store: UserDefaults = .standard) { package = p; self.store = store }

    /// Called when a link comes up, with what the Car Thing said about itself.
    func up(_ about: Message?) {
        connected = true
        known = about != nil
        part = nil
        newer = ((about?["version"] as? NSNumber)?.intValue ?? 0) > (package?.info.version ?? 0)
        if newer { log("update: the AI Thing is newer than this app"); return finish() }
        guard let about, let p = package, let code = about["code"] as? String, let web = about["web"] as? String else { return }
        part = p.needed(code: code, web: web)
        guard let want = part else {
            if about["trying"] != nil { phase = .restarting } else { finish() }
            return
        }
        guard store.string(forKey: "update") == want.sha else { phase = .idle; return }
        if about["bad"] as? String == want.sha { return fail("The new version did not start, so the AI Thing went back") }
        offer()
    }

    private func finish() {
        if store.string(forKey: "update") != nil { log("update: the AI Thing has the new version") }
        store.removeObject(forKey: "update")
        phase = .idle
    }

    func down() { connected = false }

    func start() {
        guard let p = part else { return }
        store.set(p.sha, forKey: "update")
        damaged = 0
        log("update: sending the \(p.kind == "app" ? "program" : "screen files") (\(p.data.count) bytes)")
        offer()
    }

    func cancel() { store.removeObject(forKey: "update"); phase = .idle }

    private func fail(_ why: String) {
        log("update: \(why)")
        store.removeObject(forKey: "update")
        phase = .failed(why)
    }

    private func offer() {
        guard connected, let p = part else { return }
        phase = .sending
        heard = Date()
        send(["t": "updq", "kind": p.kind, "sha": p.sha, "size": p.data.count])
    }

    func got(_ m: Message) {
        if m["kept"] != nil { return finish() }
        guard let p = part, m["sha"] as? String == p.sha, phase == .sending || phase == .restarting else { return }
        heard = Date()
        if let e = m["err"] as? String { return fail(e) }
        guard phase == .sending, let n = (m["at"] as? NSNumber)?.intValue, n >= 0, n <= p.data.count else { return }
        if m["damaged"] != nil {
            damaged += 1
            if damaged > 2 { return fail("The update keeps arriving damaged") }
        }
        if n * 10 / p.data.count != at * 10 / p.data.count { log("update: \(n * 100 / p.data.count)%") }
        at = n
        if m["done"] != nil { phase = .ready; return }
        if m["start"] != nil { next = n }
        while next < p.data.count, next - at < Self.window {
            let d = p.data.subdata(in: next..<min(next + Self.chunk, p.data.count))
            send(["t": "updd", "sha": p.sha, "at": next, "d": d.base64EncodedString()])
            next += d.count
        }
    }

    /// `quiet` means you are not talking, pressing or being asked something, so a short restart is fine.
    func tick(quiet: Bool) {
        guard connected, let p = part else { return }
        let since = Date().timeIntervalSince(heard)
        if phase == .ready, quiet {
            log("update: restarting the AI Thing")
            phase = .restarting
            heard = Date()
            send(["t": "updgo", "sha": p.sha])
        } else if phase == .sending && since > 30 || phase == .restarting && since > 60 { offer() }
    }

    /// Lines for the menu: what is going on, and what a click would do.
    func menu(over link: String?) -> (info: String?, action: String?) {
        switch phase {
        case .sending: return ("Updating the AI Thing, \(at * 100 / max(1, part?.data.count ?? 1))%" + (connected ? "" : ", waiting for it"), "Stop the Update")
        case .ready, .restarting: return ("Updating the AI Thing, restarting it", nil)
        case .failed(let why): return (why, connected && part != nil ? "Try the Update Again" : nil)
        case .idle:
            guard connected, package != nil else { return (nil, nil) }
            guard known else { return ("To update the AI Thing, connect it by USB once", nil) }
            if newer { return ("The AI Thing has a newer version. Update this app too", nil) }
            guard let p = part else { return (nil, nil) }
            let minutes = max(1, Int((Double(p.data.count) / 2000 / 60).rounded(.up)))
            return (nil, "Update the AI Thing (" + (link == "usb" ? "a few seconds)" : "about \(minutes) minute\(minutes == 1 ? "" : "s"))"))
        }
    }
}

/// `--update` sends the update from the command line and leaves when it is in use. For tests.
func updateFromCommandLine() -> Never {
    let name = "local.aikeys.update-test.\(getpid())"
    guard let store = UserDefaults(suiteName: name), let s = try? String(contentsOf: Config.folder.appendingPathComponent("secret"), encoding: .utf8),
          let secret = Data(hex: s.trimmingCharacters(in: .whitespacesAndNewlines)) else { print("no secret"); exit(1) }
    store.removePersistentDomain(forName: name)
    let u = Updater(store: store), l = USBLink(name: "usb", secret: secret)
    var asked = false
    u.send = { l.send($0) }
    l.onMessage = { _, m in if m["t"] as? String == "upd" { u.got(m) } }
    l.onChange = {
        guard l.live else { return u.down() }
        u.up(l.about)
        if !asked { asked = true; u.menu(over: "usb").action == nil ? print("nothing to update") : u.start() }
    }
    l.tick()
    Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in
        l.tick(); u.tick(quiet: true)
        var code: Int32?
        if case .failed = u.phase { code = 3 } else if asked, u.phase == .idle { code = 0 }
        if let code { store.removePersistentDomain(forName: name); exit(code) }
    }
    Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in l.beat() }
    RunLoop.main.run()
    exit(1)
}
