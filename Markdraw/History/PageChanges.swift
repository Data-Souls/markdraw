import CoreGraphics

/// What is different in a note compared with an earlier version of it.
struct PageChanges: Equatable, Sendable {
    private(set) var isTitleNew = false
    /// The lines of the text that are new or different.
    private(set) var lines: [Int] = []
    /// The lines that text is missing above of. The number of lines stands for the end of the text.
    private(set) var gaps: [Int] = []
    /// Where strokes are that are new or different.
    private(set) var newInk: [CGRect] = []
    /// Where strokes were that are gone.
    private(set) var missingInk: [CGRect] = []

    init() {}

    init(from earlierDocument: NoteDocument, to document: NoteDocument) {
        isTitleNew = earlierDocument.title != document.title
        if earlierDocument.page.markdown != document.page.markdown {
            compareLines(sourceLines(of: earlierDocument.page.markdown), sourceLines(of: document.page.markdown))
        }
        if earlierDocument.page.ink != document.page.ink {
            // Ink that can't be read isn't on the page either.
            let earlierInk = (try? PageInk(earlierDocument.page.ink)) ?? PageInk()
            let ink = (try? PageInk(document.page.ink)) ?? PageInk()
            newInk = ink.strokes(missingIn: earlierInk).map(\.renderBounds)
            missingInk = earlierInk.strokes(missingIn: ink).map(\.renderBounds)
        }
    }

    /// Blank lines that come and go aren't worth a mark.
    private mutating func compareLines(_ earlierLines: [String], _ newLines: [String]) {
        var removed = Set<Int>()
        var inserted = Set<Int>()
        for change in newLines.difference(from: earlierLines) {
            switch change {
            case let .remove(offset, _, _):
                removed.insert(offset)
            case let .insert(offset, _, _):
                inserted.insert(offset)
            }
        }

        // Between two lines that are still the same, everything old was removed, and everything new was inserted.
        var earlierIndex = 0
        var isTextMissing = false
        var isTextNew = false
        for index in 0...newLines.count {
            while removed.contains(earlierIndex) {
                isTextMissing = isTextMissing || !isBlank(earlierLines[earlierIndex])
                earlierIndex += 1
            }
            if inserted.contains(index) {
                if !isBlank(newLines[index]) {
                    lines.append(index)
                    isTextNew = true
                }
                continue
            }
            if isTextMissing, !isTextNew {
                gaps.append(index)
            }
            isTextMissing = false
            isTextNew = false
            earlierIndex += 1
        }
    }
}

/// Bars in the margin next to everything that has changed.
func changeMarks(for changes: PageChanges, of outline: MarkdownOutline, in layout: PageLayout) -> [PageDecoration] {
    let frames = paragraphFrames(of: outline, in: layout)
    let title = changes.isTitleNew ? [PageMetrics.titleTop...PageMetrics.titleTop + PageMetrics.titleHeight] : []
    let newLines = changes.lines.map { frames[$0].top...frames[$0].bottom }
    let gaps = changes.gaps.map { index in
        let y = index < frames.count ? frames[index].top : layout.textBottom
        return y - 8...y + 8
    }

    // What is new and what is gone can be at the same height.
    return joined(title + newLines + changes.newInk.map(height)).map { mark(.addition, x: 32, height: $0) }
        + joined(gaps + changes.missingInk.map(height)).map { mark(.removal, x: 24, height: $0) }
}

private func height(of rect: CGRect) -> ClosedRange<Double> {
    rect.minY...rect.maxY
}

private func mark(_ kind: PageDecoration.Kind, x: Double, height: ClosedRange<Double>) -> PageDecoration {
    PageDecoration(
        kind: kind,
        frame: CGRect(x: x, y: height.lowerBound, width: 4, height: height.upperBound - height.lowerBound)
    )
}

/// Makes one range out of those that touch each other.
private func joined(_ ranges: [ClosedRange<Double>]) -> [ClosedRange<Double>] {
    ranges.sorted { $0.lowerBound < $1.lowerBound }.reduce(into: []) { joined, range in
        if let last = joined.last, range.lowerBound <= last.upperBound {
            joined[joined.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
        } else {
            joined.append(range)
        }
    }
}

private func isBlank(_ line: String) -> Bool {
    line.allSatisfy(\.isWhitespace)
}
