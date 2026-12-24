import PencilKit
import XCTest

@testable import Markdraw

final class PageChangesTests: XCTestCase {
    // MARK: - Title and text

    func testTheSameNoteHasNoChanges() {
        let note = makeNote("# One\n\nTwo", strokes: [makeStroke(in: CGRect(x: 100, y: 140, width: 60, height: 20), seed: 1)])

        XCTAssertEqual(PageChanges(from: note, to: note), PageChanges())
    }

    func testAnotherTitleIsAChange() {
        let changes = PageChanges(from: makeNote("Text"), to: makeNote("Text", title: "Another trip"))

        XCTAssertTrue(changes.isTitleNew)
        XCTAssertEqual(changes.lines, [])
    }

    func testLinesThatAreNewOrDifferentAreFound() {
        let changes = changes(from: "One\nTwo\nThree", to: "Zero\nOne\nTwo!\nThree\nFour")

        XCTAssertEqual(changes.lines, [0, 2, 4])
        XCTAssertEqual(changes.gaps, [], "Another line is where the old one was")
        XCTAssertFalse(changes.isTitleNew)
    }

    func testTextThatIsGoneLeavesAGap() {
        XCTAssertEqual(changes(from: "One\nTwo\nThree\nFour", to: "Two\nFour").gaps, [0, 1])
        XCTAssertEqual(changes(from: "One\nTwo\nThree", to: "One").gaps, [1], "Below the last line")
        XCTAssertEqual(changes(from: "One\nTwo", to: "").gaps, [1])
        XCTAssertEqual(changes(from: "One\nTwo\nThree\nFour", to: "Two\nFour").lines, [])
    }

    func testBlankLinesAreNotWorthAMark() {
        XCTAssertEqual(changes(from: "One\nTwo", to: "One\n\nTwo\n"), PageChanges())
        XCTAssertEqual(changes(from: "One\n\n \nTwo", to: "One\nTwo"), PageChanges())
    }

    func testEverythingCanBeDifferent() {
        let changes = changes(from: "One\nTwo", to: "Three\n\nFour\nFive")

        XCTAssertEqual(changes.lines, [0, 2, 3])
        XCTAssertEqual(changes.gaps, [])
    }

    func testAnyLineBreakEndsALine() {
        XCTAssertEqual(changes(from: "One\r\nTwo\r\nThree", to: "One\r\nTwo!\r\nThree").lines, [1])
    }

    // MARK: - Ink

    func testInkThatIsNewOrGoneIsFound() {
        let first = makeStroke(in: CGRect(x: 100, y: 140, width: 60, height: 20), seed: 1)
        let second = makeStroke(in: CGRect(x: 300, y: 200, width: 60, height: 20), seed: 2)
        let third = makeStroke(in: CGRect(x: 500, y: 300, width: 60, height: 20), seed: 3)

        let changes = PageChanges(from: makeNote("Text", strokes: [first, second]), to: makeNote("Text", strokes: [second, third]))

        XCTAssertEqual(changes.missingInk.map(\.midX), [first.renderBounds.midX])
        XCTAssertEqual(changes.newInk.map(\.midX), [third.renderBounds.midX])
        XCTAssertEqual(changes.lines, [])
    }

    func testInkThatOnlyFollowedItsLineIsTheSame() {
        let text = "One\nTwo"
        var ink = PageInk()
        _ = ink.update(
            to: PKDrawing(strokes: [makeStroke(in: CGRect(x: 100, y: 140, width: 60, height: 20), seed: 1)]),
            in: makePageLayout(for: text)
        )
        let earlierNote = makeNote(text, ink: ink)
        ink.follow(TextEdit(location: 0, oldLength: 0, newLength: 5))
        XCTAssertTrue(ink.settle(in: makePageLayout(for: "Zero\n" + text)))

        let changes = PageChanges(from: earlierNote, to: makeNote("Zero\n" + text, ink: ink))

        XCTAssertEqual(changes.lines, [0])
        XCTAssertEqual(changes.newInk, [])
        XCTAssertEqual(changes.missingInk, [])
    }

    func testInkThatWasMovedAsideOrMadeLargerIsNew() {
        let stroke = makeStroke(in: CGRect(x: 100, y: 140, width: 60, height: 20), seed: 1)
        for transform in [CGAffineTransform(translationX: 40, y: 0), CGAffineTransform(scaleX: 1.5, y: 1.5)] {
            var changedStroke = stroke
            changedStroke.transform = transform

            let changes = PageChanges(from: makeNote("Text", strokes: [stroke]), to: makeNote("Text", strokes: [changedStroke]))

            XCTAssertEqual(changes.newInk.count, 1)
            XCTAssertEqual(changes.missingInk.count, 1)
        }
    }

