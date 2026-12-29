//
//  HandDrawn.swift
//  Nudge
//
//  The hand-drawn touches that tie the panel and the notch to what Nudge draws
//  while teaching: pen marks, and the arrow with a face. The wobble is fixed, not
//  random, so a mark does not jump each time its view is redrawn.
//

import SwiftUI

enum HandDrawn {
    /// The same font the boards are written in.
    static func font(size: CGFloat) -> Font {
        .custom(ChalkboardLayout.fontName, size: size)
    }

    /// A small offset that is always the same for the same seed.
    static func wobble(_ seed: Int, _ size: CGFloat) -> CGFloat {
        CGFloat(sin(Double(seed) * 91.7)) * size
    }
}

/// Two quick strokes under a word.
struct HandDrawnUnderline: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY + 1))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.midY),
            control: CGPoint(x: rect.midX - rect.width * 0.1, y: rect.minY - 1)
        )
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.12, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - rect.width * 0.18, y: rect.maxY - 1),
            control: CGPoint(x: rect.midX, y: rect.maxY - 3)
        )
        return path
    }
}

/// A circle drawn around something, going a little past where it started.
struct HandDrawnLoop: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let stepCount = 30
        for step in 0...stepCount {
            let angle = -2.4 + Double(step) / Double(stepCount) * 6.9
            let growth = 1 + CGFloat(step) / 500 + HandDrawn.wobble(step, 0.02)
            let point = CGPoint(
                x: rect.midX + CGFloat(cos(angle)) * rect.width / 2 * growth,
                y: rect.midY + CGFloat(sin(angle)) * rect.height / 2 * growth
            )
            if step == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        return path
    }
}

struct HandDrawnTick: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        var path = Path()
        path.move(to: point(0, 0.55))
        path.addQuadCurve(to: point(0.36, 1), control: point(0.26, 0.7))
        path.addQuadCurve(to: point(1, 0), control: point(0.56, 0.3))
        return path
    }
}

/// The square of a checkbox, its sides not quite meeting.
struct HandDrawnBox: Shape {
    func path(in rect: CGRect) -> Path {
        let corners = [
            CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)
        ]
        var path = Path()
        for side in 0..<4 {
            let start = corners[side]
            let end = corners[(side + 1) % 4]
            path.move(to: CGPoint(x: start.x + HandDrawn.wobble(side, 1), y: start.y + HandDrawn.wobble(side + 4, 1)))
            path.addQuadCurve(
                to: CGPoint(x: end.x + HandDrawn.wobble(side + 8, 1), y: end.y + HandDrawn.wobble(side + 12, 1)),
                control: CGPoint(
                    x: (start.x + end.x) / 2 + HandDrawn.wobble(side + 16, 1.5),
                    y: (start.y + end.y) / 2 + HandDrawn.wobble(side + 20, 1.5)
                )
            )
        }
        return path
    }
}

/// A curved arrow pointing down and a little to the right.
struct HandDrawnArrow: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let tip = CGPoint(x: rect.maxX - rect.width * 0.25, y: rect.maxY)
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.15, y: rect.minY))
        path.addQuadCurve(to: tip, control: CGPoint(x: rect.minX + rect.width * 0.1, y: rect.minY + rect.height * 0.75))
        path.move(to: CGPoint(x: tip.x - rect.width * 0.34, y: tip.y - rect.height * 0.02))
        path.addLine(to: tip)
        path.addLine(to: CGPoint(x: tip.x - rect.width * 0.14, y: tip.y - rect.height * 0.4))
        return path
    }
}

/// A pen stroke across the width, slightly uneven.
struct HandDrawnStroke: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.midY),
            control1: CGPoint(x: rect.minX + rect.width * 0.3, y: rect.midY - 1.5),
            control2: CGPoint(x: rect.minX + rect.width * 0.7, y: rect.midY + 1.5)
        )
        return path
    }
}

