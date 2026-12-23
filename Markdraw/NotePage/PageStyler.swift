import UIKit

/// How a stretch of text looks.
struct PageTextStyle: Hashable, Sendable {
    enum Color: Hashable, Sendable {
        case text
        case secondary
        case link
        /// For the characters that make up the formatting.
        case syntax
        case hidden
    }

    var size = PageMetrics.textSize
    var isBold = false
    var isItalic = false
    var isMonospaced = false
    var isStruckThrough = false
    var isInlineCode = false
    var color = Color.text
    /// Extra space after every character.
    var kerning = 0.0
}

/// How the lines of a paragraph are laid out. Positions count from the left edge of the gutter.
struct PageParagraphStyle: Hashable, Sendable {
    var lineHeight = PageMetrics.lineHeight
    var firstLineIndent = PageMetrics.gutter
    var indent = PageMetrics.gutter
    var trailingIndent = 0.0
    var tabStops: [Double] = []
}

/// The look of one line of the source.
struct PageLineStyle: Equatable, Sendable {
    struct Run: Equatable, Sendable {
        /// Counts from the start of the line.
        var range: Range<Int>
        var style: PageTextStyle
    }

    var paragraph: PageParagraphStyle
    /// From the start of the line to its end, including the line break.
    var runs: [Run]

    var length: Int {
        runs.last?.range.upperBound ?? 0
    }
}

/// Makes Markdown look formatted while it is still its own source.
///
/// Which line is being edited only ever changes colors. Text that moved as soon as the caret reached it would leave the ink
/// around it behind.
struct PageStyler {
    private struct Measurement: Hashable {
        let text: String
        let style: PageTextStyle
    }

    private var widths: [Measurement: Double] = [:]

    /// The look of every line. The lines in `editedLines` show their formatting characters.
    mutating func lineStyles(
        for outline: MarkdownOutline,
        source: NSString,
        editedLines: Range<Int>
    ) -> [PageLineStyle] {
        var styles: [PageLineStyle] = []
        styles.reserveCapacity(outline.lines.count)
        for (index, line) in outline.lines.enumerated() {
            let isLast = index == outline.lines.count - 1
            styles.append(
                lineStyle(
                    for: line,
                    end: isLast ? source.length : outline.lines[index + 1].range.lowerBound,
                    source: source,
                    isEdited: editedLines.contains(index)
                )
            )
        }
        for table in tables(in: outline) {
            alignColumns(of: table, in: outline, source: source, styles: &styles)
        }
        return styles
    }

    private mutating func lineStyle(
        for line: MarkdownLine,
        end: Int,
        source: NSString,
        isEdited: Bool
    ) -> PageLineStyle {
        let syntaxColor = isEdited ? PageTextStyle.Color.syntax : .hidden
        let base = baseStyle(for: line.kind, syntaxColor: syntaxColor)
        var runs = prefixRuns(for: line, source: source, syntaxColor: syntaxColor)
        let paragraph = paragraphStyle(for: line, base: base, prefix: runs, source: source)

        var position = line.contentStart
        for span in line.spans {
            append(position..<span.range.lowerBound, base, to: &runs)
            append(span.range, spanStyle(span, base: base, source: source), to: &runs)
            position = span.range.upperBound
        }
        append(position..<end, base, to: &runs)

        let start = line.range.lowerBound
        for index in runs.indices {
            runs[index].range = runs[index].range.lowerBound - start..<runs[index].range.upperBound - start
        }
        return PageLineStyle(paragraph: paragraph, runs: runs)
    }

    // MARK: - Text

    private func baseStyle(
        for kind: MarkdownLine.Kind,
        syntaxColor: PageTextStyle.Color
    ) -> PageTextStyle {
        switch kind {
        case .text:
            PageTextStyle()
        case let .heading(level):
            PageTextStyle(size: headingSizes[min(max(level, 1), headingSizes.count) - 1].text, isBold: true)
        case .headingUnderline, .rule:
            PageTextStyle(color: syntaxColor)
        case .code:
            PageTextStyle(size: codeSize, isMonospaced: true)
        case .codeFence:
            PageTextStyle(size: markerSize, isMonospaced: true, color: syntaxColor)
        case .tableHeader:
            PageTextStyle(size: codeSize, isBold: true, isMonospaced: true)
        case .tableRow:
            PageTextStyle(size: codeSize, isMonospaced: true)
        case .tableDelimiter:
            PageTextStyle(size: codeSize, isMonospaced: true, color: syntaxColor)
        case .html:
            PageTextStyle(size: codeSize, isMonospaced: true, color: .secondary)
        }
    }

