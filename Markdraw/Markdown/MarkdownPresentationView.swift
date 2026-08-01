import Foundation
import SwiftUI

struct MarkdownPreview: View {
    private let presentation: MarkdownPresentation

    init(source: String) {
        presentation = .parse(source)
    }

    var body: some View {
        MarkdownPresentationView(presentation: presentation)
    }
}

struct MarkdownPresentationView: View {
    let presentation: MarkdownPresentation

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(presentation.blocks.enumerated()), id: \.offset) { _, block in
                MarkdownBlockView(block: block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MarkdownBlockView: View {
    let block: MarkdownBlock

    var body: some View {
        switch block {
        case let .heading(level, content):
            Text(markdownAttributedString(from: content))
                .font(headingFont(for: level))
                .fontWeight(level <= 2 ? .bold : .semibold)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
        case let .paragraph(content):
            Text(markdownAttributedString(from: content))
                .lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        case let .codeBlock(language, code):
            MarkdownCodeBlockView(language: language, code: code)
        case let .unorderedList(items):
            MarkdownListView(style: .unordered, items: items)
        case let .orderedList(start, items):
            MarkdownListView(style: .ordered(start: start), items: items)
        case let .blockQuote(blocks):
            MarkdownBlockQuoteView(blocks: blocks)
        case let .table(table):
            MarkdownTableView(table: table)
        case .thematicBreak:
            Divider()
                .padding(.vertical, 4)
                .accessibilityLabel("Thematic break")
        case let .html(rawHTML):
            Text(rawHTML)
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityLabel("Raw HTML: \(rawHTML)")
        }
    }
}

private struct MarkdownCodeBlockView: View {
    let language: String?
    let code: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let language, !language.isEmpty {
                Text(language)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
            }

            ScrollView(.horizontal) {
                Text(code)
                    .font(.system(.body, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(codeAccessibilityLabel)
    }

    private var codeAccessibilityLabel: String {
        guard let language, !language.isEmpty else {
            return "Code block: \(code)"
        }

        return "\(language) code block: \(code)"
    }
}

private enum MarkdownListStyle {
    case unordered
    case ordered(start: Int)
}

private struct MarkdownListView: View {
    let style: MarkdownListStyle
    let items: [MarkdownListItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .top, spacing: 8) {
                    MarkdownListMarker(
                        checkbox: item.checkbox,
                        fallback: markerText(at: index)
                    )
                    .frame(width: 30, alignment: .trailing)

                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(item.blocks.enumerated()), id: \.offset) { _, block in
                            MarkdownBlockView(block: block)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func markerText(at index: Int) -> String {
        switch style {
        case .unordered:
            return "•"
        case let .ordered(start):
            let (number, overflow) = start.addingReportingOverflow(index)
            return "\(overflow ? Int.max : number)."
        }
    }
}

private struct MarkdownListMarker: View {
    let checkbox: MarkdownCheckbox?
    let fallback: String

    var body: some View {
        switch checkbox {
        case .checked:
            Image(systemName: "checkmark.square.fill")
                .foregroundStyle(.tint)
                .accessibilityLabel("Completed task")
        case .unchecked:
            Image(systemName: "square")
                .foregroundStyle(.secondary)
                .accessibilityLabel("Incomplete task")
        case nil:
            Text(fallback)
                .accessibilityHidden(true)
        }
    }
}

private struct MarkdownBlockQuoteView: View {
    let blocks: [MarkdownBlock]

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 2)
                .fill(.tint.opacity(0.55))
                .frame(width: 4)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    MarkdownBlockView(block: block)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
        .padding(.trailing, 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Block quote")
    }
}

private struct MarkdownTableView: View {
    let table: MarkdownTable

    var body: some View {
        ScrollView(.horizontal) {
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(0..<columnCount, id: \.self) { column in
                        MarkdownTableCellView(
                            cell: cell(in: table.header, at: column),
                            alignment: alignment(at: column),
                            isHeader: true
                        )
                    }
                }

                ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(0..<columnCount, id: \.self) { column in
                            MarkdownTableCellView(
                                cell: cell(in: row, at: column),
                                alignment: alignment(at: column),
                                isHeader: false
                            )
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Table")
    }

    private var columnCount: Int {
        max(
            max(table.header.count, table.alignments.count),
            table.rows.map(\.count).max() ?? 0
        )
    }

    private func cell(in cells: [MarkdownTableCell], at index: Int) -> MarkdownTableCell {
        guard cells.indices.contains(index) else {
            return MarkdownTableCell(content: [])
        }

        return cells[index]
    }

    private func alignment(at index: Int) -> MarkdownTableAlignment? {
        guard table.alignments.indices.contains(index) else {
            return nil
        }

        return table.alignments[index]
    }
}

private struct MarkdownTableCellView: View {
    let cell: MarkdownTableCell
    let alignment: MarkdownTableAlignment?
    let isHeader: Bool

    var body: some View {
        Text(markdownAttributedString(from: cell.content))
            .fontWeight(isHeader ? .semibold : .regular)
            .frame(minWidth: 120, maxWidth: 240, alignment: swiftUIAlignment)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(isHeader ? Color.secondary.opacity(0.12) : Color.clear)
            .overlay(Rectangle().stroke(Color.secondary.opacity(0.25), lineWidth: 0.5))
            .textSelection(.enabled)
    }

    private var swiftUIAlignment: Alignment {
        switch alignment {
        case .center:
            return .center
        case .right:
            return .trailing
        case .left, nil:
            return .leading
        }
    }
}

private func headingFont(for level: Int) -> Font {
    switch level {
    case 1:
        return .largeTitle
    case 2:
        return .title
    case 3:
        return .title2
    case 4:
        return .title3
    case 5:
        return .headline
    default:
        return .subheadline
    }
}

private func markdownAttributedString(from content: [MarkdownInline]) -> AttributedString {
    content.reduce(into: AttributedString()) { result, inline in
        result.append(markdownAttributedString(from: inline))
    }
}

private func markdownAttributedString(from inline: MarkdownInline) -> AttributedString {
    switch inline {
    case let .text(value), let .html(value):
        return AttributedString(value)
    case let .emphasis(content):
        return applying(.emphasized, to: markdownAttributedString(from: content))
    case let .strong(content):
        return applying(.stronglyEmphasized, to: markdownAttributedString(from: content))
    case let .strikethrough(content):
        return applying(.strikethrough, to: markdownAttributedString(from: content))
    case let .link(destination, _, _, content):
        var value = markdownAttributedString(from: content)
        if value.characters.isEmpty, let destination {
            value = AttributedString(destination)
        }
        if let destination, let url = URL(string: destination) {
            value.link = url
        }
        return value
    case let .image(alt, source, title):
        var value = AttributedString(
            MarkdownInline.image(alt: alt, source: source, title: title).plainText
        )
        if let source, let url = URL(string: source) {
            value.link = url
        }
        return applying(.emphasized, to: value)
    case let .code(value):
        return applying(.code, to: AttributedString(value))
    case .softBreak:
        return AttributedString(" ")
    case .lineBreak:
        return AttributedString("\n")
    }
}

private func applying(
    _ intent: InlinePresentationIntent,
    to attributedString: AttributedString
) -> AttributedString {
    var result = attributedString
    let runs = result.runs.map { run in
        (run.range, run.inlinePresentationIntent ?? [])
    }

    for (range, existingIntent) in runs {
        result[range].inlinePresentationIntent = existingIntent.union(intent)
    }

    return result
}
