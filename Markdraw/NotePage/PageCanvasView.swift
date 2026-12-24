import PencilKit
import UIKit

/// The surface of a note. It scrolls and zooms a sheet with the title and the text, and the ink is on top of that sheet.
final class PageCanvasView: PKCanvasView {
    let sheet = PageSheetView()
    let hoverRing = PencilHoverRing()

    /// Whether touches go to the text instead of PencilKit. Touches that draw still draw, wherever they go.
    var sendsTouchesToSheet = true
    var pageUndoManager: UndoManager?

    /// The height of everything on the page at 100 %, including the room below it.
    var pageHeight = PageMetrics.room {
        didSet {
            if pageHeight != oldValue {
                updateSheet()
            }
        }
    }

    /// The page is at least this high. See `takeKeyboard()`.
    private var heldHeight = 0.0 {
        didSet {
            if heldHeight != oldValue {
                updateSheet()
            }
        }
    }

    /// The bounds of the ink at 100 %, for assistive technologies.
    var inkBounds = CGRect.null
    var strokeCount = 0

    /// The title or the text, whichever was edited last.
    weak var editor: UIView?

    /// The view of PencilKit that has the keyboard. It takes it for selected ink, which can then be copied and deleted.
    var focusedInkView: UIView? {
        subviews.lazy.filter { $0 !== self.sheet }.compactMap(\.firstResponder).first
    }

    private var fittingZoom: CGFloat = 1
    private lazy var selectionGesture = SelectionScrollGesture(canvas: self)
    private lazy var inkElement = UIAccessibilityElement(accessibilityContainer: self)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        alwaysBounceVertical = true
        bouncesZoom = true
        maximumZoomScale = 4
        contentInset.bottom = PageToolBar.occupiedHeight
        accessibilityIdentifier = "note.page"
        insertSubview(sheet, at: 0)
        sheet.text.addGestureRecognizer(selectionGesture)
        addSubview(hoverRing)
        updateSheet()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var undoManager: UndoManager? {
        pageUndoManager ?? super.undoManager
    }