    private func spanStyle(
        _ span: MarkdownLine.Span,
        base: PageTextStyle,
        source: NSString
    ) -> PageTextStyle {
        var style = base
        guard !span.style.contains(.syntax) else {
            style.color = .syntax
            if source.substring(with: NSRange(span.range)).hasPrefix("](") {
                // Where a link leads matters less than what it says.
                style.size = markerSize
            }
            return style
        }
        if span.style.contains(.strong) {
            style.isBold = true
        }
        if span.style.contains(.emphasis) {
            style.isItalic = true
        }
        if span.style.contains(.strikethrough) {
            style.isStruckThrough = true
        }
        if span.style.contains(.code) || span.style.contains(.html) {
            style.isMonospaced = true
            style.size = (base.isMonospaced ? base.size : base.size * codeSize / PageMetrics.textSize).rounded()
            style.isInlineCode = span.style.contains(.code)
        }
        if span.style.contains(.html) {
            style.color = .secondary
        }
        if span.style.contains(.link) {
            style.color = .link
        }
        return style
    }

    /// The part of a line that is left of its text. A list's numbers are the only thing in it that always shows.
    private func prefixRuns(
        for line: MarkdownLine,
        source: NSString,
        syntaxColor: PageTextStyle.Color
    ) -> [PageLineStyle.Run] {
        var style = PageTextStyle(color: syntaxColor)
        if case .heading = line.kind {
            style.size = markerSize
        }
        var runs: [PageLineStyle.Run] = []
        guard line.marker == .number else {
            append(line.prefix, style, to: &runs)
            return runs
        }

        let markerEnd = lastIndex(in: line.prefix, of: source) { !isBlank($0) }.map { $0 + 1 } ?? line.contentStart
        let markerStart = lastIndex(in: line.prefix.lowerBound..<markerEnd, of: source) {
            isBlank($0) || $0 == greaterThanSign
        }.map { $0 + 1 } ?? line.prefix.lowerBound
        append(line.prefix.lowerBound..<markerStart, style, to: &runs)
        append(markerStart..<line.contentStart, PageTextStyle(), to: &runs)
        return runs
    }

    private func append(_ range: Range<Int>, _ style: PageTextStyle, to runs: inout [PageLineStyle.Run]) {
        guard !range.isEmpty else {
            return
        }
        if let last = runs.last, last.style == style, last.range.upperBound == range.lowerBound {
            runs[runs.count - 1].range = last.range.lowerBound..<range.upperBound
        } else {
            runs.append(PageLineStyle.Run(range: range, style: style))
        }
    }

    // MARK: - Paragraphs

    private mutating func paragraphStyle(
        for line: MarkdownLine,
        base: PageTextStyle,
        prefix: [PageLineStyle.Run],
        source: NSString
    ) -> PageParagraphStyle {
        var style = PageParagraphStyle()
        style.indent = textIndent(of: line)
        style.trailingIndent = line.kind.isCode ? codePadding : 0
        switch line.kind {
        case let .heading(level):
            style.lineHeight = headingSizes[min(max(level, 1), headingSizes.count) - 1].line
        case .code, .html:
            style.lineHeight = codeLineHeight
        case .codeFence:
            style.lineHeight = fenceLineHeight
        case .text, .headingUnderline, .rule, .tableHeader, .tableDelimiter, .tableRow:
            break
        }

        // The prefix hangs to the left of the text, so that the text starts at the same place on every line.
        var tabOffsets: [Double] = []
        var prefixWidth = 0.0
        for run in prefix {
            let pieces = source.substring(with: NSRange(run.range)).components(separatedBy: "\t")
            for (index, piece) in pieces.enumerated() {
                if index > 0 {
                    prefixWidth += prefixTabWidth
                    tabOffsets.append(prefixWidth)
                }
                prefixWidth += width(of: piece, style: run.style)
            }
        }
        style.firstLineIndent = max(style.indent - prefixWidth, 0)

        let tabWidth = 4 * width(of: " ", style: base)
        style.tabStops = tabOffsets.map { style.firstLineIndent + $0 }
            + (1...12).map { style.indent + Double($0) * tabWidth }
        return style
    }

    // MARK: - Tables

    private func tables(in outline: MarkdownOutline) -> [Range<Int>] {
        var tables: [Range<Int>] = []
        for (index, line) in outline.lines.enumerated() {
            switch line.kind {
            case .tableHeader:
                tables.append(index..<index + 1)
            case .tableDelimiter, .tableRow:
                if let table = tables.last, table.upperBound == index {
                    tables[tables.count - 1] = table.lowerBound..<index + 1
                }
            default:
                break
            }
        }
        return tables
    }

