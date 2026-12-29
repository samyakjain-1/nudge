//
//  NotchPanelExpansion.swift
//  Nudge
//
//  Makes the dropdown panel look like the notch itself growing: a black shape
//  that hangs from the top edge of the screen and animates out of the notch tab.
//

import Combine
import SwiftUI

/// What the dropdown panel needs to know about the notch it grows out of.
@MainActor
final class NotchPanelLayout: ObservableObject {
    /// Width of the camera housing, zero on a display without a notch.
    @Published var notchWidth: CGFloat = 0
    /// Height of the strip that is level with the notch (or the menu bar).
    @Published var notchStripHeight: CGFloat = 32
    /// Where the closed notch tab sits, in the panel window's coordinates.
    @Published var closedNotchTabFrame: CGRect = .zero
    @Published var isExpanded = false
    /// Set while the panel was opened by a file dragged onto the notch.
    var isOpeningForFiles = false
    /// The panel content's height as SwiftUI last laid it out. Asking the hosting
    /// view for its size during a layout change can return zero.
    var measuredContentHeight: CGFloat = 0

    /// Radius of the curves that flare out where the panel meets the screen edge.
    let topFlareRadius: CGFloat = 12

    /// Wide enough to leave room on both sides of the notch for the title and close button.
    var contentWidth: CGFloat { max(340, notchWidth + 160) }
    var windowWidth: CGFloat { contentWidth + topFlareRadius * 2 }
}

/// What the closed notch widens to report.
nonisolated enum NotchActivity: String, Equatable {
    case listening = "Listening"
    case thinking = "Thinking"
    case speaking = "Speaking"
    /// Words are being typed into the app in front.
    case dictating = "Dictating"
    /// Shows the step number, with Next and Stop buttons in place of the word.
    case walkthrough = "Walkthrough"
    /// Something just done for the user, named for a moment.
    case copied = "Copied"
    case pasted = "Pasted"
    case typed = "Typed"
}

/// The state of the closed notch tab.
@MainActor
final class NotchTabState: ObservableObject {
    /// Kept while the notch is shrinking back, so its contents don't vanish early.
    @Published var activity: NotchActivity?
    @Published var isExpanded = false

    /// How far the notch reaches out on each side while showing activity.
    let wingWidth: CGFloat = 88
}

/// The wait between resting the pointer on something, the notch or a Dock icon,
/// and it opening.
struct CursorHoverLoading: Equatable {
    let fillDuration: TimeInterval
    /// The area hidden by the camera housing, in screen coordinates.
    let hardwareNotchFrame: CGRect?
}

/// The outline of the panel. `expansion` animates it from the closed notch tab (0)
/// to the full panel (1).
struct NotchExpansionShape: Shape {
    var expansion: CGFloat
    let closedNotchTabFrame: CGRect
    let topFlareRadius: CGFloat

    var animatableData: CGFloat {
        get { expansion }
        set { expansion = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let openFrame = rect.insetBy(dx: topFlareRadius, dy: 0)

        func interpolate(from closedValue: CGFloat, to openValue: CGFloat) -> CGFloat {
            closedValue + (openValue - closedValue) * expansion
        }

        let leftEdge = interpolate(from: closedNotchTabFrame.minX, to: openFrame.minX)
        let rightEdge = interpolate(from: closedNotchTabFrame.maxX, to: openFrame.maxX)
        let bottomEdge = interpolate(from: closedNotchTabFrame.maxY, to: openFrame.maxY)
        let flareRadius = interpolate(from: 0, to: topFlareRadius)
        let bottomRadius = interpolate(from: DS.CornerRadius.large, to: 22)

        var path = Path()
        path.move(to: CGPoint(x: leftEdge - flareRadius, y: rect.minY))
        path.addLine(to: CGPoint(x: rightEdge + flareRadius, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rightEdge, y: rect.minY + flareRadius),
            control: CGPoint(x: rightEdge, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rightEdge, y: bottomEdge - bottomRadius))
        path.addQuadCurve(
            to: CGPoint(x: rightEdge - bottomRadius, y: bottomEdge),
            control: CGPoint(x: rightEdge, y: bottomEdge)
        )
        path.addLine(to: CGPoint(x: leftEdge + bottomRadius, y: bottomEdge))
        path.addQuadCurve(
            to: CGPoint(x: leftEdge, y: bottomEdge - bottomRadius),
            control: CGPoint(x: leftEdge, y: bottomEdge)
        )
        path.addLine(to: CGPoint(x: leftEdge, y: rect.minY + flareRadius))
        path.addQuadCurve(
            to: CGPoint(x: leftEdge - flareRadius, y: rect.minY),
            control: CGPoint(x: leftEdge, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}
