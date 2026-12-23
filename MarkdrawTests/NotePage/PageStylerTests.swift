import XCTest

@testable import Markdraw

final class PageStylerTests: XCTestCase {
    func testEditingALineOnlyChangesItsColors() {
        let lineCount = MarkdownOutline(parsing: sampleMarkdown).lines.count
        let resting = lineStyles(sampleMarkdown)
        let edited = lineStyles(sampleMarkdown, editedLines: 0..<lineCount)

        XCTAssertNotEqual(resting, edited)
        XCTAssertEqual(resting.map(\.paragraph), edited.map(\.paragraph))
        XCTAssertEqual(resting.map(characterStylesWithoutColor), edited.map(characterStylesWithoutColor))
    }

    func testStylesCoverEveryCharacter() {
        let styles = lineStyles(sampleMarkdown)

        XCTAssertEqual(styles.map(\.length).reduce(0, +), sampleMarkdown.utf16.count)
        for style in styles {
            var end = 0
            for run in style.runs {
                XCTAssertEqual(run.range.lowerBound, end)
                end = run.range.upperBound
            }
        }
    }

    func testFormattingCharactersOnlyShowOnTheEditedLine() {
        let source = "# One\n# Two\n- Three"
        let styles = lineStyles(source, editedLines: 1..<2)

        XCTAssertEqual(styles.map { $0.runs[0].style.color }, [.hidden, .syntax, .hidden])
        XCTAssertEqual(styles.map { $0.runs[1].style.color }, [.text, .text, .text])
    }

    func testCharactersWithinALineAreAlwaysDimmed() {
        let styles = lineStyles("A **word**")

        XCTAssertEqual(styles[0].runs.map(\.style.color), [.text, .syntax, .text, .syntax])
        XCTAssertEqual(styles[0].runs.map(\.style.isBold), [false, false, true, false])
    }

    func testAListsNumbersAlwaysShow() {
        let styles = lineStyles("> 1. One")

        XCTAssertEqual(styles[0].runs.map(\.style.color), [.hidden, .text])
    }

    func testTextStartsAtTheSamePlaceOnEveryLineOfItsKind() {
        let source = "# Heading\n\nText\n\n- [ ] Task\n- Item\n1. Number\n10. Number\n   more"
        for style in lineStyles(source) {
            XCTAssertGreaterThanOrEqual(style.paragraph.firstLineIndent, 0)
            XCTAssertLessThanOrEqual(style.paragraph.firstLineIndent, style.paragraph.indent)
        }
        let indents = lineStyles(source).map(\.paragraph.indent)
        XCTAssertEqual(indents[0], PageMetrics.gutter)
        XCTAssertEqual(indents[2], PageMetrics.gutter)
        XCTAssertEqual(Set(indents[4...]).count, 1)
        XCTAssertGreaterThan(indents[4], PageMetrics.gutter)
    }

    // MARK: - Helpers

    private func lineStyles(_ source: String, editedLines: Range<Int> = 0..<0) -> [PageLineStyle] {
        var styler = PageStyler()
        return styler.lineStyles(
            for: MarkdownOutline(parsing: source),
            source: source as NSString,
            editedLines: editedLines
        )
    }

    private func characterStylesWithoutColor(_ line: PageLineStyle) -> [PageTextStyle] {
        line.runs.flatMap { run in
            var style = run.style
            style.color = .text
            return Array(repeating: style, count: run.range.count)
        }
    }
}
