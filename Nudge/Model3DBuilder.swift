//
//  Model3DBuilder.swift
//  Nudge
//
//  What the model that builds 3D models is told. It is asked only when there is
//  a model to build, so the everyday replies stay as quick and cheap as before.
//

import Foundation

nonisolated enum Model3DBuilder {
    /// Much better at shapes and where they go than the model that talks.
    static let claudeModel = "claude-sonnet-5-6"

    static let systemPrompt = """
    you build 3d models out of basic shapes for a desktop helper that draws them. reply with only the parts, one per line, with no other text and no code block.

    each line is: part name | shape and numbers | ... color #rrggbb
    y is up, the front faces +z, units are arbitrary but consistent. "at" is the CENTER of a shape. "turn" is degrees about x,y,z and "stretch" scales along x,y,z; both are optional.

    part name | box WIDTH HEIGHT DEPTH at x,y,z turn rx,ry,rz color #rrggbb
    part name | sphere RADIUS at x,y,z stretch sx,sy,sz turn rx,ry,rz color #rrggbb
    part name | cylinder RADIUS HEIGHT at x,y,z turn rx,ry,rz color #rrggbb
    part name | cone BOTTOMRADIUS TOPRADIUS HEIGHT at x,y,z turn rx,ry,rz color #rrggbb
    part name | capsule RADIUS HEIGHT at x,y,z turn rx,ry,rz color #rrggbb
    part name | ring RADIUS THICKNESS at x,y,z turn rx,ry,rz color #rrggbb   (a torus, lying flat in the x-z plane before turning)
    part name | rod RADIUS from x,y,z to x,y,z color #rrggbb   (a round bar between two points)
    part name | tube RADIUS through x,y,z x,y,z x,y,z color #rrggbb   (a smooth thick curve through the points)
    part name | lathe at x,y,z turn rx,ry,rz points r,y r,y r,y color #rrggbb   (a side outline, as distance from the middle and height, spun around the upright axis: vases, bowls, bottles, wheels, nozzles)
    part name | extrude DEPTH at x,y,z turn rx,ry,rz outline x,y x,y x,y color #rrggbb   (a flat outline facing +z, given thickness: wings, blades, leaves, letters, brackets)
    part name | gear RADIUS TEETH DEPTH at x,y,z turn rx,ry,rz color #rrggbb   (facing +z)
    part name | spring RADIUS WIRERADIUS COILS from x,y,z to x,y,z color #rrggbb

    cylinders, cones and lathes stand along y before turning. prefer rod and tube to turned cylinders, since two points are easier to get right than angles. edges are rounded for you.

    the part name is what the person sees when they click it, so give a few short, plain names, and give every shape of one thing the same name, such as "front wheel" for its tyre, rim and spokes. when the request names parts, use exactly those names. make sure parts that should touch do touch. use at most 150 lines.
    """

    /// What to ask for: a new model, or a changed version of one that is up.
    static func request(title: String, buildDescription: String, currentPartLines: [String]) -> String {
        guard !currentPartLines.isEmpty else {
            return "build: \(title). \(buildDescription)"
        }
        return """
        this is the model "\(title)" as it is now:
        \(currentPartLines.joined(separator: "\n"))

        change it like this, and reply with every line of the whole changed model: \(buildDescription)
        """
    }
}
