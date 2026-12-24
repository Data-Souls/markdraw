import Foundation
import Markdown

/// What each line of a Markdown source is and how its text is formatted.
///
/// It describes the source instead of replacing it, so a text view can show formatted Markdown that is still editable. All
/// positions are offsets into the source in UTF-16 units.
struct MarkdownOutline: Equatable, Sendable {
    /// Every line of the source, including blank ones.
    let lines: [MarkdownLine]

    init(parsing source: String) {
        var builder = MarkdownOutlineBuilder(source)
        builder.add(Document(parsing: source, options: .disableSmartOpts), in: [])
        lines = builder.lines
    }

    /// The line that a character is on. Offsets outside of the text count as its start or end.
    func lineIndex(at offset: Int) -> Int {
        var candidates = lines.indices
        while !candidates.isEmpty {
            let middle = candidates.lowerBound + candidates.count / 2
            candidates = lines[middle].range.lowerBound <= offset
                ? middle + 1..<candidates.upperBound
                : candidates.lowerBound..<middle
        }
        return max(candidates.lowerBound - 1, 0)
    }

    /// Where the link at a character leads. The address behind the link's text is part of the link as well.
    func linkDestination(at offset: Int) -> String? {
        let spans = lines[lineIndex(at: offset)].spans
        guard let index = spans.lastIndex(where: { $0.range.lowerBound <= offset }),
              offset <= spans[index].range.upperBound
        else {
            return nil
        }
        if let destination = spans[index].destination {
            return destination
        }
        guard index > 0, spans[index].style == .syntax, spans[index - 1].range.upperBound == spans[index].range.lowerBound
        else {
            return nil
        }
        return spans[index - 1].destination
    }
}

struct MarkdownLine: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case text
        case heading(level: Int)
        /// The line of equals signs or dashes that turns the lines above it into a heading.
        case headingUnderline
        /// The start or end of a code block.
        case codeFence
        case code
        case tableHeader
        case tableDelimiter
        case tableRow
        case rule
        case html
    }

    enum Container: Equatable, Sendable {
        case quote
        case list
    }

    enum Marker: Equatable, Sendable {
        case bullet
        case number
        /// The box is the character between the brackets.
        case task(isDone: Bool, box: Int)
    }

    struct Style: OptionSet, Hashable, Sendable {
        let rawValue: Int

        static let strong = Style(rawValue: 1 << 0)
        static let emphasis = Style(rawValue: 1 << 1)
        static let strikethrough = Style(rawValue: 1 << 2)
        static let code = Style(rawValue: 1 << 3)
        static let link = Style(rawValue: 1 << 4)
        static let html = Style(rawValue: 1 << 5)
        /// Characters that format other text, such as the asterisks around a word.
        static let syntax = Style(rawValue: 1 << 6)
    }

    struct Span: Equatable, Sendable {
        let range: Range<Int>
        let style: Style
        /// Where a link leads.
        var destination: String?
    }

    /// The source between two of the vertical bars in a table.
    struct Cell: Equatable, Sendable {
        enum Alignment: Equatable, Sendable {
            case leading
            case center
            case trailing
        }

        let range: Range<Int>
        let alignment: Alignment
    }

    /// The whole line without its line break.
    let range: Range<Int>
    var kind = Kind.text
    /// What the line is inside of, from the outside in.
    var containers: [Container] = []
    /// The marker of the list item that starts on this line.
    var marker: Marker?
    /// Where the text starts, after indentation, quote signs, list markers and heading signs.
    var contentStart: Int
    /// The parts that aren't plain text, in order and without overlaps.
    var spans: [Span] = []
    /// The cells of a table's row, from left to right.
    var cells: [Cell] = []

    var prefix: Range<Int> {
        range.lowerBound..<contentStart
    }

    var content: Range<Int> {
        contentStart..<range.upperBound
    }
}

private struct MarkdownOutlineBuilder {
    private(set) var lines: [MarkdownLine]

    private let bytes: [UInt8]
    /// The bytes of every line without its line break.
    private let byteRanges: [Range<Int>]

    init(_ source: String) {
        bytes = Array(source.utf8)
        byteRanges = lineRanges(in: bytes)

        var start = 0
        var byteOffset = 0
        var lines: [MarkdownLine] = []
        lines.reserveCapacity(byteRanges.count)
        for byteRange in byteRanges {
            // A line break is one UTF-16 unit for each of its bytes.
            start += byteRange.lowerBound - byteOffset
            let length = utf16Length(of: bytes[byteRange])
            lines.append(MarkdownLine(range: start..<start + length, contentStart: start))
            start += length
            byteOffset = byteRange.upperBound
        }
        self.lines = lines
    }

