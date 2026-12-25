//
//  WelcomeTourRequest.swift
//  Nudge
//
//  What Claude is told for the requests the tour's cards ask for, which keeps
//  the replies short, and where the circle on the find step goes.
//

import CoreGraphics

enum WelcomeTourRequest {
    /// Added to the end of the system prompt. Nil for a card that asks for nothing.
    static func systemPromptAddition(for step: WelcomeTourStep) -> String? {
        let instructions: String
        switch step {
        case .find:
            instructions = "they were asked to name something on their screen for you to find. say one sentence of at most ten words, then [POINT:none], then a draw block with exactly one circle around that thing, fitted tightly. if it isn't on their screen, or they asked something else, say so in that sentence and circle the most interesting thing you can see instead. no other marks, blocks or pictures."
        case .explain:
            instructions = "they were asked to name anything to learn how it works. say one sentence of at most twelve words, then [POINT:none], then exactly one board block: a short title and a flow of three boxes, one to three words each, joined in order, with keep lines as usual. no text, chart or plot lines and no other blocks. if they asked something else, answer it the same way."
        case .circle:
            instructions = "answer in one sentence of at most fifteen words, with no follow-up question. they already circled what they mean, so end with [POINT:none], and use no draw, board, notes, picture, model, marks or step block."
        case .type:
            instructions = "answer in one sentence of at most fifteen words, with no follow-up question. you may still point, but use no draw, board, notes, picture, model, marks or step block."
        case .offer, .dictate, .finished:
            return nil
        }
        return "\n\nthis request is part of your welcome tour, and this overrides anything above about how long to answer. " + instructions
    }

    /// Used when the reply says where the thing is without circling it.
    private static let sizeAroundPoint = CGSize(width: 90, height: 60)

    /// The one circle to draw on the find step, in screenshot pixels, or nil when
    /// the reply says nowhere.
    static func circle(from marks: [ScreenDrawingMark], pointedAt pointedPoint: CGPoint?) -> ScreenDrawingMark? {
        if let circle = marks.first(where: { $0.kind == .circle }) {
            return circle
        }
        // An underline or an arrow still says where the thing is
        let markedPoint = marks.first.map { mark in
            mark.kind == .underline
                ? CGPoint(x: (mark.start.x + mark.end.x) / 2, y: (mark.start.y + mark.end.y) / 2)
                : mark.end
        }
        guard let center = pointedPoint ?? markedPoint else { return nil }
        return ScreenDrawingMark(
            kind: .circle,
            start: CGPoint(x: center.x - sizeAroundPoint.width / 2, y: center.y - sizeAroundPoint.height / 2),
            end: CGPoint(x: center.x + sizeAroundPoint.width / 2, y: center.y + sizeAroundPoint.height / 2)
        )
    }
}
