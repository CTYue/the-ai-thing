import AppKit
import CoreImage

/// A message that fills the Car Thing's screen until you touch it.
struct Sign: Codable, Equatable {
    var n = 0            // new each time it is shown, so an old "take it down" cannot hit a newer sign
    var id: String, words: String, sub = "", color = "#3a3f4b"
    var icon: String?, pic: String?
    var until: Date?     // when it ends by itself; nil: when you touch it

    static let presets = [Sign(id: "open", words: "Open", sub: "Come on in", color: "#12a150", icon: "door"),
                          Sign(id: "closed", words: "Closed", color: "#2f6df0", icon: "lock"),
                          Sign(id: "brb", words: "Be right back", sub: "Back in a few minutes", color: "#d96a00", icon: "cup"),
                          Sign(id: "ooo", words: "Out of office", color: "#c22a9e", icon: "bag"),
                          Sign(id: "dnd", words: "Do not disturb", color: "#e0201b", icon: "moon")]
    static let names = ["open": "Open", "closed": "Closed", "brb": "Be Right Back", "ooo": "Out of Office", "dnd": "Do Not Disturb", "own": "Your Own Words"]
    static let colors = [("Green", "#12a150"), ("Blue", "#2f6df0"), ("Amber", "#d96a00"), ("Pink", "#c22a9e"), ("Red", "#e0201b"), ("Graphite", "#3a3f4b")]

    /// The small line, written from the end time. It names the day, because "tomorrow" would be wrong after midnight.
    func line(now: Date = Date(), calendar: Calendar = .current, hours: Locale.HourCycle = Locale.current.hourCycle) -> String {
        guard let until, id != "pic" else { return "" }
        var c = Locale.Components(identifier: "en_US")
        c.hourCycle = hours
        func f(_ s: Date.FormatStyle) -> String {
            var s = s
            s.locale = Locale(components: c); s.timeZone = calendar.timeZone; s.calendar = calendar
            return until.formatted(s).replacingOccurrences(of: "\u{202f}", with: " ")
        }
        let time = f(.dateTime.hour().minute()), back = id == "brb" || id == "ooo", start = back ? "Back" : id == "closed" ? "Opens" : "Until"
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: until)).day ?? 0
        if days == 0 { return start == "Until" ? "Until \(time)" : "\(start) at \(time)" }
        let day = days < 7 ? f(.dateTime.weekday(.abbreviated)) : f(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        return start == "Until" ? "Until \(day), \(time)" : "\(start) \(day) at \(time)"
    }

    /// The quick choices in the menu, in whole minutes.
    static func ends(now: Date = Date(), calendar: Calendar = .current) -> [(String, Date)] {
        let minute = Date(timeIntervalSinceReferenceDate: (now.timeIntervalSinceReferenceDate / 60).rounded(.up) * 60)
        var all = [("For 15 Minutes", 15), ("For 30 Minutes", 30), ("For 1 Hour", 60), ("For 2 Hours", 120)].map { ($0.0, minute.addingTimeInterval(Double($0.1) * 60)) }
        if let d = calendar.date(byAdding: .day, value: 1, to: now), let t = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: d) {
            all.append(("Until Tomorrow", t))
            if let m = calendar.nextDate(after: calendar.startOfDay(for: d), matching: DateComponents(hour: 9, weekday: 2), matchingPolicy: .nextTime), m > t { all.append(("Until Monday", m)) }
        }
        return all
    }

    var message: Message {
        var m: Message = ["n": n, "id": id, "words": String(words.prefix(60)), "sub": String((sub.isEmpty ? line() : sub).prefix(40)), "color": color]
        if let until { m["left"] = max(0, Int(until.timeIntervalSinceNow * 1000)) }
        if let icon { m["icon"] = icon }
        if let pic { m["pic"] = pic }
        return m
    }
}

/// Which sign is up, and what you wrote on them.
final class Signs {
    private let store: UserDefaults, folder: URL
    init(store: UserDefaults = .standard, folder: URL = Config.folder.appendingPathComponent("pictures")) { self.store = store; self.folder = folder }

