//
//  Model3DView.swift
//  Nudge
//
//  The inside of a 3D model's window: the lit scene, which can be turned by
//  dragging, and the name of the part that was clicked.
//

import AppKit
import Combine
import SceneKit
import SwiftUI

/// The scene one model is shown in. SceneKit only redraws it when something
/// changes, so a model left open costs next to nothing.
@MainActor
final class Model3DStage {
    let scene = SCNScene()
    let cameraNode = SCNNode()
    /// Holds the parts, and is scaled so that any model fills the same space.
    let modelNode = SCNNode()
    private var highlightedName: String?

    init() {
        scene.rootNode.addChildNode(modelNode)

        let camera = SCNCamera()
        camera.fieldOfView = 34
        camera.zNear = 0.05
        camera.zFar = 100
        // Rolls bright colors off softly instead of clipping them, as film does
        camera.wantsHDR = true
        camera.wantsExposureAdaptation = false
        camera.screenSpaceAmbientOcclusionIntensity = 1.1
        camera.screenSpaceAmbientOcclusionRadius = 0.12
        cameraNode.camera = camera
        // Slightly above and to the right, which shows three sides at once
        cameraNode.position = SCNVector3(2.0, 1.55, 3.4)
        cameraNode.look(at: SCNVector3Zero)
        scene.rootNode.addChildNode(cameraNode)

        scene.lightingEnvironment.contents = Self.softStudioImage()
        scene.lightingEnvironment.intensity = 1.1

        let keyLight = SCNLight()
        keyLight.type = .directional
        keyLight.intensity = 750
        keyLight.castsShadow = true
        keyLight.shadowColor = NSColor(white: 0, alpha: 0.45)
        keyLight.shadowRadius = 4
        keyLight.shadowSampleCount = 8
        keyLight.shadowMapSize = CGSize(width: 2048, height: 2048)
        keyLight.orthographicScale = 2
        keyLight.zNear = 0.1
        keyLight.zFar = 20
        let keyLightNode = SCNNode()
        keyLightNode.light = keyLight
        keyLightNode.position = SCNVector3(-2, 4, 3)
        keyLightNode.look(at: SCNVector3Zero)
        scene.rootNode.addChildNode(keyLightNode)
    }

    /// Bright above, dim below, which is enough to give surfaces their shape.
    private static func softStudioImage() -> NSImage {
        NSImage(size: NSSize(width: 256, height: 128), flipped: false) { bounds in
            NSGradient(colors: [
                NSColor(white: 0.12, alpha: 1),
                NSColor(white: 0.45, alpha: 1),
                NSColor(white: 0.95, alpha: 1)
            ])?.draw(in: bounds, angle: 90)
            return true
        }
    }

    func add(_ part: Model3DPart, isAnimated: Bool) {
        let partNode = Model3DGeometry.node(for: part)
        modelNode.addChildNode(partNode)
        if isAnimated {
            partNode.opacity = 0
            partNode.runAction(.fadeIn(duration: 0.25))
        }
        if part.name == highlightedName {
            highlight(part.name)
        }
        fitModelToView(isAnimated: isAnimated)
    }

    func removeAllParts() {
        modelNode.childNodes.forEach { $0.removeFromParentNode() }
    }

    /// Centers the model and sizes it to the view. The camera stays where it
    /// is, so a view the user has turned is not thrown away.
    private func fitModelToView(isAnimated: Bool) {
        var lowest = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var highest = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        for partNode in modelNode.childNodes {
            for corner in Self.boxCorners(of: partNode) {
                lowest = simd_min(lowest, corner)
                highest = simd_max(highest, corner)
            }
        }
        guard lowest.x <= highest.x else { return }

        let center = (lowest + highest) / 2
        let radius = max(simd_length(highest - lowest) / 2, 0.000001)
        SCNTransaction.begin()
        SCNTransaction.animationDuration = isAnimated ? 0.3 : 0
        modelNode.simdScale = SIMD3(repeating: 1.15 / radius)
        modelNode.simdPosition = -center * (1.15 / radius)
        SCNTransaction.commit()
    }

    /// The corners of the space a part and its pieces take up, in the model's
    /// own units.
    private static func boxCorners(of partNode: SCNNode) -> [SIMD3<Float>] {
        var corners: [SIMD3<Float>] = []
        partNode.enumerateHierarchy { node, _ in
            guard node.geometry != nil else { return }
            let (low, high) = node.boundingBox
            for x in [low.x, high.x] {
                for y in [low.y, high.y] {
                    for z in [low.z, high.z] {
                        let corner = node.simdConvertPosition(SIMD3(Float(x), Float(y), Float(z)), to: partNode.parent)
                        corners.append(corner)
                    }
                }
            }
        }
        return corners
    }

