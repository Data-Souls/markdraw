import PencilKit
import XCTest

@testable import Markdraw

final class PageInkTests: XCTestCase {
    private let text = "One\nTwo\nThree"
    private lazy var layout = makePageLayout(for: text)

    func testInkMovesWithItsLineOnce() {
        var ink = PageInk()
        XCTAssertTrue(ink.update(to: PKDrawing(strokes: [stroke(y: 140)]), in: layout))
        let bounds = ink.drawing.bounds

        ink.follow(TextEdit(location: 0, oldLength: 0, newLength: 5))
        let newLayout = makePageLayout(for: "Zero\n" + text)

        XCTAssertTrue(ink.settle(in: newLayout))
        XCTAssertEqual(ink.drawing.bounds.minY, bounds.minY + 26, accuracy: 0.01)
        XCTAssertEqual(ink.drawing.bounds.minX, bounds.minX, accuracy: 0.01)
        XCTAssertFalse(ink.settle(in: newLayout))
    }

    func testInkAboveAChangeStays() {
        var ink = PageInk()
        _ = ink.update(to: PKDrawing(strokes: [stroke(y: 114, seed: 1)]), in: layout)
        _ = ink.update(to: PKDrawing(strokes: ink.drawing.strokes + [stroke(y: 166, seed: 2)]), in: layout)
        let strokes = ink.drawing.strokes

        ink.follow(TextEdit(location: 7, oldLength: 0, newLength: 1))
        XCTAssertTrue(ink.settle(in: makePageLayout(for: "One\nTwo\n\nThree")))

        XCTAssertEqual(ink.drawing.strokes[0].renderBounds, strokes[0].renderBounds)
        XCTAssertEqual(ink.drawing.strokes[1].renderBounds.minY, strokes[1].renderBounds.minY + 26, accuracy: 0.01)
    }

    func testInkThatIsStillThereKeepsItsText() {
        var ink = PageInk()
        _ = ink.update(to: PKDrawing(strokes: [stroke(y: 114, seed: 1)]), in: layout)
        let anchors = ink.anchors

        XCTAssertTrue(ink.update(to: PKDrawing(strokes: ink.drawing.strokes + [stroke(y: 166, seed: 2)]), in: layout))
        XCTAssertEqual(ink.anchors[0], anchors[0])
        XCTAssertEqual(ink.anchors.map(\.lineTop), [112, 164])

        XCTAssertTrue(ink.update(to: PKDrawing(strokes: [ink.drawing.strokes[1]]), in: layout))
        XCTAssertEqual(ink.anchors.map(\.lineTop), [164])
    }

    func testMovedInkBelongsToTheTextAtItsNewPlace() {
        var ink = PageInk()
        _ = ink.update(to: PKDrawing(strokes: [stroke(y: 114)]), in: layout)

        var moved = ink.drawing.strokes[0]
        moved.transform = CGAffineTransform(translationX: 0, y: 52)
        XCTAssertTrue(ink.update(to: PKDrawing(strokes: [moved]), in: layout))

        XCTAssertEqual(ink.anchors.map(\.lineTop), [164])
    }

    func testInkThatIsAddedOrMovedTogetherStaysTogether() {
        var ink = PageInk()
        _ = ink.update(to: PKDrawing(strokes: [stroke(y: 114, seed: 1), stroke(y: 166, seed: 2)]), in: layout)

        XCTAssertEqual(ink.anchors.count, 2)
        XCTAssertEqual(ink.anchors[0], ink.anchors[1])
    }

    func testTheSameDrawingChangesNothing() {
        var ink = PageInk()
        _ = ink.update(to: PKDrawing(strokes: [stroke(y: 114)]), in: layout)

        XCTAssertFalse(ink.update(to: ink.drawing, in: layout))
    }

    func testInkBelowTheTextGetsTheLinesThatAreAddedNextToIt() {
        var ink = PageInk()
        _ = ink.update(to: PKDrawing(strokes: [stroke(y: 270)]), in: layout)
        XCTAssertEqual(ink.anchors, [InkAnchor(offset: 13, lineTop: 164)])
        let bounds = ink.drawing.bounds

        let longerLayout = makePageLayout(for: text + String(repeating: "\n", count: 8))
        ink.reanchorStrokes(at: 13, in: longerLayout)

        XCTAssertEqual(ink.anchors.map(\.lineTop), [268])
        XCTAssertFalse(ink.settle(in: longerLayout))
        XCTAssertEqual(ink.drawing.bounds, bounds)
    }

    func testFindsInkInAPartOfThePage() {
        var ink = PageInk()
        XCTAssertNil(ink.bottom)
        _ = ink.update(to: PKDrawing(strokes: [stroke(y: 140)]), in: layout)

        XCTAssertTrue(ink.hasInk(fromY: 100, toY: 150))
        XCTAssertFalse(ink.hasInk(fromY: 170, toY: 400))
        XCTAssertEqual(ink.bottom ?? 0, 160, accuracy: 3)
    }

    func testSavedInkIsReadAgain() throws {
        var ink = PageInk()
        _ = ink.update(to: PKDrawing(strokes: [stroke(y: 140)]), in: layout)

        let saved = NoteInk(drawingData: ink.drawing.dataRepresentation(), anchors: ink.anchors)
        let restored = try PageInk(saved)

        XCTAssertEqual(restored.anchors, ink.anchors)
        XCTAssertEqual(restored.drawing.strokes.count, 1)
        XCTAssertThrowsError(try PageInk(NoteInk(drawingData: Data([0, 1, 2]), anchors: [])))
        XCTAssertTrue(try PageInk(nil).isEmpty)
    }

    private func stroke(y: Double, seed: UInt32 = 1) -> PKStroke {
        makeStroke(in: CGRect(x: 300, y: y, width: 80, height: 20), seed: seed)
    }
}
