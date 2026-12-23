import UIKit

/// The page's Markdown, which is formatted while it is edited.
///
/// It is as wide as the page and as high as its text. The canvas around it does the scrolling and zooming.
final class PageTextView: UITextView {
    /// The part of the text that has changed since it was last formatted.
    private(set) var unformattedRange: Range<Int>?
    private var lineStyles: [PageLineStyle] = []
    private var attributeCache: [AttributeKey: [NSAttributedString.Key: Any]] = [:]

    private let touchFilter = TouchTypeFilter()
    private let contentStorage = NSTextContentStorage()
    private let viewport = PageTextViewport()

    /// The undo history for the whole page, which the keyboard's buttons and shortcuts use as well.
    var pageUndoManager: UndoManager?

    /// The part of the selection that the page keeps in view.
    var selectionFocus = SelectionFocus.end
    private var isSelectingAll = false

    /// Touches that go to the canvas instead, such as the Pencil's while a drawing tool is selected.
    var ignoredTouchTypes: Set<UITouch.TouchType> {
        get { touchFilter.ignoredTypes }
        set { touchFilter.ignoredTypes = newValue }
    }

    /// How far the page is zoomed in. The text is drawn with as many pixels as it then takes up on the screen.
    var zoom: CGFloat = 1 {
        didSet {
            if zoom != oldValue {
                updateSharpness()
            }
        }
    }

    /// The part of the page that the window shows, in this view's coordinates. Only the text around it is drawn.
    var visibleBounds = CGRect.zero {
        didSet {
            viewport.show(visibleBounds)
        }
    }

    init() {
        // This is what `UITextView(usingTextLayoutManager:)` does, but that one skips the setup of a subclass's properties.
        let layoutManager = NSTextLayoutManager()
        let container = EndlessTextContainer(size: .zero)
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layoutManager.textContainer = container
        contentStorage.addTextLayoutManager(layoutManager)
        super.init(
            frame: CGRect(
                x: 0,
                y: PageMetrics.textTop - textRise,
                width: PageMetrics.width,
                height: PageMetrics.lineHeight
            ),
            textContainer: container
        )

        let left = PageMetrics.textLeft - PageMetrics.gutter
        textContainerInset = UIEdgeInsets(
            top: 0,
            left: left,
            bottom: 0,
            right: PageMetrics.width - PageMetrics.textLeft - PageMetrics.textWidth
        )
        textStorage.delegate = self
        viewport.takeOver(layoutManager.textViewportLayoutController)
        viewport.didLayOut = { [weak self] in self?.updateSharpness() }
        viewport.didMove = { [weak self] in self?.updateSelectionHighlight() }
        isScrollEnabled = false
        // Assistive technologies would find scroll bars here otherwise, right on top of a short text.
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        backgroundColor = .clear
        // Typed characters have to end up in the Markdown the way they were typed.
        smartQuotesType = .no
        smartDashesType = .no
        smartInsertDeleteType = .no
        accessibilityIdentifier = "note.page.editor"
        accessibilityLabel = "Markdown"
        typingAttributes = plainAttributes
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var undoManager: UndoManager? {
        pageUndoManager ?? super.undoManager
    }

    override func addGestureRecognizer(_ gestureRecognizer: UIGestureRecognizer) {
        super.addGestureRecognizer(gestureRecognizer)
        touchFilter.add(gestureRecognizer)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateSharpness()
    }

    /// The gap between the title and the text belongs to the text.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        CGRect(x: bounds.minX, y: bounds.minY - 12, width: bounds.width, height: bounds.height + 12).contains(point)
    }

    /// The caret is as high as the text and not as the whole line.
    override func caretRect(for position: UITextPosition) -> CGRect {
        let rect = super.caretRect(for: position)
        let height = rect.height * plainFont.lineHeight / PageMetrics.lineHeight
        return CGRect(x: rect.minX, y: rect.maxY - height, width: rect.width, height: height)
    }

    // MARK: - Selection

    override func selectAll(_ sender: Any?) {
        isSelectingAll = true
        super.selectAll(sender)
        isSelectingAll = false
    }

    /// Finds out which part of the selection matters after it has changed.
    func updateSelectionFocus(from oldSelection: NSRange) {
        // Selecting everything isn't about the end of the text, even if the caret was at the start.
        selectionFocus = isSelectingAll ? .all : SelectionFocus(from: oldSelection, to: selectedRange)
    }

