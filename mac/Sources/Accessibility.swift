import AppKit
import ApplicationServices

/// Reads and presses things in other apps through macOS Accessibility.
enum AX {
    static func get(_ e: AXUIElement, _ a: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
    }
    static func text(_ e: AXUIElement, _ a: String) -> String { get(e, a) as? String ?? "" }
    static func children(_ e: AXUIElement) -> [AXUIElement] { get(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    static func element(_ e: AXUIElement, _ a: String) -> AXUIElement? {
        guard let v = get(e, a), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    static func app(_ pid: pid_t) -> AXUIElement {
        let a = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(a, 0.5)
        return a
    }

    /// Chromium-based apps hide their contents until asked.
    @discardableResult
    static func wake(_ pid: pid_t) -> String {
        let a = app(pid)
        let manual = AXUIElementSetAttributeValue(a, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if manual == .success { return "manual" }
        // Chromium builds that are not Electron listen to this one instead.
        guard get(a, "AXEnhancedUserInterface") != nil else { return "native (\(manual.rawValue))" }
        let e = AXUIElementSetAttributeValue(a, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        return "enhanced (\(manual.rawValue), \(e.rawValue))"
    }

    static func buttons(in roots: [AXUIElement], seconds: Double = 1.5) -> [(AXUIElement, [String])] {
        scan(in: roots, seconds: seconds).buttons
    }

    static let boxRoles = [kAXTextAreaRole, kAXTextFieldRole]

    static func scan(in roots: [AXUIElement], seconds: Double = 1.5) -> (buttons: [(AXUIElement, [String])], boxes: [AXUIElement]) {
        let end = Date().addingTimeInterval(seconds)
        var queue = roots, at = 0, found: [(AXUIElement, [String])] = [], boxes: [AXUIElement] = []
        while at < queue.count, at < 8000, Date() < end {
            let e = queue[at]
            at += 1
            let role = text(e, kAXRoleAttribute)
            if role == kAXTextAreaRole { boxes.append(e) }
            if role == kAXButtonRole {
                guard get(e, kAXEnabledAttribute) as? Bool ?? true else { continue }
                var names = [text(e, kAXTitleAttribute), text(e, kAXDescriptionAttribute)]
                if names.allSatisfy(\.isEmpty) { names = [children(e).map { text($0, kAXValueAttribute) }.joined(separator: " ")] }
                found.append((e, names.filter { !$0.isEmpty }))
            } else {
                queue += children(e)
            }
        }
        return (found, boxes)
    }

    /// What the message box holds, or "" when it is empty or only shows its hint.
    static func draft(_ box: AXUIElement) -> String {
        let v = text(box, kAXValueAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
        return v == text(box, kAXPlaceholderValueAttribute).trimmingCharacters(in: .whitespacesAndNewlines) ? "" : v
    }

    /// AXIsProcessTrusted is true once any app is allowed, so ask about this one.
    static func allowed(_ bundle: String?, ask: Bool = false) -> Bool {
        guard #available(macOS 27.3, *), let bundle else { return AXIsProcessTrusted() }
        return AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": ask, kAXTrustedCheckOptionTargetBundleIdentifier as String: bundle] as CFDictionary)
    }

    static func press(_ e: AXUIElement) -> Bool { AXUIElementPerformAction(e, kAXPressAction as CFString) == .success }

    static func dictationItem(_ app: AXUIElement) -> AXUIElement? {
        guard let bar = element(app, kAXMenuBarAttribute) else { return nil }
        for top in children(bar) {
            for item in children(top).flatMap(children) {
                let t = text(item, kAXTitleAttribute)
                if text(item, kAXIdentifierAttribute).lowercased().contains("dictation")
                    || ["Dictation", "听写", "聽寫"].contains(where: t.contains) { return item }
            }
        }
        return nil
    }
}
