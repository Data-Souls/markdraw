import UIKit

/// A shape behind the text that stands for its formatting, such as the bullet in front of a list item.
struct PageDecoration: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case codeBackground
        case quoteBar
        case rule
        case bullet
        /// The offset is the one of the character between the brackets.
        case checkbox(isChecked: Bool, offset: Int)
        /// Next to something that wasn't on the page in the version before. Only the history has these.
        case addition
        /// Where something was in the version before.
        case removal

        var isChange: Bool {
            self == .addition || self == .removal
        }
    }

    let kind: Kind
    /// In the page's coordinates.
    let frame: CGRect
}

/// The shapes for a page's Markdown. A line that is being edited shows its own characters instead of a bullet, a checkbox
/// or a rule.
func pageDecorations(
    for outline: MarkdownOutline,
    in layout: PageLayout,
    editedLines: Range<Int>
) -> [PageDecoration] {
    let frames = paragraphFrames(of: outline, in: layout)
    let backgrounds = codeBlocks(in: outline).map { block in
        let left = textIndent(of: outline.lines[block.lowerBound]) - codePadding
        return PageDecoration(
            kind: .codeBackground,
            frame: rectangle(
                fromX: pageX(left),
                toX: PageMetrics.textLeft + PageMetrics.textWidth,
                fromY: frames[block.lowerBound].top,
                toY: frames[block.upperBound - 1].bottom
            )
        )
    }
    let bars = quotes(in: outline).map { quote in
        PageDecoration(
            kind: .quoteBar,
            frame: rectangle(
                fromX: pageX(quote.indent) + 2,
                toX: pageX(quote.indent) + 5,
                fromY: frames[quote.lines.lowerBound].top,
                toY: frames[quote.lines.upperBound - 1].bottom
            )
        )
    }
    let markers = zip(outline.lines, frames).enumerated().compactMap { index, element -> PageDecoration? in
        editedLines.contains(index) ? nil : lineDecoration(for: element.0, frame: element.1)
    }
    return backgrounds + bars + markers
}

struct ParagraphFrame {
    let top: Double
    let bottom: Double
    /// The middle of the paragraph's first line, where its marker belongs.
    let firstLineMiddle: Double
    let textMaxX: Double
}

private func lineDecoration(for line: MarkdownLine, frame: ParagraphFrame) -> PageDecoration? {
    let left = pageX(textIndent(of: line))
    let middle = frame.firstLineMiddle

    switch line.kind {
    case .rule:
        return PageDecoration(
            kind: .rule,
            frame: CGRect(
                x: left,
                y: middle - 0.5,
                width: PageMetrics.textLeft + PageMetrics.textWidth - left,
                height: 1
            )
        )
    case .tableDelimiter:
        return PageDecoration(
            kind: .rule,
            frame: CGRect(x: left, y: middle - 0.5, width: max(frame.textMaxX - left, 0), height: 1)
        )
    default:
        break
    }

    switch line.marker {
    case .bullet:
        return PageDecoration(kind: .bullet, frame: CGRect(x: left - 12, y: middle - 3, width: 6, height: 6))
    case let .task(isDone, box):
        return PageDecoration(
            kind: .checkbox(isChecked: isDone, offset: box),
            frame: CGRect(x: left - 24, y: middle - 8.5, width: 17, height: 17)
        )
    case .number, nil:
        return nil
    }
}

/// The part of the page that each line of the source takes up, which can be several lines on the page.
func paragraphFrames(of outline: MarkdownOutline, in layout: PageLayout) -> [ParagraphFrame] {
    var next = layout.lines.startIndex
    return outline.lines.enumerated().map { index, line in
        let end = index + 1 < outline.lines.count ? outline.lines[index + 1].range.lowerBound : Int.max
        let first = min(next, layout.lines.count - 1)
        while next < layout.lines.count, layout.lines[next].start < end {
            next += 1
        }
        let last = max(next - 1, first)
        return ParagraphFrame(
            top: layout.lines[first].top,
            bottom: layout.lines[last].bottom,
            firstLineMiddle: layout.lines[first].top + layout.lines[first].height / 2,
            textMaxX: layout.lines[first...last].map(\.textMaxX).max() ?? 0
        )
    }
}

private func codeBlocks(in outline: MarkdownOutline) -> [Range<Int>] {
    var blocks: [Range<Int>] = []
    var isOpen = false
    var isFenced = false
    for (index, line) in outline.lines.enumerated() {
        let isFence = line.kind == .codeFence
        guard line.kind.isCode else {
            isOpen = false
            continue
        }
        if isOpen, !isFence || isFenced, let block = blocks.last {
            blocks[blocks.count - 1] = block.lowerBound..<index + 1
            isOpen = !isFence
        } else {
            blocks.append(index..<index + 1)
            isOpen = true
            isFenced = isFence
        }
    }
    return blocks
}

