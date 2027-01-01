import AppKit

/// Lists control names and text lengths, never what you wrote.
func inspect() {
    for (name, all) in [("quick", false), ("full", true)] {
        let ms = (0..<5).map { _ in let t = Date(); _ = Mic.recording(all: all); return String(Int(Date().timeIntervalSince(t) * 1000)) }
        log("microphone check, \(name): \(ms.joined(separator: ", ")) ms")
    }
    if !NSRunningApplication.runningApplications(withBundleIdentifier: TerminalApp.bundle).isEmpty {
        let t = Date()
        if let s = TerminalApp.text(), let app = Config.standard.apps.first(where: { $0.id == "terminal" }) {
            log("Terminal: read \(s.count) characters in \(Int(Date().timeIntervalSince(t) * 1000)) ms")
            for (act, rules) in app.actions.sorted(by: { $0.key < $1.key }) {
                let r = rules.first { $0.when.map { Match.regex($0, Match.tail(s)) } ?? true }
                log("  \(act) would: \(r.map { $0.say ?? ($0.voice == true ? "Claude Code voice" : "dictation") } ?? "nothing")")
            }
        }
    }
    log("inspect: accessibility allowed: \(AXIsProcessTrusted())")
    for id in ["com.apple.Terminal", "com.meta.endo", "com.openai.codex", "com.anthropic.claudefordesktop"] {
        guard let p = NSRunningApplication.runningApplications(withBundleIdentifier: id).first else { continue }
        let ax = AX.app(p.processIdentifier)
        if id == "com.apple.Terminal" {
            for q in NSRunningApplication.runningApplications(withBundleIdentifier: id) {
                let e = AX.app(q.processIdentifier)
                for name in [kAXRoleAttribute, kAXMenuBarAttribute, kAXWindowsAttribute, kAXFocusedWindowAttribute, kAXFocusedUIElementAttribute] {
                    var v: CFTypeRef?
                    let t = Date(), code = AXUIElementCopyAttributeValue(e, name as CFString, &v)
                    log("  pid \(q.processIdentifier) \(name): \(code.rawValue) in \(Int(Date().timeIntervalSince(t) * 1000)) ms, \((v as? [AnyObject])?.count ?? (v == nil ? 0 : 1)) item(s)")
                }
            }
        }
        let tops = AX.element(ax, kAXMenuBarAttribute).map(AX.children) ?? []
        let edit = tops.first { ["Edit", "编辑"].contains(AX.text($0, kAXTitleAttribute)) }
        log("\(id): \(tops.count) menus, dictation item found: \(AX.dictationItem(ax) != nil), Edit: "
            + (edit.map { AX.children($0).flatMap(AX.children).map { AX.text($0, kAXTitleAttribute) }.filter { !$0.isEmpty }.joined(separator: " | ") } ?? "missing"))
    }
    for a in Config.standard.apps where a.overlay != true && a.id != "terminal" {
        guard let p = a.bundleIds.lazy.flatMap({ NSRunningApplication.runningApplications(withBundleIdentifier: $0) }).first else { continue }
        let how = AX.wake(p.processIdentifier)
        usleep(2_000_000)
        let ax = AX.app(p.processIdentifier)
        let f = AX.element(ax, kAXFocusedUIElementAttribute)
        log("== \(a.name) [\(how)], hidden \(p.isHidden): focus is \(f.map { AX.text($0, kAXRoleAttribute) } ?? "nothing")")
        guard let w = AX.element(ax, kAXFocusedWindowAttribute) ?? AX.element(ax, kAXMainWindowAttribute) else { log("  no window"); continue }
        var r = AX.scan(in: [w], seconds: 4)
        if r.buttons.isEmpty { usleep(3_000_000); r = AX.scan(in: [w], seconds: 4) }
        for b in r.boxes { log("  box with \(AX.draft(b).count) characters") }
        log("  window has \(AX.children(w).count) children, minimized \(AX.get(w, kAXMinimizedAttribute) as? Bool ?? false), subrole \(AX.text(w, kAXSubroleAttribute))")
        if r.buttons.isEmpty {
            func outline(_ e: AXUIElement, _ d: Int) {
                let c = AX.children(e)
                log(String(repeating: " ", count: d * 2 + 2) + AX.text(e, kAXRoleAttribute) + " \(c.count)")
                if d < 9 { c.prefix(4).forEach { outline($0, d + 1) } }
            }
            outline(w, 0)
        }
        let names = r.buttons.flatMap(\.1)
        let known = names.filter { Match.regex("(?i)send|submit|stop|voice|mic|dictat|allow|approve|deny|发送", $0) && $0.count < 40 }
        log("  \(names.count) buttons; relevant: \(known)")
    }
}

/// Lists the controls of an overlay such as Skydive: names only, never what you wrote.
func inspectOverlays() {
    for a in Config.standard.apps where a.overlay == true {
        guard let p = a.bundleIds.lazy.flatMap({ NSRunningApplication.runningApplications(withBundleIdentifier: $0) }).first else { log("\(a.name): not open"); continue }
        log("== \(a.name): allowed \(AX.allowed(p.bundleIdentifier)), recording \(Mic.users.contains(p.processIdentifier))")
        let windows = AX.children(AX.app(p.processIdentifier)).filter { AX.text($0, kAXRoleAttribute) == kAXWindowRole }
        for (i, w) in windows.enumerated() {
            log("  window \(i): \(AX.text(w, kAXSubroleAttribute))")
            var queue = [w], at = 0
            while at < queue.count, at < 1500 {
                let e = queue[at], role = AX.text(e, kAXRoleAttribute)
                at += 1
                queue += AX.children(e)
                var acts: CFArray?
                AXUIElementCopyActionNames(e, &acts)
                let can = (acts as? [String] ?? []).contains(kAXPressAction)
                guard can || AX.boxRoles.contains(role) else { continue }
                log("    \(role) title “\(AX.boxRoles.contains(role) ? "" : AX.text(e, kAXTitleAttribute))” description “\(AX.text(e, kAXDescriptionAttribute))” help “\(AX.text(e, kAXHelpAttribute))” id “\(AX.text(e, kAXIdentifierAttribute))” enabled \(AX.get(e, kAXEnabledAttribute) as? Bool ?? true)")
            }
        }
    }
}
