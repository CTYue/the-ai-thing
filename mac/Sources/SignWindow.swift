import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension Color {
    init(sign s: String) {
        let v = UInt32(s.dropFirst(), radix: 16) ?? 0x3a3f4b
        self.init(red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }
}

/// "Ends": when you touch it, or at a date and time.
struct EndsRow: View {
    @Binding var until: Date?
    var body: some View {
        HStack {
            Picker("Ends", selection: Binding(get: { until != nil }, set: { until = $0 ? Sign.ends()[2].1 : nil })) {
                Text("When I touch it").tag(false)
                Text("At a date and time").tag(true)
            }.fixedSize()
            if let u = until {
                DatePicker("Ends at", selection: Binding(get: { u }, set: { until = $0 }), in: Date()..., displayedComponents: [.date, .hourAndMinute]).labelsHidden()
            }
        }
    }
}

/// Write your own sign, or change the small line of a ready-made one.
final class SignModel: ObservableObject {
    @Published var sign: Sign
    let signs: Signs
    init(_ signs: Signs, _ id: String, ends: Bool = false) { self.signs = signs; sign = signs.sign(id); if ends { until = Sign.ends()[2].1 } }
    var choice: String { get { sign.id } set { let u = until; sign = signs.sign(newValue); until = u } }
    /// With an end time the small line is written from it, unless you type your own.
    var until: Date? {
        get { sign.until }
        set {
            let usual = signs.sign(sign.id).sub
            if newValue != nil, sign.until == nil, sign.sub == usual { sign.sub = "" }
            if newValue == nil, sign.sub.isEmpty { sign.sub = usual }
            sign.until = newValue
        }
    }
    var line: String { sign.sub.isEmpty ? sign.line() : sign.sub }
}

struct SignView: View {
    @ObservedObject var m: SignModel
    let show: (Sign) -> Void, cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            preview
            Picker("Sign", selection: $m.choice) {
                ForEach(Sign.presets.map(\.id) + ["own"], id: \.self) { Text(Sign.names[$0] ?? $0).tag($0) }
            }
            if m.sign.id == "own" {
                TextField("Words, such as “Gone hiking”", text: $m.sign.words)
                Picker("Color", selection: $m.sign.color) { ForEach(Sign.colors, id: \.1) { Text($0.0).tag($0.1) } }
            }
            EndsRow(until: $m.until)
            TextField(m.until == nil ? "Small line (optional)" : m.sign.line(), text: $m.sign.sub)
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Show") { m.signs.save(m.sign); show(m.sign) }.keyboardShortcut(.defaultAction)
                    .disabled(m.sign.words.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }.padding(20).frame(width: 480)
    }

    private var lit: Bool { m.signs.style == "tubes" }
    private var preview: some View {
        VStack(alignment: .leading, spacing: 8) {
            let words = m.sign.words.isEmpty ? "Your words" : m.sign.words, glow = Color(sign: m.sign.color)
            if lit {
                Text(words.uppercased()).font(.system(size: 62, weight: .light, design: .rounded)).minimumScaleFactor(0.2).lineLimit(3)
                    .shadow(color: glow, radius: 2).shadow(color: glow, radius: 6).shadow(color: glow, radius: 14)
            } else { Text(words).font(.system(size: 78, weight: .heavy)).minimumScaleFactor(0.2).lineLimit(3) }
            if !m.line.isEmpty { Text(m.line).font(.system(size: 21, weight: .semibold)).lineLimit(1) }
        }
        .foregroundStyle(.white).padding(.horizontal, 26).frame(width: 409, height: 222, alignment: .leading)
        .background(lit ? Color(sign: "#0a0f20") : Color(sign: m.sign.color), in: RoundedRectangle(cornerRadius: 34))
        .overlay(RoundedRectangle(cornerRadius: 34).stroke(.white.opacity(0.6), lineWidth: 1.5))
        .frame(width: 440, height: 264).background(Color(red: 0.12, green: 0.2, blue: 0.32), in: RoundedRectangle(cornerRadius: 12))
    }
}

final class PictureModel: ObservableObject {
    @Published var photo: CGImage
    @Published var place = Placing()
    @Published var words = ""
    @Published var until: Date?
    @Published var problem = ""
    private var from: (Double, Double)?
    init(_ p: CGImage) { photo = p }

    func drag(_ t: CGSize, scale: Double) {
        let f = from ?? (place.x, place.y)
        from = f
        place.x = f.0 + t.width * scale; place.y = f.1 + t.height * scale
    }
    func dropped() {
        from = nil
        // Forget movement beyond the edge, so dragging back answers at once.
        let r = place.rect(photo)
        place.x = r.midX - Placing.width / 2; place.y = Placing.height / 2 - r.midY
    }
}

