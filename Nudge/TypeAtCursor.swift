//
//  TypeAtCursor.swift
//  Nudge
//
//  Typing a question instead of saying it: tapping control twice puts a text
//  box where the arrow was. It follows the mouse as the arrow does, return
//  sends what was typed and Esc closes it.
//

import AppKit
import SwiftUI

/// Tells two quick taps of the control key from control being used for anything else.
nonisolated struct ControlDoubleTapDetector {
    /// Held any longer and it is not a tap.
    static let longestTapSeconds: TimeInterval = 0.3
    /// The second tap has to start this soon after the first one ends.
    static let longestGapSeconds: TimeInterval = 0.35

    private var heldModifiers: CGEventFlags = []
    private var tapStartTime: TimeInterval?
    private var firstTapEndTime: TimeInterval?

    /// True on the release that completes a double tap.
    mutating func handle(eventType: CGEventType, modifierFlags: CGEventFlags, time: TimeInterval) -> Bool {
        guard eventType == .flagsChanged else {
            // A key or a click means control is part of a shortcut
            if eventType == .keyDown || eventType == .leftMouseDown
                || eventType == .rightMouseDown || eventType == .otherMouseDown {
                tapStartTime = nil
                firstTapEndTime = nil
            }
            return false
        }

        let previousModifiers = heldModifiers
        heldModifiers = modifierFlags.intersection([.maskControl, .maskAlternate, .maskCommand, .maskShift, .maskSecondaryFn])

        if previousModifiers.isEmpty && heldModifiers == .maskControl {
            tapStartTime = time
        } else if previousModifiers == .maskControl && heldModifiers.isEmpty, let startTime = tapStartTime {
            tapStartTime = nil
            guard time - startTime <= Self.longestTapSeconds else {
                firstTapEndTime = nil
                return false
            }
            if let endTime = firstTapEndTime, startTime - endTime <= Self.longestGapSeconds {
                firstTapEndTime = nil
                return true
            }
            firstTapEndTime = time
        } else if !heldModifiers.isEmpty {
            tapStartTime = nil
            firstTapEndTime = nil
        }
        return false
    }
}

nonisolated enum TypeAtCursorPlacement {
    /// Where the box's bottom left corner goes, in AppKit coordinates: below and
    /// right of the pointer, or on the other side where that would leave the screen.
    static func origin(boxSize: CGSize, mouseLocation: CGPoint, screenFrame: CGRect) -> CGPoint {
        var originX = mouseLocation.x + 20
        if originX + boxSize.width > screenFrame.maxX - 8 {
            originX = mouseLocation.x - 20 - boxSize.width
        }
        var originY = mouseLocation.y - 16 - boxSize.height
        if originY < screenFrame.minY + 8 {
            originY = mouseLocation.y + 16
        }
        return CGPoint(x: max(originX, screenFrame.minX + 8), y: originY)
    }

    /// The pointer's place in a screenshot of a display, from its top left, or
    /// nil when the pointer is on another display.
    static func screenshotPixel(
        of pointerLocation: CGPoint,
        displayFrame: CGRect,
        screenshotWidthInPixels: Int,
        screenshotHeightInPixels: Int
    ) -> (x: Int, y: Int)? {
        // The pointer can rest exactly on the far edges, which `contains` leaves out
        guard displayFrame.insetBy(dx: -1, dy: -1).contains(pointerLocation) else { return nil }
        let pixelX = (pointerLocation.x - displayFrame.minX) / displayFrame.width * CGFloat(screenshotWidthInPixels)
        let pixelY = (displayFrame.maxY - pointerLocation.y) / displayFrame.height * CGFloat(screenshotHeightInPixels)
        return (
            x: min(max(Int(pixelX), 0), screenshotWidthInPixels - 1),
            y: min(max(Int(pixelY), 0), screenshotHeightInPixels - 1)
        )
    }
}

/// Takes the keyboard without bringing Nudge forward, so the app the user is
/// asking about stays in front.
private final class TypeAtCursorPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    /// The app in front owns the menu bar, so editing shortcuts are passed on here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command {
            let editingActions: [String: Selector] = [
                "x": #selector(NSText.cut(_:)),
                "c": #selector(NSText.copy(_:)),
                "v": #selector(NSText.paste(_:)),
                "a": #selector(NSText.selectAll(_:))
            ]
            if let characters = event.charactersIgnoringModifiers,
               let editingAction = editingActions[characters],
               firstResponder?.tryToPerform(editingAction, with: nil) == true {
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// A text field that has the keyboard as soon as it is on screen. SwiftUI's
/// focus can arrive late, which would lose the first letters typed.
private struct TypeAtCursorTextField: NSViewRepresentable {
    let caretColor: NSColor
    let onReturn: (String) -> Void

    final class FocusingTextField: NSTextField {
        var caretColor = NSColor.white

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.makeFirstResponder(self)
            (currentEditor() as? NSTextView)?.insertionPointColor = caretColor
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        let onReturn: (String) -> Void

        init(onReturn: @escaping (String) -> Void) {
            self.onReturn = onReturn
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                onReturn(textView.string)
                return true
            }
            // Esc is seen by the event tap, which closes the box
            return commandSelector == #selector(NSResponder.cancelOperation(_:))
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onReturn: onReturn)
    }

    func makeNSView(context: Context) -> FocusingTextField {
        let textField = FocusingTextField()
        textField.caretColor = caretColor
        textField.delegate = context.coordinator
        textField.isBordered = false
        textField.drawsBackground = false
        textField.focusRingType = .none
        textField.font = .systemFont(ofSize: 13)
        textField.textColor = .white
        textField.placeholderString = "ask anything"
        textField.usesSingleLineMode = true
        textField.cell?.isScrollable = true
        textField.setAccessibilityLabel("Your question")
        return textField
    }

    func updateNSView(_ textField: FocusingTextField, context: Context) {}
}

