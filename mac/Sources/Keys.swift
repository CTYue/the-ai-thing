import AppKit

enum Keys {
    static let codes: [String: CGKeyCode] = ["return": 36, "escape": 53, "space": 49, "tab": 48, "delete": 51,
        "a": 0, "b": 11, "c": 8, "d": 2, "e": 14, "f": 3, "g": 5, "h": 4, "i": 34, "j": 38, "k": 40, "l": 37, "m": 46,
        "n": 45, "o": 31, "p": 35, "q": 12, "r": 15, "s": 1, "t": 17, "u": 32, "v": 9, "w": 13, "x": 7, "y": 16, "z": 6,
        "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, ".": 47]
    static let flags: [String: CGEventFlags] = ["cmd": .maskCommand, "ctrl": .maskControl, "alt": .maskAlternate, "shift": .maskShift]

    static func parse(_ s: String) -> (CGKeyCode, CGEventFlags)? {
        var f: CGEventFlags = [], parts = s.lowercased().split(separator: "+").map(String.init)
        guard let k = parts.popLast(), let code = codes[k] else { return nil }
        for p in parts { guard let x = flags[p] else { return nil }; f.insert(x) }
        return (code, f)
    }

    /// The app the keys are for. Since macOS 27.3 you allow apps one by one, and keys without an address are dropped.
    static var pid: pid_t = 0

    static func deliver(_ e: CGEvent?) { if pid > 0 { e?.postToPid(pid) } else { e?.post(tap: .cghidEventTap) } }

    static func send(_ all: [String]) -> Bool {
        let parsed = all.compactMap(parse)
        guard parsed.count == all.count else { return false }
        for (code, f) in parsed { post(code, f); usleep(60_000) }
        return true
    }

    /// Backspace, quicker than `send`.
    static func erase(_ n: Int) { for _ in 0..<n { post(51, []); usleep(8_000) } }

    static func type(_ s: String) {
        let u = Array(s.utf16)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
            e?.flags = []
            e?.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u)
            deliver(e)
        }
        usleep(120_000)
    }

    private static func post(_ code: CGKeyCode, _ f: CGEventFlags) {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
            e?.flags = f
            deliver(e)
        }
    }
}