    override var bounds: CGRect {
        didSet {
            // UIKit does this as well, but not if the text view scrolls the page to its selection right after the page was
            // laid out. The text at the new position would be missing then.
            if bounds != oldValue {
                setNeedsLayout()
            }
            // Once the part that was added has been scrolled out of the window, the page can end where it did before.
            if bounds.size == oldValue.size, bounds.maxY - contentInset.bottom <= scaledHeight(ofPage: pageHeight) {
                heldHeight = 0
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        fitWidth()
        updateSheet()
        sheet.text.visibleBounds = convert(bounds, to: sheet.text)

        // The Pencil draws on the text as well, so its gesture has to see the touches that go there.
        if drawingGestureRecognizer.view !== self {
            addGestureRecognizer(drawingGestureRecognizer)
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let view = super.hitTest(point, with: event)
        guard sendsTouchesToSheet, view != nil else {
            return view
        }
        return sheet.hitTest(convert(point, to: sheet), with: event) ?? view
    }

    /// Keeps the sheet below the ink while the zoom changes.
    func zoomDidChange() {
        updateSheet()
        if !isZooming, !isZoomBouncing {
            sheet.zoom = zoomScale
        }
    }

    /// Scrolls so that a part of the page can be seen, with some space around it, or its start if it doesn't fit.
    func reveal(_ rect: CGRect) {
        guard !rect.isNull, !rect.isInfinite else {
            return
        }
        let window = bounds.inset(by: adjustedContentInset)
        var target = convert(rect, from: sheet).insetBy(dx: 0, dy: -24)
            .intersection(CGRect(origin: .zero, size: contentSize))
        target.size.width = min(target.width, window.width)
        target.size.height = min(target.height, window.height)
        super.scrollRectToVisible(target, animated: false)
    }

    /// Scrolls to the caret or to the end of the selection that was moved, unless it can be seen already. Something else that
    /// was selected, such as everything, is only shown if it fits into the window.
    func revealSelection() {
        // The page already follows the touch then.
        guard !selectionGesture.isSelecting, let rect = sheet.text.focusedRect else {
            return
        }
        let window = bounds.inset(by: adjustedContentInset)
        let target = convert(rect, from: sheet.text)
        guard !window.contains(target), sheet.text.selectionFocus != .all || target.height <= window.height else {
            return
        }
        reveal(sheet.text.convert(rect, to: sheet))
    }

    /// While text is edited, this is the text view asking for its selection, for example because the keyboard has come up. It
    /// means all of the selection, or the end of the text if that is a part of it, and both can be far away.
    override func scrollRectToVisible(_ rect: CGRect, animated: Bool) {
        if sheet.text.isFirstResponder {
            revealSelection()
        } else {
            super.scrollRectToVisible(rect, animated: animated)
        }
    }

    /// Shows the ink after something other than PencilKit has changed it.
    func replaceDrawing(with newDrawing: PKDrawing) {
        drawing = newDrawing
        if let lasso = tool as? PKLassoTool {
            // The outline of a selection would stay where the ink was before. It only goes away with the tool.
            tool = PKInkingTool(.pen)
            tool = lasso
        }
    }

    /// Ends editing, and has the system's shortcuts, menus and gestures for undoing reach the page instead of the text.
    ///
    /// This closes the on-screen keyboard, and the window gets higher. A page that ended there would slide down, right under
    /// the Pencil that is drawing on it. It gets longer instead, and what can be seen stays where it is.
    func takeKeyboard() {
        // Selected ink may keep it. Undoing works the same way there.
        guard !isFirstResponder, focusedInkView == nil else {
            return
        }
        if let window, contentOffset.y > -adjustedContentInset.top {
            heldHeight = (contentOffset.y + window.bounds.height - contentInset.bottom) / zoomScale
        }
        becomeFirstResponder()
    }

    /// Typing on a hardware keyboard goes on where it was before something was drawn. With the lasso, Delete is for the ink.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let keys = presses.compactMap(\.key).filter { $0.isForTyping && !($0.isForDeleting && tool is PKLassoTool) }
        if !keys.isEmpty, !sheet.title.isFirstResponder, !sheet.text.isFirstResponder {
            editor?.becomeFirstResponder()
        }
        super.pressesBegan(presses, with: event)
    }

    /// Makes the page as wide as the window, unless it is zoomed in or there is more space than it needs.
    private func fitWidth() {
        guard bounds.width > 0 else {
            return
        }
        let zoom = min(1, bounds.width / PageMetrics.width)
        guard zoom != fittingZoom else {
            return
        }
        let wasFitting = abs(zoomScale - fittingZoom) < 0.001
        fittingZoom = zoom
        minimumZoomScale = zoom
        if wasFitting || zoomScale < zoom {
            // Zooming would keep the middle of the window where it is, and the title could end up above its top edge.
            let top = visibleTop
            setZoomScale(zoom, animated: false)
            updateSheet()
            scroll(toTop: top)
        }
    }

    /// Scrolls down, or up if the distance is negative, as far as the page allows that.
    func scroll(by distance: CGFloat) {
        let highest = -adjustedContentInset.top
        let lowest = max(contentSize.height + adjustedContentInset.bottom - bounds.height, highest)
        contentOffset.y = min(max(contentOffset.y + distance, highest), lowest)
    }

    /// The height on the page that is at the top of the window.
    var visibleTop: CGFloat {
        (contentOffset.y + adjustedContentInset.top) / zoomScale
    }

    /// Scrolls so that a height on the page is at the top of the window, as far as the page allows that.
    func scroll(toTop y: CGFloat) {
        scroll(by: y * zoomScale - adjustedContentInset.top - contentOffset.y)
    }

    /// PencilKit ignores what is drawn outside of the content. There is paper in all of the window, even below the end of a
    /// short page, so the content is never smaller than that.
    private func scaledHeight(ofPage height: Double) -> CGFloat {
        max(height * zoomScale, bounds.height)
    }

    private func updateSheet() {
        let scaledSize = CGSize(
            width: PageMetrics.width * zoomScale,
            height: scaledHeight(ofPage: max(pageHeight, heldHeight))
        )
        let size = CGSize(width: PageMetrics.width, height: scaledSize.height / zoomScale)
        if sheet.bounds.size != size {
            sheet.bounds.size = size
        }
        sheet.layer.position = .zero
        sheet.transform = CGAffineTransform(scaleX: zoomScale, y: zoomScale)

        if contentSize != scaledSize {
            contentSize = scaledSize
        }
        let margin = max(0, (bounds.width - scaledSize.width) / 2)
        if contentInset.left != margin {
            contentInset.left = margin
            contentInset.right = margin
            contentOffset.x = -margin
        }
    }

    // MARK: - Accessibility

    override var accessibilityElements: [Any]? {
        get {
            var elements: [Any] = [sheet.title, sheet.text]
            if strokeCount > 0 {
                inkElement.accessibilityIdentifier = "\(accessibilityIdentifier ?? "").ink"
                inkElement.accessibilityLabel = "Drawing"
                inkElement.accessibilityValue = strokeCount == 1 ? "1 stroke" : "\(strokeCount) strokes"
                inkElement.accessibilityTraits = .image
                inkElement.accessibilityFrameInContainerSpace = convert(inkBounds, from: sheet)
                elements.append(inkElement)
            }
            return elements
        }
        set {}
    }
}

/// The paper below the ink.
final class PageSheetView: UIView {
    let title = PageTitleField()
    let text = PageTextView()
    let decorations = PageDecorationView()
    let placeholder = UILabel()

    var ignoredTouchTypes: Set<UITouch.TouchType> = [] {
        didSet {
            title.ignoredTouchTypes = ignoredTouchTypes
            text.ignoredTouchTypes = ignoredTouchTypes
            touchFilter.ignoredTypes = ignoredTouchTypes
        }
    }

    var zoom: CGFloat = 1 {
        didSet {
            text.zoom = zoom
            title.zoom = zoom
            placeholder.contentScaleFactor = traitCollection.displayScale * zoom
        }
    }

    private let touchFilter = TouchTypeFilter()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .secondarySystemGroupedBackground
        layer.anchorPoint = .zero

        placeholder.text = "Write in Markdown, or draw anywhere"
        placeholder.font = .systemFont(ofSize: PageMetrics.textSize)
        placeholder.textColor = .placeholderText
        placeholder.isAccessibilityElement = false
        placeholder.frame = CGRect(
            x: PageMetrics.textLeft,
            y: PageMetrics.textTop,
            width: PageMetrics.textWidth,
            height: PageMetrics.lineHeight
        )
        addSubview(decorations)
        addSubview(placeholder)
        addSubview(title)
        addSubview(text)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func addGestureRecognizer(_ gestureRecognizer: UIGestureRecognizer) {
        super.addGestureRecognizer(gestureRecognizer)
        touchFilter.add(gestureRecognizer)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // Checkboxes are behind the text, which would put the caret there instead.
        checkbox(at: point) == nil ? super.hitTest(point, with: event) : self
    }

    func checkbox(at point: CGPoint) -> (isChecked: Bool, offset: Int)? {
        for decoration in decorations.decorations {
            if case let .checkbox(isChecked, offset) = decoration.kind,
               decoration.frame.insetBy(dx: -8, dy: -5).contains(point) {
                return (isChecked, offset)
            }
        }
        return nil
    }
}

/// The note's title, which has an undo history of its own.
final class PageTitleField: UITextField {
    var ignoredTouchTypes: Set<UITouch.TouchType> {
        get { touchFilter.ignoredTypes }
        set { touchFilter.ignoredTypes = newValue }
    }

    var zoom: CGFloat = 1 {
        didSet {
            setNeedsLayout()
        }
    }

    private let touchFilter = TouchTypeFilter()
    private let titleUndoManager = UndoManager()

    override init(frame: CGRect) {
        super.init(
            frame: CGRect(
                x: PageMetrics.textLeft,
                y: PageMetrics.titleTop,
                width: PageMetrics.width - 2 * PageMetrics.textLeft,
                height: PageMetrics.titleHeight
            )
        )
        placeholder = "Untitled Note"
        font = .systemFont(ofSize: 34, weight: .bold)
        returnKeyType = .next
        accessibilityIdentifier = "note.title"
        accessibilityLabel = "Note title"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var undoManager: UndoManager? {
        titleUndoManager
    }

    override func addGestureRecognizer(_ gestureRecognizer: UIGestureRecognizer) {
        super.addGestureRecognizer(gestureRecognizer)
        touchFilter.add(gestureRecognizer)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        setContentScale(traitCollection.displayScale * zoom)
    }
}

/// Shows where a Pencil that is close to the screen would touch it.
final class PencilHoverRing: UIView {
    override init(frame: CGRect) {
        super.init(frame: CGRect(x: 0, y: 0, width: 24, height: 24))
        isUserInteractionEnabled = false
        isHidden = true
        layer.cornerRadius = 12
        layer.borderWidth = 2
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        updateColors()
    }

    private func updateColors() {
        layer.borderColor = tintColor.cgColor
        backgroundColor = tintColor.withAlphaComponent(0.12)
    }
}

private extension UIKey {
    /// Whether the key enters text or moves the caret, and isn't a modifier or a part of a shortcut.
    var isForTyping: Bool {
        !charactersIgnoringModifiers.isEmpty && keyCode != .keyboardEscape
            && modifierFlags.isDisjoint(with: [.command, .control])
    }

    var isForDeleting: Bool {
        keyCode == .keyboardDeleteOrBackspace || keyCode == .keyboardDeleteForward
    }
}

private extension UIView {
    /// The view itself or something in it, whichever has the keyboard.
    var firstResponder: UIView? {
        isFirstResponder ? self : subviews.lazy.compactMap(\.firstResponder).first
    }
}

extension UIView {
    /// Has the view and everything in it drawn with more or fewer pixels, for a page that is zoomed in or out.
    func setContentScale(_ scale: CGFloat) {
        // Very long paragraphs would otherwise need more memory than their sharpness is worth.
        let limit: CGFloat = 16_000_000
        let pixelCount = bounds.width * bounds.height * scale * scale
        let ownScale = pixelCount > limit ? scale * (limit / pixelCount).squareRoot() : scale
        if contentScaleFactor != ownScale {
            contentScaleFactor = ownScale
            setNeedsDisplay()
        }
        for subview in subviews {
            subview.setContentScale(scale)
        }
    }
}
