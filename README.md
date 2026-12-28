# Nudge


https://github.com/user-attachments/assets/f0c05701-64c0-416b-88a4-47472c053b2a


An AI helper that lives at your Mac's notch. Hold **Control + Option**, ask a question out loud, and let go. Nudge looks at your screen, answers by voice, and points at what it's talking about.

## What it does

- **Points and draws:** the arrow flies to buttons and links on any monitor, and can circle, underline and write on your screen. While you wait, bubbles beside it show what it heard and what it is busy with.
- **Chalkboards:** sketches flowcharts, tables, charts, function graphs and freehand drawings in their own windows. Click a flowchart box to hear more about it.
- **3D models:** builds a model you can turn and click, part by part, or the surface of a math function.
- **Shows what it means:** while it explains, the arrow circles, underlines or highlights the part of the chalkboard, model or picture it is talking about, and a thin line on the window shows how far the explanation has got. Ask about a page or an email in front of you and it highlights the words as it goes.
- **Pictures:** puts a photo from Wikipedia on a small card for quick reference.
- **Sticky notes:** leaves shortcuts, steps and values on screen for later.
- **Writes and pastes:** ask for a reply, a prompt, a command or some code and it comes on a card that pastes it with one tap. Walkthroughs use it for anything you would have to type.
- **Walkthroughs:** guides you through a task one step at a time, and moves on when you click the right spot.
- **Chat:** type instead of talking. Past chats are saved on your Mac.
- **Subtitles:** shows spoken replies as text, in six styles.
- **Spending:** Settings shows roughly what your API key has spent this month through Nudge, against a budget you pick.
- **Dock previews:** rest the pointer on a running app's Dock icon to see its windows.

## Setup

You need an Apple silicon Mac on macOS 14.2 or later, Xcode 16 or later, and an API key for [Anthropic](https://console.anthropic.com). Nudge's spoken voice needs macOS 15 or later.

1. Open the project:

   ```bash
   open Nudge.xcodeproj
   ```

2. Choose the `Nudge` scheme, set your signing team, and press **Cmd + R**.
3. Hover over the notch to open the panel. Grant the permissions it asks for and add your API key.
4. Wait for the speech model and the voice to download (about 750 MB together, first launch only).

## Privacy

- Your speech is turned into text on your Mac, so the audio is never uploaded.
- When you ask something, your question, recent messages, screenshots of your displays, and the names and positions of the front app's controls go to Anthropic. Replies are spoken on your Mac. When a picture is put up, the name being looked up goes to Wikipedia.
- While you type a password, no screenshot is taken and only your words are sent. Password managers are left out of every screenshot.
- Your API key is stored in your Mac's Keychain. Nudge has no server of its own.

## More

[AGENTS.md](AGENTS.md) explains how the app is built. Nudge is available under the [MIT license](LICENSE).

Nudge started from Clicky by Farza (MIT) and has been heavily extended since.
