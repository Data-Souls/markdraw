import XCTest

@testable import Markdraw

final class MarkdownOutlineTests: XCTestCase {
    // MARK: - Blocks

    func testAnEmptyTextHasOneLine() {
        XCTAssertEqual(MarkdownOutline(parsing: "").lines, [MarkdownLine(range: 0..<0, contentStart: 0)])
    }

    func testHeadings() {
        let source = "# One\n\n### Three ###\n\nUnder\nlined\n===\n\n#Not one"
        let lines = MarkdownOutline(parsing: source).lines

        XCTAssertEqual(
            lines.map(\.kind),
            [
                .heading(level: 1), .text, .heading(level: 3), .text,
                .heading(level: 1), .heading(level: 1), .headingUnderline, .text, .text,
            ]
        )
        XCTAssertEqual(contents(of: source), ["One", "", "Three ###", "", "Under", "lined", "===", "", "#Not one"])
        XCTAssertEqual(styled(source), [" ###": .syntax])
    }

    func testLists() {
        let source = "- One\n  1. Two\n\n     More\n- [ ] Three\n- [x] Four\n* Five"
        let lines = MarkdownOutline(parsing: source).lines

        XCTAssertEqual(
            lines.map(\.marker),
            [
                .bullet, .number, nil, nil, .task(isDone: false, box: offset(of: "[ ]", in: source) + 1),
                .task(isDone: true, box: offset(of: "[x]", in: source) + 1), .bullet,
            ]
        )
        XCTAssertEqual(lines.map(\.containers.count), [1, 2, 0, 2, 1, 1, 1])
        XCTAssertEqual(contents(of: source), ["One", "Two", "", "More", "Three", "Four", "Five"])
    }

    func testQuotes() {
        let source = "> One\n> > Two\nstill two\n>\n> - Three"
        let lines = MarkdownOutline(parsing: source).lines

        XCTAssertEqual(
            lines.map(\.containers),
            [[.quote], [.quote, .quote], [.quote, .quote], [.quote], [.quote, .list]]
        )
        XCTAssertEqual(contents(of: source), ["One", "Two", "still two", "", "Three"])
    }

    func testCode() {
        let source = "```swift\nlet a = 1\n\n  # b\n```\n\n    indented\n\n~~~\nopen"
        let lines = MarkdownOutline(parsing: source).lines

        XCTAssertEqual(
            lines.map(\.kind),
            [.codeFence, .code, .code, .code, .codeFence, .text, .code, .text, .codeFence, .code]
        )
        XCTAssertEqual(contents(of: source)[3], "  # b", "Indentation is a part of the code")
        XCTAssertEqual(contents(of: source)[6], "indented")
    }

    func testTables() throws {
        let source = "| Item | Cost | Paid |\n| :-- | --: | :-: |\n| **Hut** | 140 | |\n|| a \\| b |\\\n\nAfter"
        let lines = MarkdownOutline(parsing: source).lines

        XCTAssertEqual(lines.map(\.kind), [.tableHeader, .tableDelimiter, .tableRow, .tableRow, .text, .text])
        for line in lines[..<4] {
            XCTAssertEqual(line.cells.map(\.alignment), [.leading, .trailing, .center])
        }
        XCTAssertEqual(
            lines[..<4].map { cells(of: $0, in: source) },
            [
                [" Item ", " Cost ", " Paid "],
                [" :-- ", " --: ", " :-: "],
                [" **Hut** ", " 140 ", " "],
                ["", " a \\| b ", "\\"],
            ]
        )
        XCTAssertEqual(styled(source)["Hut"], .strong)
    }

    func testTablesWithinOtherBlocks() {
        let source = "> a | b\n> --|--\n> c | d | too many\n\n- | a |\n  |---|\n  | b |"
        let lines = MarkdownOutline(parsing: source).lines

        XCTAssertEqual(
            lines.map { cells(of: $0, in: source) },
            [["a ", " b"], ["--", "--"], ["c ", " d "], [], [" a "], ["---"], [" b "]]
        )
    }

    func testRulesAndHTML() {
        let source = "---\n\n<div>\nHTML\n</div>\n\nText"

        XCTAssertEqual(
            MarkdownOutline(parsing: source).lines.map(\.kind),
            [.rule, .text, .html, .html, .html, .text, .text]
        )
    }

    // MARK: - Text

