import CoreGraphics
import Foundation

/// Whether your Mac is locked, at the login window, or used by someone else.
enum Lock {
    static var on: Bool { locked(CGSessionCopyCurrentDictionary() as? [String: Any]) }

    static func locked(_ s: [String: Any]?) -> Bool {
        guard let s else { return true }        // no session on the screen
        return (s["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue == true || (s["kCGSSessionOnConsoleKey"] as? NSNumber)?.boolValue == false
    }

    /// The Car Thing's clock is wrong, so it gets your local time and counts on from there.
    static func clock(_ now: Date = Date(), zone: TimeZone = .current, locale: Locale = .current) -> Message {
        let hours = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale) ?? "a"
        return ["at": Int((now.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: now))) * 1000), "h24": !hours.contains("a")]
    }
}