    /// The part names and where the middle of each is, in the scene. Several
    /// shapes with one name count as one part.
    func namedPartCenters() -> [(name: String, center: SIMD3<Float>)] {
        var names: [String] = []
        var cornersByName: [String: [SIMD3<Float>]] = [:]
        for partNode in modelNode.childNodes {
            guard let name = partNode.name else { continue }
            if cornersByName[name] == nil { names.append(name) }
            cornersByName[name, default: []] += Self.boxCorners(of: partNode)
        }
        return names.compactMap { name in
            guard let corners = cornersByName[name], let first = corners.first else { return nil }
            let lowest = corners.reduce(first, simd_min)
            let highest = corners.reduce(first, simd_max)
            return (name, modelNode.simdConvertPosition((lowest + highest) / 2, to: nil))
        }
    }

    /// Makes every shape with this name glow, and no other.
    func highlight(_ name: String?) {
        highlightedName = name
        for partNode in modelNode.childNodes {
            let glow = partNode.name == name ? NSColor(srgbRed: 0.45, green: 0.36, blue: 0.05, alpha: 1) : NSColor.black
            partNode.enumerateHierarchy { node, _ in
                node.geometry?.materials.forEach { $0.emission.contents = glow }
            }
        }
    }

    /// The name of the part a piece of the scene belongs to.
    func partName(containing node: SCNNode) -> String? {
        var candidate: SCNNode? = node
        while let current = candidate {
            if current.parent === modelNode { return current.name }
            candidate = current.parent
        }
        return nil
    }
}

/// Turns with a drag, zooms with a scroll and reports clicks on parts, also
/// while another app is the active one.
final class Model3DSceneView: SCNView {
    var onClickPart: ((SCNNode?) -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @objc func clicked(_ recognizer: NSClickGestureRecognizer) {
        let location = recognizer.location(in: self)
        onClickPart?(hitTest(location, options: nil).first?.node)
    }

    static func make(stage: Model3DStage) -> Model3DSceneView {
        let sceneView = Model3DSceneView(frame: .zero)
        sceneView.scene = stage.scene
        sceneView.pointOfView = stage.cameraNode
        sceneView.allowsCameraControl = true
        sceneView.defaultCameraController.interactionMode = .orbitTurntable
        sceneView.backgroundColor = NSColor(DS.Colors.panelCard)
        sceneView.antialiasingMode = .multisampling4X
        sceneView.addGestureRecognizer(NSClickGestureRecognizer(target: sceneView, action: #selector(clicked(_:))))
        return sceneView
    }
}

/// What the window says around the model.
@MainActor
final class Model3DWindowState: ObservableObject {
    @Published var title: String
    /// Shown while the model is being built, or when it could not be.
    @Published var statusText: String?
    @Published var selectedPartName: String?
    /// The part being talked about, which is not one the user clicked.
    @Published var guidedPartName: String?
    let explanationProgress = ExplanationProgress()

    init(title: String) {
        self.title = title
    }
}

private struct Model3DSceneRepresentable: NSViewRepresentable {
    let sceneView: Model3DSceneView

    func makeNSView(context: Context) -> Model3DSceneView { sceneView }

    func updateNSView(_ nsView: Model3DSceneView, context: Context) {}
}

struct Model3DView: View {
    @ObservedObject var state: Model3DWindowState
    let sceneView: Model3DSceneView
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Model3DSceneRepresentable(sceneView: sceneView)
                .overlay(alignment: .bottom) { selectedPartLabel }
        }
        .background(DS.Colors.panelCard)
        .clipShape(RoundedRectangle(cornerRadius: DS.CornerRadius.large))
        .overlay(
            RoundedRectangle(cornerRadius: DS.CornerRadius.large)
                .strokeBorder(DS.Colors.borderSubtle, lineWidth: 1)
        )
    }

    private var header: some View {
        ZStack {
            // Dragging the title bar moves the window; dragging below turns the model
            WindowDragArea()
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(state.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(DS.Colors.textPrimary)
                        .lineLimit(1)
                    Text(state.statusText ?? "drag to turn · scroll to zoom · click a part")
                        .font(.system(size: 10))
                        .foregroundColor(DS.Colors.textSecondary)
                        .lineLimit(1)
                }
                .allowsHitTesting(false)
                Spacer(minLength: 0)
                    .allowsHitTesting(false)
                closeButton
            }
            .padding(.horizontal, 12)
        }
        .frame(height: 42)
        .overlay(alignment: .bottom) {
            ExplanationProgressLine(progress: state.explanationProgress, trackColor: Color.white.opacity(0.12))
                .padding(.horizontal, 12)
        }
    }

    private var closeButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(DS.Colors.textPrimary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.white.opacity(0.12)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .accessibilityLabel("Close 3D model")
    }

    @ViewBuilder
    private var selectedPartLabel: some View {
        if let namedPart = state.guidedPartName ?? state.selectedPartName {
            Text(namedPart)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(DS.Colors.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.black.opacity(0.7)))
                .padding(.bottom, 10)
                .allowsHitTesting(false)
        }
    }
}