    func testInlineStyles() {
        XCTAssertEqual(
            styled("**a** *b* ***c*** ~~d~~ `e` <br>"),
            [
                "**": .syntax, "a": .strong, "*": .syntax, "b": .emphasis, "***": .syntax, "c": [.strong, .emphasis],
                "~~": .syntax, "d": .strikethrough, "`": .syntax, "e": .code, "<br>": .html,
            ]
        )
    }

    func testStylesGoOnInTheNextLine() {
        let source = "> **one\n>   two** and `three\n> four`"
        let styles = styled(source)

        XCTAssertEqual(styles["one"], .strong)
        XCTAssertEqual(styles["two"], .strong)
        XCTAssertEqual(styles["three"], .code)
        XCTAssertEqual(styles["four"], .code)
    }

    func testPositionsCountUTF16Units() {
        let source = "🗺️ Grüße **日本** 👍 *ja*\r\n# 😀 Ü"
        let styles = styled(source)

        XCTAssertEqual(styles["日本"], .strong)
        XCTAssertEqual(styles["ja"], .emphasis)
        XCTAssertEqual(contents(of: source), ["🗺️ Grüße **日本** 👍 *ja*", "😀 Ü"])
        XCTAssertEqual(MarkdownOutline(parsing: source).lines.last?.range.upperBound, source.utf16.count)
    }

    func testLinks() {
        let source = "A [**link**](https://example.com \"Title\") and <https://example.org>.\nEnd"
        let outline = MarkdownOutline(parsing: source)
        func destination(at text: String) -> String? {
            outline.linkDestination(at: offset(of: text, in: source) + 1)
        }

        XCTAssertEqual(styled(source)["link"], [.link, .strong])
        XCTAssertEqual(destination(at: "link"), "https://example.com")
        XCTAssertEqual(destination(at: "example.com"), "https://example.com")
        XCTAssertEqual(destination(at: "https://example.org"), "https://example.org")
        XCTAssertNil(outline.linkDestination(at: 0))
        XCTAssertNil(destination(at: " and "))
        XCTAssertNil(destination(at: "End"))
        XCTAssertNil(MarkdownOutline(parsing: "").linkDestination(at: 0))
    }

    // MARK: - Any text

    /// Every beginning of the sample is a text that somebody could be in the middle of typing.
    func testOutlinesCoverTheWholeTextWhateverItIs() {
        let source = Array(sampleMarkdown)
        var problems: [String] = []
        for length in 0...source.count {
            let text = String(source[..<length])
            for lineBreak in ["\n", "\r\n"] {
                let text = text.replacingOccurrences(of: "\n", with: lineBreak)
                problems += outlineProblems(in: text).map { "\(length): \($0)" }
            }
        }

        XCTAssertEqual(problems, [])
    }

    private func outlineProblems(in source: String) -> [String] {
        let outline = MarkdownOutline(parsing: source)
        let text = source as NSString
        var problems: [String] = []
        var start = 0
        for (index, line) in outline.lines.enumerated() {
            if line.range.lowerBound != start {
                problems.append("line \(index) starts at \(line.range.lowerBound) and not at \(start)")
            }
            if !(line.range.lowerBound...line.range.upperBound).contains(line.contentStart) {
                problems.append("line \(index) has its text at \(line.contentStart), outside of \(line.range)")
            }
            var end = line.contentStart
            for span in line.spans {
                if span.range.isEmpty || span.range.lowerBound < end || span.range.upperBound > line.range.upperBound {
                    problems.append("line \(index) has a part at \(span.range), after \(end)")
                }
                end = span.range.upperBound
            }
            start = line.range.upperBound
            if index < outline.lines.count - 1 {
                let isPair = start + 1 < text.length && text.substring(with: NSRange(start..<start + 2)) == "\r\n"
                start += isPair ? 2 : 1
            }
        }
        if start != text.length {
            problems.append("the lines end at \(start) and the text at \(text.length)")
        }
        return problems
    }

    // MARK: - Helpers

    private func contents(of source: String) -> [String] {
        MarkdownOutline(parsing: source).lines.map { (source as NSString).substring(with: NSRange($0.content)) }
    }

    /// The styles of all parts that aren't plain text.
    private func styled(_ source: String) -> [String: MarkdownLine.Style] {
        let spans = MarkdownOutline(parsing: source).lines.flatMap(\.spans)
        return Dictionary(
            spans.map { ((source as NSString).substring(with: NSRange($0.range)), $0.style) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    private func cells(of line: MarkdownLine, in source: String) -> [String] {
        line.cells.map { (source as NSString).substring(with: NSRange($0.range)) }
    }

    private func offset(of text: String, in source: String) -> Int {
        (source as NSString).range(of: text).location
    }
}