    mutating func add(_ markup: any Markup, in containers: [MarkdownLine.Container]) {
        switch markup {
        case let heading as Heading:
            addHeading(heading, in: containers)
        case let paragraph as Paragraph:
            for index in lineIndices(of: paragraph) {
                place(index, in: containers, contentColumn: contentColumn(of: paragraph, onLine: index, in: containers))
            }
            addInlines(of: paragraph, onLines: lineIndices(of: paragraph), in: containers)
        case let codeBlock as CodeBlock:
            addCodeBlock(codeBlock, in: containers)
        case let table as Table:
            addTable(table, in: containers)
        case is ThematicBreak:
            addLines(of: markup, kind: .rule, in: containers)
        case is HTMLBlock:
            addLines(of: markup, kind: .html, in: containers)
        case is BlockQuote:
            for index in lineIndices(of: markup) {
                place(index, in: containers + [.quote], contentColumn: nil)
            }
            markup.children.forEach { add($0, in: containers + [.quote]) }
        case let item as ListItem:
            addListItem(item, in: containers + [.list])
        default:
            markup.children.forEach { add($0, in: containers) }
        }
    }

    // MARK: - Blocks

    private mutating func addHeading(_ heading: Heading, in containers: [MarkdownLine.Container]) {
        let indices = lineIndices(of: heading)
        guard let first = indices.first, let start = heading.range?.lowerBound.column else {
            return
        }
        guard byte(atColumn: start, onLine: first) != UInt8(ascii: "#") else {
            let column = columnAfterRun(of: UInt8(ascii: "#"), fromColumn: start, onLine: first)
            place(first, in: containers, contentColumn: columnAfterWhitespace(fromColumn: column, onLine: first))
            lines[first].kind = .heading(level: heading.level)
            addInlines(of: heading, onLines: first..<first + 1, in: containers)
            return
        }

        // The parser can count the line after an underlined heading as a part of it, so look for the underline instead.
        let underline = indices.dropFirst().first { isUnderline($0, in: containers) } ?? indices.upperBound
        for index in first..<min(underline + 1, indices.upperBound) {
            place(index, in: containers, contentColumn: contentColumn(of: heading, onLine: index, in: containers))
            lines[index].kind = index == underline ? .headingUnderline : .heading(level: heading.level)
        }
        addInlines(of: heading, onLines: first..<underline, in: containers)
    }

    private mutating func addCodeBlock(_ codeBlock: CodeBlock, in containers: [MarkdownLine.Container]) {
        let indices = lineIndices(of: codeBlock)
        guard let first = indices.first, let start = codeBlock.range?.lowerBound.column else {
            return
        }
        for index in indices {
            // The code's own indentation is part of the code.
            let indentation = columnAfterWhitespace(
                fromColumn: 1,
                onLine: index,
                skippingQuotes: containers.count { $0 == .quote }
            )
            place(index, in: containers, contentColumn: min(start, indentation))
            lines[index].kind = .code
        }

        guard let fence = byte(atColumn: start, onLine: first), fence == UInt8(ascii: "`") || fence == UInt8(ascii: "~"),
              columnAfterRun(of: fence, fromColumn: start, onLine: first) >= start + 3
        else {
            return
        }
        lines[first].kind = .codeFence
        if let last = indices.last, last > first, isClosingFence(last, fence: fence, in: containers) {
            lines[last].kind = .codeFence
        }
    }

    private mutating func addTable(_ table: Table, in containers: [MarkdownLine.Container]) {
        addLines(of: table, kind: .tableRow, in: containers)
        guard let header = lineIndices(of: table).first else {
            return
        }
        lines[header].kind = .tableHeader
        if lines.indices.contains(header + 1) {
            lines[header + 1].kind = .tableDelimiter
        }
        let alignments = table.columnAlignments.map(cellAlignment)
        for index in lineIndices(of: table) {
            lines[index].cells = cells(
                fromColumn: contentColumn(of: table, onLine: index, in: containers),
                onLine: index,
                alignments: alignments
            )
        }
        addInlines(ofRow: table.head, in: containers)
        for row in table.body.rows {
            addInlines(ofRow: row, in: containers)
        }
    }

    private mutating func addInlines(ofRow row: any Markup, in containers: [MarkdownLine.Container]) {
        guard let line = lineIndices(of: row).first else {
            return
        }
        var spans: [Int: [MarkdownLine.Span]] = [:]
        for cell in row.children {
            for child in cell.children {
                collectSpans(child, style: [], destination: nil, of: cell, in: containers, into: &spans)
            }
        }
        lines[line].spans = withSyntax(spans[line] ?? [], in: lines[line].content)
    }

