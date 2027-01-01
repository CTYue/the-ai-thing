# How The Ai Thing is designed and built

The [README](../README.md) covers setup and daily use. This file explains why the screen looks and behaves as it does, how the parts work, and what is still unproven. Last updated 2026-12-30.

## Names

The project is called The Ai Thing. The Mac app is called The AiThing. On the Car Thing the folder, program and service are all called `the-ai-thing`, and settings on the Mac are in `~/.config/the-ai-thing`. It began as AI Keys. The installer and the Mac app move data over from the old names. Only the bundle id `local.aikeys.mac`, the executable `AIKeys` and the local signing certificate keep the old name, because changing them would lose every macOS permission.

## Working agreement

New visual ideas are shown as an HTML page first, discussed, and built only after one is picked. The mock-ups are in `build/designs/`, which git ignores, so this file records the decisions.

## Screen

800 x 480 pixels. From top to bottom: four keys lined up under the four physical buttons, one bar, and one panel.

| Decision | Reason |
|---|---|
| Glass look by default, three others in the menu | Earlier flat tiles and keycaps were rejected. The chosen style follows Apple's Liquid Glass |
| Yes green, No red, Audio blue, Stop graphite | Yellow made Stop look like a warning. Graphite keeps Yes and No the strongest |
| Audio shows a waveform that rests in pauses | It should reflect real talking, not blink all the time |
| Moving weather behind the glass, with a forest for sun, night and fog | The wallpaper should match the weather outside |
| The bar shows the song, the volume or the AI's state | One place to look. White is the song, yellow is volume or a question, blue over the song is AI at work |
| The panel has two sides, the song and the AI apps | Both are needed while music plays. One long mixed panel had no room for titles |
| The dial is always the Mac's volume | It moved between the AI apps on that side until 2026-12-30, but the user expects one volume dial everywhere. Apps are chosen by a tap |
| The app row marks only what the Mac confirms | The marked app must always be the one that receives Yes |
| Closed apps are dimmed in the row, at most 7 apps in all | One tap opens an app or brings it to the front, which the user preferred to tapping and then pressing the dial. Open apps always have a place, and more than 7 would be hard to tap |
| Setup is one page with every step on it | The user chose it over one step at a time, and asked for detailed steps for every access. macOS asks for one thing at a time, from a button, and only on the first start |
| A sign is one pane of glass with lit tube letters. Colored glass is the other style | The user first chose colored glass, then preferred the tubes. The pane does not bend the sky, because that halves the frame rate. The glow is blurred once and only fades |
| A sign can end by itself | The user asked for it. The Mac sends the time left, not the time of day, because the device's clock is wrong. The device counts down alone, so it also works while the Mac sleeps |
| No also deletes | "No, not that" is what you mean. A recording takes one press, a written message two within 5 seconds, because it may be long. Stop keeps your words |
| Terminal asks macOS what is running | Claude Code's bottom line changes, so reading only the screen broke Yes. The screen is read alone only when macOS cannot tell, such as over SSH |
| Updates start with a click | Over Bluetooth a whole program takes 15 to 30 minutes and slows the buttons (16 on 2026-12-30) |
| Over your own picture the glass is frosted | Chosen from three. Clear glass made words hard to read on busy photos |
| Windows open by opening the running app again (`comeForward`) | macOS refuses `activate` from an app that has been in the background, and its windows then ignore clicks |
| Locked Mac: grey glass keys without names, and only time, date and weather | The user picked "Grey glass", the closest to the normal look, and asked for no key names, and for AM or PM even when the Mac shows 24 hours. Nothing private shows |
| Locked Mac: key 4 shows what plays | The user asked for the name and logo, and chose "Cover fills the key" from three designs. So the song is no longer private while locked. The key does nothing when pressed. In Circles the words sit under the circle. Nothing shows while the Mac sleeps. **Show What's Playing When Locked** in the menu turns it off; then the Mac does not send the song at all |
| Locked Mac: keys 1 to 3 are previous, play and next | The user wants music control while locked and chose the real keys from three designs. The AI keys stay refused by the Mac. For one second after unlocking all presses are dropped, so a pause cannot become a Yes |
| Your own wallpaper is only in memory | The user asked that it does not persist. Removing it, or quitting the Mac app, brings the weather back |
| Sign pictures are not kept | The user wants to choose one each time. Both sides delete a picture when its sign ends |
| The small line names the day, never "tomorrow" | "Back tomorrow" would be wrong after midnight |
| Do Not Disturb is red | The user asked for it. Red already means stop |
| No browser focus outline | It drew a yellow rectangle around touched keys. Touched buttons are never focused |

