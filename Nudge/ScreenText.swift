//
//  ScreenText.swift
//  Nudge
//
//  Finds words written on the user's screen, so they can be marked as the voice
//  explains them. The screenshot that was sent is read on the Mac.
//

import AppKit
import CoreText
import Vision

/// One word read off a screenshot.
nonisolated struct ScreenWord: Equatable, Sendable {
    /// Lowercase, without punctuation.
    let word: String
    /// In AppKit screen coordinates.
    let frame: CGRect
    let lineNumber: Int
}

nonisolated enum ScreenText {
    static func words(in imageData: Data, displayFrame: CGRect, startingAtLine firstLineNumber: Int = 0) -> [ScreenWord] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        guard (try? VNImageRequestHandler(data: imageData).perform([request])) != nil else { return [] }

        var screenWords: [ScreenWord] = []
        for (lineIndex, observation) in (request.results ?? []).enumerated() {
            guard let line = observation.topCandidates(1).first else { continue }
            for writtenWord in line.string.split(whereSeparator: \.isWhitespace) {
                // Boxes and screens both count up from the bottom left
                guard let box = try? line.boundingBox(for: writtenWord.startIndex..<writtenWord.endIndex)?.boundingBox else {
                    continue
                }
                let frame = CGRect(
                    x: displayFrame.minX + box.minX * displayFrame.width,
                    y: displayFrame.minY + box.minY * displayFrame.height,
                    width: box.width * displayFrame.width,
                    height: box.height * displayFrame.height
                )
                for word in GuideText.words(in: String(writtenWord)) {
                    screenWords.append(ScreenWord(word: word, frame: frame, lineNumber: firstLineNumber + lineIndex))
                }
            }
        }
        return screenWords
    }

    /// The first read after the app is rebuilt takes about a minute while macOS
    /// gets the recognizer ready, so one is made at launch.
    static func prepareRecognizer() {
        guard let context = CGContext(
            data: nil, width: 320, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 60))
        // Words to read, as with none the part that reads them is never loaded
        context.textPosition = CGPoint(x: 12, y: 22)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(
            string: "getting ready to read",
            attributes: [.font: NSFont.systemFont(ofSize: 20), .foregroundColor: NSColor.black]
        )), context)

        guard let image = context.makeImage() else { return }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        try? VNImageRequestHandler(cgImage: image).perform([request])
    }

    /// Where a phrase is written: one frame for each line it runs over, or none
    /// when it is not there.
    static func lineFrames(of phrase: String, in screenWords: [ScreenWord]) -> [CGRect] {
        let phraseWords = GuideText.words(in: phrase)
        guard !phraseWords.isEmpty, screenWords.count >= phraseWords.count else { return [] }

        // Reading a screen is not perfect, so a longer phrase may have a word wrong
        var fewestMisses = phraseWords.count / 5 + 1
        var bestStart: Int?
        for start in 0...(screenWords.count - phraseWords.count) where fewestMisses > 0 {
            let misses = phraseWords.indices.count { screenWords[start + $0].word != phraseWords[$0] }
            if misses < fewestMisses {
                fewestMisses = misses
                bestStart = start
            }
        }
        guard let bestStart else { return [] }

        var lineFrames: [CGRect] = []
        var lineNumber: Int?
        for screenWord in screenWords[bestStart..<bestStart + phraseWords.count] {
            if screenWord.lineNumber == lineNumber {
                lineFrames[lineFrames.count - 1] = lineFrames[lineFrames.count - 1].union(screenWord.frame)
            } else {
                lineFrames.append(screenWord.frame)
                lineNumber = screenWord.lineNumber
            }
        }
        return lineFrames
    }
}

/// Looks up what a reply marks on the user's screen, for as long as the screen
/// still looks as it did when the screenshot was taken.
@MainActor
final class ScreenTextFinder {
    private var screenWords: [ScreenWord] = []
    private var readingTask: Task<Void, Never>?
    private var isReading = false
    private var hasScreenMoved = false
    private var movementMonitor: Any?

    /// Called as the screenshot is taken. A click or scroll in another app after
    /// that moves the writing out from under any mark.
    func startWatchingForMovement() {
        stop()
        movementMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.hasScreenMoved = true
            }
        }
    }

    func read(_ screenCaptures: [CompanionScreenCapture]) {
        // The cursor's screen comes first, so a phrase on two is marked there
        let screenshots = screenCaptures
            .sorted { $0.isCursorScreen && !$1.isCursorScreen }
            .map { (imageData: $0.imageData, displayFrame: $0.displayFrame) }
        isReading = true
        readingTask = Task {
            let startDate = Date()
            let words = await Task.detached(priority: .userInitiated) {
                var words: [ScreenWord] = []
                for screenshot in screenshots {
                    words += ScreenText.words(
                        in: screenshot.imageData,
                        displayFrame: screenshot.displayFrame,
                        startingAtLine: (words.last?.lineNumber ?? -1) + 1
                    )
                }
                return words
            }.value
            guard !Task.isCancelled else { return }
            screenWords = words
            isReading = false
            // How many and how long only, never what they say
            NudgeLog.record("read \(words.count) words off the screen in \(String(format: "%.1f", Date().timeIntervalSince(startDate)))s")
        }
    }

    func lookUp(_ phrase: String) -> GuideLookup {
        if hasScreenMoved { return .missing }
        if isReading { return .notYet }
        let lineFrames = ScreenText.lineFrames(of: phrase, in: screenWords)
        guard let firstLineFrame = lineFrames.first else { return .missing }
        let wholeFrame = lineFrames.reduce(firstLineFrame) { $0.union($1) }
        return .found(GuideTarget(frame: wholeFrame, shape: .screenText, lineFrames: lineFrames))
    }

    func stop() {
        readingTask?.cancel()
        readingTask = nil
        isReading = false
        screenWords = []
        hasScreenMoved = false
        if let movementMonitor {
            NSEvent.removeMonitor(movementMonitor)
            self.movementMonitor = nil
        }
    }
}
