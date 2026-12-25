//
//  ScreenTrace.swift
//  Nudge
//
//  Circle, then ask: while the push-to-talk keys are held, the path the mouse
//  pointer takes is shown as a line, and drawn onto the screenshot sent with the
//  question, so "what is this?" has something to refer to. Moving is enough; a
//  click would also reach whatever is under the pointer.
//

import AppKit
import Combine
import SwiftUI

/// The path of the mouse pointer during one push-to-talk, in AppKit screen
/// coordinates (bottom-left origin).
struct ScreenTrace {
    let id = UUID()
    private(set) var points: [CGPoint] = []
    private(set) var length: CGFloat = 0

    /// A hand resting on the mouse moves it a little while talking, so only a
    /// path this long and this wide or tall counts as something traced.
    static let minimumLength: CGFloat = 150
    static let minimumExtent: CGFloat = 40

    private static let minimumDistanceBetweenPoints: CGFloat = 3
    /// Plenty for anything circled on purpose, and it bounds a long, restless one.
    private static let maximumPointCount = 2000

    var isDeliberate: Bool {
        let bounds = Self.bounds(of: points)
        return length >= Self.minimumLength
            && max(bounds.width, bounds.height) >= Self.minimumExtent
    }

    mutating func add(_ point: CGPoint) {
        if let lastPoint = points.last {
            let distanceFromLastPoint = hypot(point.x - lastPoint.x, point.y - lastPoint.y)
            guard distanceFromLastPoint >= Self.minimumDistanceBetweenPoints else { return }
            length += distanceFromLastPoint
        }
        points.append(point)
        if points.count > Self.maximumPointCount {
            points.removeFirst(points.count - Self.maximumPointCount)
        }
    }

    /// The unbroken stretches of the path that are on one display.
    func strokes(on displayFrame: CGRect) -> [[CGPoint]] {
        var strokes: [[CGPoint]] = []
        var currentStroke: [CGPoint] = []
        for point in points {
            if displayFrame.contains(point) {
                currentStroke.append(point)
            } else if !currentStroke.isEmpty {
                strokes.append(currentStroke)
                currentStroke = []
            }
        }
        if !currentStroke.isEmpty {
            strokes.append(currentStroke)
        }
        return strokes.filter { $0.count > 1 }
    }

    /// Draws the part of the path on one display onto that display's screenshot.
    /// Returns nil when none of it is there. `coveredPixels` is the box around
    /// the line in the screenshot's pixels, with a top-left origin as Claude
    /// counts them.
    func drawn(
        onScreenshot imageData: Data,
        displayFrame: CGRect,
        lineColor: NSColor
    ) -> (imageData: Data, coveredPixels: CGRect)? {
        let strokesOnDisplay = strokes(on: displayFrame)
        guard !strokesOnDisplay.isEmpty,
              let screenshot = NSBitmapImageRep(data: imageData)?.cgImage,
              let context = CGContext(
                data: nil,
                width: screenshot.width,
                height: screenshot.height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else { return nil }

        let pixelWidth = CGFloat(screenshot.width)
        let pixelHeight = CGFloat(screenshot.height)
        context.draw(screenshot, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))

        // The context and AppKit both count from the bottom left, so only scaling is needed
        let pixelStrokes = strokesOnDisplay.map { stroke in
            stroke.map { point in
                CGPoint(
                    x: (point.x - displayFrame.minX) * pixelWidth / displayFrame.width,
                    y: (point.y - displayFrame.minY) * pixelHeight / displayFrame.height
                )
            }
        }

        let path = CGMutablePath()
        for pixelStroke in pixelStrokes {
            path.addLines(between: pixelStroke)
        }
        context.setLineCap(.round)
        context.setLineJoin(.round)
        // A dark edge first, so a light line still shows on a white page. Both
        // are see-through, so what is underneath can still be read.
        for (color, width) in [(NSColor.black.withAlphaComponent(0.3), CGFloat(9)),
                               (lineColor.withAlphaComponent(0.75), CGFloat(6))] {
            context.addPath(path)
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(width)
            context.strokePath()
        }

        guard let tracedImage = context.makeImage(),
              let tracedImageData = NSBitmapImageRep(cgImage: tracedImage)
                .representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else { return nil }

        let bounds = Self.bounds(of: pixelStrokes.flatMap { $0 })
        let coveredPixels = CGRect(
            x: bounds.minX,
            y: pixelHeight - bounds.maxY,
            width: bounds.width,
            height: bounds.height
        ).integral

        return (tracedImageData, coveredPixels)
    }

    private static func bounds(of points: [CGPoint]) -> CGRect {
        guard let firstPoint = points.first else { return .zero }
        return points.dropFirst().reduce(CGRect(origin: firstPoint, size: .zero)) { bounds, point in
            bounds.union(CGRect(origin: point, size: .zero))
        }
    }
}

/// Follows the pointer while the push-to-talk keys are held and keeps the line
/// on screen until the question about it has been answered.
@MainActor
final class ScreenTraceRecorder: ObservableObject {
    @Published private(set) var trace: ScreenTrace?

    private var followPointerTask: Task<Void, Never>?
    private var removeUnaskedTraceTask: Task<Void, Never>?
    private var isTraceBeingAskedAbout = false

    func startTracing() {
        clear()
        trace = ScreenTrace()
        followPointerTask = Task {
            while !Task.isCancelled {
                trace?.add(NSEvent.mouseLocation)
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    /// The keys were released. A trace that turns out to have no question, because
    /// nothing was said, is removed once the dictation is over.
    func stopTracing(isDictationInProgress: @escaping () -> Bool) {
        followPointerTask?.cancel()
        followPointerTask = nil

        guard trace?.isDeliberate == true else {
            trace = nil
            return
        }

        removeUnaskedTraceTask?.cancel()
        removeUnaskedTraceTask = Task {
            repeat {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
            } while isDictationInProgress()

            if !isTraceBeingAskedAbout {
                trace = nil
            }
        }
    }

    /// The trace that goes with the question just spoken, if one was made. It
    /// stays on screen until `clear(_:)`.
    func takeTraceForRequest() -> ScreenTrace? {
        guard let trace, trace.isDeliberate else { return nil }
        isTraceBeingAskedAbout = true
        return trace
    }

    /// Removes this trace, unless a newer one has taken its place.
    func clear(_ finishedTrace: ScreenTrace) {
        guard trace?.id == finishedTrace.id else { return }
        clear()
    }

    func clear() {
        followPointerTask?.cancel()
        followPointerTask = nil
        removeUnaskedTraceTask?.cancel()
        removeUnaskedTraceTask = nil
        isTraceBeingAskedAbout = false
        trace = nil
    }
}

/// The traced line on one display's overlay.
struct ScreenTraceView: View {
    @ObservedObject var recorder: ScreenTraceRecorder
    let screenFrame: CGRect
    let lineColor: Color

    var body: some View {
        ZStack {
            if let trace = recorder.trace, trace.isDeliberate {
                let path = path(for: trace)
                path.stroke(Color.black.opacity(0.25), style: StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .round))
                path.stroke(lineColor.opacity(0.7), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
            }
        }
        .allowsHitTesting(false)
    }

    /// The path in this view's coordinates, which have a top-left origin.
    private func path(for trace: ScreenTrace) -> Path {
        Path { path in
            for stroke in trace.strokes(on: screenFrame) {
                path.addLines(stroke.map { point in
                    CGPoint(x: point.x - screenFrame.minX, y: screenFrame.maxY - point.y)
                })
            }
        }
    }
}
