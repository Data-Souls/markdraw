import Combine
import PencilKit
import UIKit

/// Everything on a page that can be undone.
struct PageState {
    var markdown = ""
    var selection = NSRange(location: 0, length: 0)
    var ink = PageInk()
}

/// Runs the page of one note, where text and ink share a surface.
///
/// Every change goes the same way: the text is formatted and laid out, the ink moves along with its lines, the change
/// becomes a step in the one history for both, and the note session gets the page to save.
@MainActor
final class PageController: NSObject, ObservableObject {
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var hasInk = false

    let canvas: PageCanvasView
    let tools: PageToolbox
    let telemetry: PencilTelemetry

    private let session: NoteSession
    private let diagnostics: DiagnosticsSink
    private let now: () -> TimeInterval
    private let pageUndoManager = PageUndoManager()
    private var sessionChanges: AnyCancellable?
    private var toolPickerChanges: AnyCancellable?

    private var state = PageState()
    private var history = PageHistory<PageState>()
    private var styler = PageStyler()
    private var outline = MarkdownOutline(parsing: "")
    private var layout: PageLayout
    private var editedLines = 0..<0
    private var isEditingText = false
    /// Set while the text is changed by this controller and not by the user.
    private var isChangingText = false
    /// Set while a stroke is being drawn, which would be interrupted if the ink changed.
    private var isDrawing = false
    /// The page as the session knows it.
    private var publishedPage = NotePage.empty
    private var drawingData: Data?