    func testInkWithAnotherColorIsNew() {
        let colors = [UIColor.black, .systemBlue, UIColor(displayP3Red: 0.9, green: 0.1, blue: 0.3, alpha: 1), .init(white: 0.4, alpha: 0.5)]
        let strokes = colors.enumerated().map { index, color in
            let stroke = makeStroke(in: CGRect(x: 100, y: 140 + 40 * Double(index), width: 60, height: 20), seed: 1)
            return PKStroke(ink: PKInk(.pen, color: color), path: stroke.path, randomSeed: UInt32(index))
        }
        let note = makeNote("Text", strokes: strokes)
        var recoloredStrokes = strokes
        recoloredStrokes[1].ink = PKInk(.pen, color: .systemRed)
        recoloredStrokes[2].ink = PKInk(.marker, color: colors[2])

        let changes = PageChanges(from: note, to: makeNote("Text", strokes: recoloredStrokes))

        XCTAssertEqual(changes.newInk.count, 2)
        XCTAssertEqual(changes.missingInk.count, 2)
        // Opening a note and saving it again must not change its colors in any way that counts.
        let reopenedInk = try? PageInk(note.page.ink)
        XCTAssertEqual(PageChanges(from: note, to: makeNote("Text", ink: reopenedInk ?? PageInk())), PageChanges())
    }

    func testAStrokeThatIsThereTwiceIsOnlyNewOnce() {
        let stroke = makeStroke(in: CGRect(x: 100, y: 140, width: 60, height: 20), seed: 1)

        let changes = PageChanges(from: makeNote("Text", strokes: [stroke]), to: makeNote("Text", strokes: [stroke, stroke]))

        XCTAssertEqual(changes.newInk.count, 1)
        XCTAssertEqual(changes.missingInk.count, 0)
    }

    func testInkThatCannotBeReadCountsAsNone() {
        let page = NotePage(markdown: "Text", ink: NoteInk(drawingData: Data("damaged".utf8), anchors: [.page]))
        let damagedNote = makeStarterNote(title: "Trip", page: page)
        let note = makeNote("Text", strokes: [makeStroke(in: CGRect(x: 100, y: 140, width: 60, height: 20), seed: 1)])

        XCTAssertEqual(PageChanges(from: damagedNote, to: note).newInk.count, 1)
        XCTAssertEqual(PageChanges(from: note, to: damagedNote).missingInk.count, 1)
    }

    // MARK: - Marks

    func testMarksAreAsHighAsWhatIsNew() {
        let text = "One\nTwo\nThree\nFour\nFive"

        let marks = marks(for: changes(from: "One\nFour", to: text), in: text)

        XCTAssertEqual(marks.map(\.kind), [.addition, .addition], "Lines that touch each other share one")
        XCTAssertEqual(marks.map(\.frame.minY), [top(ofLine: 1), top(ofLine: 4)])
        XCTAssertEqual(marks.map(\.frame.maxY), [top(ofLine: 3), top(ofLine: 5)])
    }

    func testAMarkShowsWhereTextIsMissing() {
        let text = "One\nThree"

        let marks = marks(for: changes(from: "One\nTwo\nThree\nFour", to: text), in: text)

        XCTAssertEqual(marks.map(\.kind), [.removal, .removal])
        XCTAssertEqual(marks.map(\.frame.midY), [top(ofLine: 1), top(ofLine: 2)], "Between the lines, and below them")
    }

    func testMarksAreLeftOfTheTextAndDoNotCoverEachOther() throws {
        let stroke = makeStroke(in: CGRect(x: 300, y: 120, width: 60, height: 20), seed: 1)
        let changes = PageChanges(from: makeNote("Two", strokes: [stroke]), to: makeNote("One\nTwo", title: "Another trip"))

        let marks = marks(for: changes, in: "One\nTwo")

        XCTAssertEqual(marks.map(\.kind), [.addition, .addition, .removal])
        XCTAssertEqual(marks[0].frame.minY, PageMetrics.titleTop)
        XCTAssertTrue(marks.allSatisfy { $0.frame.minX > 0 && $0.frame.maxX < PageMetrics.textLeft })
        XCTAssertFalse(marks[1].frame.intersects(marks[2].frame), "Both are at the same height")
        XCTAssertEqual(marks[2].frame.minY, stroke.renderBounds.minY, accuracy: 0.5)
        XCTAssertEqual(marks[2].frame.maxY, stroke.renderBounds.maxY, accuracy: 0.5)
    }

    // MARK: - Helpers

    private func changes(from earlierText: String, to text: String) -> PageChanges {
        PageChanges(from: makeNote(earlierText), to: makeNote(text))
    }

    private func marks(for changes: PageChanges, in text: String) -> [PageDecoration] {
        changeMarks(for: changes, of: MarkdownOutline(parsing: text), in: makePageLayout(for: text))
    }

    private func makeNote(_ markdown: String, title: String = "Trip", strokes: [PKStroke] = []) -> NoteDocument {
        var ink = PageInk()
        _ = ink.update(to: PKDrawing(strokes: strokes), in: makePageLayout(for: markdown))
        return makeNote(markdown, title: title, ink: ink)
    }

    private func makeNote(_ markdown: String, title: String = "Trip", ink: PageInk) -> NoteDocument {
        let noteInk = NoteInk(drawingData: ink.drawing.dataRepresentation(), anchors: ink.anchors)
        return makeStarterNote(title: title, page: NotePage(markdown: markdown, ink: ink.isEmpty ? nil : noteInk))
    }

    private func top(ofLine index: Int) -> CGFloat {
        PageMetrics.textTop + CGFloat(index) * PageMetrics.lineHeight
    }
}