    /// Splits a row at its bars. The parser's own positions are wrong for empty cells.
    private func cells(
        fromColumn start: Int,
        onLine line: Int,
        alignments: [MarkdownLine.Cell.Alignment]
    ) -> [MarkdownLine.Cell] {
        let bar = UInt8(ascii: "|")
        var cells: [MarkdownLine.Cell] = []
        var column = byte(atColumn: start, onLine: line) == bar ? start + 1 : start
        while column <= byteRanges[line].count, cells.count < alignments.count {
            var end = column
            while let byte = byte(atColumn: end, onLine: line), byte != bar {
                // A bar with a backslash in front of it is a part of the cell.
                end += byte == UInt8(ascii: "\\") ? 2 : 1
            }
            end = min(end, byteRanges[line].count + 1)
            cells.append(
                MarkdownLine.Cell(range: utf16Range(column..<end, onLine: line), alignment: alignments[cells.count])
            )
            column = end + 1
        }
        return cells
    }

    private mutating func addListItem(_ item: ListItem, in containers: [MarkdownLine.Container]) {
        for index in lineIndices(of: item) where !isBlank(index) {
            place(index, in: containers, contentColumn: nil)
        }
        guard let first = lineIndices(of: item).first, let start = item.range?.lowerBound.column else {
            return
        }

        let isBullet = [UInt8(ascii: "-"), UInt8(ascii: "+"), UInt8(ascii: "*")].contains(byte(atColumn: start, onLine: first))
        var column = start
        while let byte = byte(atColumn: column, onLine: first), !isWhitespace(byte) {
            column += 1
        }
        column = columnAfterWhitespace(fromColumn: column, onLine: first)
        if let checkbox = item.checkbox {
            lines[first].marker = .task(isDone: checkbox == .checked, box: utf16Offset(ofColumn: column + 1, onLine: first))
            column = columnAfterWhitespace(fromColumn: column + 3, onLine: first)
        } else {
            lines[first].marker = isBullet ? .bullet : .number
        }
        place(first, in: containers, contentColumn: column)
        item.children.forEach { add($0, in: containers) }
    }

    private mutating func addLines(
        of markup: any Markup,
        kind: MarkdownLine.Kind,
        in containers: [MarkdownLine.Container]
    ) {
        for index in lineIndices(of: markup) {
            place(index, in: containers, contentColumn: contentColumn(of: markup, onLine: index, in: containers))
            lines[index].kind = kind
        }
    }

    /// Without a column, the text starts after all indentation and quote signs.
    private mutating func place(_ index: Int, in containers: [MarkdownLine.Container], contentColumn: Int?) {
        let column = contentColumn
            ?? columnAfterWhitespace(fromColumn: 1, onLine: index, skippingQuotes: containers.count { $0 == .quote })
        lines[index].containers = containers
        lines[index].contentStart = utf16Offset(ofColumn: column, onLine: index)
    }

    // MARK: - Inlines

    private mutating func addInlines(
        of block: any Markup,
        onLines indices: Range<Int>,
        in containers: [MarkdownLine.Container]
    ) {
        var spans: [Int: [MarkdownLine.Span]] = [:]
        for child in block.children {
            collectSpans(child, style: [], destination: nil, of: block, in: containers, into: &spans)
        }
        for index in indices {
            lines[index].spans = withSyntax(spans[index] ?? [], in: lines[index].content)
        }
    }

    private func collectSpans(
        _ markup: any Markup,
        style: MarkdownLine.Style,
        destination: String?,
        of block: any Markup,
        in containers: [MarkdownLine.Container],
        into spans: inout [Int: [MarkdownLine.Span]]
    ) {
        var style = style
        var destination = destination
        switch markup {
        case is Markdown.Text, is InlineHTML:
            guard let position = position(of: markup, in: block, containers: containers) else {
                return
            }
            if markup is InlineHTML {
                style.insert(.html)
            }
            spans[position.line, default: []].append(
                MarkdownLine.Span(range: position.range, style: style, destination: destination)
            )
            return
        case is InlineCode:
            style.insert(.code)
            for (line, range) in codePositions(of: markup, in: block, containers: containers) {
                spans[line, default: []].append(
                    MarkdownLine.Span(range: range, style: style, destination: destination)
                )
            }
            return
        case is Strong:
            style.insert(.strong)
        case is Emphasis:
            style.insert(.emphasis)
        case is Strikethrough:
            style.insert(.strikethrough)
        case let link as Link:
            style.insert(.link)
            destination = link.destination
        case let image as Image:
            style.insert(.link)
            destination = image.source
        default:
            break
        }
        for child in markup.children {
            collectSpans(child, style: style, destination: destination, of: block, in: containers, into: &spans)
        }
    }