    init(
        session: NoteSession,
        diagnostics: RuntimeDiagnostics = .disabled,
        allowsFingerDrawing: Bool = defaultAllowsFingerDrawing,
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        let canvas = PageCanvasView()
        self.session = session
        self.diagnostics = diagnostics.sink
        self.now = now
        self.canvas = canvas
        layout = canvas.sheet.text.pageLayout()
        tools = PageToolbox(canvas: canvas, allowsFingerDrawing: allowsFingerDrawing, diagnostics: diagnostics.sink)
        telemetry = PencilTelemetry(diagnostics: diagnostics)
        super.init()

        pageUndoManager.handler = self
        canvas.pageUndoManager = pageUndoManager
        canvas.delegate = self
        text.pageUndoManager = pageUndoManager
        text.delegate = self
        title.delegate = self
        title.addTarget(self, action: #selector(titleDidChange), for: .editingChanged)
        title.textDropDelegate = self
        text.textDropDelegate = self
        for view in [title, text] {
            view.addInteraction(UIScribbleInteraction(delegate: self))
        }
        let tap = UITapGestureRecognizer(target: self, action: #selector(sheetWasTapped(_:)))
        tap.delegate = self
        sheet.addGestureRecognizer(tap)

        telemetry.observe(canvas)
        telemetry.onHover = { [weak self] in self?.pencilIsHovering(at: $0) }
        telemetry.onDoubleTap = { [weak tools] in tools?.pencilWasDoubleTapped($0) }
        telemetry.onSqueeze = { [weak tools] in tools?.pencilWasSqueezed($0) }
        toolPickerChanges = tools.$isToolPickerVisible.sink { [weak telemetry] in telemetry?.isToolPickerVisible = $0 }

        title.text = session.document.title
        publishedPage = session.document.page
        show(PageState(publishedPage, diagnostics: diagnostics.sink))
        // The session announces changes before they are in place, so this has to look at them a moment later.
        sessionChanges = session.$document.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.takeOverSessionChanges()
        }
    }

    var drawing: PKDrawing {
        state.ink.drawing
    }

    /// Erases everything that is drawn on the page.
    func clearInk() {
        guard !isDrawing, !state.ink.isEmpty else {
            return
        }
        let previous = state
        state.ink.removeAll()
        inkDidMove()
        finishChange(.other, from: previous)
    }

    /// Lets go of the keyboard and of the Pencil's gestures before something covers the page. They would otherwise go on
    /// changing a page that nobody can see, and the tool picker would float above whatever covers it.
    func willBeCovered() {
        // What was drawn a moment ago would open the tool picker any time now.
        tools.editingDidGoOn()
        canvas.endEditing(true)
        telemetry.isPageCovered = true
    }

    /// Takes the keyboard back, which also brings back the tool picker if it was open.
    func wasUncovered() {
        telemetry.isPageCovered = false
        takeKeyboard()
    }

    private var sheet: PageSheetView {
        canvas.sheet
    }

    private var text: PageTextView {
        canvas.sheet.text
    }

    private var title: PageTitleField {
        canvas.sheet.title
    }

    // MARK: - Pages

    /// Replaces everything on the page.
    private func show(_ newState: PageState) {
        isChangingText = true
        text.unmarkText()
        text.replaceText(with: newState.markdown)
        isChangingText = false

        state = newState
        layOutText()
        let end = layout.textLength
        let start = min(newState.selection.location, end)
        text.selectedRange = NSRange(location: start, length: min(newState.selection.length, end - start))
        state.selection = text.selectedRange
        updateEditedLines()
        settleInk()
        inkDidMove()
        updatePage()
    }

    private func takeOverSessionChanges() {
        if title.text != session.document.title {
            title.text = session.document.title
        }
        let page = session.document.page
        guard page != publishedPage else {
            return
        }
        publishedPage = page
        let previous = state
        var imported = PageState(page, diagnostics: diagnostics)
        // An import is added below everything else, or it replaces everything.
        let isAddition = imported.markdown.utf16.starts(with: previous.markdown.utf16)
            && imported.ink.anchors.starts(with: previous.ink.anchors)
        let top = isAddition ? contentBottom : 0
        if isAddition {
            imported.selection = previous.selection
        }
        show(imported)
        finishChange(.other, from: previous)
        canvas.reveal(CGRect(x: 0, y: top, width: PageMetrics.width, height: max(contentBottom - top, 0)))
    }

    /// Makes a change that is already on the page a step in the history and hands the page to the session.
    private func finishChange(_ change: PageHistory<PageState>.Change, from previous: PageState) {
        history.record(change, from: previous, at: now())
        updatePage()
        publish()
        takeKeyboard()
    }

    /// The system's shortcuts, menus and gestures for undoing go to whatever has the keyboard, so this must be the page after
    /// it was changed.
    private func takeKeyboard() {
        if !text.isFirstResponder {
            canvas.takeKeyboard()
        }
    }

    private func publish() {
        let ink = state.ink.isEmpty ? nil : NoteInk(drawingData: serializedDrawing(), anchors: state.ink.anchors)
        publishedPage = NotePage(markdown: state.markdown, ink: ink)
        session.updatePage(publishedPage)
    }

    private func serializedDrawing() -> Data {
        if let drawingData {
            return drawingData
        }
        let data = state.ink.drawing.dataRepresentation()
        drawingData = data
        return data
    }

    /// The lower edge of everything on the page.
    private var contentBottom: Double {
        max(layout.textBottom, state.ink.bottom ?? 0)
    }

    private func updatePage() {
        canvas.pageHeight = contentBottom + PageMetrics.room
        canvas.inkBounds = state.ink.drawing.bounds
        canvas.strokeCount = state.ink.anchors.count
        sheet.placeholder.isHidden = layout.textLength > 0 || !state.ink.isEmpty

        if hasInk == state.ink.isEmpty {
            hasInk = !state.ink.isEmpty
        }
        if canUndo != history.canUndo || canRedo != history.canRedo {
            canUndo = history.canUndo
            canRedo = history.canRedo
            pageUndoManager.stepsDidChange()
        }
    }

    // MARK: - Text

    private func textDidChange(byTyping isTyping: Bool) {
        let previous = state
        guard let edit = TextEdit(from: previous.markdown, to: text.text, caret: previous.selection.location) else {
            // Text that was being composed can be formatted once it is complete, even if it stays the way it was.
            if text.needsFormatting {
                layOutText()
                settleInk()
            }
            return
        }
        state.markdown = text.text
        state.selection = text.selectedRange
        if let changedText = text.unformattedRange,
           let move = TextMove(
               of: previous.selection,
               within: changedText,
               from: previous.markdown,
               to: state.markdown
           ) {
            state.ink.follow(move)
        } else {
            state.ink.follow(edit)
        }
        layOutText()
        settleInk()

        let inserted = text.textStorage.mutableString.substring(
            with: NSRange(location: edit.location, length: edit.newLength)
        )
        finishChange(
            isTyping ? .typing(edit, startsLine: inserted.contains(where: \.isNewline)) : .other,
            from: previous
        )
        revealCaret()
    }

    /// Changes a part of the text without moving the caret.
    private func replaceCharacters(in range: NSRange, with replacement: String) {
        let selection = text.selectedRange
        isChangingText = true
        text.replaceCharacters(in: range, with: replacement)
        text.selectedRange = selection
        isChangingText = false
        textDidChange(byTyping: false)
    }

    /// Formats the text and finds out where its lines are now.
    private func layOutText() {
        outline = MarkdownOutline(parsing: state.markdown)
        editedLines = linesBeingEdited()
        formatText()
        layout = text.pageLayout()
        text.frame.size.height = layout.textBottom - PageMetrics.textTop
        updateDecorations()
    }

    private func formatText() {
        // Text that is still being composed, such as an accent that waits for its letter, must be left alone.
        guard text.markedTextRange == nil else {
            return
        }
        let styles = styler.lineStyles(
            for: outline,
            source: text.textStorage.mutableString,
            editedLines: editedLines
        )
        text.format(styles)
    }

    private func updateDecorations() {
        sheet.decorations.decorations = pageDecorations(for: outline, in: layout, editedLines: editedLines)
    }

    /// Shows the formatting characters where the caret is, and hides them where it was.
    private func updateEditedLines() {
        let lines = linesBeingEdited()
        guard lines != editedLines else {
            return
        }
        editedLines = lines
        formatText()
        updateDecorations()
    }

    private func linesBeingEdited() -> Range<Int> {
        guard isEditingText else {
            return 0..<0
        }
        let selection = text.selectedRange
        let first = outline.lineIndex(at: selection.location)
        return first..<outline.lineIndex(at: selection.location + selection.length) + 1
    }

    private func revealCaret() {
        if isEditingText {
            text.selectionFocus = .end
            canvas.revealSelection()
        }
    }

    // MARK: - Ink

    private func settleInk() {
        // A stroke in progress isn't part of the drawing yet. The rest of the ink moves as soon as it is finished.
        guard !isDrawing, state.ink.settle(in: layout) else {
            return
        }
        inkDidMove()
    }

    /// Puts the page's ink on the canvas after something other than PencilKit has changed it.
    private func inkDidMove() {
        drawingData = nil
        guard canvas.drawing != state.ink.drawing else {
            return
        }
        state.ink.makeIndependent()
        canvas.replaceDrawing(with: state.ink.drawing)
    }

    private func takeInkFromCanvas() {
        let previous = state
        guard state.ink.update(to: canvas.drawing, in: layout) else {
            return
        }
        drawingData = nil
        settleInk()
        finishChange(.other, from: previous)
    }

    // MARK: - Touches

    @objc private func sheetWasTapped(_ recognizer: UITapGestureRecognizer) {
        text.finishTyping()
        let point = recognizer.location(in: sheet)
        if let checkbox = sheet.checkbox(at: point) {
            replaceCharacters(
                in: NSRange(location: checkbox.offset, length: 1),
                with: checkbox.isChecked ? " " : "x"
            )
        } else if point.y >= layout.textBottom {
            startTyping(at: point.y)
        }
    }

    /// Puts the caret at the end of the text. If there is ink on the way to where the user has tapped, blank lines bring the
    /// caret past it.
    private func startTyping(at y: Double) {
        if state.ink.hasInk(fromY: layout.textBottom, toY: y) {
            addLines(Int((y - layout.textBottom) / PageMetrics.lineHeight) + 1)
        }
        text.selectedRange = NSRange(location: layout.textLength, length: 0)
        text.becomeFirstResponder()
        // The caret may have been there before, somewhere above the window.
        revealCaret()
    }

    private func addLines(_ count: Int) {
        let previous = state
        let end = layout.textLength
        isChangingText = true
        text.replaceCharacters(
            in: NSRange(location: end, length: 0),
            with: String(repeating: "\n", count: count)
        )
        isChangingText = false

        state.markdown = text.text
        state.selection = text.selectedRange
        layOutText()
        // The ink down there stays where it is, and belongs to the new lines next to it from now on.
        state.ink.reanchorStrokes(at: end, in: layout)
        finishChange(.other, from: previous)
    }

    private func pencilIsHovering(at location: CGPoint?) {
        guard let location, !tools.isTextSelected else {
            canvas.hoverRing.isHidden = true
            return
        }
        canvas.hoverRing.isHidden = false
        canvas.hoverRing.center = location
    }

    @objc private func titleDidChange() {
        let newTitle = title.text ?? ""
        if newTitle != session.document.title {
            session.rename(newTitle)
        }
    }
}

// MARK: - Undo

extension PageController: PageUndoManager.Handler {
    var canUndoPageChange: Bool {
        history.canUndo && !isDrawing
    }

