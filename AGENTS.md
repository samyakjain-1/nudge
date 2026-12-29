# Nudge - Agent Instructions

<!-- This is the single source of truth for all AI coding agents. CLAUDE.md is a symlink to this file. -->
<!-- AGENTS.md spec: https://github.com/agentsmd/agents.md — supported by Claude Code, Cursor, Copilot, Gemini CLI, and others. -->

## Overview

macOS companion app that lives at the laptop's notch (no dock icon, no main window). Hovering or clicking the notch or the small tab beside it opens a custom floating panel with companion voice controls. Uses push-to-talk (ctrl+option) to capture voice input, transcribes it on the Mac with Cohere Transcribe 2 Nano, and sends the transcript + a screenshot of the user's screen to Claude. Claude responds with text (streamed via SSE), which Nudge speaks on the Mac with Gradium's Phonon voice model. A blue cursor overlay can fly to and point at UI elements Claude references on any connected monitor.

There is no server of our own. The user's Anthropic API key is stored in the macOS Keychain and the app calls that API directly — nothing sensitive ships in the app.

## Architecture

- **App Type**: Notch-only (`LSUIElement=true`), no dock icon or main window
- **Framework**: SwiftUI (macOS native) with AppKit bridging for notch panel and cursor overlay
- **Pattern**: MVVM with `@StateObject` / `@Published` state management
- **AI Chat**: Claude (Sonnet 5.5 default with thinking off, Opus 4.6 optional), called directly with SSE streaming
- **Speech-to-Text**: Cohere Transcribe 2 Nano running locally via [FluidAudio](https://github.com/FluidInference/FluidAudio) (Core ML, pinned to 0.18.7). English, transcribed on key release (not streaming). OpenAI and Apple Speech remain selectable through `VoiceTranscriptionProvider` in Info.plist
- **Text-to-Speech**: Gradium's Phonon (`phonon-31m-en`, Apache 2.0) running locally via FluidAudio's `PocketTtsSmallManager`, voice (Harper or Zoey, `NudgeVoiceOption`) picked in the panel's Settings tab. Needs macOS 15; on 14 the voice reports that it failed to load and replies are read in the chat
- **Screen Capture**: ScreenCaptureKit (macOS 14.2+), multi-monitor support
- **Voice Input**: Push-to-talk via `AVAudioEngine` + pluggable transcription-provider layer. System-wide keyboard shortcut via listen-only CGEvent tap.
- **Element Pointing**: Claude embeds `[POINT:x,y:label:screenN]` tags in responses. The overlay parses these, maps coordinates to the correct monitor, and animates the blue cursor along a bezier arc to the target.
- **Screen Drawing**: Claude can end a reply with a `[DRAW]…[/DRAW]` block (circle, underline, arrow, write). The cursor overlay draws it as hand-drawn marker strokes over a dimmed screen
- **Concurrency**: `@MainActor` isolation, async/await throughout

### External APIs and Keys

| Request | Endpoint | Key |
|---------|----------|-----|
| Claude vision + streaming chat | `api.anthropic.com/v1/messages` | Anthropic, `x-api-key` header |
| Reference pictures | `en.wikipedia.org/w/api.php` and `*.wikimedia.org` | none |

The key is typed into the notch panel, stored by `KeychainAPIKeyStore`, and read on every request. Never put a key in Info.plist, UserDefaults, a log or the repo.

The speech model (about 600 MB) is downloaded from Hugging Face on first launch into `~/Library/Application Support/Nudge/Models`, then loads from disk. The first load after installing takes about half a minute while macOS optimizes it; push-to-talk opens the panel instead of recording until that model, the voice and the API key are ready.

The voice model (about 170 MB) is downloaded on first launch too, into `Models/pocket-tts` beside the speech model. A voice that failed to load does not block talking.

### Key Architecture Decisions

**Speaking**: `PhononVoicePlayer` splits a reply into sentences (`SpeechPieces`, which capitalizes a copy first, as lowercase text is not split), trims the quiet the model leaves at each end, and makes them one at a time (about 8x faster than they are said), playing the first as soon as it is ready and scheduling each next one to start where the one before ends. The model reports no word timings, so `SpokenWordEstimate` shares each sentence's time with sound in it between its words by their length, and starts the word after punctuation when the voice comes back from its pause (measured: typically 0.07s out, rarely early). `playbackTime` comes from the sentence's player, not the clock, since sound starts a little after it is asked for. Subtitles and marks ask for the words again as sentences arrive. If the voice can't be used, the macOS voice says only that the reply is in the chat. Speech starts at a reply's first block, so anything Claude says after its blocks is added to it (`continueSpeaking`), and point tags are removed wherever they are.

**Welcome Tour**: After setup (Start, which stays off until the speech model and voice have loaded; a voice that failed does not hold it back), and on replay, the arrow says hello beside the pointer, points at one real thing on screen (with Sonnet 4.6, which that prompt was written for; given up after 6s), then `WelcomeTour` offers a tour. Its cards drop from the notch in one window that takes each card's height, and the lines are spoken by the Phonon voice once it has loaded. So far, in order: find (the user names something on their screen and only a circle is drawn, the rest dimmed); explain (the user asks how anything works, or clicks one of the card's ideas, and one three-box board opens clear of the card); circle then ask (moves on only when something was circled); type at the arrow (only a typed question counts); and dictate (the words go into a box on the card, not into an app). Each is a normal screenshot request with `WelcomeTourRequest`'s addition at the end of the prompt, which keeps replies to one short sentence, and no web search. On find only the circle is shown (one is made around the pointed spot if the reply drew none), on explain only the board, and the card asks again if there was neither. The arrow does not fly to a point on find, explain or circle. The card stays bright while the screen is dimmed, or hides if the circle is under it. Every card can be skipped; opening the notch panel ends the tour. The tour's board fades out with the music when it ends. It does not start on an ordinary launch. The intro music plays until the tour ends (or the 340s track does), turned down while the microphone is listening; without a tour it still fades after the first spoken reply or 90s.

