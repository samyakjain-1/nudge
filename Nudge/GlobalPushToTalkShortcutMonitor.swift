//
//  GlobalPushToTalkShortcutMonitor.swift
//  Nudge
//
//  Captures push-to-talk keyboard shortcuts while Nudge is running in the
//  background. Uses a listen-only CGEvent tap so modifier-only shortcuts like
//  ctrl + option behave more like a real system-wide voice tool.
//

import AppKit
import Combine
import CoreGraphics
import Foundation

final class GlobalPushToTalkShortcutMonitor: ObservableObject {
    let shortcutTransitionPublisher = PassthroughSubject<BuddyPushToTalkShortcut.ShortcutTransition, Never>()
    /// The second shortcut, held to dictate into the app in front.
    let dictationTransitionPublisher = PassthroughSubject<DictationShortcut.Transition, Never>()
    /// Fires when Esc is pressed in any app. The key still reaches that app.
    let escapeKeyPublisher = PassthroughSubject<Void, Never>()
    /// Fires when control is tapped twice, which opens the box for typing a question.
    let controlDoubleTapPublisher = PassthroughSubject<Void, Never>()

    private var globalEventTap: CFMachPort?
    private var globalEventTapRunLoopSource: CFRunLoopSource?
    /// Mutated exclusively from the CGEvent tap callback, which runs on
    /// `CFRunLoopGetMain()` and therefore always executes on the main thread.
    /// Published so the overlay can hide immediately on key release without
    /// waiting for the async dictation state pipeline to catch up.
    @Published private(set) var isShortcutCurrentlyPressed = false
    private var dictationPressDate: Date?
    private var previousModifierFlags: CGEventFlags = []
    private var controlDoubleTapDetector = ControlDoubleTapDetector()

    deinit {
        stop()
    }

    func start() {
        // If the event tap is already running, don't restart it.
        // Restarting resets isShortcutCurrentlyPressed, which would kill
        // the waveform overlay mid-press when the permission poller calls
        // refreshAllPermissions → start() every few seconds.
        guard globalEventTap == nil else { return }

        let monitoredEventTypes: [CGEventType] = [.flagsChanged, .keyDown, .keyUp, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let eventMask = monitoredEventTypes.reduce(CGEventMask(0)) { currentMask, eventType in
            currentMask | (CGEventMask(1) << eventType.rawValue)
        }

        let eventTapCallback: CGEventTapCallBack = { _, eventType, event, userInfo in
            guard let userInfo else {
                return Unmanaged.passUnretained(event)
            }

            let globalPushToTalkShortcutMonitor = Unmanaged<GlobalPushToTalkShortcutMonitor>
                .fromOpaque(userInfo)
                .takeUnretainedValue()

            return globalPushToTalkShortcutMonitor.handleGlobalEventTap(
                eventType: eventType,
                event: event
            )
        }

        guard let globalEventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: eventMask,
            callback: eventTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            print("⚠️ Global push-to-talk: couldn't create CGEvent tap")
            return
        }

        guard let globalEventTapRunLoopSource = CFMachPortCreateRunLoopSource(
            kCFAllocatorDefault,
            globalEventTap,
            0
        ) else {
            CFMachPortInvalidate(globalEventTap)
            print("⚠️ Global push-to-talk: couldn't create event tap run loop source")
            return
        }

        self.globalEventTap = globalEventTap
        self.globalEventTapRunLoopSource = globalEventTapRunLoopSource

        CFRunLoopAddSource(CFRunLoopGetMain(), globalEventTapRunLoopSource, .commonModes)
        CGEvent.tapEnable(tap: globalEventTap, enable: true)
    }

    func stop() {
        isShortcutCurrentlyPressed = false
        dictationPressDate = nil
        previousModifierFlags = []
        controlDoubleTapDetector = ControlDoubleTapDetector()

        if let globalEventTapRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), globalEventTapRunLoopSource, .commonModes)
            self.globalEventTapRunLoopSource = nil
        }

        if let globalEventTap {
            CFMachPortInvalidate(globalEventTap)
            self.globalEventTap = nil
        }
    }

    private func handleGlobalEventTap(
        eventType: CGEventType,
        event: CGEvent
    ) -> Unmanaged<CGEvent>? {
        if eventType == .tapDisabledByTimeout || eventType == .tapDisabledByUserInput {
            if let globalEventTap {
                CGEvent.tapEnable(tap: globalEventTap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        // The words being typed for a dictation are not the user pressing keys
        guard event.getIntegerValueField(.eventSourceUserData) != FocusedAppTyper.eventMarker else {
            return Unmanaged.passUnretained(event)
        }

        // Before the other shortcut, so a dictation is dropped before that one starts
        handleDictationShortcut(eventType: eventType, event: event)

        if controlDoubleTapDetector.handle(
            eventType: eventType,
            modifierFlags: event.flags,
            time: ProcessInfo.processInfo.systemUptime
        ) {
            controlDoubleTapPublisher.send()
        }

        let eventKeyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let escapeKeyCode: UInt16 = 53
        if eventType == .keyDown && eventKeyCode == escapeKeyCode {
            escapeKeyPublisher.send()
        }

        let shortcutTransition = BuddyPushToTalkShortcut.shortcutTransition(
            for: eventType,
            keyCode: eventKeyCode,
            modifierFlagsRawValue: event.flags.rawValue,
            wasShortcutPreviouslyPressed: isShortcutCurrentlyPressed
        )

        switch shortcutTransition {
        case .none:
            break
        case .pressed:
            isShortcutCurrentlyPressed = true
            shortcutTransitionPublisher.send(.pressed)
        case .released:
            isShortcutCurrentlyPressed = false
            shortcutTransitionPublisher.send(.released)
        }

        return Unmanaged.passUnretained(event)
    }

    private func handleDictationShortcut(eventType: CGEventType, event: CGEvent) {
        var transition = DictationShortcut.transition(
            for: eventType,
            modifierFlags: event.flags,
            previousModifierFlags: previousModifierFlags,
            isHeld: dictationPressDate != nil
        )
        if eventType == .flagsChanged {
            previousModifierFlags = event.flags
        }

        switch transition {
        case .none:
            return
        case .pressed:
            dictationPressDate = Date()
        case .released:
            if let dictationPressDate,
               DictationShortcut.wasOtherInputUsed(duringLast: Date().timeIntervalSince(dictationPressDate)) {
                transition = .cancelled
            }
            dictationPressDate = nil
        case .cancelled:
            dictationPressDate = nil
        }
        dictationTransitionPublisher.send(transition)
    }
}
