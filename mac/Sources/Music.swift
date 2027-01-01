import AppKit
import AudioToolbox

/// Controls and describes whatever is playing on this Mac, like the media keys on a normal keyboard.
/// macOS 27 ignores simulated media keys, so this asks the system's media control directly. It needs no permission,
/// but it is a private Apple framework and a macOS update could change it.
final class Music {
    static let commands: [String: Int32] = ["music_play": 2, "music_next": 4, "music_prev": 5]
    typealias Send = @convention(c) (Int32, CFDictionary?) -> Bool
    static let send: Send? = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW)
        .flatMap { dlsym($0, "MRMediaRemoteSendCommand") }.map { unsafeBitCast($0, to: Send.self) }

    struct Playing: Decodable, Equatable { var title: String?, artist: String?, len: Double?, on: Bool?, pos: Double?, art: String?, app: String?, ask: String?, error: String? }
    private(set) var now = Playing()
    private(set) var art: Icon?
    private var at = Date(), pausedSince = Date.distantPast, reader: Process?, rest = Data()
    var onChange: (() -> Void)?

    /// A paused song stays on the Car Thing for a minute, then your assistant comes back.
    static let linger = 60.0

    func start() {
        guard let script = Bundle.main.url(forResource: "nowplaying", withExtension: "js") else { return log("music: nowplaying.js is missing") }
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-l", "JavaScript", script.path]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        rest = Data()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { self?.read(d) }
        }
        p.terminationHandler = { [weak self] _ in DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self?.start() } }
        do { try p.run(); reader = p } catch { log("music: \(error.localizedDescription)") }
    }

    private func read(_ d: Data) {
        rest += d
        while let i = rest.firstIndex(of: 10) {
            let line = Data(rest[rest.startIndex..<i])
            rest = Data(rest[rest.index(after: i)...])
            take(line)
        }
    }

    func take(_ line: Data) {
        guard let p = try? JSONDecoder().decode(Playing.self, from: line) else { return }
        if let e = p.error { return log("music: \(e)") }
        let was = now.on == true
        now = p
        at = Date()
        if let a = p.art {
            art = Data(base64Encoded: a).flatMap(Icon.cover); now.art = nil
            round += 1
            if art == nil, p.ask?.isEmpty == false { askForCover(round, tries: 2) }
        }
        if p.title == nil { art = nil }
        if was, p.on != true {
            pausedSince = Date()
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.linger + 0.5) { [weak self] in self?.onChange?() }
        }
        onChange?()
    }

    var state: String { now.title == nil ? "" : now.on == true ? "playing" : "paused" }

    private var round = 0
    /// There is a cover, but the app gives it only when asked. See mac/cover.m.
    private func askForCover(_ n: Int, tries: Int) {
        guard let lib = Bundle.main.privateFrameworksURL?.appendingPathComponent("cover.dylib").path else { return }
        DispatchQueue.global().async { [weak self] in
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            p.arguments = ["-e", "alarm 6; require DynaLoader; my $l = DynaLoader::dl_load_file($ARGV[0], 0) or exit 1; my $s = DynaLoader::dl_find_symbol($l, 'aithing_cover') or exit 1; DynaLoader::dl_install_xsub('main::cover', $s); cover();", lib]
            p.standardOutput = out; p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return }
            let d = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            if p.terminationStatus != 0 { log("music: the cover helper ended with \(p.terminationStatus)") }
            DispatchQueue.main.async {
                guard let self, self.round == n else { return }   // another song by now
                if let c = Icon.cover(d) { self.art = c; self.onChange?() }
                else if tries > 1 { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if self.round == n { self.askForCover(n, tries: tries - 1) } } }
            }
        }
    }

    /// The logo of the app that plays.
    var logo: Icon? { now.app.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.flatMap(Icon.app(at:)) }

    /// `stays` also gives a song that was paused long ago.
    func message(stays: Bool = false) -> Message? {
        guard let t = now.title, stays || now.on == true || Date().timeIntervalSince(pausedSince) < Self.linger else { return nil }
        let len = now.len ?? 0, pos = (now.pos ?? 0) + (now.on == true ? Date().timeIntervalSince(at) : 0)
        var m: Message = ["title": String(t.prefix(90)), "artist": String((now.artist ?? "").prefix(60)), "on": now.on == true]
        if len.isFinite, len > 0 { m["len"] = Int(len * 1000); m["pos"] = Int(min(pos, len) * 1000) }   // live streams have no length
        if let art { m["art"] = art.key }
        return m
    }

    /// Show What's Playing When Locked, in the menu. On until you turn it off.
    static var showsLocked: Bool {
        get { UserDefaults.standard.object(forKey: "songWhenLocked") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "songWhenLocked") }
    }
    /// What the fourth key shows on a locked Mac, and the logo of the app that plays it.
    func whenLocked(asleep: Bool, shows: Bool = showsLocked) -> (song: Message, logo: Icon?)? {
        guard shows, !asleep, var m = message(stays: true) else { return nil }
        let logo = logo
        if let logo { m["icon"] = logo.key }
        return (m, logo)
    }

    func perform(_ act: String) -> Outcome {
        if act == "music_up" || act == "music_down" {
            guard let v = Volume.level else { return Outcome(ok: false, text: "This speaker has no volume control") }
            Volume.level = Volume.next(v, up: act == "music_up")
            return Outcome(ok: true, text: "")
        }
        guard let c = Self.commands[act], let send = Self.send else { return Outcome(ok: false, text: "Music keys do not work on this macOS") }
        return send(c, nil) ? Outcome(ok: true, text: "") : Outcome(ok: false, text: "Start music on your Mac first")
    }
}

/// The Mac's sound volume, 0 to 1.
enum Volume {
    static func next(_ v: Float, up: Bool) -> Float { min(1, max(0, v + (up ? 0.04 : -0.04))) }

    private static func address(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static var speaker: AudioObjectID? {
        var a = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal), id = AudioObjectID(0), n = UInt32(4)
        return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &n, &id) == noErr && id != 0 ? id : nil
    }

    static var percent: Int? { level.map { Int(($0 * 100).rounded()) } }

    static var level: Float? {
        get {
            var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput), v = Float32(0), n = UInt32(4)
            guard let s = speaker, AudioObjectGetPropertyData(s, &a, 0, nil, &n, &v) == noErr else { return nil }
            return v
        }
        set {
            guard let s = speaker, var v = newValue else { return }
            var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
            AudioObjectSetPropertyData(s, &a, 0, nil, 4, &v)
            var m = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput), off = UInt32(0)
            if v > 0, AudioObjectHasProperty(s, &m) { AudioObjectSetPropertyData(s, &m, 0, nil, 4, &off) }
        }
    }
}
