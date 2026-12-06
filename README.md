<p align="center">
  <img src="docs/logo.png" width="128" alt="Lingo icon: a speech bubble dropping out of a MacBook notch">
</p>

<h1 align="center">Lingo</h1>

<p align="center">
  <b>Your MacBook's notch, now a translator.</b><br>
  Highlighted text, voice notes, text on screen, videos and live conversations, translated right where you are.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-111111?logo=apple&logoColor=white" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Apple_silicon-native-111111" alt="Native on Apple silicon">
  <img src="https://img.shields.io/badge/Swift-SwiftUI-F05138?logo=swift&logoColor=white" alt="Swift and SwiftUI">
  <img src="https://img.shields.io/badge/translated_by-Claude-D97757" alt="Translated by Claude">
</p>

<p align="center">
  <img src="docs/screenshot.png" alt="Lingo's notch menu, a translated WhatsApp voice note, and a live conversation">
</p>

Lingo lives in the notch. Hover it for buttons, or press a shortcut in any app. Results drop down
from the notch and get out of your way when you're done. It translates into English by default,
or into any language you pick.

## What it does

**Translate what you highlight.** Select text in any app, like a WhatsApp message, an email or a
web page, and press <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>T</kbd>.

**Understand voice notes and videos.** Press <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>L</kbd>, play the
voice note, then press again. The speech becomes text on your Mac, then gets translated.

**Read text on screen.** Press <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>A</kbd> and drag a box over a photo,
a caption or a video frame.

**Watch with live subtitles.** Press <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>S</kbd> while a video or call
plays. Translated subtitles appear under the notch, line by line.

**Follow a conversation.** Press <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>C</kbd> for a meeting (your Mac's
sound and your mic) or a chat in person. Lingo tells voices apart and shows the talk like a
Messages thread, with the original under each line.

**Switch languages on the spot.** Every result has a language menu. Pick another language and it
translates again.

<p align="center">
  <img src="docs/subtitles-and-shortcuts.png" alt="Live subtitles under the notch, and the shortcuts sheet">
</p>

## What stays on your Mac

- Voice notes and screen text are read on your Mac, with Whisper large-v3 turbo
  ([WhisperKit](https://github.com/argmaxinc/WhisperKit)) and Apple's Vision.
- Live subtitles and conversations stream sound to ElevenLabs realtime speech-to-text.
- Only words go to Claude for translation: Claude Opus 5.5 for one-off translations, and the faster
  Claude Haiku 5.5 for live lines. You can change both in Settings.
- Audio is never saved. Lingo listens only while the notch shows it listening.
- Your API keys stay in the macOS Keychain.

## Get started

You need an Apple silicon Mac with macOS 14 or later, and Xcode 16 or later to build it.

```sh
git clone https://github.com/mjm918/lingo.git
cd lingo
scripts/build.sh install
```

This builds Lingo, copies it to `~/Applications` and opens it. Then open Settings (hover the
notch › Settings, or use the menu bar icon):

1. **Translation:** paste a Claude API key from the [Claude Console](https://console.anthropic.com/).
2. **Speech:** paste an [ElevenLabs](https://elevenlabs.io/) API key. Only live subtitles and
   conversations need it.
3. **Permissions:** allow Accessibility, Screen & System Audio Recording, and Microphone.

The speech model for voice notes (about 630 MB) downloads the first time you press
<kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>L</kbd>.

## Install on another Mac

```sh
scripts/build.sh && ditto -c -k --keepParent dist/Lingo.app Lingo.zip
```

Copy the zip to the other Mac, unzip it and move Lingo.app to Applications. The first time,
macOS can't check the developer, so allow it in System Settings › Privacy & Security › Open Anyway.

<details>
<summary><b>For developers</b></summary>

### Test mode

```sh
.build/release/Terjemah --transcribe voice.wav
.build/release/Terjemah --ocr screenshot.png
.build/release/Terjemah --translate "Selamat pagi"
dist/Lingo.app/Contents/MacOS/Lingo --stream voice.wav [speakers]       # live pipeline from a file
open ~/Applications/Lingo.app --args --demo                              # cycles through every notch state
open -n ~/Applications/Lingo.app --args --snapshots /some/folder         # a picture of each notch state
open -n ~/Applications/Lingo.app --args --settings-snapshots /folder     # a picture of each Settings pane
open -n ~/Applications/Lingo.app --args --hover-test report.txt          # pretend pointer over the notch
open -n ~/Applications/Lingo.app --args --screen-test report.txt         # ⌃⌥A on a fixed area
open -n ~/Applications/Lingo.app --args --language-test report.txt       # switching a result's language
open -n -g ~/Applications/Lingo.app --args --selection-test report.txt   # each way of reading the selection
```

### TestFlight

`scripts/testflight.sh` builds a sandboxed copy and uploads it with the Apple account signed in to
Xcode. The first upload needs an app record in App Store Connect; Xcode's Organizer › Distribute App
can create one. In the sandbox, Translate copies the selection with ⌘C, because the sandbox blocks
reading other apps directly.

### Notes

- The app is signed with your Apple Development certificate if you have one, so macOS keeps its
  permissions between builds.
- The logo is drawn in code: `swift scripts/make-icon.swift` writes `Resources/AppIcon.icns` and `docs/logo.png`.
- The Swift target is still called Terjemah (Malay for "translate"), the app's first name. The
  bundle ID stays `app.terjemah.mac` so keys and permissions carry over.

</details>

## Built with

[WhisperKit](https://github.com/argmaxinc/WhisperKit) · [Claude](https://www.anthropic.com/claude) ·
[ElevenLabs](https://elevenlabs.io/) · SwiftUI · ScreenCaptureKit · Vision