    var canRedoPageChange: Bool {
        history.canRedo && !isDrawing
    }

    func undoPageChange() {
        undo()
    }

    func redoPageChange() {
        redo()
    }

    func undo() {
        text.finishTyping()
        guard canUndoPageChange, let previous = history.undo(from: state) else {
            emitHistoryEvent(.canvasUndoRejected)
            return
        }
        show(previous)
        publish()
        takeKeyboard()
        revealCaret()
        emitHistoryEvent(.canvasUndoPerformed)
    }

    func redo() {
        text.finishTyping()
        guard canRedoPageChange, let next = history.redo(from: state) else {
            emitHistoryEvent(.canvasRedoRejected)
            return
        }
        show(next)
        publish()
        takeKeyboard()
        revealCaret()
        emitHistoryEvent(.canvasRedoPerformed)
    }

    private func emitHistoryEvent(_ code: DiagnosticCode) {
        var fields = ["can_undo": String(history.canUndo), "can_redo": String(history.canRedo)]
        if code == .canvasUndoRejected || code == .canvasRedoRejected {
            fields["reason"] = isDrawing ? "interaction-active" : "history-empty"
        }
        diagnostics.emit(DiagnosticEvent(code, publicFields: fields))
    }
}

// MARK: - Delegates

extension PageController: PKCanvasViewDelegate {
    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        isDrawing = true
        tools.drawingDidBegin()
        diagnostics.emit(DiagnosticEvent(.canvasInteractionStarted))
    }

    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        isDrawing = false
        takeInkFromCanvas()
        settleInk()
        // Nothing could be undone in the meantime, and the tool picker may have asked for that.
        pageUndoManager.stepsDidChange()
        tools.drawingDidEnd()
        diagnostics.emit(
            DiagnosticEvent(
                .canvasInteractionFinished,
                publicFields: ["stroke_count": String(state.ink.anchors.count)]
            )
        )
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        // While a tool is used, only the end result counts.
        if !isDrawing {
            takeInkFromCanvas()
        }
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        canvas.zoomDidChange()
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        canvas.zoomDidChange()
    }
}

