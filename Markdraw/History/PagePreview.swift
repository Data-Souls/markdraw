import Combine
import PencilKit
import UIKit

/// Shows a page the way it was. It can be read, scrolled and zoomed like the page of the open note, but not changed.
@MainActor
final class PagePreview: NSObject, ObservableObject {
    let canvas = PageCanvasView()

    private var document: NoteDocument?
    private var changes = PageChanges()
    private var isChangeRevealed = true
    private var styler = PageStyler()

    override init() {
        super.init()
        canvas.delegate = self
        canvas.isDrawingEnabled = false
        // PencilKit only lets fingers scroll, although there is nothing else that the Pencil could do here.
        canvas.panGestureRecognizer.allowedTouchTypes.append(NSNumber(value: UITouch.TouchType.pencil.rawValue))
        canvas.accessibilityIdentifier = "history.page"
        sheet.title.isUserInteractionEnabled = false
        sheet.title.accessibilityIdentifier = "history.page.title"
        sheet.text.isEditable = false
        sheet.text.accessibilityIdentifier = "history.page.text"
        sheet.placeholder.isHidden = true
    }

    private var sheet: PageSheetView {
        canvas.sheet
    }

    /// Replaces what is on the page. The first page starts at a height, and the others leave the window where it is then.
    func show(_ newDocument: NoteDocument, changes newChanges: PageChanges, startingAt top: CGFloat = 0) {
        guard newDocument != document || newChanges != changes else {
            return
        }
        let isFirst = document == nil
        document = newDocument
        changes = newChanges
        isChangeRevealed = isFirst
        updatePage(newDocument, changes: newChanges)
        if isFirst {
            canvas.scroll(toTop: top)
        }
    }

    /// Scrolls to the closest change if the window doesn't show any. Once for every page, so that nobody is taken back there.
    func revealChange() {
        guard !isChangeRevealed else {
            return
        }
        isChangeRevealed = true
        let window = canvas.convert(canvas.bounds.inset(by: canvas.adjustedContentInset), to: sheet)
        let marks = sheet.decorations.decorations.filter(\.kind.isChange).map(\.frame)
        func distance(to mark: CGRect) -> Double {
            max(mark.minY - window.maxY, window.minY - mark.maxY, 0)
        }
        guard let closest = marks.min(by: { distance(to: $0) < distance(to: $1) }), distance(to: closest) > 0 else {
            return
        }
        canvas.reveal(CGRect(x: 0, y: closest.minY, width: PageMetrics.width, height: closest.height))
    }

    private func updatePage(_ document: NoteDocument, changes: PageChanges) {
        let text = sheet.text
        sheet.title.text = document.title
        text.replaceText(with: document.page.markdown)
        let outline = MarkdownOutline(parsing: document.page.markdown)
        text.format(styler.lineStyles(for: outline, source: text.textStorage.mutableString, editedLines: 0..<0))
        let layout = text.pageLayout()
        text.frame.size.height = layout.textBottom - PageMetrics.textTop
        sheet.decorations.decorations = pageDecorations(for: outline, in: layout, editedLines: 0..<0)
            + changeMarks(for: changes, of: outline, in: layout)

        // Ink that can't be read is left out, like on the page of the open note.
        var ink = (try? PageInk(document.page.ink)) ?? PageInk()
        _ = ink.settle(in: layout)
        if canvas.drawing != ink.drawing {
            ink.makeIndependent()
            canvas.replaceDrawing(with: ink.drawing)
        }
        canvas.pageHeight = max(layout.textBottom, ink.bottom ?? 0) + PageMetrics.room
        canvas.inkBounds = ink.drawing.bounds
        canvas.strokeCount = ink.anchors.count
    }
}

extension PagePreview: PKCanvasViewDelegate {
    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        canvas.zoomDidChange()
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        canvas.zoomDidChange()
    }
}
