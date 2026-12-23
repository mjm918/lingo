<p align="center">
  <img src="docs/logo.png" width="128" alt="Lingo icon: a speech bubble dropping out of a MacBook notch">
</p>

<h1 align="center">Lingo</h1>

<p align="center">
  <b>Your MacBook's notch, now a translator.</b><br>
  Highlighted text, voice notes, text on screen, videos and live conversations, translated right where you are.
</p>

<p align="center">
  <a href="https://github.com/mjm918/lingo/releases/latest"><img src="https://img.shields.io/github/v/release/mjm918/lingo?label=download&color=0A84FF" alt="Download the latest release"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-111111?logo=apple&logoColor=white" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Apple_silicon-native-111111" alt="Native on Apple silicon">
  <img src="https://img.shields.io/badge/Swift-SwiftUI-F05138?logo=swift&logoColor=white" alt="Swift and SwiftUI">
  <img src="https://img.shields.io/badge/translated_by-Claude-D97757" alt="Translated by Claude">
</p>

<p align="center">
  <img src="docs/screenshot.png" alt="Lingo's notch menu, a translated WhatsApp voice note, and a live conversation">
</p>

Lingo lives in the notch. Hover it for buttons, or press a shortcut in any app. (On a Mac with no
notch, push the pointer against the top edge of the screen, in the middle.) Results drop down
from the notch and get out of your way when you're done. It translates into English by default,
or into any language you pick.

## What it does

**Translate what you highlight.** Select text in any app, like a WhatsApp message, an email or a
web page, and press <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>T</kbd>.

**Ask about a translation.** Click **Ask** under a result to chat with Claude about it: what a word
means, whether it's polite, or help writing a reply. The menu bar icon keeps your recent translations;
**Clear Recent** empties that list.

**Rewrite or proofread what you wrote.** Highlight your text in any app or browser and press
<kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>R</kbd>. Pick a style (Email, Chat, Work Chat, Formal, Friendly, Casual,
Shorter, Kinky) or describe your own. Lingo puts the new text in place of yours, and **Revert** puts
yours back. <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>P</kbd> proofreads: it fixes spelling and grammar and
changes nothing else.

**Understand voice notes and videos.** Press <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>L</kbd>, play the
voice note, then press again. ElevenLabs Scribe turns the speech into text, then Claude translates it.

**Read text on screen.** Press <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>A</kbd> and drag a box over a photo,
a caption or a video frame.

**Watch with live subtitles.** Press <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>S</kbd> while a video or call
plays. Translated subtitles appear under the notch, line by line.

**Follow a conversation.** Press <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>C</kbd> for a meeting (your Mac's
sound and your mic) or a chat in person. Lingo tells voices apart and shows the talk like a
Messages thread, with the original under each line.

**Switch languages on the spot.** Results, live subtitles and conversations all have a language menu.
Pick another language and what's on screen is translated again.

<p align="center">
  <img src="docs/subtitles-and-shortcuts.png" alt="Live subtitles under the notch, and the shortcuts sheet">
</p>

## Where your data goes

- Speech goes to [ElevenLabs](https://elevenlabs.io/) Scribe to become text: Scribe v3 for voice notes
  and videos, which hears the whole clip at once, and Scribe v3 Live for subtitles and conversations.
- Text on screen is read on your Mac, with Apple's Vision.
- Only words go to Claude, to translate, rewrite or proofread them: Claude Opus 5.5 for one-off translations, and the faster
  Claude Haiku 5.5 for live lines. You can change both in Settings.
- Audio is never saved. Lingo listens only while the notch shows it listening.
- Your API keys stay in the macOS Keychain.

## Install

Download the **Lingo dmg** from the [latest release](https://github.com/mjm918/lingo/releases/latest),
open it, and drag Lingo onto the Applications folder next to it. The first time you open it, macOS can't check
the developer: go to System Settings › Privacy & Security and click **Open Anyway**.

You need an Apple silicon Mac with macOS 14 or later. Then open Lingo's Settings (hover the notch ›
Settings, or use the menu bar icon):

1. **Translation:** paste a Claude API key from the [Claude Console](https://console.anthropic.com/).
2. **Speech:** paste an [ElevenLabs](https://elevenlabs.io/) API key.
3. **Permissions:** allow Accessibility (to read and replace highlighted text), Screen & System Audio Recording, and Microphone.

Lingo updates itself from GitHub releases, from version 0.3.3 on. It installs a new version while
you're not using it, keeps your keys and permissions, and reopens. You can turn this off in
Settings › General, or use **Check for Updates…** in the menu bar.

### Build it yourself

You need Xcode 16 or later.

```sh
git clone https://github.com/mjm918/lingo.git
cd lingo
scripts/build.sh install
```

This builds Lingo, puts it in `/Applications` in place of any other copy, and opens it. A local build is
signed differently from a release, so macOS asks for its permissions again.

<details>
<summary><b>For developers</b></summary>

### Test mode

```sh
ELEVENLABS_API_KEY=… .build/release/Terjemah --transcribe voice.wav   # speech to text with Scribe v3
.build/release/Terjemah --ocr screenshot.png
.build/release/Terjemah --translate "Selamat pagi"
dist/Lingo.app/Contents/MacOS/Lingo --stream voice.wav [speakers]       # live pipeline from a file
open /Applications/Lingo.app --args --demo                              # cycles through every notch state
open -n /Applications/Lingo.app --args --snapshots /some/folder         # a picture of each notch state
open -n /Applications/Lingo.app --args --settings-snapshots /folder     # a picture of each Settings pane
open -n /Applications/Lingo.app --args --hover-test report.txt          # pretend pointer over the notch
open -n /Applications/Lingo.app --args --screen-test report.txt         # ⌃⌥A on a fixed area
open -n /Applications/Lingo.app --args --language-test report.txt       # switching a result's language
open -n /Applications/Lingo.app --args --conversation-language-test report.txt  # switching a conversation's language
open -n -g /Applications/Lingo.app --args --update-test report.txt         # check, download and verify the newest release
open -n -g --env LINGO_UPDATE_FEED=file:///path/latest.json Lingo.app --args --update-now   # install from a local release description
open -n -g /Applications/Lingo.app --args --selection-test report.txt   # each way of reading the selection
open -n /Applications/Lingo.app --args --rewrite-test report.txt         # proofread, rewrite and revert in TextEdit, Safari and Chrome (hands off the keyboard)
```

### Releases

Push a tag like `v0.3.0`. GitHub Actions builds Lingo and publishes a release with two files
([workflow](.github/workflows/release.yml)): the installer people download (a dmg, made by
`scripts/make-dmg.sh`) and the zip Lingo itself downloads to update. Every push and pull request
is built too.

The app updates itself only to a release signed exactly like the running copy (same app ID and
certificate). Local builds are signed differently, so they don't update themselves.

The workflow signs the app with a self-signed certificate from the repository secrets
`SIGNING_CERTIFICATE_P12` (base64) and `SIGNING_CERTIFICATE_PASSWORD`. The signature stays the
same from one release to the next, so macOS keeps Lingo's permissions. Without the secrets,
the app is signed ad hoc.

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

[Claude](https://www.anthropic.com/claude) · [ElevenLabs Scribe](https://elevenlabs.io/speech-to-text) ·
SwiftUI · ScreenCaptureKit · Vision