    /// Where the part of the selection is that the page keeps in view.
    var focusedRect: CGRect? {
        guard let selection = selectedTextRange else {
            return nil
        }
        return switch selectionFocus {
        case .start:
            caretRect(for: selection.start)
        case .end:
            caretRect(for: selection.end)
        case .all:
            caretRect(for: selection.start).union(caretRect(for: selection.end))
        }
    }

    // MARK: - Text

    /// Whether the text has changed since it was last formatted.
    var needsFormatting: Bool {
        unformattedRange != nil
    }

    /// Has the keyboard hand over everything that was typed so far.
    ///
    /// It would otherwise do so in the middle of the next change that doesn't come from the keyboard.
    func finishTyping() {
        unmarkText()
        inputDelegate?.textWillChange(self)
        inputDelegate?.textDidChange(self)
    }

    /// Changes the text to `newText` by replacing only the part that differs.
    func replaceText(with newText: String) {
        inputDelegate?.textWillChange(self)
        defer { inputDelegate?.textDidChange(self) }
        guard let edit = TextEdit(from: text, to: newText, caret: selectedRange.location) else {
            return
        }
        let old = text as NSString
        let new = newText as NSString
        // A character that consists of several units has to be replaced as a whole.
        var start = edit.location
        while start > 0, isInsideCharacter(start, of: old) || isInsideCharacter(start, of: new) {
            start -= 1
        }
        var end = old.length - edit.location - edit.oldLength
        while end > 0, isInsideCharacter(old.length - end, of: old) || isInsideCharacter(new.length - end, of: new) {
            end -= 1
        }
        changeCharacters(
            in: NSRange(start..<old.length - end),
            to: new.substring(with: NSRange(start..<new.length - end))
        )
    }

    /// Changes a part of the text and leaves the caret after it.
    func replaceCharacters(in range: NSRange, with replacement: String) {
        inputDelegate?.textWillChange(self)
        changeCharacters(in: range, to: replacement)
        inputDelegate?.textDidChange(self)
    }

    private func changeCharacters(in range: NSRange, to replacement: String) {
        textStorage.replaceCharacters(
            in: range,
            with: NSAttributedString(string: replacement, attributes: plainAttributes)
        )
        selectedRange = NSRange(location: range.location + (replacement as NSString).length, length: 0)
    }

    // MARK: - Formatting

    /// Formats the text. Lines that already look the way they should aren't touched, so they don't have to be laid out again.
    func format(_ styles: [PageLineStyle]) {
        let changed = changedLines(from: lineStyles, to: styles)
        let unformatted = unformattedRange ?? 0..<0
        var start = 0

        textStorage.beginEditing()
        for (index, style) in styles.enumerated() {
            let range = start..<start + style.length
            let isUnformatted = range.lowerBound <= unformatted.upperBound
                && unformatted.lowerBound <= range.upperBound
                && unformattedRange != nil
            if changed.contains(index) || isUnformatted {
                for run in style.runs {
                    textStorage.setAttributes(
                        attributes(for: run.style, in: style.paragraph),
                        range: NSRange(start + run.range.lowerBound..<start + run.range.upperBound)
                    )
                }
            }
            start = range.upperBound
        }
        textStorage.endEditing()
        // UIKit looks for the character at a point among the lines that are drawn, and otherwise takes the end of the text. A
        // tap changes how the caret's line looks before UIKit asks, so the line has to be there again by then.
        textLayoutManager?.textViewportLayoutController.layoutViewport()

        lineStyles = styles
        unformattedRange = nil
        typingAttributes = plainAttributes
    }

    private var plainAttributes: [NSAttributedString.Key: Any] {
        attributes(for: PageTextStyle(), in: PageParagraphStyle())
    }

    private func attributes(
        for style: PageTextStyle,
        in paragraph: PageParagraphStyle
    ) -> [NSAttributedString.Key: Any] {
        let key = AttributeKey(text: style, paragraph: paragraph)
        if let attributes = attributeCache[key] {
            return attributes
        }
        if attributeCache.count > 1_000 {
            attributeCache.removeAll(keepingCapacity: true)
        }

        var attributes: [NSAttributedString.Key: Any] = [
            .font: style.font,
            .foregroundColor: style.color.uiColor,
            .paragraphStyle: paragraph.nsParagraphStyle,
        ]
        if style.kerning != 0 {
            attributes[.kern] = style.kerning
        }
        if style.isStruckThrough {
            attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }
        if style.isInlineCode {
            attributes[.backgroundColor] = UIColor.tertiarySystemGroupedBackground
        }
        attributeCache[key] = attributes
        return attributes
    }

