//
//  Model3DWindow.swift
//  Nudge
//
//  Opens, builds, updates and closes the 3D model windows. They float like the
//  chalkboards: they can be moved and take no focus from the app being used.
//

import AppKit
import SceneKit
import SwiftUI

@MainActor
final class Model3DWindowManager {
    /// Asks for the parts of a model. Calls `onTextChunk` with everything
    /// received so far, and returns why the reply ended.
    typealias PartWriter = (
        _ userPrompt: String,
        _ onTextChunk: @escaping @MainActor @Sendable (String) -> Void
    ) async throws -> (text: String, stopReason: String?)

    /// A model that is up.
    private final class OpenModel {
        let panel = FloatingPanel.make()
        let stage = Model3DStage()
        let sceneView: Model3DSceneView
        let state: Model3DWindowState
        /// The parts as written, so they can be saved and changed later.
        var partLines: [String] = []
        var buildTask: Task<Void, Never>?

        init(title: String) {
            state = Model3DWindowState(title: title)
            sceneView = Model3DSceneView.make(stage: stage)
        }

        var title: String { state.title }
        var isBuilding: Bool { buildTask != nil }
    }

    /// How far one build has got through its reply.
    private final class BuildProgress {
        var readLineCount = 0
        var partLines: [String] = []
    }

    /// The models on screen, oldest first.
    private var openModels: [OpenModel] = []
    var panels: [NSPanel] { openModels.map(\.panel) }
    var writeParts: PartWriter?
    /// Called when what should be saved changes: a model finished, or was closed
    /// by the user.
    var onModelsChanged: (() -> Void)?

    private let maximumModelCount = 3
    private let maximumPartCount = 220
    private let windowSizes = [CGSize(width: 500, height: 450), CGSize(width: 400, height: 370)]

    // MARK: - Marking parts

    var isBuildingAny: Bool { openModels.contains(where: \.isBuilding) }

    /// Where the middle of a named part is, in AppKit screen coordinates, as a
    /// small square. The newest model is looked at first.
    func screenFrame(ofPartNamed name: String, isExactOnly: Bool) -> CGRect? {
        for model in openModels.reversed() {
            let parts = model.stage.namedPartCenters()
            guard let part = parts.first(where: { GuideText.isSameName($0.name, name) })
                    ?? (isExactOnly ? nil : parts.first { GuideText.isLooselySameName($0.name, name) }) else { continue }
            let projected = model.sceneView.projectPoint(SCNVector3(part.center.x, part.center.y, part.center.z))
            let viewPoint = NSPoint(x: CGFloat(projected.x), y: CGFloat(projected.y))
            let screenPoint = model.panel.convertPoint(toScreen: model.sceneView.convert(viewPoint, to: nil))
            return CGRect(x: screenPoint.x - 22, y: screenPoint.y - 22, width: 44, height: 44)
        }
        return nil
    }

    /// The window of the model with this title.
    func windowFrame(titled title: String) -> CGRect? {
        openModels.last { GuideText.isLooselySameName($0.title, title) }?.panel.frame
    }

    /// Lights up the part being talked about. With nil, the part the user had
    /// clicked is lit again.
    func highlightGuidedPart(named name: String?) {
        for model in openModels {
            let partName = name.flatMap { name in
                let partNames = model.stage.namedPartCenters().map(\.name)
                return partNames.first { GuideText.isSameName($0, name) }
                    ?? partNames.first { GuideText.isLooselySameName($0, name) }
            }
            model.state.guidedPartName = partName
            model.stage.highlight(partName ?? model.state.selectedPartName)
        }
    }

    // MARK: - Showing

    /// Takes down the models the requests close, then builds or changes one for
    /// each request. A request with the title of a model that is up changes it.
    /// - Parameters:
    ///   - keptAreas: What on screen the windows should not cover.
    ///   - otherFrames: Other windows of Nudge's to open beside.
    /// - Returns: The lines of the models this opened or changed.
    @discardableResult
    func show(_ requests: [Model3DRequest], on screen: NSScreen, keptAreas: [CGRect], otherFrames: [CGRect]) -> [ExplanationProgress] {
        var shownProgresses: [ExplanationProgress] = []
        for titleToClose in requests.flatMap(\.titlesToClose) {
            let closesAll = titleToClose.lowercased() == "all"
            openModels
                .filter { closesAll || $0.title.lowercased() == titleToClose.lowercased() }
                .forEach(close)
        }

        for request in requests where request.asksForModel {
            let title = request.title ?? "3D model"
            let model = openModel(titled: title)
                ?? open(title: title, on: screen, keptAreas: keptAreas, otherFrames: otherFrames)
            if !request.writtenParts.isEmpty {
                replaceParts(of: model, with: request.writtenPartLines)
            } else if let buildDescription = request.buildDescription {
                build(model, from: buildDescription)
            }
            shownProgresses.append(model.state.explanationProgress)
        }
        NudgeLog.record("3D models up: \(openModels.count)")
        return shownProgresses
    }