private struct Quote {
    var lines: Range<Int>
    let containers: ArraySlice<MarkdownLine.Container>

    var indent: Double {
        containers.dropLast().reduce(PageMetrics.gutter) { $0 + containerIndent($1) }
    }
}

private func quotes(in outline: MarkdownOutline) -> [Quote] {
    let deepest = outline.lines.map(\.containers.count).max() ?? 0
    return (0..<deepest).flatMap { depth in
        var quotes: [Quote] = []
        for (index, line) in outline.lines.enumerated()
        where line.containers.count > depth && line.containers[depth] == .quote {
            let containers = line.containers[...depth]
            if let quote = quotes.last, quote.lines.upperBound == index, quote.containers == containers {
                quotes[quotes.count - 1].lines = quote.lines.lowerBound..<index + 1
            } else {
                quotes.append(Quote(lines: index..<index + 1, containers: containers))
            }
        }
        return quotes
    }
}

/// Text is measured from the left edge of the gutter, and shapes from the left edge of the page.
private func pageX(_ indent: Double) -> Double {
    PageMetrics.textLeft - PageMetrics.gutter + indent
}

private func rectangle(fromX minX: Double, toX maxX: Double, fromY minY: Double, toY maxY: Double) -> CGRect {
    CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
}

/// Shows a page's shapes. Each one is a plain layer, which stays sharp however far the page is zoomed in.
final class PageDecorationView: UIView {
    var decorations: [PageDecoration] = [] {
        didSet {
            if decorations != oldValue {
                updateShapes()
            }
        }
    }

    private var shapes: [DecorationLayer] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
            (view: PageDecorationView, _) in
            view.updateShapes()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        updateShapes()
    }

    private func updateShapes() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        while shapes.count > decorations.count {
            shapes.removeLast().removeFromSuperlayer()
        }
        while shapes.count < decorations.count {
            let shape = DecorationLayer()
            layer.addSublayer(shape)
            shapes.append(shape)
        }
        for (shape, decoration) in zip(shapes, decorations) {
            shape.show(decoration, traits: traitCollection, tint: tintColor)
        }
        CATransaction.commit()
    }
}

private final class DecorationLayer: CALayer {
    private var checkMark: CAShapeLayer?

    func show(_ decoration: PageDecoration, traits: UITraitCollection, tint: UIColor) {
        func color(_ color: UIColor) -> CGColor {
            color.resolvedColor(with: traits).cgColor
        }

        frame = decoration.frame
        borderWidth = 0
        checkMark?.isHidden = true

        switch decoration.kind {
        case .codeBackground:
            backgroundColor = color(.tertiarySystemGroupedBackground)
            cornerRadius = 8
        case .quoteBar:
            backgroundColor = color(.systemGray3)
            cornerRadius = 1.5
        case .rule:
            backgroundColor = color(.systemGray3)
            cornerRadius = 0
        case .bullet:
            backgroundColor = color(.label)
            cornerRadius = decoration.frame.width / 2
        case let .checkbox(isChecked, _):
            backgroundColor = isChecked ? color(tint) : nil
            borderColor = isChecked ? color(tint) : color(.systemGray2)
            borderWidth = 1.5
            cornerRadius = 4.5
            if isChecked {
                showCheckMark()
            }
        case .addition:
            backgroundColor = color(tint)
            cornerRadius = 2
        case .removal:
            backgroundColor = color(.systemRed)
            cornerRadius = 2
        }
    }

    private func showCheckMark() {
        let mark = checkMark ?? CAShapeLayer()
        if checkMark == nil {
            mark.fillColor = nil
            mark.strokeColor = UIColor.white.cgColor
            mark.lineWidth = 2
            mark.lineCap = .round
            mark.lineJoin = .round
            addSublayer(mark)
            checkMark = mark
        }
        mark.isHidden = false
        mark.frame = bounds
        let path = CGMutablePath()
        path.move(to: CGPoint(x: bounds.width * 0.27, y: bounds.height * 0.53))
        path.addLine(to: CGPoint(x: bounds.width * 0.43, y: bounds.height * 0.69))
        path.addLine(to: CGPoint(x: bounds.width * 0.73, y: bounds.height * 0.33))
        mark.path = path
    }
}
