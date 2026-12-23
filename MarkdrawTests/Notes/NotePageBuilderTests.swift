import PencilKit
import XCTest

@testable import Markdraw

final class NotePageBuilderTests: XCTestCase {
    func testADrawingGetsBlankLinesBetweenTheTexts() throws {
        var builder = NotePageBuilder()
        builder.append(markdown: "# Trip")
        builder.append(drawing(CGRect(x: 100, y: 900, width: 200, height: 100)))
        builder.append(markdown: "Back on Sunday.")

        let page = builder.page
        let blankLines = page.markdown.dropFirst("# Trip\n\n".count).prefix { $0 == "\n" }.count

        XCTAssertEqual(
            page.markdown,
            "# Trip\n\n" + String(repeating: "\n", count: blankLines) + "Back on Sunday."
        )
        XCTAssertGreaterThanOrEqual(Double(blankLines) * PageMetrics.lineHeight, 100)
        XCTAssertLessThan(Double(blankLines) * PageMetrics.lineHeight, 100 + 2 * PageMetrics.lineHeight)
        XCTAssertEqual(page.ink?.anchors, [InkAnchor(offset: 8, lineTop: 164)])
        XCTAssertEqual(try inkBounds(of: page).minY, 164 + 8, accuracy: 2)
        XCTAssertEqual(try inkBounds(of: page).minX, 100, accuracy: 2)
    }

    func testAWideDrawingIsScaledDownToThePage() throws {
        var builder = NotePageBuilder()
        builder.append(drawing(CGRect(x: 50, y: 0, width: 1_600, height: 400)))

        let bounds = try inkBounds(of: builder.page)

        XCTAssertGreaterThanOrEqual(bounds.minX, 0)
        XCTAssertLessThanOrEqual(bounds.maxX, PageMetrics.width)
        XCTAssertEqual(bounds.width / bounds.height, 4, accuracy: 0.1)
    }

    func testADrawingFromTheEdgeIsMovedOntoThePage() throws {
        var builder = NotePageBuilder()
        builder.append(drawing(CGRect(x: 1_000, y: 0, width: 200, height: 50)))

        let bounds = try inkBounds(of: builder.page)

        XCTAssertEqual(bounds.width, 200, accuracy: 6)
        XCTAssertLessThanOrEqual(bounds.maxX, PageMetrics.width)
    }

    func testEmptyPiecesAddNothing() {
        var builder = NotePageBuilder()
        builder.append(markdown: "")
        builder.append(PKDrawing())
        builder.append(markdown: "Text")
        builder.append(markdown: " \n ")
        builder.append(PKDrawing())

        XCTAssertEqual(builder.page, NotePage(markdown: "Text"))
    }

    func testLineBreaksFromOtherSystemsBecomeOrdinaryOnes() {
        var builder = NotePageBuilder()
        builder.append(markdown: "One\r\nTwo")

        XCTAssertEqual(builder.page.markdown, "One\nTwo")
    }

    func testAPageStaysAsItIs() throws {
        let page = page("One\nTwo", ink: CGRect(x: 300, y: 140, width: 50, height: 20), offset: 5, lineTop: 138)

        let copy = try NotePageBuilder(page).page

        XCTAssertEqual(copy.markdown, page.markdown)
        XCTAssertEqual(copy.ink?.anchors, page.ink?.anchors)
        XCTAssertEqual(try inkBounds(of: copy), try inkBounds(of: page))
    }

    func testAddedContentGoesBelowInkThatReachesPastTheText() throws {
        let page = page("One", ink: CGRect(x: 300, y: 120, width: 100, height: 300), offset: 1, lineTop: 112)
        var builder = try NotePageBuilder(page)
        builder.append(markdown: "Two")

        let markdown = builder.page.markdown
        let lineTop = PageMetrics.textTop + Double(markdown.count { $0 == "\n" }) * PageMetrics.lineHeight

        XCTAssertTrue(markdown.hasPrefix("One\n\n"))
        XCTAssertTrue(markdown.hasSuffix("\nTwo"))
        XCTAssertGreaterThanOrEqual(lineTop, 420)
        XCTAssertLessThan(lineTop, 420 + 2 * PageMetrics.lineHeight)
    }

    func testInkOfAnAddedPageStaysWithItsText() throws {
        var builder = try NotePageBuilder(
            page("One", ink: CGRect(x: 300, y: 114, width: 50, height: 20), offset: 1, lineTop: 112)
        )
        try builder.append(
            page("Two\nThree", ink: CGRect(x: 300, y: 140, width: 50, height: 20), offset: 5, lineTop: 138)
        )

        let page = builder.page
        let start = page.markdown.utf16.count - "Two\nThree".utf16.count

        XCTAssertEqual(page.markdown, "One\n\nTwo\nThree")
        XCTAssertEqual(
            page.ink?.anchors,
            [InkAnchor(offset: 1, lineTop: 112), InkAnchor(offset: start + 5, lineTop: 138)]
        )
    }

    func testInkAboveTheTextOfAnAddedPageGetsRoom() throws {
        let drawingData = drawing(CGRect(x: 300, y: 60, width: 50, height: 20)).dataRepresentation()
        var builder = try NotePageBuilder(NotePage(markdown: "One"))
        try builder.append(NotePage(markdown: "Two", ink: NoteInk(drawingData: drawingData, anchors: [.page])))

        let page = builder.page
        let blankLines = page.markdown.dropFirst("One\n\n".count).prefix { $0 == "\n" }.count

        XCTAssertGreaterThanOrEqual(Double(blankLines) * PageMetrics.lineHeight, PageMetrics.textTop - 60)
        XCTAssertEqual(
            page.ink?.anchors,
            [InkAnchor(offset: page.markdown.utf16.count - 3, lineTop: PageMetrics.textTop)]
        )
    }

    func testAnchorsThatDoNotFitTheDrawingAreNotUsed() throws {
        let ink = NoteInk(drawingData: makeTestDrawing().dataRepresentation(), anchors: [])

        let page = try NotePageBuilder(NotePage(markdown: "One", ink: ink)).page

        XCTAssertEqual(page.ink?.anchors, [.page])
    }

    // MARK: - Helpers

    private func drawing(_ rect: CGRect) -> PKDrawing {
        PKDrawing(strokes: [makeStroke(in: rect, seed: 1)])
    }

    private func page(_ markdown: String, ink rect: CGRect, offset: Int, lineTop: Double) -> NotePage {
        NotePage(
            markdown: markdown,
            ink: NoteInk(
                drawingData: drawing(rect).dataRepresentation(),
                anchors: [InkAnchor(offset: offset, lineTop: lineTop)]
            )
        )
    }

    private func inkBounds(of page: NotePage) throws -> CGRect {
        try PKDrawing(data: XCTUnwrap(page.ink?.drawingData)).bounds
    }
}
