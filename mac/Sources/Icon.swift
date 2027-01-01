import AppKit
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A small round-icon-sized JPEG of the assistant's face, remade when the file changes.
struct Icon {
    let key: String, jpeg: Data
    private static var cache: (path: String, date: Date, icon: Icon)?

    static func load(_ p: String) -> Icon? {
        let path = (p as NSString).expandingTildeInPath
        guard let date = try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date else { return nil }
        if let c = cache, c.path == path, c.date == date { return c.icon }
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let full = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        // Muse draws a centred, waist-up figure, so the face fills the top middle of the picture.
        let w = Double(full.width), side = w * 0.54
        guard let face = full.cropping(to: CGRect(x: (w - side) / 2, y: 0, width: side, height: min(side, Double(full.height)))),
              let icon = make({ $0.draw(face, in: CGRect(x: 0, y: 0, width: 112, height: 112)) }) else { return nil }
        cache = (path, date, icon)
        return icon
    }

    private static var apps: [String: Icon] = [:]

    /// The app's own icon, on the same colour as the panel it sits in.
    static func app(_ a: NSRunningApplication) -> Icon? {
        a.bundleIdentifier.flatMap { picture($0) { a.icon } }
    }
    /// The same for an app that is not open.
    static func app(at u: URL) -> Icon? { picture(u.path) { NSWorkspace.shared.icon(forFile: u.path) } }

    private static func picture(_ id: String, _ image: () -> NSImage?) -> Icon? {
        if let i = apps[id] { return i }
        var r = CGRect(x: 0, y: 0, width: 112, height: 112)
        guard let image = image()?.cgImage(forProposedRect: &r, context: nil, hints: nil) else { return nil }
        let icon = make { $0.draw(image, in: CGRect(x: 0, y: 0, width: 112, height: 112)) }
        apps[id] = icon
        return icon
    }

    /// An album cover. Bigger than one message, so it is sent in parts.
    static func cover(_ d: Data) -> Icon? {
        guard let src = CGImageSourceCreateWithData(d as CFData, nil), let i = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        // Fill the square; video covers are wide.
        let w = Double(i.width), h = Double(i.height), k = 200 / min(w, h)
        return make(size: 200, limit: 14000) { $0.draw(i, in: CGRect(x: (200 - w * k) / 2, y: (200 - h * k) / 2, width: w * k, height: h * k)) }
    }

    private static func make(size: Int = 112, limit: Int = 5600, _ draw: (CGContext) -> Void) -> Icon? {
        guard let g = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        g.setFillColor(CGColor(srgbRed: 0x1c / 255, green: 0x1c / 255, blue: 0x1e / 255, alpha: 1))
        g.fill(CGRect(x: 0, y: 0, width: size, height: size))
        g.interpolationQuality = .high
        draw(g)
        guard let small = g.makeImage() else { return nil }
        return pack(small, limit)
    }

    /// A picture for the whole screen.
    static func screen(_ i: CGImage) -> Icon? { pack(i, 70000) }
    /// Smaller when that still looks good, so it arrives sooner over Bluetooth.
    static func wall(_ i: CGImage) -> Icon? { pack(i, 45000, worst: 0.5) ?? screen(i) }

    private static func pack(_ small: CGImage, _ limit: Int, worst: Double = 0) -> Icon? {
        // The Car Thing accepts messages up to 8 KB; base64 adds a third.
        for q in [0.85, 0.7, 0.5, 0.3, 0.15] where q >= worst {
            let d = NSMutableData()
            guard let out = CGImageDestinationCreateWithData(d, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(out, small, [kCGImageDestinationLossyCompressionQuality: q] as CFDictionary)
            guard CGImageDestinationFinalize(out) else { return nil }
            if d.length <= limit {
                let key = SHA256.hash(data: d as Data).prefix(6).map { String(format: "%02x", $0) }.joined()
                return Icon(key: key, jpeg: d as Data)
            }
        }
        return nil
    }
}
