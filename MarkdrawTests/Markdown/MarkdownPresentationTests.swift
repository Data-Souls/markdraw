import Foundation
import XCTest
@testable import Markdraw

final class MarkdownPresentationTests: XCTestCase {
    func testParsesHeadingsAndInlineFormatting() throws {
        let presentation = MarkdownPresentation.parse(
            """
            # **Markdraw**

            Use *emphasis*, **strong**, ~~removed~~, [site](https://example.com "Example"), <https://swift.org>, and `code`.
            """
        )

        XCTAssertEqual(presentation.blocks.count, 2)

        guard case let .heading(level, heading) = presentation.blocks[0] else {
            return XCTFail("Expected a heading")
        }
        XCTAssertEqual(level, 1)
        XCTAssertEqual(heading, [.strong([.text("Markdraw")])])

        guard case let .paragraph(content) = presentation.blocks[1] else {
            return XCTFail("Expected a paragraph")
        }
        XCTAssertTrue(content.contains(.emphasis([.text("emphasis")])))
        XCTAssertTrue(content.contains(.strong([.text("strong")])))
        XCTAssertTrue(content.contains(.strikethrough([.text("removed")])))
        XCTAssertTrue(content.contains(.code("code")))
        XCTAssertTrue(
            content.contains(
                .link(
                    destination: "https://example.com",
                    title: "Example",
                    isAutolink: false,
                    content: [.text("site")]
                )
            )
        )
        XCTAssertTrue(
            content.contains(
                .link(
                    destination: "https://swift.org",
                    title: nil,
                    isAutolink: true,
                    content: [.text("https://swift.org")]
                )
            )
        )
    }

    func testParsesSoftAndHardLineBreaks() throws {
        let presentation = MarkdownPresentation.parse("Soft\nbreak\\\nhard")

        guard case let .paragraph(content) = try XCTUnwrap(presentation.blocks.first) else {
            return XCTFail("Expected a paragraph")
        }

        XCTAssertEqual(
            content,
            [
                .text("Soft"),
                .softBreak,
                .text("break"),
                .lineBreak,
                .text("hard")
            ]
        )
        XCTAssertEqual(content.plainText, "Soft break\nhard")
    }

    func testParsesFencedCodeBlocks() throws {
        let presentation = MarkdownPresentation.parse(
            """
            ```swift
            let answer = 42
            ```
            """
        )

        guard case let .codeBlock(language, code) = try XCTUnwrap(presentation.blocks.first) else {
            return XCTFail("Expected a code block")
        }

        XCTAssertEqual(language, "swift")
        XCTAssertEqual(code.trimmingCharacters(in: .newlines), "let answer = 42")
    }

    func testParsesOrderedUnorderedAndTaskLists() throws {
        let presentation = MarkdownPresentation.parse(
            """
            - Plain
            - [x] Complete
            - [ ] Pending

            3. Third
            4. Fourth
            """
        )

        XCTAssertEqual(presentation.blocks.count, 2)

        guard case let .unorderedList(items) = presentation.blocks[0] else {
            return XCTFail("Expected an unordered list")
        }
        XCTAssertEqual(items.map(\.checkbox), [nil, .checked, .unchecked])
        XCTAssertEqual(items[0].blocks, [.paragraph([.text("Plain")])])
        XCTAssertEqual(items[1].blocks, [.paragraph([.text("Complete")])])
        XCTAssertEqual(items[2].blocks, [.paragraph([.text("Pending")])])

        guard case let .orderedList(start, orderedItems) = presentation.blocks[1] else {
            return XCTFail("Expected an ordered list")
        }
        XCTAssertEqual(start, 3)
        XCTAssertEqual(orderedItems.count, 2)
        XCTAssertEqual(orderedItems[0].blocks, [.paragraph([.text("Third")])])
    }

    func testParsesNestedListsInsideListItems() throws {
        let presentation = MarkdownPresentation.parse(
            """
            - Parent
              1. Child one
              2. Child two
            """
        )

        guard case let .unorderedList(items) = try XCTUnwrap(presentation.blocks.first),
              let item = items.first else {
            return XCTFail("Expected a nested list")
        }

        XCTAssertEqual(item.blocks.first, .paragraph([.text("Parent")]))
        guard case let .orderedList(start, nestedItems) = try XCTUnwrap(item.blocks.last) else {
            return XCTFail("Expected an ordered child list")
        }
        XCTAssertEqual(start, 1)
        XCTAssertEqual(nestedItems.count, 2)
    }

    func testParsesBlockQuotesAndThematicBreaks() throws {
        let presentation = MarkdownPresentation.parse(
            """
            > ## Quoted
            > Body

            ---
            """
        )

        XCTAssertEqual(presentation.blocks.count, 2)
        XCTAssertEqual(
            presentation.blocks[0],
            .blockQuote([
                .heading(level: 2, content: [.text("Quoted")]),
                .paragraph([.text("Body")])
            ])
        )
        XCTAssertEqual(presentation.blocks[1], .thematicBreak)
    }

    func testParsesTablesWithColumnAlignment() throws {
        let presentation = MarkdownPresentation.parse(
            """
            | Left | Center | Right |
            | :--- | :----: | ----: |
            | A | B | C |
            | D | **E** | F |
            """
        )

        guard case let .table(table) = try XCTUnwrap(presentation.blocks.first) else {
            return XCTFail("Expected a table")
        }

        XCTAssertEqual(table.alignments, [.left, .center, .right])
        XCTAssertEqual(
            table.header,
            [
                MarkdownTableCell(content: [.text("Left")]),
                MarkdownTableCell(content: [.text("Center")]),
                MarkdownTableCell(content: [.text("Right")])
            ]
        )
        XCTAssertEqual(table.rows.count, 2)
        XCTAssertEqual(table.rows[1][1].content, [.strong([.text("E")])])
    }

    func testPreservesRawHTMLLiterally() throws {
        let presentation = MarkdownPresentation.parse(
            """
            Text <kbd>Command</kbd>.

            <section data-kind="note">
            Literal HTML
            </section>
            """
        )

        guard case let .paragraph(inlines) = presentation.blocks[0] else {
            return XCTFail("Expected an inline HTML paragraph")
        }
        XCTAssertTrue(inlines.contains(.html("<kbd>")))
        XCTAssertTrue(inlines.contains(.html("</kbd>")))

        guard case let .html(rawHTML) = presentation.blocks[1] else {
            return XCTFail("Expected an HTML block")
        }
        XCTAssertTrue(rawHTML.contains("<section data-kind=\"note\">"))
        XCTAssertTrue(rawHTML.contains("Literal HTML"))
        XCTAssertTrue(rawHTML.contains("</section>"))
    }

    func testImagesBecomeAccessibleTextAndLinkPlaceholders() throws {
        let presentation = MarkdownPresentation.parse(
            "![Architecture](https://example.com/diagram.png \"System diagram\") and ![](local.png)"
        )

        guard case let .paragraph(content) = try XCTUnwrap(presentation.blocks.first) else {
            return XCTFail("Expected an image paragraph")
        }

        XCTAssertEqual(
            content[0],
            .image(
                alt: "Architecture",
                source: "https://example.com/diagram.png",
                title: "System diagram"
            )
        )
        XCTAssertEqual(
            content[0].plainText,
            "[Image: Architecture — https://example.com/diagram.png]"
        )
        XCTAssertEqual(content[2], .image(alt: "", source: "local.png", title: nil))
        XCTAssertEqual(content[2].plainText, "[Image — local.png]")
    }
}
