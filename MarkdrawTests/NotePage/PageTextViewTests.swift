import UIKit
import XCTest

@testable import Markdraw

@MainActor
final class PageTextViewTests: XCTestCase {
    private var styler = PageStyler()

    func testLinesHaveTheirExactHeights() {
        let layout = layout(of: "One\n\nTwo\n# Heading\nThree")

        XCTAssertEqual(layout.lines.map(\.top), [112, 138, 164, 190, 234])
        XCTAssertEqual(layout.lines.map(\.height), [26, 26, 26, 44, 26])
        XCTAssertEqual(layout.lines.map(\.start), [0, 4, 5, 9, 19])
        XCTAssertEqual(layout.textLength, 24)
    }

    func testThereIsAlwaysALineForTheCaret() {
        XCTAssertEqual(layout(of: "").lines.map(\.top), [112])
        XCTAssertEqual(layout(of: "One\n").lines.map(\.top), [112, 138])
        XCTAssertEqual(layout(of: "\n").lines.map(\.top), [112, 138])
        XCTAssertEqual(layout(of: "\n\n").lines.map(\.top), [112, 138, 164])
        XCTAssertEqual(layout(of: "# One\n\n\n").lines.map(\.top), [112, 156, 182, 208])
        XCTAssertEqual(layout(of: "# One\n\n\n").textBottom, 234)
    }

    func testALongParagraphHasSeveralLines() {
        let source = "One\n" + String(repeating: "word ", count: 60) + "\nEnd"
        let layout = layout(of: source)

        XCTAssertGreaterThan(layout.lines.count, 4)
        XCTAssertEqual(layout.textBottom, 112 + Double(layout.lines.count) * 26)
        for (line, next) in zip(layout.lines, layout.lines.dropFirst()) {
            XCTAssertEqual(line.start + line.length, next.start)
        }
        for line in layout.lines {
            XCTAssertLessThanOrEqual(line.textMaxX, PageMetrics.textLeft + PageMetrics.textWidth + 1)
        }
    }

    /// Text from other apps can bring its own kinds of line breaks along, such as soft returns.
    func testEveryKindOfLineBreakStartsALine() {
        for lineBreak in ["\n", "\r\n", "\r", "\u{2028}", "\u{2029}"] {
            let layout = layout(of: ["One", "Two", "Three"].joined(separator: lineBreak))
            let length = lineBreak.utf16.count

            XCTAssertEqual(layout.lines.map(\.top), [112, 138, 164], lineBreak.debugDescription)
            XCTAssertEqual(layout.lines.map(\.start), [0, 3 + length, 6 + 2 * length], lineBreak.debugDescription)
        }
    }

    /// Ink next to the text would be in the wrong place if text moved just because the caret did.
    func testEditingALineNeverMovesAnyText() {
        let lineCount = MarkdownOutline(parsing: sampleMarkdown).lines.count
        let resting = layout(of: sampleMarkdown)

        XCTAssertEqual(layout(of: sampleMarkdown, editedLines: 0..<lineCount), resting)
        for line in 0..<lineCount {
            XCTAssertEqual(layout(of: sampleMarkdown, editedLines: line..<line + 1), resting, "Line \(line)")
        }
    }

    func testFormattingOnlyWhatChangedLooksLikeFormattingEverything() {
        let text = PageTextView()
        text.replaceText(with: sampleMarkdown)
        format(text)

        for (position, insertion) in [(0, "> "), (40, "**"), (200, "\n\n"), (330, "```\n"), (12, "🗺️")] {
            text.replaceCharacters(in: NSRange(location: position, length: 0), with: insertion)
            format(text)

            let fresh = PageTextView()
            fresh.replaceText(with: text.text)
            format(fresh)
            XCTAssertEqual(text.pageLayout(), fresh.pageLayout(), "After \(insertion.debugDescription)")
            XCTAssertTrue(
                text.attributedText.isEqual(to: fresh.attributedText),
                "After \(insertion.debugDescription)"
            )
        }
    }

    func testTheColumnsOfATableLineUp() {
        let source = "| Item | Cost | Paid |\n| :--- | ---: | :---: |\n| Ferry | 12 | **yes** |\n| Hut for two | 1400 | |"
        let text = PageTextView()
        text.replaceText(with: source)
        format(text)

        var start = 0
        var bars: [[CGFloat]] = []
        for row in source.components(separatedBy: "\n") {
            bars.append(
                row.enumerated().filter { $0.element == "|" }.map { column, _ in
                    text.attributedText.attributedSubstring(from: NSRange(location: start, length: column)).size().width
                }
            )
            start += row.count + 1
        }

        XCTAssertEqual(bars.map(\.count), [4, 4, 4, 4])
        for column in 0..<4 {
            let positions = bars.map { $0[column] }
            XCTAssertLessThan((positions.max() ?? 0) - (positions.min() ?? 0), 1, "Column \(column): \(positions)")
        }
    }

    func testTheEndOfTheSelectionThatWasMovedMatters() {
        func focus(from old: Range<Int>, to new: Range<Int>) -> SelectionFocus {
            SelectionFocus(from: NSRange(old), to: NSRange(new))
        }

        XCTAssertEqual(focus(from: 5..<5, to: 5..<9), .end)
        XCTAssertEqual(focus(from: 5..<9, to: 5..<7), .end)
        XCTAssertEqual(focus(from: 5..<9, to: 2..<9), .start)
        XCTAssertEqual(focus(from: 5..<9, to: 9..<9), .start)
        XCTAssertEqual(focus(from: 5..<9, to: 2..<5), .all)
        XCTAssertEqual(focus(from: 5..<5, to: 0..<20), .all)
    }

    func testReplacingTheTextKeepsCharactersWhole() {
        let text = PageTextView()
        for newText in ["👍", "👎", "👨‍👩‍👧", "👨‍👩‍👦", "e", "e\u{301}", "", "Ü👍\r\n"] {
            text.replaceText(with: newText)
            XCTAssertEqual(text.text, newText)
        }
    }

    func testReplacingTheTextLeavesTheCaretBehindTheChange() {
        let text = PageTextView()
        text.replaceText(with: "One three")
        text.replaceText(with: "One, two, three")

        XCTAssertEqual(text.selectedRange, NSRange(location: 9, length: 0))
    }

    // MARK: - Helpers

    private func layout(of source: String, editedLines: Range<Int> = 0..<0) -> PageLayout {
        let text = PageTextView()
        text.replaceText(with: source)
        format(text, editedLines: editedLines)
        return text.pageLayout()
    }

    private func format(_ text: PageTextView, editedLines: Range<Int> = 0..<0) {
        text.format(
            styler.lineStyles(
                for: MarkdownOutline(parsing: text.text),
                source: text.textStorage.mutableString,
                editedLines: editedLines
            )
        )
    }
}
