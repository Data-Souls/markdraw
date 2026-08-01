import Foundation
import Markdown

struct MarkdownPresentation: Equatable, Sendable {
    let blocks: [MarkdownBlock]

    /// Parses GitHub-Flavored Markdown into renderer-independent value types.
    static func parse(_ source: String) -> MarkdownPresentation {
        markdownPresentation(from: Document(parsing: source))
    }
}

indirect enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, content: [MarkdownInline])
    case paragraph([MarkdownInline])
    case codeBlock(language: String?, code: String)
    case unorderedList(items: [MarkdownListItem])
    case orderedList(start: Int, items: [MarkdownListItem])
    case blockQuote([MarkdownBlock])
    case table(MarkdownTable)
    case thematicBreak
    case html(String)
}

indirect enum MarkdownInline: Equatable, Sendable {
    case text(String)
    case emphasis([MarkdownInline])
    case strong([MarkdownInline])
    case strikethrough([MarkdownInline])
    case link(destination: String?, title: String?, isAutolink: Bool, content: [MarkdownInline])
    case image(alt: String, source: String?, title: String?)
    case code(String)
    case html(String)
    case softBreak
    case lineBreak

    var plainText: String {
        switch self {
        case let .text(value), let .code(value), let .html(value):
            return value
        case let .emphasis(content), let .strong(content), let .strikethrough(content):
            return content.plainText
        case let .link(_, _, _, content):
            return content.plainText
        case let .image(alt, source, _):
            return imagePlaceholder(alt: alt, source: source)
        case .softBreak:
            return " "
        case .lineBreak:
            return "\n"
        }
    }
}

struct MarkdownListItem: Equatable, Sendable {
    let checkbox: MarkdownCheckbox?
    let blocks: [MarkdownBlock]
}

enum MarkdownCheckbox: Equatable, Sendable {
    case checked
    case unchecked
}

struct MarkdownTable: Equatable, Sendable {
    let alignments: [MarkdownTableAlignment?]
    let header: [MarkdownTableCell]
    let rows: [[MarkdownTableCell]]
}

struct MarkdownTableCell: Equatable, Sendable {
    let content: [MarkdownInline]
}

enum MarkdownTableAlignment: Equatable, Sendable {
    case left
    case center
    case right
}

extension Array where Element == MarkdownInline {
    var plainText: String {
        map(\.plainText).joined()
    }
}

private func markdownPresentation(from document: Document) -> MarkdownPresentation {
    MarkdownPresentation(blocks: document.children.flatMap(markdownBlocks))
}

private func markdownBlocks(from markup: Markup) -> [MarkdownBlock] {
    if let heading = markup as? Heading {
        return [.heading(level: heading.level, content: markdownInlines(from: heading.children))]
    }

    if let paragraph = markup as? Paragraph {
        return [.paragraph(markdownInlines(from: paragraph.children))]
    }

    if let codeBlock = markup as? CodeBlock {
        return [.codeBlock(language: codeBlock.language, code: codeBlock.code)]
    }

    if let htmlBlock = markup as? HTMLBlock {
        return [.html(htmlBlock.rawHTML)]
    }

    if markup is ThematicBreak {
        return [.thematicBreak]
    }

    if let blockQuote = markup as? BlockQuote {
        return [.blockQuote(blockQuote.children.flatMap(markdownBlocks))]
    }

    if let unorderedList = markup as? UnorderedList {
        return [.unorderedList(items: unorderedList.listItems.map(markdownListItem))]
    }

    if let orderedList = markup as? OrderedList {
        return [
            .orderedList(
                start: Int(clamping: orderedList.startIndex),
                items: orderedList.listItems.map(markdownListItem)
            )
        ]
    }

    if let table = markup as? Table {
        return [.table(markdownTable(from: table))]
    }

    return markup.children.flatMap(markdownBlocks)
}

private func markdownListItem(from listItem: ListItem) -> MarkdownListItem {
    MarkdownListItem(
        checkbox: markdownCheckbox(from: listItem.checkbox),
        blocks: listItem.children.flatMap(markdownBlocks)
    )
}

private func markdownCheckbox(from checkbox: Checkbox?) -> MarkdownCheckbox? {
    switch checkbox {
    case .checked:
        return .checked
    case .unchecked:
        return .unchecked
    case nil:
        return nil
    }
}

private func markdownTable(from table: Table) -> MarkdownTable {
    MarkdownTable(
        alignments: table.columnAlignments.map(markdownTableAlignment),
        header: table.head.cells.map(markdownTableCell),
        rows: table.body.rows.map { row in
            row.cells.map(markdownTableCell)
        }
    )
}

private func markdownTableAlignment(
    from alignment: Table.ColumnAlignment?
) -> MarkdownTableAlignment? {
    switch alignment {
    case .left:
        return .left
    case .center:
        return .center
    case .right:
        return .right
    case nil:
        return nil
    }
}

private func markdownTableCell(from cell: Table.Cell) -> MarkdownTableCell {
    MarkdownTableCell(content: markdownInlines(from: cell.children))
}

private func markdownInlines<S: Sequence>(from markups: S) -> [MarkdownInline]
where S.Element == Markup {
    markups.flatMap(markdownInlines)
}

private func markdownInlines(from markup: Markup) -> [MarkdownInline] {
    if let text = markup as? Markdown.Text {
        return [.text(text.string)]
    }

    if let emphasis = markup as? Emphasis {
        return [.emphasis(markdownInlines(from: emphasis.children))]
    }

    if let strong = markup as? Strong {
        return [.strong(markdownInlines(from: strong.children))]
    }

    if let strikethrough = markup as? Strikethrough {
        return [.strikethrough(markdownInlines(from: strikethrough.children))]
    }

    if let link = markup as? Link {
        return [
            .link(
                destination: link.destination,
                title: link.title,
                isAutolink: link.isAutolink,
                content: markdownInlines(from: link.children)
            )
        ]
    }

    if let image = markup as? Markdown.Image {
        let alt = markdownInlines(from: image.children).plainText
        return [.image(alt: alt, source: image.source, title: image.title)]
    }

    if let inlineCode = markup as? InlineCode {
        return [.code(inlineCode.code)]
    }

    if let inlineHTML = markup as? InlineHTML {
        return [.html(inlineHTML.rawHTML)]
    }

    if markup is SoftBreak {
        return [.softBreak]
    }

    if markup is LineBreak {
        return [.lineBreak]
    }

    if let customInline = markup as? CustomInline {
        return [.text(customInline.text)]
    }

    return markup.children.flatMap(markdownInlines)
}

private func imagePlaceholder(alt: String, source: String?) -> String {
    let description = alt.trimmingCharacters(in: .whitespacesAndNewlines)
    let label = description.isEmpty ? "Image" : "Image: \(description)"

    guard let source, !source.isEmpty else {
        return "[\(label)]"
    }

    return "[\(label) — \(source)]"
}