extension PageController: UITextViewDelegate {
    func textViewDidBeginEditing(_ textView: UITextView) {
        isEditingText = true
        canvas.editor = textView
        tools.editingDidBegin()
        updateEditedLines()
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        isEditingText = false
        // Text that was dragged to another place on the page is only announced by starting and ending to edit.
        if text.needsFormatting {
            textDidChange(byTyping: false)
        }
        history.endTyping()
        updateEditedLines()
    }

    func textViewDidChange(_ textView: UITextView) {
        if !isChangingText {
            tools.editingDidGoOn()
            textDidChange(byTyping: true)
        }
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        // Typing moves the caret before it is announced as a change to the text, which then takes care of both.
        guard !isChangingText, !text.needsFormatting, text.selectedRange != state.selection else {
            return
        }
        tools.editingDidGoOn()
        text.updateSelectionFocus(from: state.selection)
        state.selection = text.selectedRange
        history.endTyping()
        updateEditedLines()
        canvas.revealSelection()
    }

    /// Tapping a link puts the caret into it, because it is text that can be edited. This opens it instead.
    func textView(
        _ textView: UITextView,
        editMenuForTextIn range: NSRange,
        suggestedActions: [UIMenuElement]
    ) -> UIMenu? {
        guard let destination = outline.linkDestination(at: range.location),
              let url = URL(string: destination), url.scheme != nil
        else {
            return nil
        }
        let openLink = UIAction(title: "Open Link", image: UIImage(systemName: "safari")) { _ in
            UIApplication.shared.open(url)
        }
        return UIMenu(children: [openLink] + suggestedActions)
    }
}

extension PageController: UITextDropDelegate {
    /// Dropped text would otherwise land at its size at 100 %, on top of text that is smaller or larger.
    func textDroppableView(
        _ textDroppableView: UIView & UITextDroppable,
        previewForDroppingAllItemsWithDefault defaultPreview: UITargetedDragPreview
    ) -> UITargetedDragPreview? {
        let target = defaultPreview.target
        return defaultPreview.retargetedPreview(with: UIDragPreviewTarget(
            container: target.container,
            center: target.center,
            transform: CGAffineTransform(scaleX: canvas.zoomScale, y: canvas.zoomScale)
        ))
    }
}

extension PageController: UITextFieldDelegate {
    func textFieldDidBeginEditing(_ textField: UITextField) {
        canvas.editor = textField
        tools.editingDidBegin()
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        // Like the text, the title doesn't announce that a part of it was dragged to another place.
        titleDidChange()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        text.selectedRange = NSRange(location: 0, length: 0)
        text.becomeFirstResponder()
        return false
    }
}

extension PageController: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // Taps on the text and the title belong to those.
        touch.view === sheet
    }
}

extension PageController: UIScribbleInteractionDelegate {
    func scribbleInteraction(_ interaction: UIScribbleInteraction, shouldBeginAt location: CGPoint) -> Bool {
        tools.isTextSelected
    }
}

private extension PageState {
    /// The page the way it was saved. Ink that can't be read is left out.
    init(_ page: NotePage, diagnostics: DiagnosticsSink) {
        markdown = page.markdown
        do {
            ink = try PageInk(page.ink)
        } catch {
            diagnostics.emit(
                DiagnosticEvent(
                    .pencilDrawingDecodeFailed,
                    publicFields: [
                        "byte_count": String(page.ink?.drawingData.count ?? 0),
                        "context": "note-page",
                    ],
                    error: DiagnosticErrorSnapshot(error)
                )
            )
        }
    }
}

/// Without a Pencil, which the simulator never has, fingers are the only way to draw.
var defaultAllowsFingerDrawing: Bool {
#if targetEnvironment(simulator)
    true
#else
    false
#endif
}
