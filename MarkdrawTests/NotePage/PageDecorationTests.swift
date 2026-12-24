import XCTest

@testable import Markdraw

final class PageDecorationTests: XCTestCase {
    private let source = "- Item\n- [x] Done\n> Quote\n\n---\n\n```\ncode\n```"

    func testEveryKindOfFormattingHasItsShape() throws {
        let decorations = decorations(for: source)
        func frame(_ kind: PageDecoration.Kind) throws -> CGRect {
            try XCTUnwrap(decorations.first { $0.kind == kind }?.frame, "\(kind)")
        }

        XCTAssertEqual(decorations.count, 5)
        XCTAssertEqual(try frame(.bullet).midY, middle(ofLine: 0))
        XCTAssertEqual(try frame(.checkbox(isChecked: true, offset: 10)).midY, middle(ofLine: 1))
        XCTAssertEqual(try frame(.quoteBar).minY, top(ofLine: 2))
        XCTAssertEqual(try frame(.quoteBar).maxY, top(ofLine: 3))
        XCTAssertEqual(try frame(.rule).midY, middle(ofLine: 4))
        XCTAssertEqual(try frame(.codeBackground).minY, top(ofLine: 6))
        XCTAssertEqual(try frame(.codeBackground).maxY, top(ofLine: 9))
    }

    func testMarkersAreLeftOfTheirText() throws {
        let decorations = decorations(for: source)
        let indent = PageMetrics.textLeft + containerIndent(.list)

        for decoration in decorations {
            switch decoration.kind {
            case .bullet, .checkbox:
                XCTAssertGreaterThanOrEqual(decoration.frame.minX, PageMetrics.textLeft)
                XCTAssertLessThan(decoration.frame.maxX, indent)
            case .codeBackground, .quoteBar, .rule:
                XCTAssertGreaterThanOrEqual(decoration.frame.minX, PageMetrics.textLeft)
                XCTAssertLessThanOrEqual(decoration.frame.maxX, PageMetrics.textLeft + PageMetrics.textWidth)
            case .addition, .removal:
                XCTFail("Only the history has these")
            }
        }
    }

    func testAnEditedLineShowsItsOwnCharactersInstead() {
        let kinds = decorations(for: source, editedLines: 0..<5).map(\.kind)

        XCTAssertEqual(kinds, [.codeBackground, .quoteBar])
    }

    func testAQuoteWithinAQuoteHasABarOfItsOwn() {
        let bars = decorations(for: "> One\n> > Two\n> Three\n\n> Four").filter { $0.kind == .quoteBar }

        XCTAssertEqual(
            bars.map { [$0.frame.minY, $0.frame.maxY] },
            [
                [top(ofLine: 0), top(ofLine: 3)],
                [top(ofLine: 4), top(ofLine: 5)],
                [top(ofLine: 1), top(ofLine: 3)],
            ],
            "The third line belongs to the inner quote, because its paragraph goes on"
        )
        XCTAssertGreaterThan(bars[2].frame.minX, bars[0].frame.minX)
    }

    func testCodeBlocksRightBelowEachOtherStayApart() {
        let backgrounds = decorations(for: "```\na\n```\n```\nb\n```").filter { $0.kind == .codeBackground }

        XCTAssertEqual(
            backgrounds.map { [$0.frame.minY, $0.frame.maxY] },
            [[top(ofLine: 0), top(ofLine: 3)], [top(ofLine: 3), top(ofLine: 6)]]
        )
    }

    // MARK: - Helpers

    private func decorations(for source: String, editedLines: Range<Int> = 0..<0) -> [PageDecoration] {
        pageDecorations(
            for: MarkdownOutline(parsing: source),
            in: makePageLayout(for: source),
            editedLines: editedLines
        )
    }

    private func top(ofLine line: Int) -> Double {
        PageMetrics.textTop + Double(line) * PageMetrics.lineHeight
    }

    private func middle(ofLine line: Int) -> Double {
        top(ofLine: line) + PageMetrics.lineHeight / 2
    }
}