    /// Lines up the columns by putting space next to the cells, unless the table is too wide for the page.
    private mutating func alignColumns(
        of table: Range<Int>,
        in outline: MarkdownOutline,
        source: NSString,
        styles: inout [PageLineStyle]
    ) {
        var cellWidths: [[Double]] = []
        var columnWidths: [Double] = []
        for index in table {
            let line = outline.lines[index]
            let widths = line.cells.map { cell in
                width(of: cell.range, in: line, style: styles[index], source: source)
            }
            for (column, width) in widths.enumerated() {
                if column < columnWidths.count {
                    columnWidths[column] = max(columnWidths[column], width)
                } else {
                    columnWidths.append(width)
                }
            }
            cellWidths.append(widths)
        }

        let bar = width(of: "|", style: PageTextStyle(size: codeSize, isBold: true, isMonospaced: true))
        let tableWidth = columnWidths.reduce(0, +) + Double(columnWidths.count + 1) * bar
        let indent = styles[table.lowerBound].paragraph.indent
        guard tableWidth <= PageMetrics.gutter + PageMetrics.textWidth - indent else {
            return
        }

        for (index, widths) in zip(table, cellWidths) {
            let line = outline.lines[index]
            for (column, cell) in line.cells.enumerated() {
                let space = columnWidths[column] - widths[column]
                // Space can only be put after a character, so a cell without anything before it stays on the left.
                let before = cell.range.lowerBound > line.contentStart ? cell.range.lowerBound - 1 : nil
                let after = cell.range.isEmpty ? before : cell.range.upperBound - 1
                let leadingSpace = switch cell.alignment {
                case .leading:
                    0.0
                case .center:
                    before == nil ? 0 : space / 2
                case .trailing:
                    before == nil ? 0 : space
                }
                for (character, space) in [(before, leadingSpace), (after, space - leadingSpace)] where space > 0.01 {
                    if let character {
                        addSpace(space, after: character - line.range.lowerBound, to: &styles[index], source: source, line: line)
                    }
                }
            }
        }
    }

    private func addSpace(
        _ space: Double,
        after character: Int,
        to style: inout PageLineStyle,
        source: NSString,
        line: MarkdownLine
    ) {
        let start = line.range.lowerBound
        let composed = source.rangeOfComposedCharacterSequence(at: start + character)
        let range = composed.lowerBound - start..<composed.upperBound - start
        guard let index = style.runs.firstIndex(where: { $0.range.contains(range.lowerBound) }),
              range.upperBound <= style.runs[index].range.upperBound
        else {
            return
        }

        let run = style.runs[index]
        var spaced = run.style
        spaced.kerning += space
        style.runs.replaceSubrange(
            index...index,
            with: [
                PageLineStyle.Run(range: run.range.lowerBound..<range.lowerBound, style: run.style),
                PageLineStyle.Run(range: range, style: spaced),
                PageLineStyle.Run(range: range.upperBound..<run.range.upperBound, style: run.style),
            ].filter { !$0.range.isEmpty }
        )
    }

    // MARK: - Measuring

    private mutating func width(
        of range: Range<Int>,
        in line: MarkdownLine,
        style: PageLineStyle,
        source: NSString
    ) -> Double {
        let start = line.range.lowerBound
        return style.runs.reduce(0) { total, run in
            let part = (run.range.lowerBound + start..<run.range.upperBound + start).clamped(to: range)
            return part.isEmpty
                ? total
                : total + width(of: source.substring(with: NSRange(part)), style: run.style)
        }
    }

    private mutating func width(of text: String, style: PageTextStyle) -> Double {
        guard !text.isEmpty else {
            return 0
        }
        // Whether text shows makes no difference to its width.
        var style = style
        style.color = .text
        let measurement = Measurement(text: text, style: style)
        if let width = widths[measurement] {
            return width
        }
        if widths.count > 4_000 {
            widths.removeAll(keepingCapacity: true)
        }
        let width = Double((text as NSString).size(withAttributes: [.font: style.font]).width)
        widths[measurement] = width
        return width
    }
}

/// Where the text of a line starts, after everything the line is inside of.
func textIndent(of line: MarkdownLine) -> Double {
    line.containers.reduce(PageMetrics.gutter + (line.kind.isCode ? codePadding : 0)) { indent, container in
        indent + containerIndent(container)
    }
}

func containerIndent(_ container: MarkdownLine.Container) -> Double {
    switch container {
    case .quote:
        20
    case .list:
        24
    }
}

extension MarkdownLine.Kind {
    var isCode: Bool {
        self == .code || self == .codeFence
    }
}

extension PageTextStyle {
    var font: UIFont {
        let weight: UIFont.Weight = isBold ? .bold : .regular
        let font: UIFont = isMonospaced
            ? .monospacedSystemFont(ofSize: size, weight: weight)
            : .systemFont(ofSize: size, weight: weight)
        guard isItalic,
              let descriptor = font.fontDescriptor.withSymbolicTraits(
                  font.fontDescriptor.symbolicTraits.union(.traitItalic)
              )
        else {
            return font
        }
        return UIFont(descriptor: descriptor, size: size)
    }
}

/// The space inside a code block, between its background's edges and the code.
let codePadding = 12.0

private let headingSizes: [(text: Double, line: Double)] = [(28, 44), (23, 38), (20, 32), (17, 28), (17, 26), (17, 26)]
private let codeSize = 15.0
private let codeLineHeight = 22.0
private let fenceLineHeight = 18.0
/// For formatting characters that have to fit in the gutter or shouldn't stand out.
private let markerSize = 13.0
private let prefixTabWidth = 20.0
private let greaterThanSign: unichar = 0x3E

private func lastIndex(
    in range: Range<Int>,
    of source: NSString,
    where matches: (unichar) -> Bool
) -> Int? {
    range.last { matches(source.character(at: $0)) }
}

private func isBlank(_ character: unichar) -> Bool {
    character == 0x20 || character == 0x09
}
