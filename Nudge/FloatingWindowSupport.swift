//
//  FloatingWindowSupport.swift
//  Nudge
//
//  Shared by the chalkboard and the sticky notes: small borderless windows that
//  float over other apps, can be dragged and closed, and take no focus from the
//  app the user is working in.
//

import AppKit
import SwiftUI

extension NSWindow {
    /// Shows a SwiftUI view inside a plain container rather than as the content
    /// view. A hosting view that is the content view also updates itself during
    /// the window's layout pass to size the window, which can ask for another
    /// pass again and again until AppKit throws and the app crashes. The app
    /// sizes all its windows itself, so SwiftUI has no need to.
    func setHostedContent(_ hostingView: NSView) {
        let containerView = NSView(frame: NSRect(origin: .zero, size: frame.size))
        containerView.clipsToBounds = true
        hostingView.frame = containerView.bounds
        hostingView.autoresizingMask = [.width, .height]
        containerView.addSubview(hostingView)
        contentView = containerView
    }
}

/// Can take key presses once clicked, so Esc closes it.
final class FloatingPanel: NSPanel {
    var onEscape: (() -> Void)?
    /// Off for a window that must leave the keyboard where it is, even when clicked.
    var takesKeyboard = true

    override var canBecomeKey: Bool { takesKeyboard }

    override func keyDown(with event: NSEvent) {
        let escapeKeyCode: UInt16 = 53
        if event.keyCode == escapeKeyCode {
            onEscape?()
        } else {
            super.keyDown(with: event)
        }
    }

    static func make() -> FloatingPanel {
        let floatingPanel = FloatingPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        floatingPanel.level = .floating
        floatingPanel.isOpaque = false
        floatingPanel.backgroundColor = .clear
        floatingPanel.hidesOnDeactivate = false
        floatingPanel.isReleasedWhenClosed = false
        floatingPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return floatingPanel
    }
}

/// Lets buttons work on the first click while another app is active.
final class FloatingPanelHostingView: NSHostingView<AnyView> {
    required init(rootView: AnyView) {
        super.init(rootView: rootView)
        // The window's size is set by whoever shows it, never by SwiftUI
        sizingOptions = []
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// An AppKit view that starts a window drag, which SwiftUI cannot do on macOS 14.
struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }

        override func resetCursorRects() {
            super.resetCursorRects()
            addCursorRect(bounds, cursor: .openHand)
        }
    }

    func makeNSView(context: Context) -> NSView {
        DragView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        nsView.window?.invalidateCursorRects(for: nsView)
    }
}