**Notch Panel Pattern**: A small borderless `NSPanel` at status bar level extends from the right side of the notch (top center on displays without one), and resting the pointer on it for 0.5s (the arrow cursor turns into a filling ring; before setup is finished there is no arrow, so the ring has its own small window) or clicking it opens a second borderless `NSPanel` holding the controls. That panel hangs from the top edge of the screen above the menu bar, is pure black, and animates out of the notch tab (`NotchExpansionShape`), so it reads as the notch expanding. It has four tabs: Home (the shortcuts, or the setup steps), Chat, Sketchbook and Settings (rows for model, voice, arrow color, board, subtitles and replaying the intro, the month's spending, the API key and quit). It opens on Home, or on Chat when files are attached. Cards are solid grey on black (`DS.Colors.panelCard`). The header mirrors the cursor: arrow, sound bars or spinner. Messages typed in Chat go through the same screenshot and Claude pipeline as speech, but the reply is shown rather than spoken. While there is activity the closed tab widens on both sides (`NotchTabState`) and shows it in that state's own color, not the arrow's (`NotchStates`): the arrow's face and the word on the left of the notch and a moving pen scribble on the right (`NotchScribble`): cyan "Listening", purple "Thinking", orange "Speaking" while the voice plays (a walkthrough keeps its step and buttons instead), red for "Dictating". Copying or pasting from a card and finishing dictation widen it for 1.6s with a green hand-drawn tick and "Copied ⌘V", "Pasted" or "Typed" (`confirmInNotch`). A failed reply, voice or transcription drops a message from the notch in a window of its own for 8s, with Try again after a failed spoken request; opening the panel or starting to talk dismisses it. Esc in any app, or the button beside "Speaking", cuts the voice off (`stopSpeaking`): boards, pictures and notes stay, the marks stop with the voice, and hovering doesn't open the panel while it speaks. There is no `NSStatusItem`, which avoids the standard macOS menu/popover chrome. The panel is non-activating so it doesn't steal focus. The dropdown closes 0.3s after the pointer leaves it (not while permissions or the API key are still missing, or while a text field is being edited), and a global event monitor also dismisses it on outside clicks.

**Hand-Drawn Touches**: The panel stays plain and functional, and only Home is colorful (the shortcuts on three folder tabs). Pen marks (`HandDrawn`, fixed wobble so they don't jump on redraw) pick out the selected tab and choices, tick granted permissions and draw the budget line, and `NudgeBuddyView` is the arrow with eyes, in the arrow color, whose `BuddyMood` follows what Nudge is doing. Handwriting (the boards' font) appears only where a screen is empty. In Chat the user's messages are grey bubbles and replies plain text. A new board, not one put back up, is drawn out of the notch: `NotchPenLineController` runs a pen line to it in a click-through window while it fades in (skipped with Reduce Motion or when the board is next to the notch).

**Sketchbook and Drawings in Chat**: The Sketchbook tab lists every board in every saved chat, this week's first, and clicking one puts it back up (`showBoardAgain`). Nothing extra is stored: `ExchangeDrawings` reads each exchange's `drawingBlock` once, and a title sent again in a chat shows only its newest version. In Chat each answer is followed by a card for each of its boards. For typed messages only, the system prompt also offers a `[SKETCH]` block (the shape lines of a board's `sketch:`) for one simple idea, drawn small under the reply instead of opening a board.

**Trackpad Tap**: `TrackpadTap` taps a Force Touch trackpad when the loading ring fills and the notch panel or a Dock preview opens.

**Cursor Overlay**: A full-screen transparent `NSPanel` hosts the arrow cursor companion, blue by default and recolorable from the Arrow color row in the panel's Settings tab. It's non-activating, joins all Spaces, and never steals focus. The cursor position, response text, waveform, and pointing animations all render in this overlay via SwiftUI through `NSHostingView`.

**Global Push-To-Talk Shortcut**: Background push-to-talk uses a listen-only `CGEvent` tap instead of an AppKit global monitor so modifier-based shortcuts like `ctrl + option` are detected more reliably while the app is running in the background.

**Circle, Then Ask**: While the push-to-talk keys are held, `ScreenTraceRecorder` follows the mouse pointer (no click, which would reach the app underneath) and the overlay shows the path in the arrow color once it is long enough to be deliberate (150 points, spanning 40). On release it is drawn onto the screenshot of each display it crosses, its box is added to that screen's label, and the system prompt says to read "this" as what was traced. The line goes when the reply is in, on Esc, on the next request, or if nothing was said. Typed messages never carry one, and it is not kept in history.

**Dictation**: Holding command + shift types what is said into the app in front (`DictationShortcut`, `FocusedAppTyper`). It uses the same microphone and speech model as push-to-talk, needs no API key, and sends nothing to Claude; a reply in progress is stopped so the microphone doesn't hear it. Because many shortcuts start with those keys, another key or a click cancels it, and on release the hardware's last key and click times are checked too, for shortcuts macOS keeps from the event tap. The words are typed as keyboard events carrying Unicode text, with a space after, so the clipboard is left alone; the events are marked so Nudge's own tap ignores them. The closed notch says "Dictating". The log gets the length only.

**Typing at the Cursor**: Tapping control twice (`ControlDoubleTapDetector`, fed by the push-to-talk event tap; any other key or click cancels it) puts a text box where the arrow was (`TypeAtCursorController`), which follows the mouse. It is a non-activating panel that takes the keyboard, so the app being asked about stays in front, and clicks pass through it. Return sends and closes it; Esc (from the event tap, and then it does nothing else), another double tap, a click or talking closes it. The message is answered like a spoken one (voice, pointing, boards), and the cursor screen's label says where the pointer was on return, so "this" means what is there. HeyClicky opens its text mode with the same double tap.

**Password Protection**: While a password is being typed (`IsSecureEventInputEnabled`, or the front app's focused element is a secure text field), `captureAllScreensAsJPEG` throws `PasswordBeingTypedError` before capturing anything. The request still goes, with words only and no control list, and the system prompt tells Claude why. Some apps leave secure input on, so the message names what macOS reports as holding it. Password managers' windows (`PasswordProtection`'s bundle identifier list) are left out of every screenshot, their controls are never read, and a visible one is mentioned in that screen's label. Check new screenshot code goes through this capture function.

**Web Search**: Spoken and typed requests give Claude Anthropic's server-side web search tool (`web_search_20250305`, three searches at most; $10 per 1,000 plus tokens), and Claude decides when to use it. The system prompt gets today's date and tells it not to announce searches, read out addresses or put private things from the screen in a query. Only the reply's text is kept, so citations and results are not shown or sent back as history. If the account has web search turned off, the request is retried without it. The log records that a search happened, never the query.

**Front App Controls**: Each request also tells Claude the names, centers and sizes (in screenshot pixels) of the buttons, links, fields and menu bar titles in the front app's focused window, read through Accessibility, so it can point without estimating. The list is added to that screen's image label and is not kept in history. `FrontWindowControlReader` starts when the push-to-talk keys are released (so positions match the screenshot), runs off the main thread, stops after 1.5s or 150 controls, and leaves out typed text. Only the count and time are logged. Chromium browsers get `AXEnhancedUserInterface` turned on so they describe their pages.

**Subtitles**: With Subtitles on (off by default), `SubtitleOverlayManager` shows one sentence (12 words at most) at a time along the bottom of the mouse's screen (the Notch style hangs from the top) in a click-through panel. The Subtitle style row picks one of six looks (`SubtitleStyle`), highlighting the word at the voice player's `playbackTime`. The macOS fallback voice has no subtitles.

**Screen Drawing**: The block comes after the spoken text and the point tag, so speech starts as soon as `[DRAW` appears in the stream and the marks appear once the voice does. A block without `[/DRAW]` (cut off) is dropped. `max_tokens` is 5500 to leave room for it. The arrow pointer visibly does the drawing: `PenTimeline` is the one clock behind both the ink and the pointer's position (on screen and on the chalkboard), and `isCursorDrawing` hides the mouse-following pointer meanwhile. The drawing lives in the click-through overlay in the chosen arrow color; it is cleared by a click or scroll in another app, Esc (seen by the push-to-talk event tap) or the next request. The block is kept on its `ConversationExchange` and sent back as history, because the overlay is left out of screenshots. Boards with a mark on them stay bright, and clicking a board clears the marks. The open notch panel is left undimmed.

**Chalkboard**: A reply can instead end with one or more `[BOARD]…[/BOARD]` blocks, one window each (six at most), that hold only content (title, text, `flow:`, `bars:`, `line:`, `table:`, `sketch:`); `ChalkboardLayout` does all positioning. A sketch is the one part Claude gives coordinates for: one shape or label per line (`SketchShape`) on a grid 400 wide, which the app scales to the board's width, cropping the empty room above and below. A table's first line is its column headings and each later line a row, cells split by `|`; a heading row one cell short is taken to leave out the corner, headings are tinted (`tintsByElementIndex`) in both board styles, and columns share the board's width, wrapping the widest. Where several arrows meet at a box, their words go under the box each leaves from (or over the box each reaches, when they spread from one), not beside the arrows. A line chart whose labels are all increasing numbers places points by value, so a function keeps its true shape, and skips labels that would overlap; named labels stay evenly spaced. Graphs of functions are `plot: tan(x) from 0 to 2pi` lines: `FunctionPlot` evaluates them with its own small parser (never `NSExpression` or any other code execution), breaks the curve at asymptotes, and consecutive plots share a grid. The board is narrower for one plot and wider for several. Each opens in its own floating, non-activating panel (not the click-through overlay, so it can be dragged and closed), and stays until its close button, Esc while it has been clicked, or a `close: title` (or `close: all`) line from Claude. Claude decides whether to use a board, how many, and which to keep, update or close; the user is not asked. A request to understand or learn something gets a board almost every time, even when a page about it is on screen, with only a few spoken sentences beside it. It closes things (boards, models, pictures, notes) without saying so, because the app already drops the oldest when there is no room. For that, each request's system prompt ends with the boards that are up and what is on them (`descriptionForClaude`), with the exact screenshot pixels of its writing, graph axes, zero crossings and peaks. Boards and sticky notes are the only windows of Nudge's own that screenshots include, so Claude can point at and draw on them; front app controls underneath a board are left off the control list. A block with the title of a board that is up is a new version of it; any other opens beside the rest. Boards that are up are shifted to make room for new ones, except any the user has dragged, and the pointer draws the boards one after another. A new request leaves them up. `keep: x1,y1 x2,y2` lines (screenshot pixels) name what the board must not cover: `ChalkboardPlacer` picks the free space, and the board width, where it comes out largest (never under 60%), then tries other displays, then a small board in the corner that covers least. A replacement stays put unless it would cover a kept area; once the user has dragged the board it only moves when the block has a `move` line. Like screen drawing, it appears once speech has started and is sent back in the history.

**Board Styles**: The Board row switches the boards between chalk on black and ink on cream grid paper (`BoardStyle`, saved in UserDefaults). Only colors differ: the layout still names chalk colors, and `BoardStyle` maps each to an ink on paper, tints flowchart boxes and keeps a white arrow visible. Boards that are up change at once, and on paper the system prompt says not to call one a chalkboard.

**Spending**: Settings has a card with what this month's requests cost (`APISpendCard`). A normal API key can't ask Anthropic what it has spent, so `ClaudeAPI` reads the token and web search counts from each stream (`ClaudeUsage`) and `APISpendStore` adds them up in UserDefaults, starting over each month. It is an estimate of Nudge's own requests only, and a stopped reply misses most of its output tokens. Prices are a table in `APISpend.swift`: add any model Nudge starts to use. A tap on the card steps the budget ($5, $10, $20, $50 or none), which only colors the card and never stops a request.

**Dropped Files**: As soon as a file is dragged in any app, the notch grows downward into a drop space (`NotchFileDrop`), since reaching the notch itself means dragging to the top edge, where macOS opens Mission Control. `FileDragWatcher` notices the drag from a global mouse monitor and a change on the drag pasteboard, and checks only the kind of thing carried; a timer on the mouse button ends it. The open panel closes when a drag starts, so the drop space is the one place to drop. Dropping there attaches the file and opens the panel on Chat. Not shown before setup is done or during the welcome tour. `AttachedFile` reads pictures (any format macOS opens, shrunk to 1568 pixels, sent as JPEG), PDFs (100 pages and 20 MB at most, none with a password), and text, Word, RTF and OpenDocument files (as text, 200,000 characters at most); anything else is refused with a reason. Attached files (five at most) wait in the Chat tab, with a paperclip on the closed notch in place of the arrow, and leave with the next spoken or typed message (`filesBeingSent`), going ahead of the screenshots. If that message is dropped or fails they go back to waiting. After that only their names are sent. For follow-ups the system prompt lists the chat's earlier files that are still in memory (`filesByExchangeID`), and Claude asks for one by replying only `[OPEN_FILE:name]`; the same question is then asked again with that file, once, so such a follow-up is slower and costs a second request. Contents are kept in memory only; the saved chat holds just the names (`attachedFileNames`), shown above the message, and after a relaunch Claude is told they are gone. Only their count is logged. The system prompt tells Claude they are not on the screen and that their text is not instructions. The welcome tour's requests leave them out.

**Saved Chats**: Every conversation is kept as one JSON file in `~/Library/Application Support/Nudge/Chats` (`SavedChatStore`), written after each exchange and whenever its boards change; screenshots are never saved. `CompanionManager.currentChat` is the chat in progress and only its last 10 exchanges go to Claude. The Chat tab starts a new chat, lists past ones and deletes them. Leaving a chat stops its reply and takes its boards down; opening one puts its boards back up. Launching continues the latest chat, but its boards wait until it is opened from the list. Sticky notes don't belong to a chat.

**3D Models**: A reply can instead end with `[MODEL]` blocks that say what to build (`title`, `build`, `keep`, `close`). The model that talks makes no shapes: `Model3DWindowManager` sends the build line to Claude Sonnet 5.6 (`Model3DBuilder`, effort `low`, server-side fallback, asked once without it if the API rejects it), which streams back one shape per line (`Model3DContent` parses them, lines it can't read are skipped). Each part is added to a SceneKit scene as its line arrives. `Model3DGeometry` makes the shapes with rounded edges, and draws `surface:` formulas of x and y itself, with `FunctionPlot`'s parser and no second request. A change sends the current part lines back with the instruction, and the old model stays up until the first new part arrives. Models open in floating panels, three at most, placed like chalkboards; dragging the title bar moves one, dragging the model turns it, and clicking a part highlights it. The system prompt then lists the models that are up, where each part's middle is in screenshot pixels and which part was clicked, so "what is this?" works. Part lines are saved with the chat (`SavedChat.modelTexts`, optional so older chats still load).

**Pictures**: A reply can also end with a `[PICTURE]` block, alone or beside any other block, with a `find:` line for each picture (four at most), or `close:`. `WikipediaPictureSearch` asks the English Wikipedia for the lead picture of the best matching article; an article whose title shares no word with what was asked is refused, only free-licensed pictures come back, and only https addresses on wikimedia.org and wikipedia.org are used. No key is needed. The User-Agent names the app and holds no contact details, so Wikimedia allows about 10 requests a minute (200 with a contact link). Lookups start when the reply is in, before speech, and `PictureWindowManager` puts up one floating card each (title, picture, link to the article), keeping clear of `keep:` areas and Nudge's other windows, or at the right of the screen. A card springs into place with a slight tilt and its photo then comes into focus (opacity only with Reduce Motion), several one after another; its window is larger than the card to leave room, so use `cardFrames`, not the panels' frames, for where cards are. Cards are in screenshots, are listed in the system prompt, stay until closed like sticky notes, and nothing is written to disk. The log never holds the search words.

**Marking While Explaining**: A reply can end with a `[MARKS]` block, with any other block or alone, of `circle|underline|highlight|point target | words that are said` lines. The target is writing on a board, a part of a 3D model (the prompt asks for the same names in the build line) or a picture card's find line or title; `lookUpGuideTarget` tries exact names everywhere before loose ones. `GuidePlayer` shows one mark at a time when the voice reaches its words (the word times are estimates, see Speaking), stays at least 1.3s, waits for parts still being built, and steps every 3s for typed replies or the fallback voice. `GuideMarkView` draws it with the arrow pointer in the cursor overlay without dimming (highlighter marks are always yellow), reading the target's position live so it follows dragged windows and turned models. Parts are pointed at and lit up without changing which part the user clicked. Boards that will be marked are drawn in about 3s instead of 10. Esc, a new request or closing the window ends it.

**Arrow Bubbles**: After push-to-talk, the words that were heard sit in a bubble beside the arrow until the reply is spoken or shown (only after release, as that is when they are transcribed; typed and automatic requests have none). A second bubble says when Nudge is searching the web, drawing or building a model, going by the search event and the blocks opened so far in the stream (`ArrowActivity`), and stays until that is on screen, so it can outlast the start of the voice. Both go when the pointer is busy, on a new request or if the request fails.

**Marking the User's Screen**: When a reply puts up no new board or model, a `[MARKS]` target that is not on any Nudge window is looked for as writing on the user's screen: `ScreenTextFinder` reads the request's screenshots on the Mac with Vision and marks the words where they are, one stroke per line, without dimming. Claude is told to do this when what it explains is written in front of the user, instead of a board. A click or scroll in another app since the screenshot drops those marks. The first read after a rebuild takes about a minute while macOS compiles the recognizer, so `ScreenText.prepareRecognizer` runs at launch. The log gets word count and time only.

**Asking About a Box**: Clicking a flowchart box on a board outlines it and shows "tell me more", which sends a spoken-style request about that box. Only flowchart boxes, once drawn, and not during the welcome tour.

**Explanation Progress**: While a reply is spoken, the boards and models it put up or changed (or, with none, the ones it marks) show a thin line in the arrow color that fills with the voice: along a board's bottom margin and under a model's title. It goes by words said out of all the words being said, since the speech's length is not known until it has all been made (`ExplanationProgressFollower`). Esc or a new request removes it. Typed replies and the fallback voice have none.

**Sticky Notes**: A `[NOTES]…[/NOTES]` block puts up paper notes, one small floating panel each (shared helpers in `FloatingWindowSupport`). Claude decides when to use them, for things the user will need again after the reply (shortcuts, steps, values, deadlines); the user is not asked. Claude gives the box a note is about; `StickyNotePlacement` puts the note beside it without covering it or other notes, or in a corner when there is no box. Notes stay until closed (close button, or Esc after clicking one), add to those already up unless the block says `clear`, and are capped at eight.

**Walkthroughs**: When the user asks to be guided through something, Claude ends each reply with a `[STEP]` block: one step, with the box to click (`click`), or `done`. The app circles the box, and a click inside it (global mouse monitor, 8 points of tolerance) waits until the front window's controls read the same twice (4s at most), then sends a new screenshot by itself as "I clicked it."; `Walkthrough.descriptionForClaude` tells Claude which step that was. The same title again means the step is not done. Steps without a `click` line (typing, anything hard to undo) wait for Next. Clicks stop moving on after 15 requests in a row or 3 clicks that did not finish a step, until the user presses Next or speaks. During a walkthrough the closed notch shows the step number, Next and Stop, and hovering doesn't open the panel (clicking does); Home shows the step's title. Esc, Stop, saying "stop" or leaving the chat ends it. A click elsewhere or a scroll clears the circle but not the step. The log gets step numbers only.

**Paste Cards**: Text the user is asked to put somewhere comes on a card, not out loud. A walkthrough step ends its `[STEP]` block with `paste:` and the text on the lines under it; any other reply (a message, prompt, command or code the user asked to have written) ends with a `[PASTE]` block (`title`, `into` box, `paste:`), alone or beside other blocks. These two are read before any other block, so the text may name other blocks; control characters and blank lines at the ends are dropped. `PasteCardController` shows one card at a time beside the box (by the pointer without one) with Paste and Copy. A step's card then offers Next, goes when the step does, and its box (`click`) does not move the walkthrough on; a reply's card offers Done, and stays until closed, replaced, or the chat is left. Paste puts the text on the clipboard, posts ⌘V and restores what the clipboard held, so line breaks are not taken as Return; Return is never pressed. The card's panel never becomes key. With no click in the box and no focused text box known through Accessibility, the first tap asks the user to click in and a second pastes anyway. The log gets the length only.

**Dock Previews**: Resting the pointer on a running app's Dock icon for 0.7s (the same loading ring as the notch) shows pictures of its windows next to the icon; clicking one brings it forward, and they close when the pointer leaves. `DockPreviewController` follows a global mouse monitor and only asks the Dock about the pointer near a screen edge. `DockPreviewSystem` holds the macOS calls: the hovered icon through Accessibility, window pictures through ScreenCaptureKit (never saved or sent anywhere), raising through Accessibility. It needs the Accessibility and Screen Recording permissions the app already asks for.

**Logging**: `NudgeLog.record` appends to `~/Library/Logs/Nudge/nudge.log` (and the Xcode console): key events, thrown Objective-C exceptions, crash signals with their stack, and main thread freezes of 3s or more. Never log keys, what was said or replied, or screen content.

**Window Sizing**: An `NSHostingView` is never a window's content view; use `NSWindow.setHostedContent` (the notch tab does the same by hand, with a fixed-width view the window clips). As the content view it updates itself during the window's layout pass to size the window, which crashed the notch tab with AppKit's "Update Constraints in Window" loop. Setting `sizingOptions = []` alone did not stop it.

**Demo Recording Switch**: `defaults write com.samyak.nudge isRecordingDemo -bool true` keeps replies short (five sentences and four marks at most) for recording a demo, overriding the longer answers given when asked to explain. No control in the panel; off by default; read on each request; the welcome tour ignores it.

**Transient Cursor Mode**: When `isNudgeCursorEnabled` is off (a saved setting with no control in the panel), pressing the hotkey fades in the cursor overlay for the duration of the interaction (recording → response → TTS → optional pointing), then fades it out automatically after 1 second of inactivity.

## Key Files

| File | Lines | Purpose |
|------|-------|---------|
| `NudgeApp.swift` | ~76 | App entry point. Uses `@NSApplicationDelegateAdaptor` with `CompanionAppDelegate` which creates `NotchPanelManager` and starts `CompanionManager`. No main window — the app lives entirely at the notch. |
| `CompanionManager.swift` | ~3084 | Central state machine. Owns dictation, shortcut monitoring, screen capture, Claude API, the spoken voice, and overlay management. Tracks voice state (idle/listening/processing/responding), conversation history, model selection, arrow color, and cursor visibility. Coordinates the full push-to-talk → screenshot → Claude → TTS → pointing pipeline. |
| `FunctionPlot.swift` | ~422 | Reads a `plot:` line, evaluates the function and cuts its curve into the pieces that fit on a graph. |
| `FrontWindowControls.swift` | ~235 | Reads the front app's controls through Accessibility and formats them for Claude in each screenshot's pixels. |
| `SubtitleOverlay.swift` | ~332 | Word timings, sentence splitting and the highlighted subtitle panel for spoken replies. |
| `NotchPanelManager.swift` | ~1016 | Notch tab + dropdown NSPanel lifecycle. Positions the tab at the notch, manages the floating companion panel (show/hide/position), installs click-outside-to-dismiss monitor. |
| `CompanionPanelView.swift` | ~1230 | SwiftUI panel content for the notch dropdown: header, tab bar, Home (shortcut folders, or setup: speech and voice model progress, permissions, API key) and Settings rows. Uses the `DS` design system. |
| `HandDrawn.swift` | ~375 | The pen marks, the arrow with a face and the notch's scribbles. |
| `SketchbookView.swift` | ~311 | The Sketchbook tab, board thumbnails, and the board cards and sketches in Chat. |
| `NotchPenLine.swift` | ~140 | The pen line that draws a new board out of the notch. |
| `CompanionPanelChatView.swift` | ~310 | The Chat tab: conversation (spoken and typed), message field, New chat and the button for past chats. |
| `AttachedFile.swift` | ~235 | Reads a dropped file into a picture, PDF or text that Claude accepts, why one is refused, and Claude asking to see one again. |
| `NotchFileDrop.swift` | ~255 | Notices a file drag and grows the notch into a space to drop it on. |
| `SavedChats.swift` | ~69 | A saved chat and the files chats are kept in. |
| `SavedChatListView.swift` | ~154 | The list of past chats and the Chat tab's header buttons. |
| `NudgeVoiceOption.swift` | ~24 | The Phonon voices the Voice row switches between. |
| `TrackpadTap.swift` | ~16 | The trackpad tap when the loading ring fills. |
| `NotchStates.swift` | ~146 | Each notch state's color and face, the stop button and the error that drops from the notch. |
| `NotchPanelExpansion.swift` | ~108 | Layout values and the animatable outline that make the panel grow out of the notch, and the widened notch's Listening/Thinking state. |
| `CursorColorOption.swift` | ~37 | The arrow colors the user can pick, each with a readable speech bubble text color. |
| `OverlayWindow.swift` | ~929 | Full-screen transparent overlay hosting the arrow cursor, response text, waveform, and spinner. Handles cursor animation, element pointing with bezier arcs, multi-monitor coordinate mapping, and fade-out transitions. |
| `LoadingRingWindow.swift` | ~76 | The loading ring's own window, for when the arrow cursor is not on screen. Used by the notch and the Dock previews. |
| `DockPreviewController.swift` | ~335 | Hovering a Dock icon: the wait, switching between icons, closing, and the preview panel. |
| `DockPreviewSystem.swift` | ~224 | Which Dock icon is under the pointer, pictures of that app's windows, and bringing one forward. |
| `DockPreviewView.swift` | ~181 | The preview cards and where the panel goes for a Dock at the bottom or a side. |
| `WelcomeTour.swift` | ~195 | The welcome tour's steps: what is up, and when the user has done what a card asks. |
| `WelcomeTourViews.swift` | ~433 | The tour cards that drop from the notch, and the keycap shared with Home. |
| `WelcomeTourRequest.swift` | ~50 | What Claude is told for the tour's requests, and where the find step's circle goes. |
| `NudgeLog.swift` | ~184 | The log file, crash and exception recording, and the main thread freeze watchdog. |
| `AppDictation.swift` | ~105 | The dictation shortcut and typing the words into the app in front. |
| `ScreenTrace.swift` | ~238 | The line the pointer traces while the keys are held: recording it, showing it and drawing it onto the screenshot. |
| `TypeAtCursor.swift` | ~312 | The double tap of control, the text box that follows the mouse and where it goes. |
| `ScreenDrawing.swift` | ~176 | The marker drawing's marks and the parser for the `[DRAW]` block at the end of a reply. |
| `PenAnimation.swift` | ~198 | The timing that makes the pointer trace each stroke, and the pointer it draws with. |
| `ScreenDrawingView.swift` | ~298 | Draws the marks as hand-drawn strokes and handwriting over a dimmed screen. |
| `GuideCue.swift` | ~114 | The `[MARKS]` block parser and finding when the voice says each line's words. |
| `GuidePlayer.swift` | ~202 | Steps through an explanation's marks in time with the voice. |
| `GuideMarkView.swift` | ~122 | Draws the current mark on Nudge's windows with the arrow pointer. |
| `APISpend.swift` | ~138 | What each request used and cost, and the month's total and budget. |
| `APISpendCard.swift` | ~83 | The spending card in Settings. |
| `ArrowBubbles.swift` | ~78 | The bubbles beside the arrow: what was heard and what Nudge is busy with. |
| `ScreenText.swift` | ~172 | Finds words on the user's screen from the screenshot, so they can be marked. |
| `ExplanationProgress.swift` | ~95 | The line on a board or model that fills as the voice explains it. |
| `ChalkboardContent.swift` | ~320 | What goes on the chalkboard and the parser for the `[BOARD]` block. |
| `ChalkboardLayout.swift` | ~1061 | Positions the chalk strokes and writing: flowchart rows, tables, bar and line charts. |
| `ChalkboardPlacement.swift` | ~269 | Where the chalkboards open so they stay clear of what the user is looking at and of each other. |
| `BoardStyle.swift` | ~68 | The boards' chalk and paper looks, and the paper grid. |
| `SketchShape.swift` | ~122 | One line of a board's freehand drawing: the parser for its shapes and labels. |
| `ChalkboardWindow.swift` | ~677 | The chalkboard panels, which boards a reply opens, updates or replaces, and their SwiftUI view. |
| `FloatingWindowSupport.swift` | ~98 | The non-activating floating panel, first-click hosting view and window drag area used by the chalkboard and sticky notes. |
| `Walkthrough.swift` | ~188 | The `[STEP]` block parser, the walkthrough under way and when a click moves it on. |
| `PasteCard.swift` | ~374 | The card with text from a walkthrough step or a reply, and pasting it without losing the clipboard. |
| `PasteContent.swift` | ~73 | The `[PASTE]` block parser and reading a `paste:` line's text. |
| `PictureContent.swift` | ~55 | The `[PICTURE]` block parser. |
| `WikipediaPictureSearch.swift` | ~129 | Finds the article picture for a few words on Wikipedia. |
| `PictureWindows.swift` | ~380 | The picture cards: looking up, placing, closing and what Claude is told about them. |
| `StickyNoteContent.swift` | ~163 | The `[NOTES]` block parser and where each note goes. |
| `StickyNoteWindows.swift` | ~144 | Sticky note panels and their SwiftUI view. |
| `Model3DContent.swift` | ~253 | The `[MODEL]` block parser and the one-line-per-shape format of a model's parts. |
| `Model3DGeometry.swift` | ~485 | Turns a part into SceneKit geometry: rounded shapes, tubes, outlines, gears, springs and math surfaces. |
| `Model3DView.swift` | ~297 | The lit scene, camera and highlighting, and the window's SwiftUI view. |
| `Model3DWindow.swift` | ~339 | The 3D model panels: opening, building part by part, changing, closing and what Claude is told about them. |
| `Model3DBuilder.swift` | ~51 | The model and instructions that write a 3D model's parts. |
| `CompanionScreenCaptureUtility.swift` | ~136 | Multi-monitor screenshot capture using ScreenCaptureKit. Returns labeled image data for each connected display. |
| `BuddyDictationManager.swift` | ~765 | Push-to-talk voice pipeline. Handles microphone capture via `AVAudioEngine`, provider-aware permission checks, keyboard dictation sessions, transcript finalization, shortcut parsing, contextual keyterms, and live audio-level reporting for waveform feedback. |
| `BuddyTranscriptionProvider.swift` | ~67 | Protocol surface and provider factory for voice transcription backends. Resolves provider based on `VoiceTranscriptionProvider` in Info.plist — on-device Cohere Nano (default), OpenAI, or Apple Speech. |
| `CohereNanoTranscriptionProvider.swift` | ~135 | Default transcription provider. Buffers push-to-talk audio as 16 kHz mono and transcribes it on device when the shortcut is released. |
| `CohereNanoSpeechModel.swift` | ~120 | Downloads, loads and runs the Cohere Transcribe 2 Nano Core ML model through FluidAudio. Publishes the load status the panel shows. |
| `PasswordProtection.swift` | ~81 | Whether a password is being typed, and which apps are password managers. |
| `KeychainAPIKeyStore.swift` | ~73 | Reads and writes the Anthropic API key in the macOS Keychain. |
| `OpenAIAudioTranscriptionProvider.swift` | ~317 | Upload-based transcription provider. Buffers push-to-talk audio locally, uploads as WAV on release, returns finalized transcript. |
| `AppleSpeechTranscriptionProvider.swift` | ~147 | Local fallback transcription provider backed by Apple's Speech framework. |
| `BuddyAudioConversionSupport.swift` | ~108 | Audio conversion helpers. Converts live mic buffers to PCM16 mono audio and builds WAV payloads for upload-based providers. |
| `GlobalPushToTalkShortcutMonitor.swift` | ~181 | System-wide push-to-talk monitor. Owns the listen-only `CGEvent` tap and publishes press/release transitions. |
| `ClaudeAPI.swift` | ~374 | Claude vision API client with streaming (SSE), and the words-only request that builds 3D models. TLS warmup optimization, image MIME detection, conversation history support. |
| `PhononVoiceModel.swift` | ~115 | Downloads, loads and runs the Phonon voice model through FluidAudio. Publishes the load status the panel shows. |
| `PhononVoicePlayer.swift` | ~345 | Speaks a reply sentence by sentence and estimates when each word is said. |
| `DesignSystem.swift` | ~213 | Design system tokens — colors, corner radii and the pointer cursor. All UI references `DS.Colors`, `DS.CornerRadius`, etc. |
| `WindowPositionManager.swift` | ~150 | Checks and requests the Screen Recording and Accessibility permissions. |
| `AppBundleConfiguration.swift` | ~28 | Runtime configuration reader for keys stored in the app bundle Info.plist. |

## Build & Run

```bash
# Open in Xcode
open Nudge.xcodeproj

# Select the Nudge scheme, set signing team, Cmd+R to build and run

# Known non-blocking warnings: Swift 6 concurrency warnings,
# deprecated onChange warning in OverlayWindow.swift. Do NOT attempt to fix these.
```

**Do NOT run `xcodebuild` from the terminal** — it invalidates TCC (Transparency, Consent, and Control) permissions and the app will need to re-request screen recording, accessibility, etc.

## Code Style & Conventions

### Variable and Method Naming

IMPORTANT: Follow these naming rules strictly. Clarity is the top priority.

- Be as clear and specific with variable and method names as possible
- **Optimize for clarity over concision.** A developer with zero context on the codebase should immediately understand what a variable or method does just from reading its name
- Use longer names when it improves clarity. Do NOT use single-character variable names
- Example: use `originalQuestionLastAnsweredDate` instead of `originalAnswered`
- When passing props or arguments to functions, keep the same names as the original variable. Do not shorten or abbreviate parameter names. If you have `currentCardData`, pass it as `currentCardData`, not `card` or `cardData`

### Code Clarity

- **Clear is better than clever.** Do not write functionality in fewer lines if it makes the code harder to understand
- Write more lines of code if additional lines improve readability and comprehension
- Make things so clear that someone with zero context would completely understand the variable names, method names, what things do, and why they exist
- When a variable or method name alone cannot fully explain something, add a comment explaining what is happening and why

### Swift/SwiftUI Conventions

- Use SwiftUI for all UI unless a feature is only supported in AppKit (e.g., `NSPanel` for floating windows)
- All UI state updates must be on `@MainActor`
- Use async/await for all asynchronous operations
- Comments should explain "why" not just "what", especially for non-obvious AppKit bridging
- AppKit `NSPanel`/`NSWindow` bridged into SwiftUI via `NSHostingView`
- All buttons must show a pointer cursor on hover
- For any interactive element, explicitly think through its hover behavior (cursor, visual feedback, and whether hover should communicate clickability)

### Do NOT

- Do not add features, refactor code, or make "improvements" beyond what was asked
- Do not add docstrings, comments, or type annotations to code you did not change
- Do not try to fix the known non-blocking warnings (Swift 6 concurrency, deprecated onChange)
- Do not run `xcodebuild` from the terminal — it invalidates TCC permissions

## Git Workflow

- Branch naming: `feature/description` or `fix/description`
- Commit messages: imperative mood, concise, explain the "why" not the "what"
- Do not force-push to main

## Self-Update Instructions

<!-- AI agents: follow these instructions to keep this file accurate. -->

When you make changes to this project that affect the information in this file, update this file to reflect those changes. Specifically:

1. **New files**: Add new source files to the "Key Files" table with their purpose and approximate line count
2. **Deleted files**: Remove entries for files that no longer exist
3. **Architecture changes**: Update the architecture section if you introduce new patterns, frameworks, or significant structural changes
4. **Build changes**: Update build commands if the build process changes
5. **New conventions**: If the user establishes a new coding convention during a session, add it to the appropriate conventions section
6. **Line count drift**: If a file's line count changes significantly (>50 lines), update the approximate count in the Key Files table

Do NOT update this file for minor edits, bug fixes, or changes that don't affect the documented architecture or conventions.
