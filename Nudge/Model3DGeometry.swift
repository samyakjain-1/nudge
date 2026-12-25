//
//  Model3DGeometry.swift
//  Nudge
//
//  Turns a part of a 3D model into a SceneKit node. Edges are rounded and
//  curves are smooth without being asked, which is most of what makes a model
//  built from simple shapes look finished.
//

import AppKit
import SceneKit

enum Model3DGeometry {
    /// How finely curves are cut. Enough to look round in a small window.
    private static let segmentsAround = 40

    static func node(for part: Model3DPart) -> SCNNode {
        // The shape is built around its own middle, then moved into place by a
        // wrapper so that stretching happens before turning
        let shapeNode = shapeNode(for: part)
        shapeNode.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry, geometry.materials.first?.name != vertexColorMaterialName else { return }
            geometry.materials = [material(color: part.color)]
        }

        let stretchNode = SCNNode()
        stretchNode.simdScale = part.stretch
        stretchNode.addChildNode(shapeNode)

        let placedNode = SCNNode()
        placedNode.simdPosition = part.position
        placedNode.simdEulerAngles = part.turnDegrees * (.pi / 180)
        placedNode.addChildNode(stretchNode)
        placedNode.name = part.name
        return placedNode
    }

    private static let vertexColorMaterialName = "colored by height"

    private static func material(color: SIMD3<Float>) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = NSColor(
            srgbRed: CGFloat(color.x),
            green: CGFloat(color.y),
            blue: CGFloat(color.z),
            alpha: 1
        )
        material.roughness.contents = 0.55
        material.metalness.contents = 0.05
        material.isDoubleSided = true
        return material
    }

    private static func shapeNode(for part: Model3DPart) -> SCNNode {
        switch part.shape {
        case .box(let size):
            let smallestSide = min(size.x, size.y, size.z)
            return SCNNode(geometry: SCNBox(
                width: CGFloat(size.x),
                height: CGFloat(size.y),
                length: CGFloat(size.z),
                chamferRadius: CGFloat(smallestSide * 0.12)
            ))

        case .sphere(let radius):
            let sphere = SCNSphere(radius: CGFloat(radius))
            sphere.segmentCount = segmentsAround
            return SCNNode(geometry: sphere)

        case .cylinder(let radius, let height):
            return SCNNode(geometry: spunOutline(roundedOutline(bottomRadius: radius, topRadius: radius, height: height)))

        case .cone(let bottomRadius, let topRadius, let height):
            return SCNNode(geometry: spunOutline(roundedOutline(bottomRadius: bottomRadius, topRadius: topRadius, height: height)))

        case .ring(let radius, let thickness):
            let torus = SCNTorus(ringRadius: CGFloat(radius), pipeRadius: CGFloat(thickness))
            torus.ringSegmentCount = 64
            torus.pipeSegmentCount = 20
            return SCNNode(geometry: torus)

        case .capsule(let radius, let height):
            return SCNNode(geometry: SCNCapsule(capRadius: CGFloat(radius), height: CGFloat(max(height, radius * 2))))

        case .rod(let radius, let start, let end):
            return roundedSweep(through: [start, end], radius: radius)

        case .tube(let radius, let points):
            return roundedSweep(through: smoothed(points), radius: radius)

        case .lathe(let profile):
            return SCNNode(geometry: spunOutline(profile))

        case .extrude(let depth, let outline):
            return extrudedNode(outline: outline, holeRadius: 0, depth: depth)

        case .gear(let radius, let toothCount, let depth):
            return extrudedNode(outline: gearOutline(radius: radius, toothCount: toothCount), holeRadius: radius * 0.2, depth: depth)

        case .spring(let radius, let wireRadius, let coilCount, let start, let end):
            return roundedSweep(
                through: helix(from: start, to: end, radius: radius, coilCount: coilCount),
                radius: wireRadius
            )

        case .surface(let formula, let lowest, let highest):
            return surfaceNode(formula: formula, lowest: lowest, highest: highest)
        }
    }

    // MARK: - Spun Outlines

    /// The side of a cylinder or cone with its two rims rounded off.
    private static func roundedOutline(bottomRadius: Float, topRadius: Float, height: Float) -> [SIMD2<Float>] {
        let halfHeight = height / 2
        let corners: [SIMD2<Float>] = [
            [0, -halfHeight], [bottomRadius, -halfHeight], [topRadius, halfHeight], [0, halfHeight]
        ]
        let rimRadius = min(max(bottomRadius, topRadius), halfHeight) * 0.1

        var outline: [SIMD2<Float>] = [corners[0]]
        for cornerIndex in 1...2 {
            let corner = corners[cornerIndex]
            let towardPrevious = corners[cornerIndex - 1] - corner
            let towardNext = corners[cornerIndex + 1] - corner
            let previousLength = simd_length(towardPrevious)
            let nextLength = simd_length(towardNext)
            // A pointed tip has nothing to round
            guard previousLength > rimRadius * 2, nextLength > rimRadius * 2 else {
                outline.append(corner)
                continue
            }
            let start = corner + towardPrevious / previousLength * rimRadius
            let end = corner + towardNext / nextLength * rimRadius
            for step in 0...4 {
                let share = Float(step) / 4
                // A curve that leaves along one side and arrives along the other
                let firstLeg = start + (corner - start) * share
                let secondLeg = corner + (end - corner) * share
                outline.append(firstLeg + (secondLeg - firstLeg) * share)
            }
        }
        outline.append(corners[3])
        return outline
    }

    /// Spins an outline of (distance from the middle, height) around the upright
    /// axis. Gentle bends are shaded smoothly and sharp corners stay crisp.
    private static func spunOutline(_ writtenOutline: [SIMD2<Float>]) -> SCNGeometry {
        // Which way is outward follows from the direction the outline runs
        var enclosedArea: Float = 0
        for (start, end) in zip(writtenOutline, writtenOutline.dropFirst() + writtenOutline.prefix(1)) {
            enclosedArea += start.x * end.y - end.x * start.y
        }
        let outline = enclosedArea < 0 ? writtenOutline.reversed() : writtenOutline

        let segmentNormals: [SIMD2<Float>] = zip(outline, outline.dropFirst()).map { start, end in
            let direction = end - start
            let normal = SIMD2(direction.y, -direction.x)
            return simd_length(normal) > 0 ? simd_normalize(normal) : [1, 0]
        }

        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [Int32] = []
        let smoothestSharpCorner = cos(Float.pi * 40 / 180)

        for segmentIndex in segmentNormals.indices {
            let ownNormal = segmentNormals[segmentIndex]
            func normal(blendedWith neighborIndex: Int) -> SIMD2<Float> {
                guard segmentNormals.indices.contains(neighborIndex),
                      simd_dot(ownNormal, segmentNormals[neighborIndex]) > smoothestSharpCorner else { return ownNormal }
                return simd_normalize(ownNormal + segmentNormals[neighborIndex])
            }
            let ends = [
                (point: outline[segmentIndex], normal: normal(blendedWith: segmentIndex - 1)),
                (point: outline[segmentIndex + 1], normal: normal(blendedWith: segmentIndex + 1))
            ]

            let firstIndex = Int32(positions.count)
            for end in ends {
                for around in 0...segmentsAround {
                    let angle = Float(around) / Float(segmentsAround) * 2 * .pi
                    positions.append([end.point.x * cos(angle), end.point.y, -end.point.x * sin(angle)])
                    normals.append([end.normal.x * cos(angle), end.normal.y, -end.normal.x * sin(angle)])
                }
            }
            appendGridTriangles(to: &indices, firstIndex: firstIndex, rowCount: 2, columnCount: segmentsAround + 1)
        }
        return mesh(positions: positions, normals: normals, indices: indices)
    }

    // MARK: - Tubes

    /// A tube along the points with rounded ends, so that bars that meet look joined.
    private static func roundedSweep(through points: [SIMD3<Float>], radius: Float) -> SCNNode {
        let sidesAround = 16
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [Int32] = []
        var sideways: SIMD3<Float>?

        for (pointIndex, point) in points.enumerated() {
            let towards = points[min(pointIndex + 1, points.count - 1)] - points[max(pointIndex - 1, 0)]
            let forward = simd_length(towards) > 0 ? simd_normalize(towards) : SIMD3<Float>(0, 1, 0)
            // Each ring is turned as little as possible from the one before, so
            // the tube does not twist
            var side = sideways ?? (abs(forward.y) < 0.9 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0))
            side -= forward * simd_dot(side, forward)
            side = simd_length(side) > 0.0001 ? simd_normalize(side) : simd_normalize(simd_cross(forward, [0, 0, 1]))
            sideways = side
            let otherSide = simd_cross(forward, side)

            for around in 0...sidesAround {
                let angle = Float(around) / Float(sidesAround) * 2 * .pi
                let outward = side * cos(angle) + otherSide * sin(angle)
                positions.append(point + outward * radius)
                normals.append(outward)
            }
        }
        appendGridTriangles(to: &indices, firstIndex: 0, rowCount: points.count, columnCount: sidesAround + 1)

        let node = SCNNode(geometry: mesh(positions: positions, normals: normals, indices: indices))
        for end in [points[0], points[points.count - 1]] {
            let sphere = SCNSphere(radius: CGFloat(radius))
            sphere.segmentCount = sidesAround
            let endNode = SCNNode(geometry: sphere)
            endNode.simdPosition = end
            node.addChildNode(endNode)
        }
        return node
    }

    /// A curve that passes through every point.
    private static func smoothed(_ points: [SIMD3<Float>]) -> [SIMD3<Float>] {
        guard points.count > 2 else { return points }
        let stepsPerPiece = 10
        var curve: [SIMD3<Float>] = []
        for pieceIndex in 0..<(points.count - 1) {
            let before = points[max(pieceIndex - 1, 0)]
            let start = points[pieceIndex]
            let end = points[pieceIndex + 1]
            let after = points[min(pieceIndex + 2, points.count - 1)]
            for step in 0..<stepsPerPiece {
                let share = Float(step) / Float(stepsPerPiece)
                let linear = (end - before) * share
                let squared = (before * 2 - start * 5 + end * 4 - after) * (share * share)
                let cubed = (start * 3 - before - end * 3 + after) * (share * share * share)
                curve.append((start * 2 + linear + squared + cubed) * 0.5)
            }
        }
        curve.append(points[points.count - 1])
        return curve
    }

    private static func helix(from start: SIMD3<Float>, to end: SIMD3<Float>, radius: Float, coilCount: Float) -> [SIMD3<Float>] {
        let axis = end - start
        let forward = simd_normalize(axis)
        let side = simd_normalize(simd_cross(forward, abs(forward.y) < 0.9 ? [0, 1, 0] : [1, 0, 0]))
        let otherSide = simd_cross(forward, side)
        let stepCount = Int(coilCount * 24)
        return (0...stepCount).map { step in
            let share = Float(step) / Float(stepCount)
            let angle = share * coilCount * 2 * .pi
            return start + axis * share + (side * cos(angle) + otherSide * sin(angle)) * radius
        }
    }

    // MARK: - Flat Outlines

    private static func gearOutline(radius: Float, toothCount: Int) -> [SIMD2<Float>] {
        let rootRadius = radius * 0.82
        let toothAngle = 2 * Float.pi / Float(toothCount)
        return (0..<toothCount).flatMap { toothIndex -> [SIMD2<Float>] in
            let startAngle = Float(toothIndex) * toothAngle
            let corners: [(share: Float, radius: Float)] = [(0, rootRadius), (0.18, radius), (0.45, radius), (0.63, rootRadius)]
            return corners.map { corner in
                let angle = startAngle + corner.share * toothAngle
                return SIMD2(cos(angle), sin(angle)) * corner.radius
            }
        }
    }

    private static func extrudedNode(outline: [SIMD2<Float>], holeRadius: Float, depth: Float) -> SCNNode {
        // SceneKit cuts outlines and rounds edges badly at very small or large
        // sizes, so it is built at a fixed size and scaled to the one wanted
        let largestExtent = max(outline.map { max(abs($0.x), abs($0.y)) }.max() ?? 1, 0.000001)
        let unitsPerBuiltUnit = largestExtent / 10
        let points = outline.map { NSPoint(x: CGFloat($0.x / unitsPerBuiltUnit), y: CGFloat($0.y / unitsPerBuiltUnit)) }

        let path = NSBezierPath()
        path.move(to: points[0])
        for point in points.dropFirst() {
            path.line(to: point)
        }
        path.close()
        if holeRadius > 0 {
            let holeInBuiltUnits = CGFloat(holeRadius / unitsPerBuiltUnit)
            path.appendOval(in: NSRect(x: -holeInBuiltUnits, y: -holeInBuiltUnits, width: holeInBuiltUnits * 2, height: holeInBuiltUnits * 2))
            path.windingRule = .evenOdd
        }
        path.flatness = 0.05

        let builtDepth = CGFloat(depth / unitsPerBuiltUnit)
        let shape = SCNShape(path: path, extrusionDepth: builtDepth)
        shape.chamferRadius = min(builtDepth * 0.15, 0.25)
        let node = SCNNode(geometry: shape)
        node.simdScale = SIMD3(repeating: unitsPerBuiltUnit)
        return node
    }

    // MARK: - Math Surfaces

    private static func surfaceNode(formula: String, lowest: Float, highest: Float) -> SCNNode {
        guard let expression = MathExpression(formula, allowsSecondVariable: true) else { return SCNNode() }
        let stepCount = 90
        let span = highest - lowest

        func coordinate(_ step: Int) -> Float { lowest + span * Float(step) / Float(stepCount) }
        var heights: [Float] = []
        for yStep in 0...stepCount {
            for xStep in 0...stepCount {
                heights.append(Float(expression.value(at: Double(coordinate(xStep)), y: Double(coordinate(yStep)))))
            }
        }

        // A few huge values, as beside an asymptote, would flatten everything
        // else, so the height shown is limited to where most of the surface lies
        let finiteHeights = heights.filter(\.isFinite).sorted()
        guard !finiteHeights.isEmpty else { return SCNNode() }
        let lowestShown = finiteHeights[finiteHeights.count * 2 / 100]
        let highestShown = finiteHeights[(finiteHeights.count - 1) * 98 / 100]
        let margin = (highestShown - lowestShown) * 0.25
        let floor = max(finiteHeights[0], lowestShown - margin)
        let ceiling = min(finiteHeights[finiteHeights.count - 1], highestShown + margin)
        // Heights are only squeezed, or stretched, when they would look odd
        // against the width of the grid
        let heightSpan = max(ceiling - floor, 0.000001)
        let heightScale = min(max(1, span * 0.35 / heightSpan), span * 0.8 / heightSpan)
        let middleHeight = (floor + ceiling) / 2

        func isShownHeight(_ height: Float) -> Bool {
            height.isFinite && height >= floor && height <= ceiling
        }

        /// Where on the way from a point off the graph to one on it the surface
        /// begins, so that its edge follows a smooth line instead of the grid.
        func edge(from outside: SIMD2<Float>, towards inside: SIMD2<Float>) -> (point: SIMD2<Float>, height: Float) {
            var outside = outside
            var inside = inside
            for _ in 0..<18 {
                let middle = (outside + inside) / 2
                if isShownHeight(Float(expression.value(at: Double(middle.x), y: Double(middle.y)))) {
                    inside = middle
                } else {
                    outside = middle
                }
            }
            return (inside, Float(expression.value(at: Double(inside.x), y: Double(inside.y))))
        }

        // The formula's x runs right, its y runs away, and its value goes up
        var positions: [SIMD3<Float>] = []
        var colors: [SIMD3<Float>] = []
        var isOnSurface: [Bool] = []
        /// Points pulled in from off the graph to lie on the surface's edge.
        var isOnEdge: [Bool] = []
        for yStep in 0...stepCount {
            for xStep in 0...stepCount {
                var point = SIMD2(coordinate(xStep), coordinate(yStep))
                var height = heights[yStep * (stepCount + 1) + xStep]
                let isInside = isShownHeight(height)
                var isPulledIn = false
                if !isInside {
                    let neighbors = [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, -1), (1, -1), (-1, 1)]
                    for (xOffset, yOffset) in neighbors {
                        let x = xStep + xOffset
                        let y = yStep + yOffset
                        guard (0...stepCount).contains(x), (0...stepCount).contains(y),
                              isShownHeight(heights[y * (stepCount + 1) + x]) else { continue }
                        (point, height) = edge(from: point, towards: SIMD2(coordinate(x), coordinate(y)))
                        isPulledIn = true
                        break
                    }
                }
                let clamped = height.isFinite ? min(max(height, floor), ceiling) : middleHeight
                positions.append([
                    point.x - (lowest + highest) / 2,
                    (clamped - middleHeight) * heightScale,
                    (lowest + highest) / 2 - point.y
                ])
                colors.append(heightColor((clamped - floor) / heightSpan))
                isOnSurface.append(isInside)
                isOnEdge.append(isPulledIn)
            }
        }

        var normals: [SIMD3<Float>] = []
        for yStep in 0...stepCount {
            for xStep in 0...stepCount {
                /// A neighbor off the surface says nothing about its slope, so the
                /// point itself stands in for it.
                func position(_ x: Int, _ y: Int) -> SIMD3<Float> {
                    let index = min(max(y, 0), stepCount) * (stepCount + 1) + min(max(x, 0), stepCount)
                    return isOnSurface[index] || isOnEdge[index]
                        ? positions[index]
                        : positions[yStep * (stepCount + 1) + xStep]
                }
                let across = position(xStep + 1, yStep) - position(xStep - 1, yStep)
                let away = position(xStep, yStep + 1) - position(xStep, yStep - 1)
                let normal = simd_cross(across, away)
                normals.append(simd_length(normal) > 0 ? simd_normalize(normal) : [0, 1, 0])
            }
        }

        var indices: [Int32] = []
        appendGridTriangles(to: &indices, firstIndex: 0, rowCount: stepCount + 1, columnCount: stepCount + 1)
        // Triangles that leave the shown heights are left out, leaving a hole
        // where the surface is undefined or runs off the graph
        indices = stride(from: 0, to: indices.count, by: 3).flatMap { start -> [Int32] in
            let triangle = Array(indices[start..<start + 3])
            let reachesNothingOff = triangle.allSatisfy { isOnSurface[Int($0)] || isOnEdge[Int($0)] }
            return reachesNothingOff && triangle.contains { isOnSurface[Int($0)] } ? triangle : []
        }

        let geometry = mesh(positions: positions, normals: normals, indices: indices, colors: colors)
        let surfaceMaterial = material(color: [1, 1, 1])
        surfaceMaterial.name = vertexColorMaterialName
        geometry.materials = [surfaceMaterial]
        return SCNNode(geometry: geometry)
    }

    /// Blue in the valleys through green to orange on the peaks.
    private static func heightColor(_ share: Float) -> SIMD3<Float> {
        let low: SIMD3<Float> = [0.05, 0.16, 0.65]
        let middle: SIMD3<Float> = [0.05, 0.5, 0.35]
        let high: SIMD3<Float> = [0.9, 0.3, 0.05]
        let clamped = min(max(share, 0), 1)
        return clamped < 0.5 ? low + (middle - low) * (clamped * 2) : middle + (high - middle) * (clamped * 2 - 1)
    }

    // MARK: - Meshes

    /// Joins rows of points into triangles that face outward when a row runs
    /// to the right and the next one is above it.
    private static func appendGridTriangles(to indices: inout [Int32], firstIndex: Int32, rowCount: Int, columnCount: Int) {
        for row in 0..<(rowCount - 1) {
            for column in 0..<(columnCount - 1) {
                let corner = firstIndex + Int32(row * columnCount + column)
                let right = corner + 1
                let above = corner + Int32(columnCount)
                let aboveRight = above + 1
                indices += [corner, right, aboveRight, corner, aboveRight, above]
            }
        }
    }

    private static func mesh(
        positions: [SIMD3<Float>],
        normals: [SIMD3<Float>],
        indices: [Int32],
        colors: [SIMD3<Float>]? = nil
    ) -> SCNGeometry {
        var sources = [
            SCNGeometrySource(vertices: positions.map { SCNVector3($0.x, $0.y, $0.z) }),
            SCNGeometrySource(normals: normals.map { SCNVector3($0.x, $0.y, $0.z) })
        ]
        if let colors {
            let packedColors = colors.flatMap { [$0.x, $0.y, $0.z] }
            sources.append(SCNGeometrySource(
                data: packedColors.withUnsafeBufferPointer { Data(buffer: $0) },
                semantic: .color,
                vectorCount: colors.count,
                usesFloatComponents: true,
                componentsPerVector: 3,
                bytesPerComponent: MemoryLayout<Float>.size,
                dataOffset: 0,
                dataStride: MemoryLayout<Float>.size * 3
            ))
        }
        let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        return SCNGeometry(sources: sources, elements: [element])
    }
}
