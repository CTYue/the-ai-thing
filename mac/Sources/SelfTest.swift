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

    let all = Config.standard.apps, ids = { (open: Set<String>, has: Set<String>) in Actor.row(all, open: open, installed: { has.contains($0.id) }).map(\.id) }
    check(ids(["chatgpt", "skydive"], ["claude", "terminal"]) == ["claude", "chatgpt", "skydive", "terminal"], "shows closed apps in their usual place")
    check(ids(["terminal"], ["skydive"]) == ["skydive", "terminal"], "a closed overlay can be opened too")
    check(Set(all.flatMap(\.bundleIds)).count == all.flatMap(\.bundleIds).count, "no two apps share a process, so keys reach the right one")
    check(Ear.judge(["Stop Skydive", "Speak to Skydive"], mic: false) == .off, "Skydive is open but does not listen")
    check(Ear.judge(["Stop Skydive", "Unmute microphone"], mic: true) == .off, "muted is off, even if the microphone stays open")
    check(Ear.judge(["Stop Skydive", "Mute microphone"], mic: false) == .on, "Skydive listens")
    check(Ear.judge(["Stop Skydive", "Cancel voice connection"], mic: true) == .starting, "Skydive's voice is starting")
    check(Ear.judge([], mic: false) == .hidden && Ear.judge(["Stop Skydive"], mic: true) == .on, "without a known button, the microphone decides")
    if let sky = all.first(where: { $0.id == "skydive" }), let gpt = all.first(where: { $0.id == "chatgpt" }) {
        check(Watcher.judge(buttons: ["Stop Skydive", "Speak to Skydive"], stop: Watcher.stops(sky)) == .idle, "an open Skydive is not always working")
        check(Watcher.judge(buttons: ["Stop Skydive", "Allow"], stop: Watcher.stops(sky)) == .needs, "Skydive asks for an answer")
        check(all.filter(Actor.ignoresNo).map(\.id) == ["skydive"], "No does nothing in Skydive, and still works everywhere else")
        check(sky.actions["stop"]?.count == 1 && Match.best(sky.actions["stop"]?.first?.click ?? [], in: ["Speak to Skydive", "Stop Skydive"]) == 1, "Stop presses Skydive's own Stop button")
        check(Watcher.judge(buttons: ["Stop"], stop: Watcher.stops(gpt)) == .working, "other apps still show work")
    }
    if let gpt = all.first(where: { $0.id == "chatgpt" }), let rules = gpt.actions["no"] {
        func clicks(_ b: [String]) -> Int? { Match.best(Actor.whileWriting(rules, buttons: b).first?.click ?? [], in: b) }
        check(clicks(["Skip", "Stop"]) == nil && clicks(["Cancel"]) == nil, "with a message in the box, No deletes it and leaves Skip alone")
        check(clicks(["Skip", "Deny", "Allow once"]) == 1 && clicks(["Cancel", "Allow"]) == 0 && clicks(["Yes", "No"]) == 1, "a real request still gets its No")
        check(Actor.whileWriting(rules, buttons: ["Skip"]).contains { $0.reply == "No" }, "No goes on to the message")
    }
    let every = Set(all.map(\.id))
    check(ids([], every).count == 7 && ids(["vscode"], every).contains("vscode") && ids(every, every).count == all.count, "closed apps never push out open ones")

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
    for foot in ["  ⏵⏵ auto mode on · 1 shell · ← for agents · ↓ to manage", "  ⏵⏵ accept edits on · 2 shells", "  1 shell · something new", ""] {
        let bare = "⏺ Done\n\(line)\n❯\(nb)\n\(line)\n\(foot)"
        check(Waiting.at(bare) == .box && pick("send", bare) == "Sent your message" && pick("stop", bare) == nil, "knows Claude Code's box above “\(foot)”")
        check(Waiting.at("\(line)\n❯\(nb)first\n  second\n\(line)\n\(foot)") == .box, "also with two lines written in it")
    }
    let old = "\(line)\n❯\(nb)\n\(line)\n"
    check(Waiting.at(old + "me@mac ~ % ") == .nothing && Waiting.at(old + "~/code ❯ ") == .nothing && pick("send", old + "me@mac ~ % ") == nil, "an old box above a shell prompt does not count")
    check(Program.of("Ss   login\nS    -zsh\nS+   claude\nS+   caffeinate\n") == .claude && Program.of("S+   /opt/homebrew/bin/codex") == .codex, "asks macOS what is running")
    check(Program.of("Ss   login\nS+   -zsh\n") == .prompt && Program.of("S    -zsh\nT    claude\nS+   ssh") == .unknown && Program.of("") == .unknown, "knows a prompt, and when it cannot tell")
    check(Waiting.at(empty, .prompt) == .nothing && Waiting.at("Really?", .prompt) == .nothing, "never types at a prompt, whatever the screen shows")
    let odd = "❯ old message\n⏺ Done\n\(line)\n❯\(nb)\n\(line)\nnew footer without indent"
    check(Waiting.at(odd) == .nothing && Waiting.at(odd, .claude) == .box, "knows Claude Code's box when its bottom line is new")
    check(Waiting.at("❯ old message\n⏺ Pick a theme", .claude) == .nothing && Waiting.at(ask, .claude) == .nothing, "an earlier message is not the box")
    let long = "\(line)\n❯\(nb)I know this\n  is long\n\(line)\n  ⏵⏵ auto mode on"
    for t in ["3. A row with a preview", "1. Yes, build it\n  2. and test it"] {
        let mine = "⏺ Which one?\n\(line)\n❯\(nb)\(t)\n\(line)\n  ⏵⏵ auto mode on · 1 shell"
        check(!Waiting.choosing(mine) && Waiting.at(mine, .claude) == .box && Waiting.at(mine) == .box && Watcher.judge(screen: mine, app: term) == .idle, "a message starting with a number is not a question: \(t)")
    }
    for q in ["\(line)\n Bash command\n Do you want to proceed?\n ❯ 1. Yes\n   2. No\n\(line)", "\(line)\n Pick one\n   1. Yes\n ❯ 2. No\n\(line)\n Esc to cancel"] {
        check(Waiting.choosing(q) && Waiting.at(q, .claude) == .nothing, "a real question between two lines still is one")
    }
    check(Waiting.draft(long) == "Iknowthisislong" && Waiting.draft(empty) == "", "reads every line of a message")
    check(Waiting.added("Iknow", "Iknowno") == 2 && Waiting.added("Iknow", "Ino" + "know") == 2 && Waiting.added("", "hi") == 2 && Waiting.added("ab", "ab") == 0, "finds the words that were added")
    check(Waiting.added("Trythis", "hello") == nil && Waiting.added("hello", "hell") == nil, "sees when the old text is gone")
    check(Waiting.at("Password:") == .nothing, "never types into a password")
    check(Watcher.judge(screen: idle, app: term) == .idle && Watcher.judge(screen: empty, app: term) == .working, "an empty box is not a question")

    var box = Outbox()
    for m: Message in [["t": "state", "v": 1], ["t": "icon", "key": "a"], ["t": "art", "key": "old"], ["t": "art", "key": "new"],
                       ["t": "ping"], ["t": "result", "id": 1], ["t": "result", "id": 2], ["t": "state", "v": 2], ["t": "ping"]] { box.add(m) }
    var order: [String] = []
    while let m = box.next() { order.append((m["t"] as! String) + ((m["v"] ?? m["id"] ?? m["key"]).map { "\($0)" } ?? "")) }
    let lucy = AIApp(id: "m", name: "Muse", bundleIds: ["com.apple.finder"], icon: "/none", actions: [:])
    var called: String? = "Old", times = 0
    let bm = ButtonsModel(base: Config(apps: [lucy]), choices: Choices(), name: { _ in called }, rename: { _, n in called = n.isEmpty ? nil : n }) { times += 1 }
    check(bm.name(lucy) == "Old" && bm.title(lucy) == "Old", "starts with the name you have")
    bm.typed["m"] = "  Luna \n"
    check(bm.title(lucy) == "Luna" && called == "Old", "shows the name while you type, saves it later")
    bm.saveNames(); bm.saveNames()
    check(called == "Luna" && times == 1, "saves a new name once, without extra spaces")
    bm.typed["m"] = " "; bm.saveNames()
    check(called == nil && bm.title(lucy) == "Muse", "an empty name shows Muse again")
    bm.typed["m"] = String(repeating: "x", count: 99)
    check(bm.title(lucy).count == 24, "keeps a name short enough for the Car Thing")
    check(Config.standard.apps.filter(ButtonsModel.hasName).map(\.id) == ["muse"], "only Muse has a name field")
    let part = { (k: String, n: Int) in Package.Part(kind: k, data: Data(repeating: 7, count: n), sha: k) }
    let pack = Package(info: .init(code: "c2", web: "w2"), app: part("app", 10_000), web: part("web", 5_000))
    check(pack.needed(code: "c1", web: "w2")?.kind == "app" && pack.needed(code: "c2", web: "w1")?.kind == "web" && pack.needed(code: "c2", web: "w2") == nil, "sends the smallest update")
    let shelf = UserDefaults(suiteName: "local.aikeys.self-test")!
    var numbered = pack
    numbered.info.version = 2
    let behind = Updater(numbered, store: shelf)
    behind.up(["code": "c1", "web": "w1", "version": 3])
    check(behind.menu(over: "usb").action == nil && behind.menu(over: "usb").info != nil, "never puts an older version on the AI Thing")
    behind.up(["code": "c1", "web": "w1", "version": 2])
    check(behind.menu(over: "usb").action != nil, "the same number with other files is still an update")
    let steps = SetupModel()
    func at(_ n: Int, _ what: String) { check(steps.step == n, "setup: \(what), not step \(steps.step)") }
    at(0, "starts with the cable")
    steps.onUSB = true; at(1, "then looks for Nocturne")
    steps.check = .noNocturne; at(1, "waits for Nocturne")
    steps.check = .new; at(2, "then installs")
    steps.installing = "Copying"; steps.onUSB = false; at(2, "stays while it installs, also when the Car Thing restarts")
    steps.installing = nil; steps.onUSB = true; steps.problem = "x"; at(2, "stays when that failed")
    steps.problem = ""; steps.check = .known; steps.installed = true; at(3, "then asks for access")
    steps.past = true; at(3, "cannot skip what is needed")
    steps.allowed = Allowed(access: true, bluetooth: true, dictation: false, apps: [], asksPerApp: true)
    check(steps.left == 1 && steps.unfolded == .dictation, "setup: shows the one that is left")
    steps.toldDictation = true; at(4, "then the charger; optional ones can wait")
    steps.onUSB = false; steps.live = true; steps.overBluetooth = true; at(5, "ready over Bluetooth")
    steps.onUSB = true; steps.check = .new; at(2, "another Car Thing is set up from the start")
    check(Installer.result(0, "known\n", "", check: true) == .known && Installer.result(0, "new\n", "", check: true) == .new && Installer.result(12, "", "", check: false) == .full
          && Installer.result(255, "", "a\nssh: lost\n", check: false) == .failed("ssh: lost"), "setup: reads the installer's answers")
    let known = KnownMac.list(["macs": [["id": "a", "name": "Home", "last": 5, "used": false], ["id": "b", "name": "", "last": 0, "used": true]]]) ?? []
    check(known.map(\.id) == ["b", "a"] && known[1].name == "Home" && known[0].last == nil, "lists the Mac in use first")
    let up = Updater(pack, store: shelf)
    var out: [Message] = []
    up.send = { out.append($0) }
    up.up(["code": "c1", "web": "w1"])
    check(out.isEmpty && up.menu(over: "bt").action != nil, "an update waits for your click")
    up.start()
    up.got(["t": "upd", "sha": "app", "at": 3600, "start": true])
    check(out.dropFirst().compactMap { $0["at"] as? Int } == [3600, 5400, 7200, 9000], "goes on where it stopped")
    up.got(["t": "upd", "sha": "app", "at": 10_000, "done": true]); out = []
    up.tick(quiet: false)
    check(out.isEmpty, "does not restart while you are busy")
    up.tick(quiet: true)
    check(out.first?["t"] as? String == "updgo", "restarts in a quiet moment")
    up.down(); up.up(["code": "c2", "web": "w2", "trying": true])
    check(up.phase == .restarting, "a new version is not final until it works")
    up.down(); up.up(["code": "c1", "web": "w1", "bad": "app"])
    check(up.menu(over: "bt").action == "Try the Update Again", "says when the AI Thing went back")
    up.down(); up.up(nil)
    check(up.menu(over: "bt").action == nil, "an old device program needs USB first")
    shelf.removePersistentDomain(forName: "local.aikeys.self-test")
    check(order == ["result1", "result2", "state2", "ping", "icona", "artnew"], "answers go before pictures, old states are dropped")
    check(box.isEmpty, "outbox empties")

    let sample = #"{"current":{"temperature_2m":60.6,"weather_code":63,"is_day":0}}"#
    check(Weather.parse(Data(sample.utf8)) == Weather.Now(scene: "rain-night", words: "61° Rain"), "reads the weather")
    check(Weather.parse(Data("{}".utf8)) == nil, "ignores a bad weather answer")

    check(!Lock.locked(["kCGSSessionOnConsoleKey": 1]) && Lock.locked(["kCGSSessionOnConsoleKey": 1, "CGSSessionScreenIsLocked": 1]), "tells a locked Mac apart")
    check(Lock.locked(["kCGSSessionOnConsoleKey": 0]) && Lock.locked(nil), "another user or no session counts as locked")
    let player = Music()
    player.take(Data(#"{"title":"Golden Hour","artist":"Band","len":0,"on":false,"app":"com.apple.finder"}"#.utf8))
    check(player.message() == nil && player.message(stays: true)?["title"] as? String == "Golden Hour" && player.logo != nil, "a song paused long ago stays on a locked Mac, with the app's logo")
    check(player.whenLocked(asleep: false, shows: true)?.song["icon"] as? String == player.logo?.key, "a locked Mac shows the song and the logo")
    check(player.whenLocked(asleep: false, shows: false) == nil && player.whenLocked(asleep: true, shows: true) == nil, "no song leaves a locked Mac when that is turned off, or while it sleeps")
    player.take(Data("{}".utf8))
    check(player.message(stays: true) == nil && player.logo == nil, "nothing playing shows nothing")
    check(["music_play", "music_next", "music_prev", "music_up", "music_down"].allSatisfy(Lock.allows), "music and volume work while locked")
    check(!["audio", "audio_end", "yes", "no", "stop", "send"].contains(where: Lock.allows), "AI keys never work while locked")
    let tick = Lock.clock(Date(timeIntervalSince1970: 1000), zone: TimeZone(secondsFromGMT: -8 * 3600)!)
    check(tick["at"] as? Int == (1000 - 8 * 3600) * 1000, "sends your local time")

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

    let suite = "local.aikeys.test", spot = FileManager.default.temporaryDirectory.appendingPathComponent("theaithing-\(UUID().uuidString)")
    let ud = UserDefaults(suiteName: suite)!
    defer { ud.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: spot) }
    ud.removePersistentDomain(forName: suite)
    let signs = Signs(store: ud, folder: spot)
    check(signs.style == "tubes", "lit tubes unless you choose glass")
    signs.style = "glass"
    check(signs.style == "glass", "remembers the sign style")
    signs.show(signs.sign("brb"))
    let first = signs.now!.n
    signs.show(signs.sign("dnd")); signs.off(first)
    check(signs.now?.id == "dnd", "an old touch cannot take down a newer sign")
    signs.off(signs.now?.n)
    check(signs.now == nil && signs.sign("own").words.isEmpty, "a touch takes the sign down")
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    func at(_ d: Int, _ h: Int, _ m: Int, _ s: Int = 0, month: Int = 12, year: Int = 2026) -> Date { cal.date(from: DateComponents(year: year, month: month, day: d, hour: h, minute: m, second: s))! }
    func says(_ id: String, _ end: Date, from: Date, _ h: Locale.HourCycle = .oneToTwelve) -> String { var s = signs.sign(id); s.until = end; return s.line(now: from, calendar: cal, hours: h) }
    let tue = at(29, 14, 30)
    check(says("brb", at(29, 15, 0), from: tue) == "Back at 3:00 PM" && says("dnd", at(29, 15, 0), from: tue) == "Until 3:00 PM" && says("closed", at(29, 15, 0), from: tue) == "Opens at 3:00 PM", "writes the end time")
    check(says("brb", at(30, 9, 0), from: tue) == "Back Wed at 9:00 AM" && says("dnd", at(30, 0, 5), from: at(29, 23, 55)) == "Until Wed, 12:05 AM", "names the day after midnight")
    check(says("ooo", at(11, 9, 0, month: 1, year: 2027), from: tue) == "Back Mon, Jan 11 at 9:00 AM" && says("ooo", at(29, 15, 0), from: tue, .zeroToTwentyThree) == "Back at 15:00", "names the date, and follows a 24-hour clock")
    let ends = Sign.ends(now: at(29, 14, 30, 20), calendar: cal).map(\.1)
    check(ends == [at(29, 14, 46), at(29, 15, 1), at(29, 15, 31), at(29, 16, 31), at(30, 9, 0), at(4, 9, 0, month: 1, year: 2027)], "offers whole minutes, tomorrow and Monday")
    check(Sign.ends(now: at(3, 10, 0, month: 1, year: 2027), calendar: cal).count == 5, "on Sunday, tomorrow is Monday")
    var soon = signs.sign("brb"); soon.until = Date().addingTimeInterval(60)
    signs.show(soon)
    let left = signs.now?.message["left"] as? Int ?? 0
    check(left > 58000 && left <= 60000, "sends how long is left")
    soon.until = Date().addingTimeInterval(-1); signs.show(soon)
    check(signs.now == nil, "a sign is over at its end time")
    soon.until = Date().addingTimeInterval(60); soon.sub = "Back at noon"; signs.save(soon)
    check(signs.sign("brb").sub == "Back in a few minutes" && signs.sign("brb").until == nil, "an old end time is not kept for next time")
    let sm = SignModel(signs, "brb", ends: true)
    check(sm.sign.sub.isEmpty && sm.line.hasPrefix("Back "), "the window writes the line too")
    sm.until = nil
    check(sm.line == "Back in a few minutes", "and brings yours back without an end")
    signs.off()
    func photo(_ w: Int, _ h: Int) -> CGImage {
        let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        for i in 0..<4000 { g.setFillColor(CGColor(red: Double(i * 37 % 255) / 255, green: Double(i * 91 % 255) / 255, blue: Double(i * 13 % 255) / 255, alpha: 1)); g.fill(CGRect(x: i * 71 % w, y: i * 43 % h, width: 40, height: 40)) }
        return g.makeImage()!
    }
    for (w, h) in [(1600, 1200), (600, 1500), (3000, 400), (90, 60)] {
        for fill in [true, false] {
            var p = Placing(); p.fill = fill; p.x = 9999; p.y = -9999
            let i = photo(w, h), r = p.rect(i), all = CGRect(x: 0, y: 0, width: 800, height: 480).insetBy(dx: 0.01, dy: 0.01)
            check(fill ? r.contains(all) : CGRect(x: -0.01, y: -0.01, width: 800.02, height: 480.02).contains(r), "a \(w) by \(h) photo \(fill ? "fills the screen" : "is shown whole")")
            let out = p.draw(i).flatMap(Icon.screen)
            check(out != nil && out!.jpeg.count <= 70000, "a \(w) by \(h) photo is small enough to send")
            if let out { _ = try? signs.keep(out, words: "") }
        }
    }
    if let w = Placing().draw(photo(1600, 1200)).flatMap(Icon.wall) {
        check(w.jpeg.count <= 70000, "even a very detailed wallpaper is small enough to send")
        func part(_ k: String) -> Message { ["t": "wall", "key": k, "i": 0, "n": 1, "d": ""] }
        var b = Outbox()
        b.add(["t": "state", "wall": "aa"]); b.add(part("aa")); b.add(["t": "result"])
        check(b.next()?["t"] as? String == "state" && b.next()?["t"] as? String == "result" && b.next()?["t"] as? String == "wall", "a wallpaper waits for answers to your presses")
        b.add(part("aa")); b.add(["t": "state", "wall": "bb"]); b.add(part("bb")); _ = b.next()
        check(b.next()?["key"] as? String == "bb" && b.isEmpty, "a replaced wallpaper is not sent")
        b.add(part("bb")); b.add(["t": "state"]); _ = b.next()
        check(b.isEmpty, "a removed wallpaper is not sent")
    } else { check(false, "a wallpaper can be prepared") }
    func files() -> Int { (try? FileManager.default.contentsOfDirectory(atPath: spot.path).count) ?? 0 }
    let one = photo(800, 480), two = photo(700, 480)
    if let a = Placing().draw(one).flatMap(Icon.screen), let b = Placing().draw(two).flatMap(Icon.screen), let x = try? signs.keep(a, words: "") {
        signs.show(x)
        check(files() == 1 && signs.jpeg(a.key) == a.jpeg, "holds only the picture that is up")
        if var y = try? signs.keep(b, words: "") {
            y.until = Date().addingTimeInterval(0.2); signs.show(y)
            check(files() == 1 && signs.jpeg(b.key) != nil, "a new picture replaces the old one")
            usleep(300_000)
            signs.off(signs.now?.n ?? y.n + 1); signs.tidy()
            check(files() == 0, "no picture outlives its sign")
        }
    }
    print(bad == 0 ? "All Mac checks passed" : "\(bad) failed")
    return bad == 0
}
