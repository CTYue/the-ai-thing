import AppKit
import Foundation

func selfTest() -> Bool {
    var bad = 0
    func check(_ ok: Bool, _ what: String) { if !ok { bad += 1; print("FAIL \(what)") } }
    check(Match.best(Config.yes, in: ["Always allow", "Deny", "Allow once ⌘⏎"]) == 2, "prefers allow once")
    check(Match.best(Config.yes, in: ["Always allow", "Allow for this session", "Allow all edits", "Yes, and don't ask again"]) == nil, "never grants standing permission")
    check(Match.best(Config.no, in: ["Don’t Allow Esc"]) == 0, "curly apostrophe and key hint")
    check(Match.best(Config.stop, in: ["Stopwatch", "Nonstop"]) == nil, "whole label only")

    let term = Config.standard.apps.first { $0.id == "terminal" }!
    func pick(_ act: String, _ screen: String) -> String? {
        term.actions[act]!.first { $0.when.map { Match.regex($0, Match.tail(screen)) } ?? true }?.say
    }
    let ask = "Do you want to proceed?\n❯ 1. Yes\n  2. Yes, and don't ask again\n  3. No\n\n\n"
    check(pick("yes", ask) == "Approved", "approves a Claude Code prompt")
    check(pick("no", ask) == "Declined", "declines a Claude Code prompt")
    check(pick("yes", "Proceed?\n  1. Yes\n❯ 2. Yes, and don't ask again\n  3. No") == nil, "refuses when the highlight grants more")
    check(pick("yes", "~/code ❯ rm -rf build") == nil, "never runs a shell command")
    check(pick("yes", "Continue? [y/N] ") == "Answered y", "y/n prompt")
    check(pick("send", "> fix the bug\n  ? for shortcuts") == "Sent your message", "sends a drafted prompt")
    check(pick("yes", "> fix the bug\n  ? for shortcuts") == nil, "YES does not send drafts")
    check(pick("send", ask + "? for shortcuts") == nil, "Send never approves")
    check(pick("send", "~/code ❯ rm -rf build") == nil, "Send never runs a shell command")
    check(pick("yes", ask + String(repeating: "done\n", count: 20)) == nil, "ignores prompts that scrolled away")
    check(pick("stop", "Thinking… (esc to interrupt)") == "Interrupted", "interrupts")

    let line = String(repeating: "─", count: 40)
    let idle = "⏺ Done.\n\(line)\n❯ fix the bug\n\(line)\n  ⏵⏵ auto mode on (shift+tab to cycle)"
    check(pick("stop", idle) == nil, "STOP never quits an idle Claude Code")
    check(pick("stop", idle + " · esc to interrupt") == "Interrupted", "interrupts in auto mode")
    check(pick("stop", "$ npm run dev\nlistening on 3000") == "Sent Ctrl+C", "stops an ordinary command")
    check(pick("send", idle) == "Sent your message", "sends in auto mode")
    check(pick("yes", idle) == nil && pick("no", idle) == nil, "nothing to answer when idle")

    check(Watcher.judge(screen: idle, app: term) == .idle, "bar rests when idle")
    check(Watcher.judge(screen: idle + " · esc to interrupt", app: term) == .working, "bar moves while working")
    check(Watcher.judge(screen: ask, app: term) == .needs, "bar asks for an answer")
    check(Watcher.judge(buttons: ["Stop response", "Send"], stop: Config.stop) == .working, "Stop button means working")
    check(Watcher.judge(buttons: ["Stop", "Allow once", "Deny"], stop: Config.stop) == .needs, "a request beats working")
    check(Watcher.judge(buttons: ["Always allow", "Continue", "Send"], stop: Config.stop) == .idle, "ordinary buttons mean idle")

    check(Music.send != nil, "macOS media control is there")
    check(Volume.next(0.98, up: true) == 1 && Volume.next(0.02, up: false) == 0, "volume stays between 0 and 100")
    let mu = Music()
    mu.take(Data(#"{"title":"A","artist":"B","len":100,"on":false,"pos":5}"#.utf8))
    check(mu.message() == nil && mu.state == "paused", "something paused long ago stays off the screen")
    mu.take(Data(#"{"title":"A","artist":"B","len":100,"on":true,"pos":5}"#.utf8))
    check(mu.message()?["len"] as? Int == 100000 && mu.state == "playing", "shows what is playing")
    mu.take(Data(#"{"title":"A","artist":"B","len":100,"on":false,"pos":9}"#.utf8))
    check(mu.message()?["pos"] as? Int == 9000, "keeps a song just paused")
    mu.take(Data("{}".utf8))
    check(mu.message() == nil && mu.state == "", "clears when nothing plays")

    let nb = "\u{a0}"
    let empty = "✻ Dilly-dallying… (24s)\n\(line)\n❯\(nb)\n\(line)\n  ⏵⏵ auto mode on (shift+tab to cycle) · esc to interrupt"
    check(Waiting.at(empty) == .box && Waiting.box(empty) == "", "Claude Code's empty box takes a word")
    check(Waiting.box("\(line)\n❯\(nb)yes\n\(line)\n  ⏵⏵ auto mode on") == "yes", "sees the word it typed")
    check(Waiting.box("❯ fix the bugyes\n\(line)") != "yes", "never sends your draft with it")
    check(Waiting.box("> old message\n⏺ Done\n│ >     │\n  ? for shortcuts") == "", "reads the box, not an earlier message")
    check(Waiting.at(ask) == .nothing && Waiting.at(ask + "? for shortcuts") == .nothing && Waiting.choosing("Proceed?\n  1. Yes\n❯ 2. Yes, and don't ask again"), "never types into a choice")
    check(Waiting.at("~/code ❯ ") == .nothing && Waiting.at("me@mac ~ % ") == .nothing && Waiting.at("❯ ") == .nothing && Waiting.at("$ ls\nREADME.md\nme@mac ~ % ") == .nothing, "never types at a shell prompt")
    check(Waiting.at("Continue connecting (yes/no/[fingerprint])? ") == .question && Waiting.at("Delete old files?") == .question, "answers a program's question")
    check(Waiting.at("Password:") == .nothing, "never types into a password")
    check(Watcher.judge(screen: idle, app: term) == .idle && Watcher.judge(screen: empty, app: term) == .working, "an empty box is not a question")

    var box = Outbox()
    for m: Message in [["t": "state", "v": 1], ["t": "icon", "key": "a"], ["t": "art", "key": "old"], ["t": "art", "key": "new"],
                       ["t": "ping"], ["t": "result", "id": 1], ["t": "result", "id": 2], ["t": "state", "v": 2], ["t": "ping"]] { box.add(m) }
    var order: [String] = []
    while let m = box.next() { order.append((m["t"] as! String) + ((m["v"] ?? m["id"] ?? m["key"]).map { "\($0)" } ?? "")) }
    check(order == ["result1", "result2", "state2", "ping", "icona", "artnew"], "answers go before pictures, old states are dropped")
    check(box.isEmpty, "outbox empties")

    let sample = #"{"current":{"temperature_2m":60.6,"weather_code":63,"is_day":0}}"#
    check(Weather.parse(Data(sample.utf8)) == Weather.Now(scene: "rain-night", words: "61° Rain"), "reads the weather")
    check(Weather.parse(Data("{}".utf8)) == nil, "ignores a bad weather answer")

    for a in Config.standard.apps {
        check(Set(a.actions.keys).subtracting(["send"]) == ["audio", "yes", "no", "stop"], "\(a.id) has four keys")
        for r in a.actions.values.joined() { check((r.keys ?? []).allSatisfy { Keys.parse($0) != nil }, "\(a.id) key names") }
    }
    check(Keys.parse("hyper+q") == nil, "unknown modifier")
    let round = try? JSONDecoder().decode(Config.self, from: JSONEncoder().encode(Config.standard))
    check(round?.apps.count == Config.standard.apps.count, "config survives a round trip")

    var mine = Choices()
    mine.set("yes", [Rule(click: ["Ship it", "Always allow", "Allow for this session"]), Rule(keys: ["return"])], app: "claude")
    mine.set("yes", [Rule(keys: ["return"])], app: "terminal")
    mine.set("stop", [], app: "claude")
    mine.hide(true, app: "vscode")
    let used = mine.applied(to: .standard), cl = used.apps.first { $0.id == "claude" }!
    check(cl.actions["yes"]!.count == 1 && cl.actions["yes"]![0].click == ["Ship it"], "your Yes can never approve for good or press keys blindly")
    check(cl.actions["stop"]!.isEmpty && cl.actions["no"]!.count == 2, "changes only the button you changed")
    check(used.apps.first { $0.id == "terminal" }!.actions["yes"]!.allSatisfy { $0.when != nil || $0.answer == "yes" && $0.keys == nil }, "Terminal's Yes stays built in")
    check(!used.apps.contains { $0.id == "vscode" }, "a hidden app is left out")
    mine.set("yes", nil, app: "claude"); mine.set("stop", nil, app: "claude")
    check(mine.apps["claude"] == nil, "nothing is kept for an app back to its original buttons")
    check(Config.yes.allSatisfy { !Choices.lasting($0) } && Choices.lasting("Yes, and don’t ask again") && Choices.lasting("Allow all edits"), "tells lasting approvals apart")
    check(PanelState.name(47, .command) == "cmd+." && PanelState.name(0, []) == nil && PanelState.name(36, .shift) == nil && PanelState.name(53, []) == "escape", "records only safe shortcuts")
    print(bad == 0 ? "All Mac checks passed" : "\(bad) failed")
    return bad == 0
}