A question from the AI opens the AI side by itself. When it is answered, the song returns if it was showing before.

## Controls

| Input | Page event | Result |
|---|---|---|
| Top buttons 1 to 4 | keys `1` to `4` | Audio, Yes, No, Stop |
| Dial press, hold | `Enter` | Under 250 ms sends, longer talks until released |
| Dial turn | `wheel` | The Mac's volume in 4% steps, on both sides |
| Back press, hold | `Escape` | Switches side, or after 800 ms sets Auto |
| Fifth top button | `m` | Brightness, or after 2 seconds Nocturne |
| Swipe | pointer events, 60 px | Switches side. Not from Audio, which acts on touch down |

Yes, No and Stop act on release, so a swipe can start on them without pressing them.

## Parts

```
Mac app (Swift)  <-- USB or Bluetooth, encrypted -->  the-ai-thing (Go)  <-- HTTP on the device -->  page (HTML)
```

| File | Job |
|---|---|
| `device/main.go`, `hub.go` | Serves the page, keeps the latest state, pictures and links |
| `mac/Sources/Setup.swift` | The setup window. It runs `scripts/install-device`, which the app carries, so there is one installer |
| `device/macs.go`, `mac/Sources/Macs.swift` | The keys of all Macs, which one is in use, and the window that lists them |
| `device/usb.go`, `ble_linux.go`, `session.go` | TCP port 47800, Bluetooth LE service, encryption |
| `device/meter.go` | Loudness from the Car Thing's microphone, only while listening |
| `device/system.go` | Screen brightness, and marking a boot as good |
| `device/kiosk-env` | Nocturne's start hook. Nocturne loads as normal if The Ai Thing fails |
| `device/web/index.html` | The whole page: looks, panel, input |
| `device/web/sky.js`, `glass.js` | Moving weather on a canvas, limited to 30 frames per second, and the glass lens |
| `mac/Sources/main.swift` | Menu bar app, builds and sends the state |
| `mac/Sources/Actions.swift`, `Config.swift` | Which app a press is for, and which rule applies |
| `mac/Sources/Sending.swift`, `Deleting.swift`, `Recording.swift` | Sending and answering, what No deletes, and your voice |
| `mac/Sources/Accessibility.swift`, `Keys.swift` | Reading and clicking in other apps, and typing |
| `mac/Sources/Inspect.swift` | `--inspect`: what The Ai Thing can see in each app |
| `mac/Sources/Update.swift`, `device/update.go`, `device/run` | Updates without a cable |
| `mac/cover.m` | Gets a cover that the player gives only when asked, such as Spotify. macOS answers only its own tools, so Apple's Perl loads this library. Without it you get the player's logo |
| `mac/Sources/Lock.swift` | Whether the Mac is locked, and its clock |
| `mac/Sources/Watcher.swift` | Working or waiting for an answer |
| `mac/Sources/Music.swift`, `mac/nowplaying.js` | What is playing, media commands, volume |
| `mac/Sources/Weather.swift`, `Icon.swift`, `TerminalApp.swift`, `Links.swift` | Weather, pictures, Terminal, the two links |

## Messages

Each message is JSON sealed with AES-256-GCM, at most 8 KB. USB is preferred when both links are up. Presses are never queued: a Yes pressed while disconnected must not arrive later. Counters and fresh random values per session stop replays.

- The hello does not say which Mac it is, so the device tries every key it has on the first sealed message. The key's id is the start of its SHA-256.
- The first `ping` carries the Mac's name and time (`mac`, `now`). A Mac that is not in use gets `pong` with `inuse`, the name of the one that is, and then disconnects. `use` takes over, `forget` removes another Mac, and `macs` is the list.
- Mac to device: `state` (with `sign` while one is up), `icon` (one picture), `pic` (a photo for a sign, in parts, held in `pictures/` only while its sign is up), `wall` (your own wallpaper, in parts, held only in memory while the state names it), `art` (a cover in parts of 5,000 bytes), `result` (answer to a press).
- While the Mac is locked or asleep, `state` has `lock` (`at`, local time in milliseconds) and leaves out apps and names. It keeps `music` (playing, paused or nothing), `vol` and, while awake, `media` with the player's logo as `icon`. The page counts on from `at`, and stays locked without a link until a state comes without `lock`. The Mac also refuses every press while it is locked, except `music_` ones.
- Device to Mac: `press` with an action, `unsign` with the number of the sign that was touched, `target` with a direction or an app id.
- The page reads `/events` and posts to `/do/{action}` and `/pick/{app}`. The device announces a picture only once it has arrived.

