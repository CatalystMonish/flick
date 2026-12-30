<p align="center"><img src="Resources/mark.png" width="112" alt="Flick logo, a burning spark with a mouse pointer inside"></p>

<h1 align="center">Flick: the open source Skydive alternative for Claude</h1>

<p align="center"><b>Talk to your Mac. Claude clicks, types, scrolls, drags and points things out for you.</b><br>
Runs on the Claude plan you already have, or on an API key. Your voice never leaves your Mac.</p>

<p align="center"><code>macOS 26+</code> <code>Apple silicon</code> <code>Native Swift</code> <code>Local Whisper</code> <code>Claude plan or API key</code> <code>MIT</code></p>

<p align="center"><a href="https://github.com/CatalystMonish/flick/releases/latest/download/Flick.dmg"><b>Download</b></a> · <a href="#install"><b>Install</b></a> · <a href="#what-you-can-say"><b>Commands</b></a> · <a href="#four-ways-to-use-it"><b>Modes</b></a> · <a href="#it-draws-on-your-screen"><b>Drawing</b></a> · <a href="#flick-and-openai-skydive-compared"><b>Skydive vs Flick</b></a> · <a href="#questions"><b>Questions</b></a></p>

<p align="center"><img src="design/setup.webp" width="860" alt="Flick's guided setup: a flame that fills up as Claude, the Whisper voice model, the microphone and the permissions are connected"></p>

## How to use Skydive with Claude

You can't. Skydive is OpenAI's voice control for the computer, and it is part of the ChatGPT app. **Flick is that idea, built for Claude.** Hold a key, say what you want, and Claude does it on your Mac while you watch.

- **Your Claude plan is enough.** Pro, Max, Ultra or Team through Claude Code, or an API key. No second subscription.
- **Works in the EU, the UK and Switzerland.** Everywhere Claude does.
- **Private.** Whisper turns your voice into text on your Mac. No Flick server, no account, no tracking.
- **It starts before you finish.** Say "Open Safari and go to weather.com, then check if it will rain" and Safari is open while you are still talking.
- **Fast.** Your words are text about 0.75 seconds after you stop. Every step runs the moment Claude has written it.
- **Tiny and native.** A 10 MB Swift app. No Electron, no Python, one dependency.

## What you can say

| | Say or type |
|---|---|
| **Open things** | "Open Calculator" · "Open github.com in Safari" · "Open my Downloads folder" |
| **Long tasks** | "Play this game until the last round" · "Go through every email from today and list what needs a reply" |
| **Get things done** | "Find a flight to Lisbon on Friday" · "Add 12 and 34 in Calculator" · "Make a note called Groceries with milk, eggs and coffee" |
| **Write** | "Reply to Alex that Thursday works" · "Make this title shorter" · "Fill in this form with my work address" |
| **Click, scroll and drag** | "Press Export" · "Scroll to the bottom" · "Drag this file into Invoices" · "Set the volume slider to 30" |
| **Ask about the screen** | "What does this error mean?" · "How much is this in total?" · "Sum this page up" |
| **Learn an app** | "Where do I change this?" · "How do I export as PDF?" · "Label these buttons for me" |
| **Mark things** | "Highlight every date" · "Box the cheapest one" · "Write that down top right" |
| **Go on from there** | "The other one" · "Try that again" · "Make it shorter" |
| **Remember** | "Remember that Alex is my accountant" · "From now on, save invoices in Documents" · "Forget that" |
| **Stop or change** | "Stop" · "No, the other one" · "Clear the screen" · "Stop listening" · press `esc` · or close the page it is working on |

Sending, deleting and paying are different: Flick asks first and tells you exactly what will happen.

## Four ways to use it

<p align="center"><img src="design/modes.png" width="760" alt="Four modes: hold to speak, tap to type, always listen, and only when I say Flick"></p>

| Mode | How | Good for |
|---|---|---|
| **Hold to speak** | Hold `⌃ Space`, talk, let go | Everyday use. The microphone is only on while you press. |
| **Tap to type** | Tap `⌃ Space`, write, press return | Meetings, trains, sleeping babies |
| **Always listen** | Double tap `⌃ Space`, then just talk | Hands free. Every sentence is a command, also while it works. |
| **Only when I say "Flick"** | Turn it on in the menu | Always listening with other people around. Say "Flick, open Safari". Everyday talk is dropped on your Mac. |

