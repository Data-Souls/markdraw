import PencilKit
import XCTest

@testable import Markdraw

@MainActor
final class PagePreviewTests: XCTestCase {
    /// Whatever is different in a version must have been different in the note, and not in the way it is shown.
    func testAPageLooksTheWayItDidInTheNote() throws {
        let session = makePageSession(NotePage(markdown: sampleMarkdown))
        let controller = PageController(session: session, allowsFingerDrawing: false)
        controller.canvasViewDidBeginUsingTool(controller.canvas)
        controller.canvas.drawing.append(
            PKDrawing(strokes: [makeStroke(in: CGRect(x: 300, y: 420, width: 80, height: 40), seed: 1)])
        )
        controller.canvasViewDidEndUsingTool(controller.canvas)
        XCTAssertNotNil(session.document.page.ink)

        let preview = PagePreview()
        preview.show(session.document, changes: PageChanges())

        let sheet = preview.canvas.sheet
        let originalSheet = controller.canvas.sheet
        XCTAssertEqual(sheet.title.text, "Trip")
        XCTAssertEqual(sheet.text.attributedText, originalSheet.text.attributedText)
        XCTAssertEqual(sheet.text.frame, originalSheet.text.frame)
        XCTAssertEqual(sheet.text.pageLayout().lines, originalSheet.text.pageLayout().lines)
        XCTAssertEqual(sheet.decorations.decorations, originalSheet.decorations.decorations)
        XCTAssertEqual(preview.canvas.drawing.bounds, controller.canvas.drawing.bounds)
        XCTAssertEqual(preview.canvas.pageHeight, controller.canvas.pageHeight)
        XCTAssertEqual(preview.canvas.accessibilityElements?.count, 3)
    }

    func testNothingOnThePageCanBeChanged() {
        let preview = PagePreview()

        XCTAssertFalse(preview.canvas.isDrawingEnabled)
        XCTAssertFalse(preview.canvas.sheet.text.isEditable)
        XCTAssertTrue(preview.canvas.sheet.text.isSelectable, "It can still be copied")
        XCTAssertFalse(preview.canvas.sheet.title.isUserInteractionEnabled)
    }

    /// PencilKit takes the Pencil away from scrolling, and might do so again whenever a canvas changes.
    func testThePencilScrollsLikeAFinger() {
        let preview = PagePreview()
        preview.show(makeNote(lineCount: 100), changes: PageChanges())
        layOut(preview)
        preview.show(makeNote(lineCount: 90), changes: PageChanges())
        layOut(preview)

        let types = preview.canvas.panGestureRecognizer.allowedTouchTypes.map(\.intValue)
        XCTAssertTrue(types.contains(UITouch.TouchType.pencil.rawValue))
        XCTAssertTrue(types.contains(UITouch.TouchType.direct.rawValue))
    }

    func testThePageStartsWhereTheNoteWasAndStaysThere() {
        let preview = PagePreview()
        preview.show(makeNote(lineCount: 100), changes: PageChanges(), startingAt: 1_000)

        // The first page is there before anybody knows how large the window is.
        layOut(preview)
        XCTAssertEqual(preview.canvas.visibleTop, 1_000, accuracy: 1)

        preview.show(makeNote(lineCount: 90), changes: PageChanges(), startingAt: 0)
        layOut(preview)
        XCTAssertEqual(preview.canvas.visibleTop, 1_000, accuracy: 1)
    }

    func testAChangeOutsideOfTheWindowIsRevealedOnce() throws {
        let preview = PagePreview()
        let note = makeNote(lineCount: 100)
        let changedNote = makeNote(lineCount: 100, changedLine: 80)
        preview.show(note, changes: PageChanges())
        layOut(preview)

        preview.show(changedNote, changes: PageChanges(from: note, to: changedNote))
        XCTAssertEqual(preview.canvas.visibleTop, 0, "Not while someone is still dragging the timeline")
        preview.revealChange()

        let mark = try XCTUnwrap(preview.canvas.sheet.decorations.decorations.first { $0.kind.isChange })
        XCTAssertEqual(mark.frame.minY, PageMetrics.textTop + 80 * PageMetrics.lineHeight, accuracy: 1)
        XCTAssertGreaterThan(mark.frame.minY, preview.canvas.visibleTop)
        XCTAssertLessThan(mark.frame.maxY, preview.canvas.visibleTop + 900 - PageToolBar.occupiedHeight)

        preview.canvas.scroll(toTop: 0)
        preview.show(changedNote, changes: PageChanges(from: note, to: changedNote))
        preview.revealChange()
        XCTAssertEqual(preview.canvas.visibleTop, 0, "Whoever has scrolled away isn't taken back")
    }

    func testAChangeThatCanBeSeenScrollsNothing() {
        let preview = PagePreview()
        let note = makeNote(lineCount: 100)
        let changedNote = makeNote(lineCount: 100, changedLine: 45)
        preview.show(note, changes: PageChanges(), startingAt: 1_000)
        layOut(preview)

        preview.show(changedNote, changes: PageChanges(from: note, to: changedNote))
        preview.revealChange()

        XCTAssertEqual(preview.canvas.visibleTop, 1_000, accuracy: 1)
    }

    func testInkThatCannotBeReadIsLeftOut() {
        let preview = PagePreview()
        let page = NotePage(markdown: "Text", ink: NoteInk(drawingData: Data("damaged".utf8), anchors: [.page]))

        preview.show(makeStarterNote(title: "Trip", page: page), changes: PageChanges())

        XCTAssertEqual(preview.canvas.sheet.text.text, "Text")
        XCTAssertTrue(preview.canvas.drawing.strokes.isEmpty)
        XCTAssertEqual(preview.canvas.accessibilityElements?.count, 2)
    }

    func testAnEmptyPageShowsNoHintForWriting() {
        let preview = PagePreview()

        preview.show(makeStarterNote(), changes: PageChanges())

        XCTAssertTrue(preview.canvas.sheet.placeholder.isHidden)
    }

    // MARK: - Helpers

    private func makeNote(lineCount: Int, changedLine: Int? = nil) -> NoteDocument {
        let lines = (0..<lineCount).map { $0 == changedLine ? "Changed" : "Line \($0)" }
        return makeStarterNote(title: "Trip", page: NotePage(markdown: lines.joined(separator: "\n")))
    }

    private func layOut(_ preview: PagePreview) {
        preview.canvas.frame = CGRect(x: 0, y: 0, width: PageMetrics.width, height: 900)
        preview.canvas.layoutIfNeeded()
    }
}