## Safety rules

- At most 5 Macs, which the user chose. It is checked when a Mac is set up over USB, before anything changes. One that is known can always be set up again.
- Only one Mac is in use. Nothing from another Mac counts, and a press never goes to another Mac, also when the one in use is away. It changes only when you choose it, never by itself.
- Yes clicks only a visible one-time approval in the front window. It never clicks "Always allow". Skydive is the one floating exception.
- While Audio is listening, Stop ends only the recording. It takes another press to stop the AI, so ending a recording cannot interrupt its work.
- A question from an app you did not pick is never answered blind. The first Yes or No shows it, the second answers.
- Sending is a separate control, and "Sent" appears only after the message box has emptied.
- In code editors, keys only click buttons and never type.
- The touch that takes down a sign does nothing else, and touches in the next 0.7 seconds are ignored too.
- When a chosen app closes, the target goes back to Auto. Only a tap on its icon opens an app. The keys and the dial never do.
- Song titles, covers and voice loudness stay between the Mac and the Car Thing. Weather sends only a rounded location.

## Things learned the hard way

- macOS 27 ignored simulated media keys here. The private MediaRemote framework accepts commands from the app, but tells only Apple's own tools what is playing, so `nowplaying.js` runs under `osascript`.
- Apple's Terminal refuses Accessibility, so its text is read with AppleScript.
- Dictation starts only with the cursor in a text box, and an app that has just come to the front may ignore the first request to put it there.
- A tap on a listening Audio key sends an explicit stop, never a toggle. The Ai Thing asks macOS which program is recording, and keeps saying "Listening" until dictation has really let go. Guessing from the microphone alone once turned a stop into a new start.
- Pressing Start Dictation again does not stop dictation on macOS 27, and neither does a simulated Esc. The DictationIM log says "Skip start dictation due to ongoing request". The Ai Thing takes the keyboard focus for a moment with an invisible window instead, which makes dictation leave the text box.
- Measured over USB on 2026-12-29 in rain: moving weather behind the bending glass ran at 31 to 33 frames per second, with the graphics chip at full speed. Either one alone usually ran at 58 to 60. So the weather rests for 0.7 seconds after each touch, and swipes went from 39 to about 58.
- Over Bluetooth, app pictures used to block the heartbeat, which dropped the link every 14 seconds. Now answers go before pictures, packets are sent without waiting for each confirmation, and the Car Thing keeps its pictures in `icons/` and lists them in its first `pong`, so they are sent only once.
- The Edit Buttons window saves only what you changed, in `buttons.json`, on top of the built-in rules. The safety rules are applied again when the file is read. It avoids SwiftUI's `@State`, which does not build with only Apple's command line tools.
- With no prompt to answer, YES and NO type the word into a terminal only where words are expected: the box of Claude Code or Codex, or after a question. The app reads the screen again before it presses Return, because a draft could be there or a choice could have just appeared. A shell prompt is refused: `yes` is a command that never ends.
- Animating the bar's width cut the device's screen from about 46 to 30 frames per second. The bar moves in small steps instead.
- macOS may leave out windows on other desktops, so The Ai Thing keeps the ones it has seen. This is a precaution and not proven.
- Run `--inspect` with `open -W -n --stdout FILE "/Applications/The AiThing.app" --args --inspect`. Started straight from a terminal it lacks Accessibility and wrongly reports apps without windows.
- The Mac icon (`mac/icon/`) is drawn in `icon.svg` and shows the device in front of the sunny forest, with a white play button as its dial. `AppIcon.icns` leaves out the 16 and 32 pixel pictures: macOS 27 put those on a gray plate, and shrinks the large one cleanly.
- BlueZ announces the Car Thing only every 1.28 seconds by default. A Mac listens in short moments, so connecting took anything up to 2 minutes, and longer than the app waited. It now announces itself every 150 ms.
- The device's clock is wrong, so the page uses time differences, never the Mac's time of day.