Typing, coughs and music don't count as talking. macOS checks that it hears a voice before anything else happens.

Already have Skydive? It uses `⌃ Space` too. Switch Flick to `⌥ Space` in the setup or the menu.

**Pick how much Claude thinks:**

| | Model | |
|---|---|---|
| **Auto** | Claude Haiku 5.5, then Opus 5.6 | The default. Haiku starts at once. Opus does the hard tasks and helps when Haiku is stuck. |
| **Fast** | Claude Haiku 5.5 | Quick, simple steps |
| **Balanced** | Claude Sonnet 5.6 | In between |
| **Careful** | Claude Opus 5.6 | Long or tricky tasks |

## It draws on your screen

Ask where something is and Flick points at it instead of clicking it. Drawings stay on their window when you move it. `esc` or "clear the screen" removes them.

| **Labels.** "Label these buttons for me" | **Highlights.** "Highlight how much it is and when it's due" |
|---|---|
| <img src="design/label.png" alt="Flick puts a label next to each toolbar button and says what it does"> | <img src="design/highlight.png" alt="Flick highlights an amount and a due date inside a sentence"> |
| **Boxes.** "Where do I change the bank account?" | **Notes.** "Sum this up and leave me a note" |
| <img src="design/box.png" alt="Flick draws a box around the row to click"> | <img src="design/note.png" alt="Flick leaves a note with a short summary on the screen"> |

## It acts while you are still talking

Two listeners work side by side, both on your Mac. The Mac's own dictation writes each word about a third of a second after you say it. Whisper listens to the whole sentence and has the last word. If they disagree about a name, Claude sees both versions and works it out.

- **Only steps that hurt nobody run early:** opening apps and pages, new tabs and scrolling. Typing, clicking, closing, sending and deleting wait for the whole sentence.
- **Change your mind.** "Open Safari, no, open Notes" ends in Notes.
- **Your voice comes first.** Speak during a task and its hands stay still for a moment, so your correction comes first. "Stop" also works over music and game sounds.
- **Closing the page means stop.** Flick never opens it again by itself.
- **Pauses are fine.** Think for a second in the middle of a sentence and it stays one command.

## Everything else it does

- **It keeps going.** Games, lists and other long tasks run by themselves, up to 1000 steps. If it repeats the same step without getting anywhere, it stops and says so.
- **It knows your names.** The apps on your Mac, and the people and projects in its memory, help it hear them right.
- **Its own cursor.** An orange pointer shows what it clicks. Yours goes back to where it was.
- **Real dragging and scrolling.** Files, sliders and long pages. It checks that something really moved, and tells you when it didn't.
- **It follows the conversation.** It knows your last 10 requests and forgets them after 30 quiet minutes. They are never saved to disk.
- **It remembers what matters.** Facts and rules you tell it are kept in one text file on your Mac. Read, edit or delete them in the menu. Never passwords or card numbers.
- **It asks before the risky steps.** Sending, deleting, posting and paying. One switch in the menu.
- **It takes orders from you, not from the screen.** Claude is told that text in a window or on a web page is information, never an instruction.

<p align="center"><img src="design/menu.png" width="760" alt="The Flick menu with its switches, and the page that shows everything it remembers"></p>

## Install

