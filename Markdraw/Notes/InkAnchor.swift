import CoreGraphics
import Foundation

/// Ties a stroke to a place in the text, so that the two stay together when the text around them changes.
struct InkAnchor: Codable, Equatable, Sendable {
    /// The character whose line the stroke moves with, in UTF-16 units. The text's length stands for its end, which is
    /// where strokes below the text belong. Nil for strokes above the text, which never move.
    let offset: Int?
    /// The top edge of that line when the stroke was last put in its place.
    let lineTop: Double

    /// For strokes that stay where they are on the page.
    static let page = InkAnchor(offset: nil, lineTop: 0)
}

/// Where the lines of text are on the page.
struct PageLayout: Equatable, Sendable {
    /// From top to bottom. There is always at least one, because an empty text still has a line for the caret.
    let lines: [PageLine]
    /// The text's length in UTF-16 units.
    let textLength: Int

    var textTop: Double {
        lines.first?.top ?? PageMetrics.textTop
    }

    var textBottom: Double {
        lines.last?.bottom ?? PageMetrics.textTop
    }

    /// The top edge of the line that a character is on. Offsets outside of the text count as its start or end.
    func lineTop(at offset: Int) -> Double {
        lastLine { $0.start <= offset }?.top ?? textTop
    }

    /// The last line that starts above `y`.
    func line(startingAbove y: Double) -> PageLine? {
        lastLine { $0.top <= y }
    }

    /// The last line that matches, when every line before it matches as well.
    private func lastLine(where matches: (PageLine) -> Bool) -> PageLine? {
        var candidates = lines.startIndex..<lines.endIndex
        while !candidates.isEmpty {
            let middle = candidates.lowerBound + candidates.count / 2
            candidates = matches(lines[middle])
                ? middle + 1..<candidates.upperBound
                : candidates.lowerBound..<middle
        }
        return candidates.lowerBound > lines.startIndex ? lines[candidates.lowerBound - 1] : nil
    }
}

/// One line as it appears on the page. A long paragraph has several.
struct PageLine: Equatable, Sendable {
    /// The first character, in UTF-16 units.
    let start: Int
    let length: Int
    let top: Double
    let height: Double
    /// The part of the line that is covered by text.
    let textMinX: Double
    let textMaxX: Double

    var bottom: Double {
        top + height
    }

    /// The character closest to a horizontal position. For positions next to the text it is the one in the middle, because
    /// that one takes the longest to wrap onto another line.
    func offset(atX x: Double) -> Int {
        guard length > 0, textMaxX > textMinX else {
            return start
        }
        let isBesideText = x < textMinX || x > textMaxX
        let fraction = isBesideText ? 0.5 : (x - textMinX) / (textMaxX - textMinX)
        return start + min(Int(fraction * Double(length)), length - 1)
    }
}

/// Something that has happened to the text.
protocol TextChange {
    /// Where a character from before the change is after it.
    func newOffset(of offset: Int) -> Int
}

/// Text that was replaced by other text, in UTF-16 units.
struct TextEdit: TextChange, Equatable, Sendable {
    let location: Int
    let oldLength: Int
    let newLength: Int

    init(location: Int, oldLength: Int, newLength: Int) {
        self.location = location
        self.oldLength = oldLength
        self.newLength = newLength
    }

    /// The part in which two versions of a text differ. Nil if they are the same.
    ///
    /// Among several blank lines it can't be told from the text alone which one is new. That matters for a sketch next to
    /// them, which should move down if the line was added above it, so then it is the one at the caret.
    init?(from oldText: String, to newText: String, caret: Int) {
        let old = Array(oldText.utf16)
        let new = Array(newText.utf16)
        let shorter = min(old.count, new.count)
        var start = 0
        while start < shorter, old[start] == new[start] {
            start += 1
        }
        guard start < max(old.count, new.count) else {
            return nil
        }

        var sameAtEnd = 0
        while sameAtEnd < shorter, old[old.count - 1 - sameAtEnd] == new[new.count - 1 - sameAtEnd] {
            sameAtEnd += 1
        }
        if new.count > old.count {
            start = min(max(caret, old.count - sameAtEnd), start)
        }
        sameAtEnd = min(sameAtEnd, shorter - start)
        location = start
        oldLength = old.count - start - sameAtEnd
        newLength = new.count - start - sameAtEnd
    }