struct PictureView: View {
    @ObservedObject var m: PictureModel
    let signs: Signs, show: (Sign) -> Void, cancel: () -> Void, another: (@escaping (CGImage) -> Void) -> Void
    var wall: ((Icon) -> Void)?     // set when the picture is for the wallpaper instead of a sign

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            preview
            HStack {
                Picker("", selection: $m.place.fill) { Text("Fill the screen").tag(true); Text("Show all of it").tag(false) }.pickerStyle(.segmented).labelsHidden().frame(width: 230)
                Spacer()
                Text("Size")
                Slider(value: $m.place.zoom, in: 1...4).frame(width: 150).accessibilityLabel("Size")
            }
            if wall == nil {
                TextField("Words on the picture (optional)", text: $m.words)
                EndsRow(until: $m.until)
            } else {
                Text("It stays until you remove it or quit The AiThing. It is never saved.").foregroundStyle(.secondary)
            }
            if !m.problem.isEmpty { Text(m.problem).foregroundStyle(.red) }
            HStack {
                Button("Choose Another…") { another { m.photo = $0; m.place = Placing() } }
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button(wall == nil ? "Show" : "Use as Wallpaper", action: finish).keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 540)
    }

    private var preview: some View {
        ZStack(alignment: .bottomLeading) {
            if let i = m.place.draw(m.photo) { Image(decorative: i, scale: 1).resizable().frame(width: 500, height: 300) }
            if wall != nil { keys }
            if !m.words.isEmpty {
                LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .top, endPoint: .bottom).frame(height: 150)
                Text(m.words).font(.system(size: 46, weight: .heavy)).minimumScaleFactor(0.3).lineLimit(2).foregroundStyle(.white).padding(.horizontal, 27).padding(.bottom, 20)
            }
        }
        .frame(width: 500, height: 300).clipShape(RoundedRectangle(cornerRadius: 12)).contentShape(Rectangle())
        .gesture(DragGesture().onChanged { m.drag($0.translation, scale: 1.6) }.onEnded { _ in m.dropped() })
        .accessibilityLabel("Preview. Drag to move the picture")
    }

    /// Where the keys and the panel will be, so you can see what they cover. 500 points stand for 800 pixels.
    private var keys: some View {
        VStack(spacing: 35) {
            HStack(spacing: 10) {
                ForEach([("mic.fill", "#0a6cf0"), ("checkmark", "#119a3a"), ("xmark", "#dc231e"), ("stop.fill", "#14181f")], id: \.0) { icon, color in
                    RoundedRectangle(cornerRadius: 32).fill(Color(sign: color).opacity(0.8)).stroke(.white.opacity(0.5)).frame(width: 111, height: 134)
                        .overlay(Image(systemName: icon).font(.system(size: 34, weight: .semibold)).foregroundStyle(.white))
                }
            }
            RoundedRectangle(cornerRadius: 32).fill(Color(sign: "#0d1424").opacity(0.66)).stroke(.white.opacity(0.5)).frame(width: 480, height: 88)
        }.frame(width: 500, height: 300).allowsHitTesting(false).accessibilityHidden(true)
    }

    private func finish() {
        if let wall {
            guard let i = m.place.draw(m.photo).flatMap(Icon.wall) else { m.problem = "This picture could not be prepared"; return }
            return wall(i)
        }
        guard let i = m.place.draw(m.photo).flatMap(Icon.screen) else { m.problem = "This picture could not be prepared"; return }
        do {
            var s = try signs.keep(i, words: m.words.trimmingCharacters(in: .whitespaces))
            s.until = m.until
            show(s)
        } catch { m.problem = "Could not save: \(error.localizedDescription)" }
    }
}

final class SignWindow {
    private var window: NSWindow?
    private let signs: Signs, show: (Sign) -> Void
    init(_ s: Signs, _ show: @escaping (Sign) -> Void) { signs = s; self.show = show }

    private func open<V: View>(_ title: String, _ v: V) {
        window?.close()
        let w = NSWindow(contentViewController: NSHostingController(rootView: v))
        w.title = title
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        window = w
        NSApp.comeForward { w.showInMiddle() }
    }
    private func done(_ s: Sign?) { window?.close(); if let s { show(s) } }

    func words(_ id: String = "own", ends: Bool = false) { open("Write or Change a Sign", SignView(m: SignModel(signs, id, ends: ends), show: { [weak self] in self?.done($0) }, cancel: { [weak self] in self?.done(nil) })) }

    func picture() {
        choose { [weak self] p in
            guard let self else { return }
            self.open("Show a Picture", PictureView(m: PictureModel(p), signs: self.signs, show: { [weak self] in self?.done($0) }, cancel: { [weak self] in self?.done(nil) }, another: { [weak self] in self?.choose($0) }))
        }
    }

    func wallpaper(_ use: @escaping (Icon) -> Void) {
        choose { [weak self] p in
            guard let self else { return }
            var v = PictureView(m: PictureModel(p), signs: self.signs, show: { _ in }, cancel: { [weak self] in self?.done(nil) }, another: { [weak self] in self?.choose($0) })
            v.wall = { [weak self] in use($0); self?.done(nil) }
            self.open("Use a Picture as Wallpaper", v)
        }
    }

    private var picking: NSOpenPanel?
    /// Never modal: that would stop every timer, and with them the buttons on the AI Thing.
    private func choose(_ use: @escaping (CGImage) -> Void) {
        picking?.cancel(nil)
        let o = NSOpenPanel()
        o.allowedContentTypes = [.image]
        o.message = "Choose a picture for the AI Thing"
        picking = o
        NSApp.comeForward { [weak self] in
            o.begin { answer in
                if self?.picking === o { self?.picking = nil }
                guard answer == .OK, let u = o.url else { return }
                if let i = Placing.load(u) { return use(i) }
                log("could not open a chosen picture")
                self?.problem()
            }
            o.makeKeyAndOrderFront(nil)
        }
    }

    private func problem() {
        let a = NSAlert()
        a.messageText = "This picture could not be opened"
        a.informativeText = "Try another one, such as a JPEG, PNG or HEIC."
        a.runModal()
    }
}
