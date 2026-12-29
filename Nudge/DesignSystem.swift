//
//  DesignSystem.swift
//  Nudge
//
//  The app's shared colors and corner radii, and the pointing-hand cursor
//  for controls.
//

import SwiftUI
import AppKit

// MARK: - Design System Namespace

/// The top-level namespace for all design system tokens.
/// Usage: `DS.Colors.background`, `DS.Colors.accent`, etc.
enum DS {

    // MARK: - Color Tokens

    enum Colors {

        // ── Backgrounds ──────────────────────────────────────────────

        /// The deepest background — used for the main app window fill.
        static let background = Color(hex: "#101211")

        // ── Borders ──────────────────────────────────────────────────

        /// Subtle border — used for card outlines, dividers, input field borders.
        static let borderSubtle = Color(hex: "#373B39")

        // ── Text ─────────────────────────────────────────────────────

        /// Primary text — main body text, titles, headings.
        static let textPrimary = Color(hex: "#ECEEED")

        /// Secondary text — descriptions, hints, muted labels.
        static let textSecondary = Color(hex: "#ADB5B2")

        /// Tertiary text — very muted, used for section labels, timestamps, disabled text.
        static let textTertiary = Color(hex: "#6B736F")

        /// Text used on top of the accent fill (#2563eb blue), like the primary button label.
        /// White on #2563eb achieves ~5.1:1 contrast — WCAG AA compliant.
        static let textOnAccent: Color = .white

        // ── Accent ───────────────────────────────────────────────────

        /// Accent fill — used for solid button backgrounds.
        /// #2563eb → ~5.1:1 contrast with white text (WCAG AA).
        static let accent = Color(hex: "#2563eb")

        // ── Semantic Colors ──────────────────────────────────────────

        /// Destructive used for text on dark backgrounds (brighter for readability).
        static let destructiveText = Color(hex: "#FF6369")    // Radix Red 11

        /// Success — checkmarks, granted status, completion indicators.
        /// Independent green so success states are visually distinct from the blue accent.
        static let success = Color(hex: "#34D399")      // Tailwind Emerald 400

        /// Warning — caution messages, manual verification failure explanations.
        static let warning = Color(hex: "#FFB224")            // Radix Amber 9

        // ── Overlay Cursor ───────────────────────────────────────────

        /// The blue cursor/bubble color used in OverlayWindow.
        /// Kept distinct from the accent since it serves a different purpose
        /// (screen overlay vs in-app UI).
        static let overlayCursorBlue = Color(hex: "#3380FF")

        // ── Notch Panel ──────────────────────────────────────────────

        /// Solid grey cards on the panel's pure black background.
        static let panelCard = Color(hex: "#1C1C1E")
        /// The selected segment of the panel's tab control.
        static let panelSelectedTab = Color(hex: "#48484A")
        /// The folders behind the shortcuts on the Home tab, the panel's only color.
        static let folderCoral = Color(hex: "#FF7F50")
        static let folderButter = Color(hex: "#FFF4B0")
        static let folderSky = Color(hex: "#CBE5F2")

        // ── Chalkboard ───────────────────────────────────────────────

        static let boardSurface = Color(hex: "#121212")
        static let boardFrame = Color(hex: "#7A5C3E")
        static let chalkWhite = Color(hex: "#F1EFE6")
        static let chalkYellow = Color(hex: "#FFD966")
        static let chalkBlue = Color(hex: "#7FB4FF")
        static let chalkGreen = Color(hex: "#9BE59B")
        static let chalkPink = Color(hex: "#FFA3BD")

        // ── Paper Board ──────────────────────────────────────────────

        static let paperSurface = Color(hex: "#F7F1E6")
        static let paperEdge = Color(hex: "#E2D8C4")
        static let paperGridLine = Color(hex: "#E9E0CF")
        static let paperInk = Color(hex: "#2B2A28")
        static let paperAmber = Color(hex: "#A65A0C")
        static let paperBlue = Color(hex: "#2D63B8")
        static let paperGreen = Color(hex: "#2E7D46")
        static let paperPink = Color(hex: "#B83568")

        // ── Highlighter ──────────────────────────────────────────────

        /// Marks made with the highlighter are yellow whatever the arrow color.
        static let highlighterYellow = Color(hex: "#FFE500")

        // ── Keycaps ──────────────────────────────────────────────────

        static let keycapTop = Color(hex: "#3A3A3E")
        static let keycapBottom = Color(hex: "#242427")
        static let keycapLip = Color(hex: "#4A4A50")

        // ── Welcome Tour ─────────────────────────────────────────────

        static let tourSayBubble = Color(hex: "#FFD9BD")
        static let tourSayText = Color(hex: "#3D2414")
        static let tourDone = Color(hex: "#5FD38D")

        // ── Notch States ─────────────────────────────────────────────

        static let notchListening = Color(hex: "#3FD8E8")
        static let notchThinking = Color(hex: "#B794F6")
        static let notchSpeaking = Color(hex: "#FFA03C")
        static let notchDictating = Color(hex: "#FF5A52")

        // ── Sticky Notes ─────────────────────────────────────────────

        static let noteYellow = Color(hex: "#FFE66D")
        static let notePink = Color(hex: "#FFB3C7")
        static let noteBlue = Color(hex: "#BDE0FF")
        static let noteGreen = Color(hex: "#C9F2C7")
        static let noteInk = Color(hex: "#3A3000")
    }

    // MARK: - Corner Radii

    enum CornerRadius {
        /// Small elements like tags, badges.
        static let small: CGFloat = 6
        /// Buttons, input fields, small cards.
        static let medium: CGFloat = 8
        /// Cards, dialogs, chat bubbles.
        static let large: CGFloat = 10
        /// Cards and chat bubbles in the notch panel.
        static let panelCard: CGFloat = 12
        /// Pill-shaped buttons (the continue button).
        static let pill: CGFloat = .infinity
    }
}

// MARK: - Convenience View Extensions

extension View {
    /// Attaches the shared pointing-hand cursor treatment used across interactive controls.
    /// Disabled controls can opt out so they keep the default arrow cursor.
    func pointerCursor(isEnabled: Bool = true) -> some View {
        self.overlay {
            if isEnabled {
                PointerCursorView()
            }
        }
    }
}

// MARK: - Pointer Cursor (AppKit Bridge)

/// Uses AppKit's cursor rect system to reliably show a pointing hand cursor.
/// More reliable than NSCursor.push()/pop() inside SwiftUI's .onHover because
/// cursor rects are managed at the window level and don't conflict with
/// SwiftUI's internal cursor handling.
private class PointerCursorNSView: NSView {
    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }
}

private struct PointerCursorView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        return PointerCursorNSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        // Invalidate cursor rects when the view updates (e.g., resizes)
        // so AppKit recalculates the cursor area.
        nsView.window?.invalidateCursorRects(for: nsView)
    }
}

// MARK: - Color Utilities

extension Color {
    /// Create a Color from a hex string like "#FF5733" or "FF5733".
    init(hex: String) {
        let hexSanitized = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")

        var rgbValue: UInt64 = 0
        Scanner(string: hexSanitized).scanHexInt64(&rgbValue)

        let red = Double((rgbValue & 0xFF0000) >> 16) / 255.0
        let green = Double((rgbValue & 0x00FF00) >> 8) / 255.0
        let blue = Double(rgbValue & 0x0000FF) / 255.0

        self.init(red: red, green: green, blue: blue)
    }
}