    func progresses(ofModelsContaining points: [CGPoint]) -> [ExplanationProgress] {
        openModels
            .filter { model in points.contains { model.panel.frame.contains($0) } }
            .map(\.state.explanationProgress)
    }

    /// Puts a saved model back up, finished.
    func restore(savedText: String, on screen: NSScreen, otherFrames: [CGRect]) {
        let lines = savedText.split(separator: "\n").map(String.init)
        guard let titleLine = lines.first, let title = ChalkboardContent.value(of: "title", in: titleLine) else { return }
        let model = openModel(titled: title)
            ?? open(title: title, on: screen, keptAreas: [], otherFrames: otherFrames)
        replaceParts(of: model, with: Array(lines.dropFirst()))
    }

    /// The models worth keeping with the chat.
    var savedTexts: [String] {
        openModels.filter { !$0.partLines.isEmpty }.map { model in
            (["title: " + model.title] + model.partLines).joined(separator: "\n")
        }
    }

    static func title(ofSavedText savedText: String) -> String? {
        savedText.split(separator: "\n").first.flatMap { ChalkboardContent.value(of: "title", in: String($0)) }
    }

    private func openModel(titled title: String) -> OpenModel? {
        openModels.first { $0.title.lowercased() == title.lowercased() }
    }

    private func open(title: String, on screen: NSScreen, keptAreas: [CGRect], otherFrames: [CGRect]) -> OpenModel {
        while openModels.count >= maximumModelCount {
            close(openModels[0])
        }
        let model = OpenModel(title: title)
        let placement = ChalkboardPlacer.place(
            boardSizes: windowSizes,
            screenArea: screen.visibleFrame,
            otherScreenAreas: NSScreen.screens.filter { $0 != screen }.map(\.visibleFrame),
            keptAreas: keptAreas + otherFrames + openModels.map(\.panel.frame)
        )
        model.panel.setFrame(placement.frame, display: false)
        model.panel.hasShadow = true
        model.panel.setHostedContent(FloatingPanelHostingView(rootView: AnyView(Model3DView(
            state: model.state,
            sceneView: model.sceneView,
            onClose: { [weak self, weak model] in
                guard let model else { return }
                self?.closeForUser(model)
            }
        ))))
        model.panel.onEscape = { [weak self, weak model] in
            guard let model else { return }
            self?.closeForUser(model)
        }
        model.sceneView.onClickPart = { [weak model] clickedNode in
            guard let model else { return }
            let partName = clickedNode.flatMap { model.stage.partName(containing: $0) }
            model.state.selectedPartName = partName
            model.stage.highlight(partName)
        }
        openModels.append(model)
        model.panel.orderFrontRegardless()
        return model
    }

    // MARK: - Building

    /// Shows parts that need no building, such as a math surface or a saved model.
    private func replaceParts(of model: OpenModel, with partLines: [String]) {
        model.buildTask?.cancel()
        model.buildTask = nil
        model.stage.removeAllParts()
        model.partLines = []
        model.state.statusText = nil
        model.state.selectedPartName = nil
        model.stage.highlight(nil)
        for line in partLines.prefix(maximumPartCount) {
            guard let part = Model3DPart(line: line) else { continue }
            model.stage.add(part, isAnimated: false)
            model.partLines.append(line)
        }
    }

    /// Asks for the parts and adds each one as its line arrives. A model being
    /// changed stays as it was until the first new part is here.
    private func build(_ model: OpenModel, from buildDescription: String) {
        model.buildTask?.cancel()
        let userPrompt = Model3DBuilder.request(
            title: model.title,
            buildDescription: buildDescription,
            currentPartLines: model.partLines
        )
        model.state.statusText = model.partLines.isEmpty ? "building…" : "changing it…"

        let progress = BuildProgress()
        model.buildTask = Task { [weak self, weak model] in
            let startDate = Date()
            var statusWhenDone: String?
            do {
                guard let writeParts = self?.writeParts else { return }
                let reply = try await writeParts(userPrompt) { partialText in
                    guard let self, let model else { return }
                    self.addArrivedParts(from: partialText, isComplete: false, to: model, progress: progress)
                }
                guard !Task.isCancelled, let self, let model else { return }
                self.addArrivedParts(from: reply.text, isComplete: true, to: model, progress: progress)
                if progress.partLines.isEmpty {
                    statusWhenDone = "couldn't build that one. try asking again."
                } else if reply.stopReason != "end_turn" {
                    statusWhenDone = "stopped early, so some parts are missing."
                }
                NudgeLog.record("3D model: \(progress.partLines.count) parts in \(String(format: "%.1f", Date().timeIntervalSince(startDate)))s, ended \(reply.stopReason ?? "unknown")")
            } catch {
                guard !Task.isCancelled else { return }
                statusWhenDone = "couldn't build it. check your connection and Anthropic key."
                NudgeLog.record("ERROR building a 3D model: \(String(error.localizedDescription.prefix(300)))")
            }

            guard let self, let model else { return }
            model.state.statusText = statusWhenDone
            model.buildTask = nil
            self.onModelsChanged?()
        }
    }

