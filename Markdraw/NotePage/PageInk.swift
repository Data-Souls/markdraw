import Foundation
import PencilKit

/// Everything that is drawn on a page, and the text that each stroke belongs to.
struct PageInk {
    private(set) var drawing = PKDrawing()
    /// One for each stroke, in the drawing's order.
    private(set) var anchors: [InkAnchor] = []

    init() {}

    init(_ ink: NoteInk?) throws {
        guard let ink else {
            return
        }
        drawing = try PKDrawing(data: ink.drawingData)
        anchors = matchingAnchors(ink, strokeCount: drawing.strokes.count)
    }

    var isEmpty: Bool {
        anchors.isEmpty
    }

    /// The lowest point that has ink on it.
    var bottom: Double? {
        isEmpty ? nil : drawing.bounds.maxY
    }

    /// Whether there is ink in a part of the page.
    func hasInk(fromY minY: Double, toY maxY: Double) -> Bool {
        drawing.strokes.contains { $0.renderBounds.maxY > minY && $0.renderBounds.minY < maxY }
    }

    /// Stays with the same characters when the text changes. The strokes only move in `settle(in:)`.
    mutating func follow(_ change: some TextChange) {
        anchors = anchors.map { $0.following(change) }
    }

    /// Moves every stroke along with its line. Returns whether any of them had to move.
    mutating func settle(in layout: PageLayout) -> Bool {
        var distances: [Int: Double] = [:]
        for index in anchors.indices {
            let (anchor, distance) = anchors[index].moved(to: layout)
            anchors[index] = anchor
            if abs(distance) > 0.01 {
                distances[index] = distance
            }
        }
        guard !distances.isEmpty else {
            return false
        }

        var strokes = drawing.strokes
        for (index, distance) in distances {
            strokes[index].transform = strokes[index].transform
                .concatenating(CGAffineTransform(translationX: 0, y: distance))
        }
        drawing = PKDrawing(strokes: strokes)
        return true
    }

    /// Takes over a drawing in which strokes were added, erased or moved. Strokes that are still where they were keep their
    /// place in the text, and all others find a new one together. Returns whether anything is different.
    mutating func update(to newDrawing: PKDrawing, in layout: PageLayout) -> Bool {
        guard newDrawing != drawing else {
            return false
        }
        var known: [StrokeID: [(transform: CGAffineTransform, anchor: InkAnchor)]] = [:]
        for (stroke, anchor) in zip(drawing.strokes, anchors) {
            known[StrokeID(stroke), default: []].append((stroke.transform, anchor))
        }

        var added = CGRect.null
        var placed: [AnchoredStroke] = []
        let newStrokes = newDrawing.strokes
        let kept = newStrokes.map { stroke -> InkAnchor? in
            let anchor = known[StrokeID(stroke)]?.first { isSamePlace($0.transform, stroke.transform) }?.anchor
            if let anchor {
                placed.append(AnchoredStroke(bounds: stroke.renderBounds, anchor: anchor))
            } else {
                added = added.union(stroke.renderBounds)
            }
            return anchor
        }
        let anchor = added.isNull ? .page : inkAnchor(for: added, in: layout, near: placed)

        drawing = newDrawing
        anchors = kept.map { $0 ?? anchor }
        return true
    }

    /// The strokes that another version of the ink doesn't have. One that only went up or down with its line isn't among them.
    func strokes(missingIn other: PageInk) -> [PKStroke] {
        var known = Dictionary(grouping: other.drawing.strokes, by: StrokeID.init)
        return drawing.strokes.filter { stroke in
            let id = StrokeID(stroke)
            guard let index = known[id]?.firstIndex(where: { looksTheSame($0, stroke) }) else {
                return true
            }
            known[id]?.remove(at: index)
            return false
        }
    }

    /// Finds new places for strokes that only had the end of the text to hold on to, now that there are lines next to them.
    mutating func reanchorStrokes(at offset: Int, in layout: PageLayout) {
        var placed: [AnchoredStroke] = []
        for (index, stroke) in drawing.strokes.enumerated() {
            let bounds = stroke.renderBounds
            if anchors[index].offset == offset {
                anchors[index] = inkAnchor(for: bounds, in: layout, near: placed)
            }
            placed.append(AnchoredStroke(bounds: bounds, anchor: anchors[index]))
        }
    }

    /// Makes the drawing one of its own, with the same strokes.
    ///
    /// A canvas doesn't go back to an earlier version of the drawing that it has. It merges the two, and everything that was
    /// undone is back with the next stroke.
    mutating func makeIndependent() {
        drawing = PKDrawing(strokes: drawing.strokes)
    }

    mutating func removeAll() {
        self = PageInk()
    }
}

/// What tells strokes apart. PencilKit's own identifiers need iOS 27.
private struct StrokeID: Hashable {
    let creationDate: Date
    let seed: UInt32

    init(_ stroke: PKStroke) {
        creationDate = stroke.path.creationDate
        seed = stroke.randomSeed
    }
}

private func isSamePlace(_ first: CGAffineTransform, _ second: CGAffineTransform) -> Bool {
    abs(first.a - second.a) < 0.001
        && abs(first.b - second.b) < 0.001
        && abs(first.c - second.c) < 0.001
        && abs(first.d - second.d) < 0.001
        && abs(first.tx - second.tx) < 0.01
        && abs(first.ty - second.ty) < 0.01
}

/// Whether a stroke still has all of its parts, the same ink and the same place from left to right.
private func looksTheSame(_ first: PKStroke, _ second: PKStroke) -> Bool {
    let (firstBounds, secondBounds) = (first.renderBounds, second.renderBounds)
    return abs(firstBounds.minX - secondBounds.minX) < 0.5
        && abs(firstBounds.width - secondBounds.width) < 0.5
        && abs(firstBounds.height - secondBounds.height) < 0.5
        && first.ink.inkType == second.ink.inkType
        && isSameColor(first.ink.color, second.ink.color)
}

private func isSameColor(_ first: UIColor, _ second: UIColor) -> Bool {
    func components(of color: UIColor) -> [CGFloat] {
        var (red, green, blue, alpha): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return [red, green, blue, alpha]
    }
    return zip(components(of: first), components(of: second)).allSatisfy { abs($0 - $1) < 0.01 }
}
