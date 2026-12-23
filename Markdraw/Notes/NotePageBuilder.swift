import CoreGraphics
import Foundation
import PencilKit

/// Puts a page together from top to bottom out of Markdown, drawings and whole pages.
///
/// The text isn't laid out here, so the exact height of a piece of Markdown isn't known. A drawing gets blank lines as its
/// room and is anchored to the first of them, and the page editor then moves it to where that line really is.
struct NotePageBuilder {
    private var markdown = ""
    private var strokes: [PKStroke] = []
    private var anchors: [InkAnchor] = []
    private var endsWithText = false

    init() {}

    /// Starts out with a page that keeps everything where it is.
    init(_ page: NotePage) throws {
        markdown = page.markdown
        endsWithText = !page.markdown.isEmpty
        if let ink = page.ink {
            strokes = try PKDrawing(data: ink.drawingData).strokes
            anchors = matchingAnchors(ink, strokeCount: strokes.count)
        }
    }

    var page: NotePage {
        guard !strokes.isEmpty else {
            return NotePage(markdown: markdown)
        }
        return NotePage(
            markdown: markdown,
            ink: NoteInk(
                drawingData: PKDrawing(strokes: strokes).dataRepresentation(),
                anchors: anchors
            )
        )
    }

    mutating func append(markdown source: String) {
        let source = source.replacingOccurrences(of: "\r\n", with: "\n")
        guard !source.allSatisfy(\.isWhitespace) else {
            return
        }
        startBlock()
        markdown += source
        endsWithText = true
    }

    /// Adds a drawing below everything else, as wide as it is or as wide as fits on the page.
    mutating func append(_ drawing: PKDrawing) {
        let bounds = drawing.bounds
        guard !drawing.strokes.isEmpty, !bounds.isNull, !bounds.isInfinite else {
            return
        }
        startBlock()

        let availableWidth = PageMetrics.width - 2 * PageMetrics.inkMargin
        let scale = min(1, availableWidth / max(bounds.width, 1))
        let rightmostX = PageMetrics.width - PageMetrics.inkMargin - bounds.width * scale
        let x = min(max(bounds.minX, PageMetrics.inkMargin), rightmostX)
        let padding = 8.0
        let anchor = InkAnchor(offset: markdown.utf16.count, lineTop: estimatedBottomLineTop)
        let placed = drawing.transformed(
            using: CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: x, y: anchor.lineTop + padding))
        )
        strokes += placed.strokes
        anchors += placed.strokes.map { _ in anchor }
        appendBlankLines(coveringHeight: bounds.height * scale + 2 * padding)
    }

    /// Adds another page's text and ink below everything else.
    mutating func append(_ page: NotePage) throws {
        let other = try NotePageBuilder(page)
        startBlock()
        // Ink above the other page's text keeps its distance to that text.
        let highestInk = other.strokes.map { Double($0.renderBounds.minY) }.min() ?? PageMetrics.textTop
        appendBlankLines(coveringHeight: PageMetrics.textTop - highestInk)

        let start = markdown.utf16.count
        markdown += other.markdown
        strokes += other.strokes
        anchors += other.anchors.map { anchor in
            guard let offset = anchor.offset else {
                return InkAnchor(offset: start, lineTop: PageMetrics.textTop)
            }
            return InkAnchor(offset: start + offset, lineTop: anchor.lineTop)
        }
        endsWithText = other.endsWithText
    }

    /// Leaves one blank line after text, and enough of them to get past ink that reaches below the text.
    private mutating func startBlock() {
        if endsWithText {
            while !markdown.hasSuffix("\n\n") {
                markdown += "\n"
            }
            endsWithText = false
        }

        let lineStarts = [0] + markdown.utf16.enumerated().filter { $0.element == newline }.map { $0.offset + 1 }
        let missingLines = zip(strokes, anchors).map { stroke, anchor in
            let height = stroke.renderBounds.maxY - (anchor.offset == nil ? PageMetrics.textTop : anchor.lineTop)
            let anchorLine = lineStarts.lastIndex { $0 <= anchor.offset ?? 0 } ?? 0
            return lineCount(coveringHeight: height) - (lineStarts.count - 1 - anchorLine)
        }
        appendBlankLines(missingLines.max() ?? 0)
    }

    private mutating func appendBlankLines(coveringHeight height: Double) {
        appendBlankLines(lineCount(coveringHeight: height))
    }

    private mutating func appendBlankLines(_ count: Int) {
        markdown += String(repeating: "\n", count: max(count, 0))
    }

    /// Where the last line would be if no line wrapped or had a larger font.
    private var estimatedBottomLineTop: Double {
        let lineCount = markdown.utf16.count { $0 == newline }
        return PageMetrics.textTop + Double(lineCount) * PageMetrics.lineHeight
    }
}

/// The ink's anchors, or ones that keep every stroke where it is if they don't fit the drawing.
func matchingAnchors(_ ink: NoteInk, strokeCount: Int) -> [InkAnchor] {
    ink.anchors.count == strokeCount
        ? ink.anchors
        : Array(repeating: .page, count: strokeCount)
}

private func lineCount(coveringHeight height: Double) -> Int {
    Int((max(height, 0) / PageMetrics.lineHeight).rounded(.up))
}

private let newline: UInt16 = 0x0A