- **macOS 27.3 allows apps one by one.** `AXIsProcessTrusted` is true once any app is allowed, and keys posted without a destination are silently dropped. Ask with `kAXTrustedCheckOptionTargetBundleIdentifier` for each app, and send keys with `postToPid`.
- **Never say "Sent" without looking.** The dial claimed success in Terminal while macOS dropped its Return. It now waits for the box to empty.

## Updates without a cable

- The Mac app carries the device program and its screen files (`Contents/Resources/device`, made by `-pack`). In its first `pong` the Car Thing says which `code` (a name for the Go sources) and `web` (screen files) it runs. Same code but other screen files: only those are sent.
- `updq` offers, `updd` sends parts of 1,800 bytes, at most four unanswered, `upd` says how much is there, `updgo` installs. Parts wait on disk, so a lost connection or restart goes on where it stopped. The whole must match its SHA-256.
- `web/version` is a number to raise with every release. A Mac app with a lower one than the Car Thing offers nothing, so two Macs cannot undo each other's updates.
- Only the Mac in use can send one: everything travels inside the encrypted link.
- `device/run` starts the program. A new version is on trial until its own page is on screen (told by a cookie) and the Mac has reached it. If it crashes 3 times, or that takes longer than 5 minutes, the version before returns. The script is not part of an update, so a broken program cannot break the way back.
- Screen files in `web/` belong to one `code`. A newer program ignores them and uses its own.

## Checks

`scripts/test-update` runs real updates between both programs on the Mac: screen files, a whole program over a connection that breaks, a program that crashes, and a page that never loads.

`scripts/test-setup` runs the installer inside the app against a folder that stands in for a Car Thing. `--setup-pictures FOLDER` draws every step of the setup window.

`scripts/test-macs` runs two Macs and one Car Thing on this Mac: switching, removing one, and a restart.

`scripts/build` runs the Go tests and the Mac app's `--self-test`. `--inspect` lists what The Ai Thing can see in each app without pressing anything.

`scripts/test-page` presses every control of the page in a hidden Chrome and prints what each would send. The look was checked with screenshots from the Car Thing.

## Releases

Raise the number in `device/web/version`, run `scripts/build` and `scripts/make-dmg`, and attach `build/The-AiThing.dmg` to a release on GitHub. Keep `.tools/signing.keychain-db` and `.tools/signing.pass` safe and out of git: with another certificate everyone has to allow Accessibility again. With an Apple Developer ID, `SIGN_AS` and `NOTARY` make a file that macOS opens without a warning.

## Not proven yet

- The setup window on a Mac that has never had The Ai Thing, and a downloaded DMG. The installer was tested against a stand-in on 2026-12-31, the window only as pictures.
- Two real Macs. Whether a second Mac finds the Car Thing over Bluetooth while the first is connected depends on its Bluetooth chip. It announces itself again after each connection once it knows more than one Mac. **Stop Using It on This Mac** is the way around it. Tested on 2026-12-31 only with programs on one Mac.
- Music and volume from the real Car Thing while the Mac is locked. Tested in Chrome on 2026-12-30.
- That the locked message still gets out when the lid closes. On 2026-12-30 the Mac app noticed two real locks and unlocks while connected over Bluetooth, and every button was tested in Chrome.
- No deleting a message or a recording in ChatGPT, Claude and Muse. In Claude Code both worked on 2026-12-29.
- Removing your own wallpaper on the real Car Thing. On 2026-12-30 the user chose a picture and it was sent over Bluetooth. Showing and removing it were tested in Chrome.
- Signs chosen by hand from the Mac menu and the two sign windows. On 2026-12-29 the Car Thing showed a sign and a picture at 60 frames per second in the rain, one touch took each down, and a 57 KB picture took about 25 seconds over Bluetooth.
- **One freeze.** The Car Thing froze 3 to 9 minutes after the first glass version was installed on 2026-12-29. The cause is unknown. Later runs of 20 and about 17 minutes were fine.
- Stopping real dictation with the invisible window.
- Audio in Muse after the cursor fix, and song details and covers from Spotify.
- The AI side opening by itself for a real question, and the working light in Muse, ChatGPT and Claude.
- Catching a real approval request in Muse, picked or in the background.
- Voice over Bluetooth. On 2026-12-29 it moved from USB to Bluetooth by itself, and the volume, play/pause, send and the app row worked that way.
