import AppKit
import SwiftUI

/// A Mac that has its own key on the Car Thing. Only one is in use at a time.
struct KnownMac: Identifiable, Equatable {
    var id: String, name: String, last: Date?, used: Bool

    static func list(_ m: Message) -> [KnownMac]? {
        (m["macs"] as? [Message])?.compactMap { x in
            guard let id = x["id"] as? String else { return nil }
            let last = (x["last"] as? NSNumber)?.doubleValue ?? 0, name = x["name"] as? String ?? ""
            return KnownMac(id: id, name: name.isEmpty ? "A Mac without a name yet" : name, last: last > 0 ? Date(timeIntervalSince1970: last) : nil, used: x["used"] as? Bool ?? false)
        }.sorted { ($0.used ? 1 : 0, $0.last ?? .distantPast) > ($1.used ? 1 : 0, $1.last ?? .distantPast) }
    }

    static let most = 5   // scripts/common.sh keeps to it when a Mac is set up
    static let myName = Host.current().localizedName ?? "A Mac"

    var line: String {
        if used { return "In use now" }
        return last.map { "Last connected " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "Not connected yet"
    }
}

final class MacsModel: ObservableObject {
    @Published var macs: [KnownMac] = []
    @Published var asking: KnownMac?      // waiting for you to confirm that it goes
    @Published var connected = true
}

struct MacsView: View {
    @ObservedObject var m: MacsModel
    let remove: (KnownMac) -> Void, done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("You can set up \(KnownMac.most) Macs, and have \(m.macs.count). One Mac uses the AI Thing at a time.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                ForEach(m.macs) { x in
                    if x != m.macs.first { Divider() }
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(x.used ? x.name + " (this Mac)" : x.name).font(.headline)
                            Text(x.line).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !x.used { Button("Remove…") { m.asking = x }.disabled(!m.connected).accessibilityLabel("Remove \(x.name)") }
                    }.padding(.vertical, 11)
                }
            }
            .padding(.horizontal, 16)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.1)))
            HStack {
                if !m.connected { Text("Connect the AI Thing to change this").foregroundStyle(.secondary) }
                Spacer()
                Button("Done", action: done).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22).frame(width: 440)
        .alert("Remove \(m.asking?.name ?? "")?", isPresented: Binding(get: { m.asking != nil }, set: { if !$0 { m.asking = nil } }), presenting: m.asking) { x in
            Button("Remove", role: .destructive) { remove(x) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("It can no longer connect to your AI Thing. To use it again, set it up over USB.") }
    }
}

final class MacsWindow {
    let model = MacsModel()
    private var window: NSWindow?

    func show(remove: @escaping (KnownMac) -> Void) {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: MacsView(m: model, remove: remove) { [weak self] in self?.window?.close() }))
            w.title = "Connected Computers"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            window = w
        }
        NSApp.comeForward { [weak self] in self?.window?.showInMiddle() }
    }
}

/// `--link` connects like the app and takes commands, one a line: use, forget ID, state NAME, stop. For tests.
func linkFromCommandLine() -> Never {
    setvbuf(stdout, nil, _IOLBF, 0)
    guard let s = try? String(contentsOf: Config.folder.appendingPathComponent("secret"), encoding: .utf8),
          let secret = Data(hex: s.trimmingCharacters(in: .whitespacesAndNewlines)) else { print("no secret"); exit(1) }
    let l = USBLink(name: "usb", secret: secret)
    if let n = ProcessInfo.processInfo.environment["AITHING_NAME"] { l.myName = n }
    l.onElsewhere = { print("in use by \($0)"); l.paused = true }
    l.onMessage = { _, m in
        if let a = KnownMac.list(m) { print("macs " + a.map { $0.name + ":" + $0.id }.joined(separator: " ")) }
        if m["t"] as? String == "press" { print("press \(m["act"] ?? "")") }
    }
    l.onChange = { print(l.live ? "connected" : "disconnected") }
    FileHandle.standardInput.readabilityHandler = { h in
        let d = h.availableData
        guard !d.isEmpty else { exit(0) }
        for line in String(decoding: d, as: UTF8.self).split(separator: "\n") {
            let p = line.split(separator: " ").map(String.init)
            DispatchQueue.main.async {
                switch p[0] {
                case "use": l.claim = true; l.paused = false; l.tick()
                case "stop": l.paused = true
                case "forget": l.send(["t": "forget", "id": p[1]])
                case "state": l.send(["t": "state", "name": p[1]])
                default: print("unknown \(line)")
                }
            }
        }
    }
    l.tick()
    Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in l.tick() }
    Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in l.beat() }
    RunLoop.main.run()
    exit(1)
}