    /// Fills the gaps between the spans, which is where the syntax is, and leaves out what is plain text.
    private func withSyntax(_ spans: [MarkdownLine.Span], in bounds: Range<Int>) -> [MarkdownLine.Span] {
        var result: [MarkdownLine.Span] = []
        var end = bounds.lowerBound
        for span in spans {
            let range = span.range.clamped(to: end..<max(bounds.upperBound, end))
            guard !range.isEmpty else {
                continue
            }
            if range.lowerBound > end {
                result.append(MarkdownLine.Span(range: end..<range.lowerBound, style: .syntax))
            }
            if !span.style.isEmpty {
                result.append(MarkdownLine.Span(range: range, style: span.style, destination: span.destination))
            }
            end = range.upperBound
        }
        if end < bounds.upperBound {
            result.append(MarkdownLine.Span(range: end..<bounds.upperBound, style: .syntax))
        }
        return result
    }

    private func position(
        of markup: any Markup,
        in block: any Markup,
        containers: [MarkdownLine.Container]
    ) -> (line: Int, range: Range<Int>)? {
        guard let range = markup.range, range.lowerBound.line == range.upperBound.line else {
            return nil
        }
        let line = range.lowerBound.line - 1
        guard lines.indices.contains(line) else {
            return nil
        }
        let shift = columnShift(of: block, onLine: line, in: containers)
        let start = utf16Offset(ofColumn: range.lowerBound.column + shift, onLine: line)
        let end = utf16Offset(ofColumn: range.upperBound.column + shift, onLine: line)
        return start < end ? (line, start..<end) : nil
    }

    /// The code between the backticks, which can go on over several lines.
    private func codePositions(
        of code: any Markup,
        in block: any Markup,
        containers: [MarkdownLine.Container]
    ) -> [(line: Int, range: Range<Int>)] {
        guard let start = code.range?.lowerBound, lines.indices.contains(start.line - 1) else {
            return []
        }
        let backtick = UInt8(ascii: "`")
        var line = start.line - 1
        let opening = start.column + columnShift(of: block, onLine: line, in: containers)
        var column = columnAfterRun(of: backtick, fromColumn: opening, onLine: line)
        let length = column - opening
        guard length > 0 else {
            return []
        }

        var positions: [(line: Int, range: Range<Int>)] = []
        let lastLine = lineIndices(of: block).last ?? line
        while line <= lastLine {
            let first = column
            while column <= byteRanges[line].count {
                let next = columnAfterRun(of: backtick, fromColumn: column, onLine: line)
                if next - column == length {
                    positions.append((line, utf16Range(first..<column, onLine: line)))
                    return positions
                }
                column = max(next, column + 1)
            }
            positions.append((line, utf16Range(first..<byteRanges[line].count + 1, onLine: line)))
            line += 1
            if line <= lastLine {
                column = contentColumn(of: block, onLine: line, in: containers)
            }
        }
        return positions
    }

    // MARK: - Positions

    /// The parser leaves out the indentation of a paragraph's later lines, so its columns there have to be moved.
    private func columnShift(
        of block: any Markup,
        onLine line: Int,
        in containers: [MarkdownLine.Container]
    ) -> Int {
        guard let start = block.range?.lowerBound, line > start.line - 1 else {
            return 0
        }
        return contentColumn(of: block, onLine: line, in: containers) - start.column
    }

    private func contentColumn(
        of block: any Markup,
        onLine line: Int,
        in containers: [MarkdownLine.Container]
    ) -> Int {
        if let start = block.range?.lowerBound, line == start.line - 1 {
            return start.column
        }
        return columnAfterWhitespace(fromColumn: 1, onLine: line, skippingQuotes: containers.count { $0 == .quote })
    }

    private func lineIndices(of markup: any Markup) -> Range<Int> {
        guard let range = markup.range else {
            return 0..<0
        }
        let first = range.lowerBound.line - 1
        // An end at the very start of a line is the end of the line before it.
        let endsBeforeLine = range.upperBound.column == 1 && range.upperBound.line > range.lowerBound.line
        let end = range.upperBound.line - (endsBeforeLine ? 1 : 0)
        return (first..<max(first, end)).clamped(to: lines.indices)
    }