    // MARK: - Layout

    /// Lays out all of the text and returns where its lines are on the page.
    func pageLayout() -> PageLayout {
        var lines: [PageLine] = []
        let length = textStorage.length
        if let textLayoutManager {
            // The option below is not enough. After a change, the lines behind it would still be where they were before.
            textLayoutManager.ensureLayout(for: textLayoutManager.documentRange)
            var paragraphStart = 0
            textLayoutManager.enumerateTextLayoutFragments(
                from: textLayoutManager.documentRange.location,
                options: [.ensuresLayout, .ensuresExtraLineFragment]
            ) { fragment in
                let origin = CGPoint(
                    x: self.textContainerInset.left + fragment.layoutFragmentFrame.minX,
                    y: PageMetrics.textTop + fragment.layoutFragmentFrame.minY
                )
                for line in fragment.textLineFragments {
                    guard line.characterRange.length > 0 else {
                        // Before the caret has been there, TextKit gives this line the size of some default font.
                        lines.append(emptyLastLine(startingAt: length, below: lines.last))
                        continue
                    }
                    let bounds = line.typographicBounds
                    lines.append(
                        PageLine(
                            start: paragraphStart + line.characterRange.location,
                            length: line.characterRange.length,
                            top: origin.y + bounds.minY,
                            height: bounds.height,
                            textMinX: origin.x + bounds.minX,
                            textMaxX: origin.x + bounds.maxX
                        )
                    )
                }
                paragraphStart += textLayoutManager.offset(
                    from: fragment.rangeInElement.location,
                    to: fragment.rangeInElement.endLocation
                )
                return true
            }
        }
        if lines.isEmpty {
            lines.append(emptyLastLine(startingAt: length, below: nil))
        }
        return PageLayout(lines: lines, textLength: length)
    }

    private func updateSharpness() {
        for view in subviews {
            view.setContentScale(traitCollection.displayScale * zoom)
        }
    }

    /// UIKit highlights the selection only where text is drawn, and doesn't notice when that is another part of the text.
    private func updateSelectionHighlight() {
        for case let selection as UITextSelectionDisplayInteraction in interactions {
            selection.setNeedsSelectionUpdate()
        }
    }
}

extension PageTextView: @preconcurrency NSTextStorageDelegate {
    func textStorage(
        _ textStorage: NSTextStorage,
        didProcessEditing editedMask: NSTextStorage.EditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else {
            return
        }
        let range = editedRange.location..<editedRange.location + editedRange.length
        if let unformattedRange {
            let edit = TextEdit(
                location: editedRange.location,
                oldLength: editedRange.length - delta,
                newLength: editedRange.length
            )
            let start = edit.newOffset(of: unformattedRange.lowerBound)
            let end = edit.newOffset(of: unformattedRange.upperBound)
            self.unformattedRange = min(start, range.lowerBound)..<max(end, range.upperBound)
        } else {
            unformattedRange = range
        }
    }
}

/// The part of a selection that matters to someone who has just changed it.
enum SelectionFocus {
    case start
    case end
    case all

    /// The end that has moved. Both have if something else was selected.
    init(from old: NSRange, to new: NSRange) {
        switch (old.location == new.location, old.upperBound == new.upperBound) {
        case (true, false):
            self = .end
        case (false, true):
            self = .start
        default:
            self = .all
        }
    }
}

/// The line for the caret in an empty text or behind the last line break.
private func emptyLastLine(startingAt start: Int, below previousLine: PageLine?) -> PageLine {
    PageLine(
        start: start,
        length: 0,
        top: previousLine?.bottom ?? PageMetrics.textTop,
        height: PageMetrics.lineHeight,
        textMinX: PageMetrics.textLeft,
        textMaxX: PageMetrics.textLeft
    )
}

/// Text sits at the bottom of its lines, which are higher than it needs. The whole text is moved up by half of the space
/// that is left, so that it ends up in the middle.
private let textRise = (PageMetrics.lineHeight - plainFont.lineHeight) / 2

private let plainFont = PageTextStyle().font

/// A container that is as high as its text.
///
/// A text view that doesn't scroll makes its container as high as itself, and text that doesn't fit isn't laid out. Here the
/// layout comes first, because it says how high the text view has to be.
private final class EndlessTextContainer: NSTextContainer {
    override var size: CGSize {
        get { super.size }
        set { super.size = CGSize(width: newValue.width, height: .greatestFiniteMagnitude) }
    }
}

