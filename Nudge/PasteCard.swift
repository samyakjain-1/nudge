//
//  PasteCard.swift
//  Nudge
//
//  The card with text for the user to put somewhere, from a walkthrough step or
//  a reply: it sits beside the box the text goes into and pastes it with one tap.
//

import AppKit
import ApplicationServices
import Combine
import SwiftUI

/// Puts text into the app in front by way of the clipboard, which keeps line
/// breaks from being taken as presses of Return, and then gives the clipboard
/// back what it held.
@MainActor
enum ClipboardPaster {
    private static let vKeyCode: CGKeyCode = 9
    /// Clipboard history apps leave out what carries this type.
    private static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    /// True when the app in front says a text box has the keyboard. Some apps
    /// don't say, so false only means that it isn't known.
    static func isTextBoxFocused() -> Bool {
        let systemWideElement = AXUIElementCreateSystemWide()
        // An app that has hung should not hang Nudge with it
        AXUIElementSetMessagingTimeout(systemWideElement, 0.5)

        var focusedElement: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWideElement, kAXFocusedUIElementAttribute as CFString, &focusedElement) == .success,
              let focusedElement, CFGetTypeID(focusedElement) == AXUIElementGetTypeID() else { return false }

        var selectedTextRange: CFTypeRef?
        return AXUIElementCopyAttributeValue(
            focusedElement as! AXUIElement,
            kAXSelectedTextRangeAttribute as CFString,
            &selectedTextRange
        ) == .success
    }

    static func paste(
        _ text: String,
        by pasteboard: NSPasteboard = .general,
        pressPasteKeys: () -> Void = ClipboardPaster.pressCommandV
    ) async {
        let previousItems = copies(ofItemsOn: pasteboard)

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        pasteboard.setData(Data(), forType: transientType)
        let changeCountWithPasteText = pasteboard.changeCount

        pressPasteKeys()

        // The app reads the clipboard in its own time
        try? await Task.sleep(for: .seconds(0.8))
        // Anything the user copied meanwhile stays
        guard pasteboard.changeCount == changeCountWithPasteText else { return }
        pasteboard.clearContents()
        pasteboard.writeObjects(previousItems)
    }

    /// Items can't be put back on a pasteboard once taken off, so they are copied.
    static func copies(ofItemsOn pasteboard: NSPasteboard) -> [NSPasteboardItem] {
        (pasteboard.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) {
                    copy.setData(data, forType: type)
                }
            }
            return copy
        }
    }

    static func pressCommandV() {
        let eventSource = CGEventSource(stateID: .combinedSessionState)
        for isKeyDown in [true, false] {
            guard let keyEvent = CGEvent(keyboardEventSource: eventSource, virtualKey: vKeyCode, keyDown: isKeyDown) else { continue }
            keyEvent.flags = .maskCommand
            // So that Nudge's own event tap ignores it
            keyEvent.setIntegerValueField(.eventSourceUserData, value: FocusedAppTyper.eventMarker)
            keyEvent.post(tap: .cghidEventTap)
        }
    }
}

@MainActor
final class PasteCardState: ObservableObject {
    enum Progress {
        case ready
        /// Paste was tapped with no sign of a text box to paste into.
        case needsTextBox
        case pasting
        case pasted
        case copied
    }

    @Published var progress = Progress.ready
}

/// Shows one card at a time.
@MainActor
final class PasteCardController {
    static let cardWidth: CGFloat = 320

    /// The card's Next button, the same as the notch's.
    var onNext: (() -> Void)?
    /// The text has gone in, so the box no longer needs circling.
    var onPasted: (() -> Void)?
    /// The text was copied or pasted, whichever card it was.
    var onDelivered: ((NotchActivity) -> Void)?

    private(set) var panel: FloatingPanel?
    private var state = PasteCardState()
    private var text = ""
    private var targetArea: CGRect?
    private var wasLastClickInTarget = false
    private var clickMonitor: Any?