    private func byte(atColumn column: Int, onLine line: Int) -> UInt8? {
        let index = byteRanges[line].lowerBound + column - 1
        return byteRanges[line].contains(index) ? bytes[index] : nil
    }

    private func columnAfterRun(of value: UInt8, fromColumn column: Int, onLine line: Int) -> Int {
        var column = column
        while byte(atColumn: column, onLine: line) == value {
            column += 1
        }
        return column
    }

    private func columnAfterWhitespace(
        fromColumn column: Int,
        onLine line: Int,
        skippingQuotes quoteCount: Int = 0
    ) -> Int {
        var column = column
        var quotesLeft = quoteCount
        while let byte = byte(atColumn: column, onLine: line) {
            if byte == UInt8(ascii: ">"), quotesLeft > 0 {
                quotesLeft -= 1
            } else if !isWhitespace(byte) {
                break
            }
            column += 1
        }
        return column
    }

    private func isBlank(_ line: Int) -> Bool {
        bytes[byteRanges[line]].allSatisfy(isWhitespace)
    }

    /// Whether a line is nothing but the equals signs or dashes below a heading.
    private func isUnderline(_ line: Int, in containers: [MarkdownLine.Container]) -> Bool {
        let start = columnAfterWhitespace(
            fromColumn: 1,
            onLine: line,
            skippingQuotes: containers.count { $0 == .quote }
        )
        guard let sign = byte(atColumn: start, onLine: line), sign == UInt8(ascii: "=") || sign == UInt8(ascii: "-") else {
            return false
        }
        let end = columnAfterRun(of: sign, fromColumn: start, onLine: line)
        return columnAfterWhitespace(fromColumn: end, onLine: line) > byteRanges[line].count
    }

    private func isClosingFence(_ line: Int, fence: UInt8, in containers: [MarkdownLine.Container]) -> Bool {
        let start = columnAfterWhitespace(
            fromColumn: 1,
            onLine: line,
            skippingQuotes: containers.count { $0 == .quote }
        )
        let end = columnAfterRun(of: fence, fromColumn: start, onLine: line)
        return end >= start + 3 && columnAfterWhitespace(fromColumn: end, onLine: line) > byteRanges[line].count
    }

    private func utf16Range(_ columns: Range<Int>, onLine line: Int) -> Range<Int> {
        utf16Offset(ofColumn: columns.lowerBound, onLine: line)..<utf16Offset(ofColumn: columns.upperBound, onLine: line)
    }

    /// Columns count the bytes of a line from 1.
    private func utf16Offset(ofColumn column: Int, onLine line: Int) -> Int {
        let byteRange = byteRanges[line]
        let end = min(max(byteRange.lowerBound + column - 1, byteRange.lowerBound), byteRange.upperBound)
        guard lines[line].range.count != byteRange.count else {
            return lines[line].range.lowerBound + end - byteRange.lowerBound
        }
        return lines[line].range.lowerBound + utf16Length(of: bytes[byteRange.lowerBound..<end])
    }
}

/// The lines of a text without their line breaks. There are as many as in its outline.
func sourceLines(of source: String) -> [String] {
    let bytes = Array(source.utf8)
    return lineRanges(in: bytes).map { String(decoding: bytes[$0], as: UTF8.self) }
}

private func lineRanges(in bytes: [UInt8]) -> [Range<Int>] {
    var ranges: [Range<Int>] = []
    var start = 0
    var index = 0
    while index < bytes.count {
        let isReturn = bytes[index] == UInt8(ascii: "\r")
        guard isReturn || bytes[index] == UInt8(ascii: "\n") else {
            index += 1
            continue
        }
        ranges.append(start..<index)
        let isPair = isReturn && index + 1 < bytes.count && bytes[index + 1] == UInt8(ascii: "\n")
        index += isPair ? 2 : 1
        start = index
    }
    ranges.append(start..<bytes.count)
    return ranges
}

private func utf16Length(of bytes: ArraySlice<UInt8>) -> Int {
    bytes.reduce(0) { length, byte in
        // Only the first byte of a character counts, and characters of four bytes take up two units.
        length + (byte & 0b1100_0000 == 0b1000_0000 ? 0 : byte >= 0b1111_0000 ? 2 : 1)
    }
}

private func cellAlignment(_ alignment: Table.ColumnAlignment?) -> MarkdownLine.Cell.Alignment {
    switch alignment {
    case .center:
        .center
    case .right:
        .trailing
    case .left, nil:
        .leading
    }
}

private func isWhitespace(_ byte: UInt8) -> Bool {
    byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t")
}