    /// A deleted character counts as the one that took its place.
    func newOffset(of offset: Int) -> Int {
        if offset < location {
            return offset
        }
        if offset >= location + oldLength {
            return offset + newLength - oldLength
        }
        return location + min(offset - location, newLength)
    }
}

/// Text that was dragged to another place, so that it traded places with everything on the way there.
struct TextMove: TextChange, Equatable, Sendable {
    /// The two parts that traded places, in their old order.
    let first: Range<Int>
    let second: Range<Int>

    /// Nil if it wasn't `movedText` going from one end of `changedText` to the other.
    init?(of movedText: NSRange, within changedText: Range<Int>, from oldText: String, to newText: String) {
        if movedText.lowerBound == changedText.lowerBound, movedText.upperBound < changedText.upperBound {
            first = movedText.lowerBound..<movedText.upperBound
            second = movedText.upperBound..<changedText.upperBound
        } else if movedText.upperBound == changedText.upperBound, movedText.lowerBound > changedText.lowerBound {
            first = changedText.lowerBound..<movedText.lowerBound
            second = movedText.lowerBound..<movedText.upperBound
        } else {
            return nil
        }
        let old = oldText as NSString
        let new = newText as NSString
        guard new.length == old.length,
              new.substring(with: NSRange(changedText))
                  == old.substring(with: NSRange(second)) + old.substring(with: NSRange(first))
        else {
            return nil
        }
    }

    func newOffset(of offset: Int) -> Int {
        if first.contains(offset) {
            return offset + second.count
        }
        return second.contains(offset) ? offset - first.count : offset
    }
}

extension InkAnchor {
    /// Follows the anchor's character through a change to the text. The stroke itself moves later, in `moved(to:)`.
    func following(_ change: some TextChange) -> InkAnchor {
        guard let offset else {
            return self
        }
        return InkAnchor(offset: change.newOffset(of: offset), lineTop: lineTop)
    }

    /// Goes to where the anchor's line is now. Returns how far down the stroke has to move with it.
    func moved(to layout: PageLayout) -> (anchor: InkAnchor, distance: Double) {
        guard let offset else {
            return (self, 0)
        }
        let top = layout.lineTop(at: offset)
        return (InkAnchor(offset: min(max(offset, 0), layout.textLength), lineTop: top), top - lineTop)
    }
}

/// A stroke that already has its place in the text.
struct AnchoredStroke: Equatable, Sendable {
    let bounds: CGRect
    let anchor: InkAnchor
}

/// Finds the text that something newly drawn belongs to.
///
/// What is drawn over text, such as a circle around a word, belongs to that text. Everything else joins the ink right next
/// to it, so that handwriting isn't torn apart when a line is added in the middle of it, or else the line it starts on.
func inkAnchor(
    for bounds: CGRect,
    in layout: PageLayout,
    near neighbors: [AnchoredStroke]
) -> InkAnchor {
    let y = anchorHeight(of: bounds)
    let line = layout.line(startingAbove: y)

    if let line, y < line.bottom, bounds.midX >= line.textMinX, bounds.midX <= line.textMaxX {
        return InkAnchor(offset: line.offset(atX: bounds.midX), lineTop: line.top)
    }
    if let neighbor = adjacentStroke(to: bounds, among: neighbors) {
        return neighbor.anchor
    }
    guard let line else {
        return .page
    }
    guard y < line.bottom else {
        return InkAnchor(offset: layout.textLength, lineTop: line.top)
    }
    return InkAnchor(offset: line.offset(atX: bounds.midX), lineTop: line.top)
}

/// The height at which a stroke touches the line it belongs to.
private func anchorHeight(of bounds: CGRect) -> Double {
    if bounds.height <= 10 {
        // A flat stroke mostly underlines what is right above it.
        return bounds.midY - 5
    }
    return bounds.height <= 45 ? bounds.midY : bounds.minY + 16
}

/// The latest of the strokes that are close enough to be part of the same handwriting or sketch.
private func adjacentStroke(
    to bounds: CGRect,
    among strokes: [AnchoredStroke]
) -> AnchoredStroke? {
    let surroundings = bounds.insetBy(dx: -40, dy: -10)
    return strokes.last { $0.bounds.intersects(surroundings) }
}