    /// A walkthrough's card has Next, and goes when its step does.
    private(set) var isForWalkthroughStep = false

    var frame: CGRect? { panel?.frame }
    var progress: PasteCardState.Progress { state.progress }

    /// - Parameters:
    ///   - targetArea: The box the text goes into, in AppKit screen coordinates,
    ///     or nil when it could not be seen.
    ///   - keptClear: What the card should not cover when that is more than the
    ///     box, such as the circle around it.
    ///   - otherFrames: Windows of Nudge's to open beside.
    func show(
        title: String,
        text: String,
        targetArea: CGRect?,
        keptClear: CGRect? = nil,
        otherFrames: [CGRect] = [],
        arrowColor: CursorColorOption,
        isForWalkthroughStep: Bool = false
    ) {
        close()
        self.isForWalkthroughStep = isForWalkthroughStep
        self.text = text
        self.targetArea = targetArea
        state = PasteCardState()

        let rootView = PasteCardView(
            state: state,
            title: title,
            text: text,
            arrowColor: arrowColor,
            offersNextStep: isForWalkthroughStep,
            onPaste: { [weak self] in self?.paste() },
            onCopy: { [weak self] in self?.copy() },
            onNext: { [weak self] in self?.onNext?() },
            onClose: { [weak self] in self?.close() }
        )
        let cardSize = NSHostingController(rootView: rootView)
            .sizeThatFits(in: CGSize(width: Self.cardWidth, height: 1000))

        let mouseLocation = NSEvent.mouseLocation
        // With no box to sit beside, it goes by the pointer
        let placedBeside = keptClear ?? targetArea
            ?? CGRect(x: mouseLocation.x - 20, y: mouseLocation.y - 20, width: 40, height: 40)
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: placedBeside.midX, y: placedBeside.midY)) }
            ?? NSScreen.main
        guard let screen else { return }
        let cardFrame = StickyNotePlacement.frames(
            noteSizes: [cardSize],
            targetFrames: [placedBeside],
            within: screen.visibleFrame,
            avoiding: otherFrames
        )[0]

        let cardPanel = FloatingPanel.make()
        // Taking the keyboard would take the cursor out of the box being pasted into
        cardPanel.takesKeyboard = false
        cardPanel.hasShadow = true
        cardPanel.setFrame(cardFrame, display: false)
        cardPanel.setHostedContent(FloatingPanelHostingView(rootView: AnyView(rootView)))
        cardPanel.orderFrontRegardless()
        panel = cardPanel

        // Only clicks in other apps reach a global monitor, not those on the card
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let targetArea = self.targetArea else { return }
                self.wasLastClickInTarget = targetArea.insetBy(dx: -8, dy: -8).contains(NSEvent.mouseLocation)
            }
        }
    }

    /// Takes down a step's card, leaving one the user asked for up.
    func closeWalkthroughCard() {
        if isForWalkthroughStep {
            close()
        }
    }

    func close() {
        isForWalkthroughStep = false
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
            self.clickMonitor = nil
        }
        wasLastClickInTarget = false
        panel?.orderOut(nil)
        panel = nil
    }

    private func paste() {
        // A second paste before the first is done would save the wrong clipboard
        guard state.progress != .pasting else { return }

        // A Nudge window with the keyboard would swallow the paste. Otherwise a
        // second tap pastes anyway, as some apps don't say where their cursor is
        let canPaste = wasLastClickInTarget || (NSApp.keyWindow == nil
            && (state.progress == .needsTextBox || ClipboardPaster.isTextBoxFocused()))
        guard canPaste else {
            state.progress = .needsTextBox
            return
        }

        state.progress = .pasting
        let pasteState = state
        Task {
            await ClipboardPaster.paste(text)
            pasteState.progress = .pasted
            NudgeLog.record("paste card: pasted \(text.count) characters")
            onPasted?()
            onDelivered?(.pasted)
        }
    }

    private func copy() {
        guard state.progress != .pasting else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        state.progress = .copied
        NudgeLog.record("paste card: copied \(text.count) characters")
        onDelivered?(.copied)
    }
}

