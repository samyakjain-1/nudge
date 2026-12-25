//
//  AppDictation.swift
//  Nudge
//
//  Dictating into whatever app is in front: the second hold-to-talk shortcut,
//  and typing the words where the cursor is.
//

import CoreGraphics
import Foundation

/// Command + shift, held. They are only modifiers, and many apps' shortcuts
/// begin with them, so holding them to dictate has to be told apart from those.
nonisolated enum DictationShortcut {
    enum Transition: Equatable {
        case none
        case pressed
        case released
        /// Another key or a click joined in, so this was never dictation.
        case cancelled
    }

    private static let shortcutModifiers: CGEventFlags = [.maskCommand, .maskShift]
    private static let allModifiers: CGEventFlags = [.maskCommand, .maskShift, .maskControl, .maskAlternate]

    static func transition(
        for eventType: CGEventType,
        modifierFlags: CGEventFlags,
        previousModifierFlags: CGEventFlags,
        isHeld: Bool
    ) -> Transition {
        guard eventType == .flagsChanged else {
            // A key press or a click
            return isHeld ? .cancelled : .none
        }

        let heldModifiers = modifierFlags.intersection(allModifiers)

        if isHeld {
            guard heldModifiers.isSuperset(of: shortcutModifiers) else { return .released }
            return heldModifiers == shortcutModifiers ? .none : .cancelled
        }

        // Only as the keys go down, not when a third one is let go of
        let wereOtherModifiersDown = !previousModifierFlags.intersection(allModifiers).isSubset(of: shortcutModifiers)
        return heldModifiers == shortcutModifiers && !wereOtherModifiersDown ? .pressed : .none
    }

    /// macOS keeps some shortcuts to itself, the screenshot ones among them, so
    /// their keys never reach the event tap. The keyboard and mouse still
    /// remember being used.
    static func wasOtherInputUsed(duringLast seconds: TimeInterval) -> Bool {
        [CGEventType.keyDown, .leftMouseDown, .rightMouseDown].contains { eventType in
            CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: eventType) < seconds
        }
    }
}

/// Types text into the app in front as if from the keyboard. Nothing goes
/// through the clipboard, so what the user copied is left alone.
nonisolated enum FocusedAppTyper {
    /// Marks the key events sent here, so that Nudge's own event tap ignores them.
    static let eventMarker: Int64 = 0x4E75646765

    /// A keyboard event carries only a little text.
    private static let longestChunkLength = 20

    /// The text in pieces small enough to send, never splitting a character.
    static func chunks(of text: String) -> [[UniChar]] {
        var chunks: [[UniChar]] = []
        var currentChunk: [UniChar] = []

        for character in text {
            let characterCodeUnits = Array(String(character).utf16)
            if !currentChunk.isEmpty && currentChunk.count + characterCodeUnits.count > longestChunkLength {
                chunks.append(currentChunk)
                currentChunk = []
            }
            currentChunk += characterCodeUnits
        }

        if !currentChunk.isEmpty {
            chunks.append(currentChunk)
        }
        return chunks
    }

    @MainActor
    static func type(_ text: String) async {
        let eventSource = CGEventSource(stateID: .combinedSessionState)

        for chunk in chunks(of: text) {
            for isKeyDown in [true, false] {
                guard let keyEvent = CGEvent(keyboardEventSource: eventSource, virtualKey: 0, keyDown: isKeyDown) else { continue }
                // The user may not have let go of every key yet
                keyEvent.flags = []
                keyEvent.setIntegerValueField(.eventSourceUserData, value: eventMarker)
                keyEvent.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                keyEvent.post(tap: .cghidEventTap)
            }
            // Slower apps drop characters that arrive all at once
            try? await Task.sleep(for: .milliseconds(8))
        }
    }
}
