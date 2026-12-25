//
//  BoardStyle.swift
//  Nudge
//
//  The two looks of the drawing boards: chalk on black, or ink on grid paper.
//  Only the colors differ, so a board is laid out, placed and marked the same way.
//

import SwiftUI

enum BoardStyle: String {
    case chalk
    case paper

    /// Where the choice is saved. Boards that are up read it too, so they change at once.
    static let storageKey = "selectedBoardStyle"

    var displayName: String { rawValue.capitalized }

    var next: BoardStyle { self == .chalk ? .paper : .chalk }

    var surfaceColor: Color { self == .chalk ? DS.Colors.boardSurface : DS.Colors.paperSurface }
    var frameColor: Color { self == .chalk ? DS.Colors.boardFrame : DS.Colors.paperEdge }
    var frameWidth: CGFloat { self == .chalk ? 8 : 3 }
    var closeButtonColor: Color { self == .chalk ? DS.Colors.chalkWhite : DS.Colors.paperInk }
    var closeButtonBackground: Color { self == .chalk ? Color.white.opacity(0.12) : Color.black.opacity(0.08) }

    /// The layout names chalk colors. On paper each becomes an ink that reads on cream.
    func color(for chalkColor: ChalkColor) -> Color {
        guard self == .paper else { return chalkColor.color }
        switch chalkColor {
        case .white: return DS.Colors.paperInk
        case .yellow: return DS.Colors.paperAmber
        case .blue: return DS.Colors.paperBlue
        case .green: return DS.Colors.paperGreen
        case .pink: return DS.Colors.paperPink
        }
    }

    /// The pointer that draws the board is in the arrow color, except a white one
    /// would vanish on paper.
    func penColor(arrowColor: Color) -> Color {
        self == .paper && arrowColor == CursorColorOption.white.color ? DS.Colors.paperInk : arrowColor
    }

    /// Flowchart boxes are tinted on paper, taking turns through these.
    static let boxTints = [
        DS.Colors.noteYellow, DS.Colors.noteBlue, DS.Colors.notePink, DS.Colors.noteGreen
    ]
}

/// The faint squares on a paper board.
struct PaperGrid: Shape {
    private let spacing: CGFloat = 20

    func path(in rect: CGRect) -> Path {
        Path { path in
            for x in stride(from: rect.minX + spacing, to: rect.maxX, by: spacing) {
                path.move(to: CGPoint(x: x, y: rect.minY))
                path.addLine(to: CGPoint(x: x, y: rect.maxY))
            }
            for y in stride(from: rect.minY + spacing, to: rect.maxY, by: spacing) {
                path.move(to: CGPoint(x: rect.minX, y: y))
                path.addLine(to: CGPoint(x: rect.maxX, y: y))
            }
        }
    }
}