/// How far along something is, drawn as a pen stroke.
struct HandDrawnProgressLine: View {
    let fraction: Double
    let color: Color

    var body: some View {
        let style = StrokeStyle(lineWidth: 5, lineCap: .round)
        ZStack {
            HandDrawnStroke().stroke(Color.white.opacity(0.1), style: style)
            HandDrawnStroke()
                .trim(from: 0, to: CGFloat(max(0, min(1, fraction))))
                .stroke(color, style: style)
                // A round line cap would otherwise show as a dot at nothing
                .opacity(fraction > 0 ? 1 : 0)
        }
        .padding(.horizontal, 3)
        .frame(height: 6)
    }
}

// MARK: - The arrow with a face

/// What the arrow's eyes say.
enum BuddyMood {
    case neutral
    case surprised
    case lookingUp
    case lookingDown
    case happy
}

/// The arrow's outline on a square, its tip at the top left.
private struct BuddyArrowShape: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x / 100 * rect.width, y: rect.minY + y / 100 * rect.height)
        }
        var path = Path()
        path.move(to: point(5, 4))
        path.addQuadCurve(to: point(96, 43), control: point(50, 19))
        path.addQuadCurve(to: point(57, 55), control: point(76, 48))
        path.addQuadCurve(to: point(39, 96), control: point(49, 74))
        path.addQuadCurve(to: point(5, 4), control: point(19, 52))
        path.closeSubpath()
        return path
    }
}

/// The arrow in the user's color, with eyes that show what Nudge is doing.
struct NudgeBuddyView: View {
    let color: Color
    var mood: BuddyMood = .neutral
    let size: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            BuddyArrowShape()
                .fill(color)
            BuddyArrowShape()
                .stroke(DS.Colors.chalkWhite, style: StrokeStyle(lineWidth: max(1, size * 0.045), lineJoin: .round))
            eye(atX: 0.31, y: 0.27)
            eye(atX: 0.53, y: 0.36)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func eye(atX x: CGFloat, y: CGFloat) -> some View {
        let diameter = size * (mood == .surprised ? 0.25 : 0.2)
        return Group {
            if mood == .happy {
                // Closed in a smile
                Circle()
                    .trim(from: 0.5, to: 1)
                    .stroke(Color.white, style: StrokeStyle(lineWidth: max(1, size * 0.06), lineCap: .round))
            } else {
                Circle()
                    .fill(Color.white)
                    .overlay(
                        Circle()
                            .fill(Color.black)
                            .frame(width: diameter * 0.55, height: diameter * 0.55)
                            .offset(pupilOffset(eyeDiameter: diameter))
                    )
            }
        }
        .frame(width: diameter, height: diameter)
        .position(x: x * size, y: y * size)
    }

    private func pupilOffset(eyeDiameter: CGFloat) -> CGSize {
        switch mood {
        case .lookingUp: return CGSize(width: eyeDiameter * 0.18, height: -eyeDiameter * 0.18)
        case .lookingDown: return CGSize(width: 0, height: eyeDiameter * 0.22)
        case .neutral, .surprised, .happy: return CGSize(width: eyeDiameter * 0.14, height: eyeDiameter * 0.14)
        }
    }
}

// MARK: - Notch scribbles

/// The moving pen mark for what Nudge is doing, one kind for each state.
struct NotchScribble: View {
    let activity: NotchActivity
    /// While the keys are down, dictating shows a waveform, and writing afterwards.
    let isHoldingToDictate: Bool
    let audioPowerLevel: CGFloat

    @Environment(\.accessibilityReduceMotion) private var isReduceMotionOn
    /// Draws the tick once, when something has just been done.
    @State private var tickProgress: CGFloat = 0

