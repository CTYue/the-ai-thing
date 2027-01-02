<img src="mac/icon/icon.png" width="128" alt="The AiThing icon: a small Car Thing with four coloured keys and a play button dial, in front of a forest">

# The Ai Thing

Turns a Spotify Car Thing running [Nocturne](https://github.com/usenocturne/nocturne) 4.1 into a four-key control pad for AI apps on a Mac: **Audio, YES, NO, STOP**. It connects over USB or Bluetooth.

<a href="https://github.com/CTYue/the-ai-thing/releases/latest/download/The-AiThing.dmg"><img src="docs/download.svg" width="300" alt="Download for Mac"></a>

For Macs with Apple silicon and macOS 15 or later. Read [how to install it](#get-started) first: the Car Thing needs Nocturne, and macOS blocks the app the first time.

[See the features](#what-it-looks-like) · [All versions](https://github.com/CTYue/the-ai-thing/releases)

## Background

*The biggest leap in human-computer interaction since the mouse and keyboard.*

According to me.

### A little inspiration.

I've always believed that computer input devices should be simple.

Really simple.

<img src="docs/photos/hector-bell.jpg" width="49%" alt="Hector Salamanca with a single bell at his fingertips"> <img src="docs/photos/hector-agents.jpg" width="49%" alt="Hector with the two Salamanca cousins standing at his sides">

**One button. Two agents.**

No keyboard. No mouse. No complicated prompts.

Just *ding.*

And things get done.

### So I built one.

<img src="docs/photos/idea.jpg" width="480" alt="A concept sketch of a four-key USB macro keyboard with a dial">

I figured four buttons and a dial would be more than enough.

Perhaps even overengineered.

### Meet The AI Thing.

Spotify retired the Car Thing. So I gave it a desk job.

<img src="docs/photos/apps.jpg" width="540" alt="The AI Thing on a real Spotify Car Thing, with four controls, a dial and ChatGPT selected">

Four keys. One dial. A whole new way to work with AI.

Speak your mind. Press to send. Say yes, say no, or make it stop.

All at your fingertips.

Keep an eye on your AI agents. Put on your favorite song.

**AI works. You chill.**

*Built with Vibe Coding.*

[Explore on GitHub ↗](https://github.com/CTYue/the-ai-thing)

<details>
<summary>Image credits</summary>

*Better Call Saul* stills via [The Natural Aristocrat](https://thenaturalaristocrat.com/2022/04/18/mark-margolis-hector-salamanca-bell-better-call-saul-season-6-recap/) and [IMDb](https://www.imdb.com/name/nm1616991/). The keyboard concept was generated with Meta's AI.

</details>

## What it looks like

The four keys always stay in place. The panel below them has two sides, and you **swipe left or right** to switch: one side for your music, one for your AI apps. The two small dots show which side you are on.

| What is playing | Your AI apps |
|---|---|
| ![The song side: cover, title, progress and media buttons](docs/screenshots/song.jpg) | ![The AI side after a swipe: a row of apps with Claude selected](docs/screenshots/apps.jpg) |
| Tap to play, pause or skip | Tap an app to choose it |

The keys work on both sides, so you can talk to your AI while a song plays:

| It is listening | It is working | It needs your answer |
|---|---|---|
| ![Audio says Listening and shows a waveform while a song plays](docs/screenshots/listening.jpg) | ![A blue light moves over the song's progress and the panel says Claude is working](docs/screenshots/working.jpg) | ![The AI side with Muse marked Answer me and a yellow bar](docs/screenshots/answer.jpg) |
| The waveform follows your voice | A blue light moves along the bar | The AI side opens by itself, and the song returns after you answer |

Leaving your desk? It can also [show a sign](#show-a-sign), or any picture you like:

| Be right back | Do not disturb | Open |
|---|---|---|
| ![Amber tube letters say Be right back, back at 3:30, over rain](docs/screenshots/sign-back.jpg) | ![Red tube letters say Do not disturb, until 4:00, over a night sky](docs/screenshots/sign-disturb.jpg) | ![Green tube letters say Open, come on in, over a sunny forest](docs/screenshots/sign-open.jpg) |

The screens show sample content. The background follows your local weather.

### On a real Car Thing

Running over Bluetooth, on a rainy evening:

| What is playing | AI apps |
|---|---|
| ![A Car Thing held by hand, showing a song with its progress and media buttons](docs/photos/song.jpg) | ![A Car Thing held by hand, showing the row of AI apps with ChatGPT selected](docs/photos/apps.jpg) |

This is an early personal project, tested with one Car Thing and one Mac (Apple silicon, macOS 27). The device froze once during development and the cause is unknown. Use it at your own risk.

## Get started

You need:

- A Spotify Car Thing and a USB **data** cable. Some cables only charge.
- A Mac with Apple silicon and macOS 15 or later. Only macOS 27 has been tested.

You need the cable only once. After that it works over Bluetooth.

### 1. Put Nocturne on the Car Thing

Skip this if yours already runs Nocturne 4.1.

Follow [Nocturne's install page](https://usenocturne.com/install) and flash the Car Thing from your browser. Nocturne says this takes about 5 to 10 minutes. This replaces Spotify's software. Nocturne says breaking the device is nearly impossible, but flashing always carries some risk.

When it is done, the Car Thing shows Nocturne's own screen. You do not need Nocturne's phone app or a subscription for The Ai Thing.

### 2. Download the app

<a href="https://github.com/CTYue/the-ai-thing/releases/latest/download/The-AiThing.dmg"><img src="docs/download.svg" width="240" alt="Download for Mac"></a>

1. Click the button to download **The-AiThing.dmg**, or get it from the [latest release](https://github.com/CTYue/the-ai-thing/releases/latest).
2. Open it and drag **The AiThing** onto **Applications**.
3. Open The AiThing from your Applications folder.

macOS blocks it the first time, because the app is not checked by Apple. To allow it, close the message, open **System Settings > Privacy & Security**, scroll down to the line about The AiThing and click **Open Anyway**. You do this once for each version you download.

### 3. Follow the setup window

The window opens by itself the first time, and each step turns green when it is done:

<img src="docs/screenshots/setup.png" width="480" alt="The setup window: three steps are done, and the fourth explains how to allow Accessibility, your AI apps, Bluetooth and Dictation">

1. **Plug it into this Mac.** Straight into the Mac, not through a hub. Choose **Allow** if macOS asks about your local network.
2. **Check for Nocturne.** This happens by itself.
3. **Install and give this Mac a key.** Click **Install** and wait about a minute. It does not change Nocturne's firmware: it adds a folder and a start setting under `/opt/nocturne`.
4. **Allow what it needs.** The window explains each one:

| Item | Needed for |
|---|---|
| Accessibility | Pressing buttons in your AI apps. Required |
| Your AI apps | macOS 27.3 and later ask about each one separately. Required |
| Bluetooth | Working without the USB cable. Required |
| Dictation | Turning your voice into text for Audio. Required |
| Terminal | Claude Code in Terminal. Optional |
| Location | Local weather in the background. Optional |

5. **Move it to a charger.** It restarts and connects over Bluetooth by itself within a minute or two. There is no pairing step in System Settings.

### 4. Try it

Open an AI app, click in its message box, press Audio and say something. Press the dial to send it.

The app lives in the menu bar: look for the keyboard icon. **Set Up an AI Thing…** opens the setup window again. USB is used whenever both are available.

### If something goes wrong

| Problem | Try |
|---|---|
| The setup window keeps "Looking for it" | Use another cable or port, plug straight into the Mac, and wait a minute for it to start. Without Nocturne it is not found either (step 1) |
| The keys show, but the Mac app says "Looking for the AI Thing" | Allow Local Network and Bluetooth in System Settings > Privacy & Security, then choose **Set Up an AI Thing…** |
| Yes, No and Stop do nothing | Switch The AiThing off and on under Privacy & Security > Accessibility |
| Audio does not start | Turn on Dictation, and click once in the AI app's message box |
| The screen is frozen | Unplug the Car Thing and plug it back in |

The Mac app's log is `~/Library/Logs/The AiThing.log`.

### Update

Quit The AiThing from its menu, download the new version and drag it onto Applications again. Your settings stay.

If the Car Thing needs the update too, the menu shows **Update the AI Thing**. Click it. No cable is needed:

| What changed | Over Bluetooth | Over USB |
|---|---|---|
| Only the screen | About a minute | A few seconds |
| The program | 15 to 30 minutes | A few seconds |

You can keep using the buttons, though they answer more slowly over Bluetooth. If the connection drops, the update goes on where it stopped. The Car Thing restarts The Ai Thing in a quiet moment and goes back to the version before if the new one does not come up. It takes updates only from the Mac it is paired with.

If the menu says "connect it by USB once", your Car Thing has a version from before this feature: choose **Set Up an AI Thing…** with the cable connected. Nocturne itself is never changed.

### More than one Mac

You can set up 5 Macs. Each has its own key, so adding one never disconnects another. On the new Mac, do steps 2 and 3 above. That Mac then uses it.

The Ai Thing listens to one Mac at a time. To switch, click the menu bar icon on the Mac you want and choose **Use It on This Mac**. If it is not found, choose **Stop Using It on This Mac** on the other one first. **Connected Computers…** shows all of them and can remove one, also to make room for another.

If your Macs have different versions, the older one never puts its version on the Car Thing.

### Go back or remove

- **Nocturne for now:** hold M, the fifth button on top, for 2 seconds. To bring The Ai Thing back, run `scripts/device-mode keys` over USB (see [Build it yourself](#build-it-yourself)).
- **Remove it:** run `scripts/uninstall-device` over USB (see [Build it yourself](#build-it-yourself)), then move the Mac app to the Trash. Nocturne stays.

## Controls

| Control | Does |
|---|---|
| Screen keys, or the four top buttons in the same order | Audio, YES, NO, STOP |
| Hold Audio | Talk while holding, stops when you let go. A quick tap leaves it on until you tap Audio or STOP |
| Dial quick press | Send the message you have drafted |
| Dial hold | Talk while holding, stops when you let go |
| Swipe left or right | Switch the bottom panel between what is playing and your AI apps. Start anywhere except on Audio |
| Dial turn | Sound volume of your Mac, for every app and on both sides |
| Tap an AI app | Open it, or bring it to the front, and choose it for the keys. Dimmed apps are not open yet. Auto follows the front app |
| Back (below the dial) | Switch between what is playing and your AI apps, like a swipe |
| Back (hold 1 second) | Auto: follow the front app |
| M (tap) | Change screen brightness |
| M (hold 2 seconds) | Go back to Nocturne |

## What each key does

- **Audio** starts or stops macOS Dictation in the app. For Skydive it presses Skydive's own microphone button, and opens Skydive first if it is hidden. Press again to mute.
- **YES** clicks a visible approval button such as "Allow once". With no button, it replies "Yes" if the message box is empty. It never sends a drafted message. In a terminal it answers a yes/no prompt. If there is none, it sends "yes" to Claude Code or Codex, or to a program whose last line is a question. It does nothing at a shell prompt, where `yes` is a command that never ends.
- **Dial quick press** clicks the app's Send button, or presses Return, and says "Sent" only once the box has emptied. It never approves anything. It does nothing in code editors or Skydive.
- **NO** clicks Deny or similar, or replies "No". It does nothing in Skydive, where only Stop stops it. In a terminal it works like YES and sends "no". It also deletes:
  - **While you are recording,** it stops and throws away what you just said. Text you had before stays.
  - **With a message in the box,** press it twice within 5 seconds to delete the message. Then No leaves buttons such as Skip alone, unless the app is asking for permission.
- **STOP** ends the recording if Audio is listening, and keeps your words. Otherwise it clicks Stop, or sends Esc. In a terminal it sends Esc to Claude Code, or Ctrl+C to an ordinary command. In Skydive it always clicks Stop Skydive, even while Skydive is listening.

YES never clicks "Always allow" or "Allow for this session". It only looks in the front window, except for Skydive, which floats above other apps. In code editors, keys only click buttons and never type.

### Change the buttons

Click The AiThing icon in the Mac menu bar and choose **Edit Buttons**. Pick an app on the left, then **Change** next to a button:

- Choose which button names in the app it looks for, and add your own.
- Give Audio, No or Stop a keyboard shortcut, or make a button do nothing.
- Hide an app from the Car Thing.
- **Restore Original Buttons** undoes your changes for that app.

Yes cannot have a keyboard shortcut or a name such as "Always allow", so one press never approves more than one thing. In Terminal, Yes, No and Stop are built in, because they read the screen first.

Your changes are kept in `~/.config/the-ai-thing/buttons.json`. To write your own rules or add an app, put a `config.json` next to it, in the form of `mac/Sources/Config.swift`, and open the app again.

## The Audio light

While the microphone is on, the Audio key says "Listening". A waveform follows your voice and rests as dots when you pause. The Car Thing measures loudness with its own microphone, only while listening. It never stores or sends sound. Dictation itself uses the Mac's microphone.

## What is playing

While something plays on your Mac, in any app, the bottom panel shows its cover, title and artist, and the bar above it shows how far along it is. The AI app your buttons control is a small badge. The AI side opens by itself when any open AI app needs an answer, and marks it "Answer me". If that is not the app you picked, the first YES or NO only brings it to the front so you can read the question. Press again to answer. Previous, play/pause and next work like the media keys on a normal keyboard.

This needs no login or permission. It uses Apple's private MediaRemote framework, partly through macOS's own `osascript`, so a macOS update could change it. Titles and covers go only to your Car Thing.

## Screen design

Click The AiThing icon in the Mac menu bar and choose **Screen Design**: Glass, Light, Circles or Lock Screen. The Car Thing changes at once.

| Light | Circles | Lock Screen |
|---|---|---|
| ![White cards with dark text on a sunny sky](docs/screenshots/look-light.jpg) | ![Four round keys over a starry night with a moon](docs/screenshots/look-circles.jpg) | ![Slim keys on top, a large temperature on the right and Claude below](docs/screenshots/look-lock.jpg) |

Glass is the one in the pictures at the top.

## Show a sign

Leaving your desk? Choose **Show a Sign** in the Mac menu:

- **Open, Closed, Be Right Back, Out of Office** or **Do Not Disturb**.
- **Write or Change a Sign…** for your own words and color, or to change the small line, such as "Back at 3:30".
- **Choose a Picture…** for any photo. Drag it into place, change its size and add words if you like. You choose a picture each time: it is deleted from your Mac app and the Car Thing when its sign ends, and your original stays where it is.

Each sign lets you choose when it ends: after 15 minutes to 2 hours, tomorrow or Monday at 9:00, at any date and time, or when you touch it. At the end your buttons come back by themselves, even if your Mac is asleep. With an end time the small line is written for you, such as "Back at 3:00 PM".

**Sign Style** switches between **Lit Tubes** and **Colored Glass**. Letters that have no tube shape, such as Chinese, glow in a normal font.

| Colored Glass | Your own picture |
|---|---|
| ![A pink glass sign says Out of office, back Mon at 9:00 AM](docs/screenshots/sign-glass.jpg) | ![A drawing of a lake at sunset fills the screen with the words Gone sailing](docs/screenshots/sign-picture.jpg) |

The first touch, button press or dial turn on the Car Thing brings the buttons back and does nothing else, so it can never answer an AI by accident. **Off, Show the Buttons** in the menu does the same. A sign stays up while your Mac sleeps.

A yellow dot in the corner means an AI app needs your answer. Do Not Disturb hides it.

Pictures go only from your Mac to your Car Thing, without their date, place or camera details. Over Bluetooth a new picture can take up to a minute to arrive, and buttons answer more slowly until it is there.

## Wallpaper

The wallpaper follows your local weather, day and night, and moves: rain and snow fall, clouds drift, stars twinkle and storms flash. Sunny days, nights and fog have a forest in front. The panel shows the temperature when nothing is playing. The Ai Thing asks for your location, rounds it to about 10 km and sends it to open-meteo.com every 15 minutes. Without that permission you get the plain wallpaper.

| Storm | Snow | Clear night |
|---|---|---|
| ![Lightning and rain behind the glass keys](docs/screenshots/weather-storm.jpg) | ![Snow falling behind the glass keys](docs/screenshots/weather-snow.jpg) | ![Moon, stars and a dark forest behind the glass keys](docs/screenshots/weather-night.jpg) |

To use your own picture, choose **Wallpaper**, then **Choose a Picture…** in the Mac menu. Drag it into place and change its size; the window shows where the keys will cover it. With the Glass design the keys turn to frosted glass, so words stay readable on any photo.

<img src="docs/screenshots/wallpaper.jpg" width="480" alt="A drawing of a lake at sunset as wallpaper, behind frosted glass keys">

**Remove Picture** brings the moving weather back. The picture is never saved, on your Mac or on the Car Thing, so quitting The AiThing brings the weather back too. If only the Car Thing restarts, your Mac sends the picture again. Over Bluetooth it can take about half a minute to appear, and the weather stays until then.

For a picture that stays, `scripts/set-wallpaper photo.jpg` puts one on the Car Thing over USB, and `scripts/set-wallpaper default` takes it off again.

## When your Mac is locked

When your Mac is locked or asleep, the keys turn grey and lose their names, and the panel shows only the time, the date and the weather. Your apps and "Answer me" are hidden, and nobody can answer an AI or talk to it. Unlock your Mac and everything comes back.

| Locked | Locked, with music |
|---|---|
| ![Grey keys without names, and a panel with the time, the date and the weather](docs/screenshots/locked.jpg) | ![The first three grey keys show previous, pause and next; the fourth shows the cover, song and artist](docs/screenshots/locked-music.jpg) |

Music still works while your Mac is locked. The fourth key shows what is playing: its cover, name and artist, and the logo of the app that plays it. **Anyone near it can read this**, also the title of a video in your browser. To keep it private, click The AiThing icon in the Mac menu bar and turn off **Show What's Playing When Locked**. The music keys still work.

| On The Ai Thing | What it does while locked |
|---|---|
| Buttons 1, 2 and 3 | Previous, play or pause, next. The keys show these symbols |
| Dial turn | Sound volume of your Mac |
| Dial press | Play or pause |

Anyone near it can use these. They show only when your Mac has something to play, and nothing works while your Mac is asleep. For a second after you unlock, presses are ignored, so a press meant for the music never becomes a Yes.

The time always has AM or PM, even if your Mac shows 24 hours. It keeps running while your Mac sleeps, but the weather stays as it was. Your own wallpaper and a sign stay up. M still changes the brightness, and holding it still opens Nocturne.

## The progress bar

The bar below the keys shows what the current AI app is doing: moving while it works, flashing yellow when it needs a Yes or No, and full green for a few seconds when it finishes. AI apps do not report a percentage, so it cannot show how much is left. The Ai Thing tells by looking for the app's Stop and Allow buttons. While something plays, the bar also shows its progress, and it turns yellow with the level while you change the volume.

| It has finished | You turn the dial |
|---|---|
| ![A full green bar above the row of AI apps](docs/screenshots/done.jpg) | ![A yellow bar with the label Volume 48 above the song](docs/screenshots/volume.jpg) |

## Terminal and Claude Code

Apple's Terminal does not allow Accessibility, so The Ai Thing reads its text through AppleScript (allow it under Privacy & Security > Automation). Audio uses Claude Code's own voice input: type `/voice` there once, in hold mode. That sends your speech to Anthropic for transcription.

## Your Muse assistant

When Muse is active, the Car Thing shows your assistant's face, taken from the picture Muse saves on this Mac. To show their name too, choose **Edit Buttons** in the Mac menu, pick Muse and type it under **Name on the AI Thing**. Leave it empty to show "Muse".

Muse does not officially share this picture. If an update moves it, the Car Thing shows the Muse icon instead.

## Known limits

- It finds buttons such as Allow by their names, in English and Chinese. If your AI app uses another language, add its button names under **Edit Buttons**. Audio may not start Dictation on a Mac set to another language.
- Nocturne's music features are off while The Ai Thing is showing.
- The app is signed only for local use. After a rebuild, macOS may need Accessibility switched off and on again.
- Web versions of AI apps in a browser support Audio only.

## Build it yourself

You only need this to change The Ai Thing, or for the scripts above. Install Apple's command line tools with `xcode-select --install`, then:

```bash
git clone https://github.com/CTYue/the-ai-thing.git
cd the-ai-thing
scripts/build
cp -R "build/The AiThing.app" /Applications/
open "/Applications/The AiThing.app"
```

The first build also downloads Go into the project folder. Quit The AiThing and remove the old copy from Applications before you copy a new one.

| Script | Does |
|---|---|
| `scripts/install-device` | The same as **Install** in the setup window |
| `scripts/uninstall-device` | Removes The Ai Thing from the Car Thing |
| `scripts/device-mode keys`, `nocturne` or `status` | Switches between the two, or shows what the Car Thing is doing |
| `scripts/make-dmg` | Packs the app for a release |

## How it works

[docs/DESIGN.md](docs/DESIGN.md) has the design decisions, the parts and what is still untested.

`device/` is a Go program that serves the screen and carries presses. It is started by Nocturne's `kiosk-env` hook, so the firmware is not modified. If it does not start, Nocturne loads as normal. It also marks each boot as good, which Nocturne's own page normally does; without that the bootloader would roll back after three starts.

`mac/` is a Swift menu bar app. Both links use AES-256-GCM with a key that each Mac copies over USB during install and keeps in `~/.config/the-ai-thing/secret`. Presses made while disconnected are dropped, never sent later.

## Credits and license

The Ai Thing runs on top of [Nocturne](https://github.com/usenocturne/nocturne) by Vanta Labs, which makes the Car Thing useful again. Thank you to everyone who works on it. Install Nocturne from their project; none of its code is included here.

This is an unofficial project. It is not affiliated with or endorsed by Spotify, Apple, Vanta Labs, Anthropic, OpenAI, Meta or any other company named here. Names and trademarks belong to their owners.

Licensed under the [GNU General Public License v3.0](LICENSE).