struct TypeAtCursorView: View {
    static let size = CGSize(width: 260, height: 64)

    let caretColor: NSColor
    let onReturn: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            TypeAtCursorTextField(caretColor: caretColor, onReturn: onReturn)
                .frame(height: 18)

            Rectangle()
                .fill(Color.white.opacity(0.14))
                .frame(height: 1)

            Text("↵ to send · esc to close")
                .font(.system(size: 11))
                .foregroundColor(DS.Colors.textTertiary)
        }
        .padding(.horizontal, 12)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black))
        // Keeps its edge on a black screen
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
    }
}

@MainActor
final class TypeAtCursorController {
    /// Called however the box closes.
    var onClose: (() -> Void)?

    private var panel: NSPanel?
    private var followTimer: Timer?
    private var outsideClickMonitor: Any?
    private var resignKeyObserver: NSObjectProtocol?

    var isOpen: Bool { panel != nil }

    /// - Parameter onSend: what was typed, and where the pointer was on return.
    func open(caretColor: NSColor, onSend: @escaping (String, CGPoint) -> Void) {
        close()

        let typingPanel = TypeAtCursorPanel(
            contentRect: NSRect(origin: .zero, size: TypeAtCursorView.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        typingPanel.level = .statusBar
        typingPanel.isOpaque = false
        typingPanel.backgroundColor = .clear
        typingPanel.hidesOnDeactivate = false
        typingPanel.isReleasedWhenClosed = false
        typingPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // It moves with the pointer, so there is nothing on it to click
        typingPanel.ignoresMouseEvents = true
        typingPanel.appearance = NSAppearance(named: .darkAqua)

        let hostingView = NSHostingView(rootView: TypeAtCursorView(caretColor: caretColor) { [weak self] typedText in
            let trimmedText = typedText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedText.isEmpty else { return }
            let pointerLocation = NSEvent.mouseLocation
            self?.close()
            onSend(trimmedText, pointerLocation)
        })
        hostingView.sizingOptions = []
        typingPanel.setHostedContent(hostingView)
        panel = typingPanel

        if let targetOrigin = originBesidePointer() {
            typingPanel.setFrameOrigin(targetOrigin)
        }
        typingPanel.makeKeyAndOrderFront(nil)
        // Builds the text field now, so it has the keyboard before the next key press
        typingPanel.contentView?.layoutSubtreeIfNeeded()

        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.followPointer() }
        }
        RunLoop.main.add(timer, forMode: .common)
        followTimer = timer

        // Once the user is working elsewhere, the keys should go there
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: typingPanel,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    func close() {
        guard let closingPanel = panel else { return }
        panel = nil

        followTimer?.invalidate()
        followTimer = nil
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
            self.resignKeyObserver = nil
        }
        closingPanel.orderOut(nil)
        closingPanel.contentView = nil
        onClose?()
    }

    private func originBesidePointer() -> CGPoint? {
        let mouseLocation = NSEvent.mouseLocation
        let pointerScreen = NSScreen.screens.first { $0.frame.insetBy(dx: -1, dy: -1).contains(mouseLocation) }
        guard let screenFrame = (pointerScreen ?? NSScreen.main)?.frame else { return nil }
        return TypeAtCursorPlacement.origin(
            boxSize: TypeAtCursorView.size,
            mouseLocation: mouseLocation,
            screenFrame: screenFrame
        )
    }

    private func followPointer() {
        guard let panel, let targetOrigin = originBesidePointer() else { return }
        let currentOrigin = panel.frame.origin
        // Trails the pointer a little, like the arrow
        let stepFraction: CGFloat = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : 0.3
        let nextOrigin = CGPoint(
            x: currentOrigin.x + (targetOrigin.x - currentOrigin.x) * stepFraction,
            y: currentOrigin.y + (targetOrigin.y - currentOrigin.y) * stepFraction
        )
        guard hypot(nextOrigin.x - currentOrigin.x, nextOrigin.y - currentOrigin.y) > 0.1 else { return }
        panel.setFrameOrigin(nextOrigin)
    }
}