    /// Adds the parts on the lines not read yet. The last line is left alone
    /// until the reply has ended, as it may be half written.
    private func addArrivedParts(from replyText: String, isComplete: Bool, to model: OpenModel, progress: BuildProgress) {
        guard !Task.isCancelled else { return }
        let lines = replyText.split(separator: "\n", omittingEmptySubsequences: false)
        let completeLineCount = isComplete ? lines.count : lines.count - 1
        guard completeLineCount > progress.readLineCount else { return }

        for rawLine in lines[progress.readLineCount..<completeLineCount] {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard progress.partLines.count < maximumPartCount, let part = Model3DPart(line: line) else { continue }
            if progress.partLines.isEmpty {
                model.stage.removeAllParts()
                model.state.selectedPartName = nil
                model.stage.highlight(nil)
            }
            progress.partLines.append(line)
            model.partLines = progress.partLines
            model.stage.add(part, isAnimated: true)
            model.state.statusText = "building… \(progress.partLines.count) parts"
        }
        progress.readLineCount = completeLineCount
    }

    // MARK: - Closing

    func closeAll() {
        openModels.forEach(close)
    }

    private func closeForUser(_ model: OpenModel) {
        close(model)
        onModelsChanged?()
    }

    private func close(_ model: OpenModel) {
        model.buildTask?.cancel()
        model.buildTask = nil
        model.panel.orderOut(nil)
        model.panel.contentView = nil
        openModels.removeAll { $0 === model }
    }

    // MARK: - What Claude Is Told

    /// The frames of the models that have one of these points on them.
    func frames(containingAnyOf screenPoints: [CGPoint]) -> [CGRect] {
        openModels.map(\.panel.frame).filter { frame in screenPoints.contains { frame.contains($0) } }
    }

    /// What is up and where its parts are in the screenshots, or nil when no
    /// model is up.
    func descriptionForClaude(in screenCaptures: [CompanionScreenCapture]) -> String? {
        guard !openModels.isEmpty else { return nil }
        let descriptions = openModels.map { model in
            var lines = ["model: \(model.title)\(model.isBuilding ? " (still being built)" : "")"]
            let parts = partPositions(of: model, in: screenCaptures)
            if !parts.isEmpty {
                lines.append("its parts and where their middles are now, in screenshot pixels: " + parts.joined(separator: "; "))
            }
            if let selectedPartName = model.state.selectedPartName {
                lines.append("they clicked the part called \"\(selectedPartName)\", so \"this\" or \"that part\" means it.")
            }
            return lines.joined(separator: "\n")
        }
        return "3d models that are up, which they can drag to turn:\n\n" + descriptions.joined(separator: "\n\n")
    }

    private func partPositions(of model: OpenModel, in screenCaptures: [CompanionScreenCapture]) -> [String] {
        // Past this many the list costs more than it helps
        let maximumListedPartCount = 25
        return model.stage.namedPartCenters().prefix(maximumListedPartCount).compactMap { part in
            let projected = model.sceneView.projectPoint(SCNVector3(part.center.x, part.center.y, part.center.z))
            let viewPoint = NSPoint(x: CGFloat(projected.x), y: CGFloat(projected.y))
            let screenPoint = model.panel.convertPoint(toScreen: model.sceneView.convert(viewPoint, to: nil))
            guard let captureIndex = screenCaptures.firstIndex(where: { $0.displayFrame.contains(screenPoint) }) else { return nil }
            let capture = screenCaptures[captureIndex]
            let pixelX = (screenPoint.x - capture.displayFrame.minX) * CGFloat(capture.screenshotWidthInPixels) / capture.displayFrame.width
            let pixelY = (capture.displayFrame.maxY - screenPoint.y) * CGFloat(capture.screenshotHeightInPixels) / capture.displayFrame.height
            let screenNote = screenCaptures.count > 1 ? " on screen\(captureIndex + 1)" : ""
            return "\(part.name) \(Int(pixelX.rounded())),\(Int(pixelY.rounded()))\(screenNote)"
        }
    }
}