/// Has a text view draw only the text around the part of it that can be seen.
///
/// A text view that doesn't scroll thinks that all of its text is on the screen, and draws every line again for every
/// character that is typed. That takes too long in a long note.
private final class PageTextViewport: NSObject, NSTextViewportLayoutControllerDelegate {
    var didLayOut: (() -> Void)?
    /// Called when another part of the text has been drawn.
    var didMove: (() -> Void)?

    /// The part of the text view that asks for its text to be drawn, and does everything else that has to do with it.
    private weak var textCanvas: (any NSTextViewportLayoutControllerDelegate)?
    private var drawn = 0.0..<0
    private var isMoving = false

    func takeOver(_ controller: NSTextViewportLayoutController) {
        textCanvas = controller.delegate
        controller.delegate = self
    }

    /// Makes sure that everything in `bounds` is drawn, with enough around it that scrolling rarely has to draw more.
    @MainActor
    func show(_ bounds: CGRect) {
        guard bounds.height > 0 else {
            return
        }
        let needed = bounds.minY - bounds.height / 4..<bounds.maxY + bounds.height / 4
        let isEnough = drawn.lowerBound <= needed.lowerBound && drawn.upperBound >= needed.upperBound
        let isTooMuch = drawn.upperBound - drawn.lowerBound > 5 * bounds.height
        guard !isEnough || isTooMuch else {
            return
        }
        drawn = bounds.minY - bounds.height..<bounds.maxY + bounds.height
        isMoving = true
        (textCanvas as? UIView)?.setNeedsLayout()
    }

    func viewportBounds(for controller: NSTextViewportLayoutController) -> CGRect {
        guard let all = textCanvas?.viewportBounds(for: controller) else {
            return .zero
        }
        let top = min(max(drawn.lowerBound, all.minY), all.maxY)
        let bottom = max(min(drawn.upperBound, all.maxY), top)
        return CGRect(x: all.minX, y: top, width: all.width, height: bottom - top)
    }

    func textViewportLayoutController(
        _ controller: NSTextViewportLayoutController,
        configureRenderingSurfaceFor fragment: NSTextLayoutFragment
    ) {
        textCanvas?.textViewportLayoutController(controller, configureRenderingSurfaceFor: fragment)
    }

    func textViewportLayoutControllerDidLayout(_ controller: NSTextViewportLayoutController) {
        textCanvas?.textViewportLayoutControllerDidLayout?(controller)
        didLayOut?()
        if isMoving {
            isMoving = false
            didMove?()
        }
    }

    // The text view may use more than this protocol has.

    override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || textCanvas?.responds(to: selector) == true
    }

    override func forwardingTarget(for selector: Selector!) -> Any? {
        textCanvas
    }
}

/// The lines that look different, found by leaving out those at the start and the end that are the same.
private func changedLines(from old: [PageLineStyle], to new: [PageLineStyle]) -> Range<Int> {
    let shorter = min(old.count, new.count)
    var start = 0
    while start < shorter, old[start] == new[start] {
        start += 1
    }
    var end = 0
    while end < shorter - start, old[old.count - 1 - end] == new[new.count - 1 - end] {
        end += 1
    }
    return start..<new.count - end
}

private func isInsideCharacter(_ index: Int, of string: NSString) -> Bool {
    index < string.length && string.rangeOfComposedCharacterSequence(at: index).location < index
}

private struct AttributeKey: Hashable {
    let text: PageTextStyle
    let paragraph: PageParagraphStyle
}

private extension PageTextStyle.Color {
    var uiColor: UIColor {
        switch self {
        case .text:
            .label
        case .secondary:
            .secondaryLabel
        case .link:
            .link
        case .syntax:
            .tertiaryLabel
        case .hidden:
            .clear
        }
    }
}

private extension PageParagraphStyle {
    var nsParagraphStyle: NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = lineHeight
        style.maximumLineHeight = lineHeight
        style.firstLineHeadIndent = firstLineIndent
        style.headIndent = indent
        style.tailIndent = -trailingIndent
        style.tabStops = tabStops.map { NSTextTab(textAlignment: .left, location: $0) }
        style.lineBreakMode = .byWordWrapping
        style.lineBreakStrategy = []
        return style
    }
}
