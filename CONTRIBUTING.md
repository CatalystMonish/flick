# How Flick works

| File | What it does |
|---|---|
| `App.swift` | Shortcut, menu bar, always listening |
| `Agent.swift`, `Brain.swift`, `Direct.swift` | The conversation with Claude, through Claude Code or the API |
| `Screen.swift`, `Hands.swift`, `Pointer.swift` | Reads windows, clicks, types, scrolls, drags |
| `Ink.swift` | Draws on the screen |
| `Voice.swift`, `Room.swift` | Whisper, and who a sentence was for |
| `Memory.swift`, `Past.swift` | What it remembers |
| `Setup.swift`, `Ember.swift`, `Hum.swift` | The guided setup, its flame (a Metal shader) and its hum (made in code, there is no sound file) |
| `Pill.swift`, `Deck.swift`, `Look.swift` | The pill, the menu and the logo |
| `Check.swift`, `Shots.swift` | Tests, and the pictures in the README |

Claude answers with one short action per line (`click 12`, `type Hello`, `label 4 Saves it`). Each line runs as soon as it arrives. The full list is in `Brain.swift`.

## Good to know

- The front window is read as text through Accessibility in 20 to 80 ms. A picture is only sent when there is no text.
- Nothing waits for a fixed time. It waits until the window stops changing.
- Simple things like "open Safari" never leave the Mac.
- Scroll events are marked as trackpad scrolling. Mos and similar apps hold back mouse wheels and replay them after the pointer has left.
- iPad apps on the Mac repeat a slider's number back without moving it. Flick notices and steps the slider instead.
- It never scrolls, clicks or drags where another app's window is on top.
- A Metal layer in a window that starts at zero size is drawn but never shown.

With **Only when I say "Flick"** on, every sentence is sorted on the Mac:

1. With "Flick" in it, or with the shortcut held: it's a command.
2. Starts like a command ("scroll down a bit"): Claude decides if a computer was meant, and shows nothing until it is sure.
3. Everything else, and voices much quieter than yours: dropped.

## Build and test

`./package.sh` builds and signs `build/Flick.app`. `./build.sh` only compiles. `./release.sh` makes the notarized `build/Flick.dmg` for the Releases page.

```bash
F=build/Flick.app/Contents/MacOS/Flick
export FLICK_MEMORY=$(mktemp)    # your own memory stays untouched
$F --check                       # the rules, nothing on screen
$F --ink folder                  # drawing, scrolling and dragging in its own window
$F --tour folder                 # pictures of every setup page, silent
$F --deck folder                 # pictures of the menu
$F --run "open Calculator and add 12 and 34"
```

The API client, the Keychain, the model download and the installer are tested against a small server on your own Mac:

```bash
python3 checks/server.py 8931 ~/Library/Application\ Support/Flick/whisper-large-v3-turbo-q5.bin &
FLICK_HOME=$(mktemp -d) $F --parts http://127.0.0.1:8931
```

Noise must never trigger anything:

```bash
python3 checks/noise.py folder && $F --room --all folder/*.wav
```

## Parts from others

`Vendor/whisper.xcframework` is the official whisper.cpp b5907 release, cut down to Apple silicon by `Vendor/make-xcframework.sh`. Its license is in `Vendor/LICENSE-whisper.cpp`.
