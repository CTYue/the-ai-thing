# The Ai Thing

Turns a Spotify Car Thing running [Nocturne](https://github.com/usenocturne/nocturne) 4.1 into a four-key control pad for AI apps on a Mac: **Audio, YES, NO, STOP**. It connects over USB or Bluetooth.

![The keys Audio, Yes, No and Stop above a panel showing the song that is playing](docs/screenshots/song.png)

| Pick an AI app | It needs your answer | It is listening |
|---|---|---|
| ![A row of AI apps with Claude selected, at night](docs/screenshots/apps.png) | ![Muse is marked Answer me and the bar is yellow, in the rain](docs/screenshots/answer.png) | ![The Audio key says Listening and shows a waveform](docs/screenshots/listening.png) |

The screens show sample content. The background follows your local weather.

### On a real Car Thing

Running over Bluetooth, on a rainy evening:

| What is playing | AI apps |
|---|---|
| ![A Car Thing held by hand, showing a song with its progress and media buttons](docs/photos/song.jpg) | ![A Car Thing held by hand, showing the row of AI apps with ChatGPT selected](docs/photos/apps.jpg) |

This is an early personal project, tested with one Car Thing and one Mac (Apple silicon, macOS 27). The device froze once during development and the cause is unknown. Use it at your own risk.

## Set up

1. `scripts/build`
2. Plug the Car Thing straight into the Mac and wait for Nocturne to start.
3. `scripts/install-device`. This also pairs it with this Mac, so it needs USB once.
4. Move `build/The Ai Thing.app` to Applications and open it. Allow **Accessibility**, **Bluetooth** and **Local Network** when asked.

Dictation must be on in System Settings > Keyboard.

After that, use USB or power the Car Thing from any charger and it connects over Bluetooth. USB is used when both are available. There is no Bluetooth pairing step in System Settings.

## Controls

| Control | Does |
|---|---|
| Screen keys, or the four top buttons in the same order | Audio, YES, NO, STOP |
| Hold Audio | Talk while holding, stops when you let go. A quick tap leaves it on until you tap Audio or STOP |
| Dial quick press | Send the message you have drafted |
| Dial hold | Talk while holding, stops when you let go |
| Swipe left or right | Switch the bottom panel between what is playing and your AI apps. Start anywhere except on Audio |
| Dial turn, song showing | Sound volume of your Mac |
| Dial turn, AI apps showing | Move to another AI app, or tap one. Auto follows the front app |
| Back (below the dial) | Switch between what is playing and your AI apps, like a swipe |
| Back (hold 1 second) | Auto: follow the front app |
| M (tap) | Change screen brightness |
| M (hold 2 seconds) | Go back to Nocturne |

`scripts/device-mode keys` returns to The Ai Thing. `scripts/uninstall-device` removes it.

## What each key does

- **Audio** starts or stops macOS Dictation in the app. For Skydive it sends Control+Space, its default shortcut.
- **YES** clicks a visible approval button such as "Allow once". With no button, it replies "Yes" if the message box is empty. It never sends a drafted message. In a terminal it only acts when it sees a yes/no prompt.
- **Dial quick press** clicks the app's Send button, or presses Return, and says "Sent" only once the box has emptied. It never approves anything. It does nothing in code editors or Skydive.
- **NO** clicks Deny or similar, or replies "No".
- **STOP** ends the recording if Audio is listening. Otherwise it clicks Stop, or sends Esc. In a terminal it sends Esc to Claude Code, or Ctrl+C to an ordinary command.

YES never clicks "Always allow" or "Allow for this session". It only looks in the front window, except for Skydive, which floats above other apps. In code editors, keys only click buttons and never type.

Choose **Edit Buttons** in the menu bar to change labels, shortcuts or apps. Rules are tried in order and the first that applies wins.

## The Audio light

While the microphone is on, the Audio key says "Listening". A waveform follows your voice and rests as dots when you pause. The Car Thing measures loudness with its own microphone, only while listening. It never stores or sends sound. Dictation itself uses the Mac's microphone.

## What is playing

While something plays on your Mac, in any app, the bottom panel shows its cover, title and artist, and the bar above it shows how far along it is. The AI app your buttons control is a small badge. The AI side opens by itself when any open AI app needs an answer, and marks it "Answer me". If that is not the app you picked, the first YES or NO only brings it to the front so you can read the question. Press again to answer. Previous, play/pause and next work like the media keys on a normal keyboard.

This needs no login or permission. It uses Apple's private MediaRemote framework, partly through macOS's own `osascript`, so a macOS update could change it. Titles and covers go only to your Car Thing.

## Screen design

Click the The Ai Thing icon in the Mac menu bar and choose **Screen Design**: Glass, Light, Circles or Lock Screen. The Car Thing changes at once.

## Wallpaper

The wallpaper follows your local weather, day and night, and moves: rain and snow fall, clouds drift, stars twinkle and storms flash. Sunny days, nights and fog have a forest in front. The panel shows the temperature when nothing is playing. The Ai Thing asks for your location, rounds it to about 10 km and sends it to open-meteo.com every 15 minutes. Without that permission you get the plain wallpaper. Your own picture replaces both.

`scripts/set-wallpaper photo.jpg` uses your own picture, over USB. `scripts/set-wallpaper default` brings the built-in one back.

## The progress bar

The bar below the keys shows what the current AI app is doing: moving while it works, flashing yellow when it needs a Yes or No, and full green for a few seconds when it finishes. AI apps do not report a percentage, so it cannot show how much is left. The Ai Thing tells by looking for the app's Stop and Allow buttons. While something plays, the bar also shows its progress, and it turns yellow with the level while you change the volume.

## Terminal and Claude Code

Apple's Terminal does not allow Accessibility, so The Ai Thing reads its text through AppleScript (allow it under Privacy & Security > Automation). Audio uses Claude Code's own voice input: type `/voice` there once, in hold mode. That sends your speech to Anthropic for transcription.

## Your Muse assistant

When Muse is active, the Car Thing shows your assistant's face, taken from the picture Muse saves on this Mac. To show their name too:

```
defaults write local.aikeys.mac assistant.muse "Name"
```

## Known limits

- Nocturne's music features are off while The Ai Thing is showing.
- Control+Space is also a macOS shortcut for switching input sources. If you use it for that, change Skydive's shortcut in ChatGPT and in `config.json`.
- The app is signed only for local use. After a rebuild, macOS may need Accessibility switched off and on again.
- Web versions of AI apps in a browser support Audio only.

## How it works

[docs/DESIGN.md](docs/DESIGN.md) has the design decisions, the parts and what is still untested.

`device/` is a Go program that serves the screen and carries presses. It is started by Nocturne's `kiosk-env` hook, so the firmware is not modified. If it does not start, Nocturne loads as normal. It also marks each boot as good, which Nocturne's own page normally does; without that the bootloader would roll back after three starts.

`mac/` is a Swift menu bar app. Both links use AES-256-GCM with a key copied over USB during install and stored in `~/.config/ai-keys/secret`. Presses made while disconnected are dropped, never sent later.

## Credits and license

The Ai Thing runs on top of [Nocturne](https://github.com/usenocturne/nocturne) by Vanta Labs, which makes the Car Thing useful again. Thank you to everyone who works on it. Install Nocturne from their project; none of its code is included here.

This is an unofficial project. It is not affiliated with or endorsed by Spotify, Apple, Vanta Labs, Anthropic, OpenAI, Meta or any other company named here. Names and trademarks belong to their owners.

Licensed under the [GNU General Public License v3.0](LICENSE).