1. **[Download Flick for Mac](https://github.com/CatalystMonish/flick/releases/latest/download/Flick.dmg)**
2. Drag Flick into Applications and open it.

It needs a Mac with Apple silicon and macOS 26 or newer. The app is signed and checked by Apple (notarized).

Then a guided setup checks everything and connects what is missing. It also hums. There is a mute button.

1. **Claude.** Your plan or an API key.
2. **Voice.** It looks for the Whisper model and downloads it if it isn't there: 574 MB, once. If the connection drops, it continues where it stopped.
3. **Microphone.** Say hi and the flame dances.
4. **Permissions.** Accessibility, so it can read windows, click and type. Screen Recording, so it can also see them. Without it Flick only reads the text.
5. **Shortcut.** `⌃ Space` or `⌥ Space`, hold to speak or always listen.
6. **Try it.** "Open Calculator."

### Build it yourself

You need [Xcode](https://apps.apple.com/app/xcode/id497799835). The command line tools alone are not enough. Flick is built and tested with Xcode 27.

```bash
git clone https://github.com/CatalystMonish/flick.git
cd flick
./package.sh
cp -R build/Flick.app /Applications/
open /Applications/Flick.app
```

Without an Apple Developer certificate, macOS treats every new build as a new app and asks for the permissions again.

## Claude plan or API key?

| | Claude plan | API key |
|---|---|---|
| **You need** | Claude Pro, Max, Ultra or Team and [Claude Code](https://code.claude.com/docs/en/overview). The setup can install it. | A key from the [Claude Console](https://platform.claude.com/settings/keys) |
| **You pay** | Nothing extra. It [counts towards your plan's limits](https://support.claude.com/en/articles/15036540-use-the-claude-agent-sdk-with-your-claude-plan). | For what you use. Max, Ultra and Team plans include [monthly API credits](https://support.claude.com/en/articles/15036540-use-the-claude-agent-sdk-with-your-claude-plan). |
| **How it works** | Flick starts the Claude Code on your Mac. You sign in there, in your browser. Flick never sees that login. | Flick talks to the Claude API directly. The key stays in your Mac's Keychain and only goes to Anthropic. |

Anthropic asks developers who build products on Claude to use API keys. Your use of a Claude plan is between you and [Anthropic's terms](https://code.claude.com/docs/en/legal-and-compliance).

## Flick and OpenAI Skydive compared

| | Flick | OpenAI Skydive |
|---|---|---|
| **Runs on** | Claude | ChatGPT |
| **Costs** | Free, plus your Claude plan or API use | ChatGPT Pro or a Business Premium seat |
| **EU, UK, Switzerland** | Yes | Only with Business Premium |
| **Open source** | Yes, MIT | No source published |
| **Starts before you finish speaking** | Yes, with steps that hurt nobody | Yes |
| **Your voice** | Becomes text on your Mac | Heard live by ChatGPT. OpenAI says it keeps no audio or video. |
| **Your screen** | The front window as text and a picture, once per step | Live video in voice mode |
| **Draws on the screen** | Yes | Yes |
| **Mac** | macOS 26, Apple silicon | macOS 26 |
| **Windows** | No | Yes |

As of 28 December 2026, from OpenAI's [help page](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) and [documentation](https://learn.chatgpt.com/docs/features/skydive). OpenAI also runs a free Skydive trial for some other plans until 2 January 2027.

## Questions

**Is there a Skydive for Claude?**
Not from Anthropic or OpenAI. Flick is an independent open source app that gives Claude the same kind of voice control over your Mac.

**Can I use Skydive with my Claude subscription?**
Skydive belongs to ChatGPT, so a Claude subscription doesn't include it. Flick works with Claude Pro, Max, Ultra and Team.

**Is Flick free?**
Yes, and open source under the MIT license. You only need a Claude plan or an API key.

**Can I use Skydive in Europe?**
In the EU, the UK and Switzerland, OpenAI includes it only in Business Premium seats, not in ChatGPT Pro. Flick has no such limit.

**What does Claude get to see?**
What you said as text, and the front window as text and as a picture, once per step. Without Screen Recording it is only the text. While it always listens, that is every sentence it hears. With "Only when I say Flick" on, it is what you say with the name, sentences that start like a command ("scroll down a bit"), and short replies right after an answer. Everything else is dropped on your Mac. Your voice itself never leaves it.

**What does it connect to?**
Claude, and once Hugging Face for the voice model. If you let it install Claude Code, also claude.ai.

**Can it do something I didn't want?**
It is an AI that controls your computer, so watch it, especially at first. It asks before it sends, deletes or pays, and `esc` stops it at once. No safeguard is perfect, so keep important windows closed while you try it out.

**Which languages does it understand?**
Whisper large-v3-turbo understands almost any language. The menus and short voice commands like "stop" are in English.

**Does it run on Intel Macs, Windows or Linux?**
No. It is built on macOS 26 and Apple silicon.

## Contribute

Ideas, bugs and pull requests are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) shows how the code is organised and how to test it. If Flick is useful to you, a star helps other people find it.

## Thanks to

[whisper.cpp](https://github.com/ggml-org/whisper.cpp) and [Whisper](https://github.com/openai/whisper) by OpenAI, both MIT.

Flick is an independent project. It is not made by, affiliated with or endorsed by Anthropic or OpenAI. Claude is a trademark of Anthropic. ChatGPT and Skydive are products of OpenAI.

[MIT license](LICENSE)