    private func get<T: Decodable>(_ k: String) -> T? { store.data(forKey: k).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
    private func put<T: Encodable>(_ k: String, _ v: T?) { store.set(v.flatMap { try? JSONEncoder().encode($0) }, forKey: k) }

    static let styles = [("tubes", "Lit Tubes"), ("glass", "Colored Glass")]
    var style: String {
        get { store.string(forKey: "sign.style") == "glass" ? "glass" : "tubes" }
        set { store.set(newValue, forKey: "sign.style") }
    }
    private(set) var now: Sign? {
        get { let s: Sign? = get("sign"); return s?.until.map { $0 <= Date() } == true ? nil : s }
        set { put("sign", newValue) }
    }
    /// Your version of a sign, or the original.
    func sign(_ id: String) -> Sign {
        get("sign.\(id)") ?? Sign.presets.first { $0.id == id } ?? Sign(id: "own", words: "", color: "#2f6df0")
    }
    func show(_ s: Sign) {
        var s = s
        s.n = max(Int(Date().timeIntervalSince1970 * 1000), (now?.n ?? 0) + 1)
        now = s
        tidy()
    }
    func off(_ n: Int? = nil) {
        let up: Sign? = get("sign")     // also one that has just run out
        if n == nil || n == up?.n { now = nil; tidy() }
    }
    /// Remembers your words and color. A line written for one end time is not kept.
    func save(_ s: Sign) {
        var s = s
        if s.until != nil { s.sub = sign(s.id).sub }
        s.until = nil; s.n = 0
        put("sign.\(s.id)", s)
    }

    private func file(_ key: String) -> URL { folder.appendingPathComponent(key + ".jpg") }
    func jpeg(_ key: String) -> Data? { try? Data(contentsOf: file(key)) }

    /// Holds the finished picture while its sign is up, without the original's date, place or camera.
    func keep(_ i: Icon, words: String) throws -> Sign {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try i.jpeg.write(to: file(i.key), options: .atomic)
        return Sign(id: "pic", words: words, pic: i.key)
    }

    /// No picture outlives its sign.
    func tidy() {
        let up = now?.pic.map { $0 + ".jpg" }
        for f in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where f.hasSuffix(".jpg") && f != up {
            do { try FileManager.default.removeItem(at: folder.appendingPathComponent(f)) } catch { log("could not delete a sign picture: \(error.localizedDescription)") }
        }
        store.removeObject(forKey: "sign.pictures")   // the list earlier versions kept
    }
}

/// Places a photo on the 800 by 480 screen.
struct Placing {
    static let width = 800.0, height = 480.0
    var fill = true, zoom = 1.0, x = 0.0, y = 0.0     // x and y move the photo, in screen pixels

    static func load(_ u: URL) -> CGImage? {
        guard let s = CGImageSourceCreateWithURL(u as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                         kCGImageSourceThumbnailMaxPixelSize: 2000] as CFDictionary)
    }

    /// Never lets a gap show at the edge.
    func rect(_ i: CGImage) -> CGRect {
        let w = Double(i.width), h = Double(i.height), k = (fill ? max(Self.width / w, Self.height / h) : min(Self.width / w, Self.height / h)) * zoom
        func at(_ size: Double, _ room: Double, _ move: Double) -> Double {
            let mid = (room - size) / 2, most = abs(mid)
            return mid + min(most, max(-most, move))
        }
        return CGRect(x: at(w * k, Self.width, x), y: at(h * k, Self.height, -y), width: w * k, height: h * k)
    }

    func draw(_ i: CGImage) -> CGImage? {
        guard let g = CGContext(data: nil, width: 800, height: 480, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let all = CGRect(x: 0, y: 0, width: 800, height: 480), r = rect(i)
        g.setFillColor(CGColor(gray: 0, alpha: 1)); g.fill(all)
        g.interpolationQuality = .high
        if !r.contains(all) {   // soft sides: the same photo, blurred and a little darker
            var back = Placing(); back.fill = true
            if let small = CGContext(data: nil, width: 80, height: 48, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
                small.scaleBy(x: 0.1, y: 0.1); small.interpolationQuality = .high; small.draw(i, in: back.rect(i))
                if let s = small.makeImage() {
                    let c = CIImage(cgImage: s), b = c.clampedToExtent().applyingGaussianBlur(sigma: 3).cropped(to: c.extent)
                    if let soft = Self.ci.createCGImage(b, from: c.extent) { g.draw(soft, in: all) }
                }
            }
            g.setFillColor(CGColor(gray: 0, alpha: 0.25)); g.fill(all)
        }
        g.draw(i, in: r)
        return g.makeImage()
    }
    private static let ci = CIContext()
}