    private static let size = CGSize(width: 44, height: 18)
    private let strokeStyle = StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)

    var body: some View {
        Group {
            switch activity {
            case .copied, .pasted, .typed:
                HandDrawnTick()
                    .trim(from: 0, to: isReduceMotionOn ? 1 : tickProgress)
                    .stroke(activity.color, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                    .frame(width: 18, height: 14)
                    .onAppear {
                        withAnimation(.easeOut(duration: 0.35).delay(0.1)) { tickProgress = 1 }
                    }
            case .walkthrough:
                EmptyView()
            case .listening, .thinking, .speaking, .dictating:
                TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: isReduceMotionOn)) { timelineContext in
                    let time = isReduceMotionOn ? 0 : timelineContext.date.timeIntervalSinceReferenceDate
                    scribble(at: time)
                }
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    @ViewBuilder
    private func scribble(at time: TimeInterval) -> some View {
        switch activity {
        case .listening:
            waveform(at: time)
        case .dictating:
            if isHoldingToDictate {
                waveform(at: time)
            } else {
                // Written out again and again
                writing
                    .trim(from: 0, to: CGFloat(time.truncatingRemainder(dividingBy: 1.2) / 1.2))
                    .stroke(activity.color, style: strokeStyle)
            }
        case .thinking:
            // Loops that keep going round, the way one doodles while thinking
            let progress = CGFloat(time.truncatingRemainder(dividingBy: 1.8) / 1.8)
            loops
                .trim(from: max(0, progress * 1.6 - 0.6), to: min(1, progress * 1.6))
                .stroke(activity.color, style: strokeStyle)
        default:
            wave(at: time)
                .stroke(activity.color, style: strokeStyle)
        }
    }

    /// Spikes as tall as the voice is loud.
    private func waveform(at time: TimeInterval) -> some View {
        let loudness = max(0.18, min(1, audioPowerLevel * 3.5))
        var path = Path()
        let spikeCount = 11
        path.move(to: CGPoint(x: 0, y: Self.size.height / 2))
        for spike in 1...spikeCount {
            let x = CGFloat(spike) / CGFloat(spikeCount + 1) * Self.size.width
            let direction: CGFloat = spike.isMultiple(of: 2) ? 1 : -1
            let height = Self.size.height / 2 * loudness * (0.45 + 0.55 * CGFloat(abs(sin(time * 8 + Double(spike) * 1.7))))
            path.addLine(to: CGPoint(x: x, y: Self.size.height / 2 + direction * height))
        }
        path.addLine(to: CGPoint(x: Self.size.width, y: Self.size.height / 2))
        return path.stroke(activity.color, style: strokeStyle)
    }

    /// A rolling line, for the voice, which reports no loudness.
    private func wave(at time: TimeInterval) -> Path {
        var path = Path()
        let stepCount = 40
        for step in 0...stepCount {
            let fraction = Double(step) / Double(stepCount)
            // Still at both ends
            let swell = sin(fraction * .pi)
            let point = CGPoint(
                x: CGFloat(fraction) * Self.size.width,
                y: Self.size.height / 2 + CGFloat(sin(fraction * 18 - time * 9) * swell) * Self.size.height * 0.36
            )
            if step == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        return path
    }

    private var loops: Path {
        var path = Path()
        let stepCount = 90
        for step in 0...stepCount {
            let fraction = Double(step) / Double(stepCount)
            let angle = fraction * .pi * 10
            let point = CGPoint(
                x: 5 + CGFloat(fraction) * (Self.size.width - 10) + CGFloat(cos(angle)) * 5,
                y: Self.size.height / 2 + CGFloat(sin(angle)) * Self.size.height * 0.34
            )
            if step == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        return path
    }

    private var writing: Path {
        var path = Path()
        path.move(to: CGPoint(x: 1, y: Self.size.height * 0.65))
        for bump in 0..<6 {
            let startX = 1 + CGFloat(bump) * 7
            path.addQuadCurve(
                to: CGPoint(x: startX + 7, y: Self.size.height * 0.65),
                control: CGPoint(x: startX + 3, y: bump.isMultiple(of: 2) ? 0 : Self.size.height * 0.2)
            )
        }
        return path
    }
}