struct PasteCardView: View {
    @ObservedObject var state: PasteCardState
    let title: String
    let text: String
    let arrowColor: CursorColorOption
    let offersNextStep: Bool
    let onPaste: () -> Void
    let onCopy: () -> Void
    let onNext: () -> Void
    let onClose: () -> Void

    private static let padding: CGFloat = 12
    private static let textPadding: CGFloat = 9
    private static let textFontSize: CGFloat = 12
    /// Longer text scrolls.
    private static let tallestText: CGFloat = 170

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            header

            ScrollView {
                Text(text)
                    .font(.system(size: Self.textFontSize))
                    .foregroundColor(DS.Colors.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Self.textPadding)
            }
            .frame(height: textBoxHeight)
            .background(RoundedRectangle(cornerRadius: DS.CornerRadius.medium).fill(Color.white.opacity(0.07)))

            Text(hint)
                .font(.system(size: 11))
                .foregroundColor(state.progress == .needsTextBox ? DS.Colors.warning : DS.Colors.textSecondary)
                .lineLimit(1)

            HStack(spacing: 8) {
                if state.progress == .pasted || state.progress == .copied {
                    if offersNextStep {
                        cardButton("Next", systemImage: "arrow.right", isPrimary: true, action: onNext)
                    } else {
                        cardButton("Done", systemImage: "checkmark", isPrimary: true, action: onClose)
                    }
                    cardButton("Paste again", systemImage: "doc.on.clipboard", isPrimary: false, action: onPaste)
                } else {
                    cardButton("Paste", systemImage: "doc.on.clipboard", isPrimary: true, action: onPaste)
                    cardButton("Copy", systemImage: "doc.on.doc", isPrimary: false, action: onCopy)
                }
            }
        }
        .padding(Self.padding)
        .frame(width: PasteCardController.cardWidth)
        .background(DS.Colors.panelCard)
        .clipShape(RoundedRectangle(cornerRadius: DS.CornerRadius.large))
        .overlay(
            RoundedRectangle(cornerRadius: DS.CornerRadius.large)
                .strokeBorder(DS.Colors.borderSubtle, lineWidth: 1)
        )
    }

    private var header: some View {
        ZStack {
            WindowDragArea()
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(DS.Colors.textPrimary)
                    .lineLimit(1)
                    .allowsHitTesting(false)
                Spacer(minLength: 0)
                    .allowsHitTesting(false)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(DS.Colors.textPrimary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.white.opacity(0.12)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .pointerCursor()
                .accessibilityLabel("Close paste card")
            }
        }
        .frame(height: 22)
    }

    /// As tall as the text, up to a point.
    private var textBoxHeight: CGFloat {
        let textBounds = (text as NSString).boundingRect(
            with: CGSize(
                width: PasteCardController.cardWidth - 2 * Self.padding - 2 * Self.textPadding,
                height: .greatestFiniteMagnitude
            ),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: NSFont.systemFont(ofSize: Self.textFontSize)]
        )
        return min(ceil(textBounds.height) + 2 * Self.textPadding + 2, Self.tallestText)
    }

    private var hint: String {
        switch state.progress {
        case .ready: return "Goes where your text cursor is"
        case .needsTextBox: return "Click where it goes, then tap Paste"
        case .pasting: return "Pasting…"
        case .pasted: return "Pasted. Send it when it looks right"
        case .copied: return "Copied. Press ⌘V where you want it"
        }
    }

    private func cardButton(_ label: String, systemImage: String, isPrimary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                Text(label)
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundColor(isPrimary ? arrowColor.bubbleTextColor : DS.Colors.textPrimary)
            .padding(.horizontal, 14)
            .frame(height: 28)
            .background(Capsule().fill(isPrimary ? arrowColor.color : Color.white.opacity(0.12)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }
}
