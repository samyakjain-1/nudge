# Nudge

An AI helper that lives at your Mac's notch. Hold **Control + Option**, ask a question out loud, and let go. Nudge looks at your screen, answers by voice, and points at what it's talking about.

## What it does

- **Points and draws:** the arrow flies to buttons and links on any monitor, and can circle, underline and write on your screen.
- **Chalkboards:** sketches flowcharts, charts and function graphs in their own windows.
- **3D models:** builds a model you can turn and click, part by part, or the surface of a math function.
- **Shows what it means:** while it explains, the arrow circles, underlines or highlights the part of the chalkboard, model or picture it is talking about.
- **Pictures:** puts a photo from Wikipedia on a small card for quick reference.
- **Sticky notes:** leaves shortcuts, steps and values on screen for later.
- **Walkthroughs:** guides you through a task one step at a time, and moves on when you click the right spot.
- **Chat:** type instead of talking. Past chats are saved on your Mac.
- **Subtitles:** shows spoken replies as text, in six styles.
- **Dock previews:** rest the pointer on a running app's Dock icon to see its windows.

## Setup

You need an Apple silicon Mac on macOS 14.2 or later, Xcode 16 or later, and API keys for [Anthropic](https://console.anthropic.com) and [ElevenLabs](https://elevenlabs.io).

1. Open the project:

   ```bash
   open Nudge.xcodeproj
   ```

2. Choose the `Nudge` scheme, set your signing team, and press **Cmd + R**.
3. Hover over the notch to open the panel. Grant the permissions it asks for and add your API keys.
4. Wait for the speech model to download (about 600 MB, first launch only).

## Privacy

- Your speech is turned into text on your Mac, so the audio is never uploaded.
- When you ask something, your question, recent messages, screenshots of your displays, and the names and positions of the front app's controls go to Anthropic. The text of spoken replies goes to ElevenLabs. When a picture is put up, the name being looked up goes to Wikipedia.
- API keys are stored in your Mac's Keychain. Nudge has no server of its own.

## More

[AGENTS.md](AGENTS.md) explains how the app is built. Nudge is available under the [MIT license](LICENSE).

Nudge started from Clicky by Farza (MIT) and has been heavily extended since.
