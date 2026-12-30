import CoreGraphics
import Foundation

/// Whether your Mac is locked, at the login window, or used by someone else.
enum Lock {
    static var on: Bool { locked(CGSessionCopyCurrentDictionary() as? [String: Any]) }

    static func locked(_ s: [String: Any]?) -> Bool {
        guard let s else { return true }        // no session on the screen
        return (s["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue == true || (s["kCGSSessionOnConsoleKey"] as? NSNumber)?.boolValue == false
    }

    /// What still works while it is locked: music and volume, never your AI apps.
    static func allows(_ act: String) -> Bool { act.hasPrefix("music_") }

    /// The Car Thing's clock is wrong, so it gets your local time and counts on from there.
    static func clock(_ now: Date = Date(), zone: TimeZone = .current) -> Message {
        ["at": Int((now.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: now))) * 1000)]
    }
}
