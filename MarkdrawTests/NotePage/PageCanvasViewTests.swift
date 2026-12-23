import PencilKit
import UIKit
import XCTest

@testable import Markdraw

@MainActor
final class PageCanvasViewTests: XCTestCase {
    func testThePageIsAsWideAsANarrowWindow() {
        let canvas = makeCanvas(width: 504)

        XCTAssertEqual(canvas.zoomScale, 504 / 820, accuracy: 0.001)
        XCTAssertEqual(canvas.sheet.frame.width, 504, accuracy: 0.01)
        XCTAssertEqual(canvas.contentInset.left, 0)
    }

    func testThePageIsInTheMiddleOfAWideWindow() {
        let canvas = makeCanvas(width: 1_020)

        XCTAssertEqual(canvas.zoomScale, 1)
        XCTAssertEqual(canvas.contentInset.left, 100)
        XCTAssertEqual(canvas.contentOffset.x, -100)
    }

    /// PencilKit ignores what is drawn outside of the content, but there is paper in all of the window.
    func testAShortPageFillsTheWindow() {
        for width in [410.0, 702, 1_020] {
            let canvas = makeCanvas(width: width)
            canvas.pageHeight = 500

            for height in [1_000.0, 600, 1_300] {
                canvas.frame.size.height = height
                canvas.layoutIfNeeded()
                XCTAssertEqual(canvas.contentSize.height, height, "At a width of \(width)")
                XCTAssertEqual(canvas.sheet.frame.height, height, accuracy: 0.01, "At a width of \(width)")
            }
        }
    }

    func testTheTopOfTheWindowStaysWhereItIsWhenTheWidthChanges() {
        let canvas = makeCanvas(width: 702)
        XCTAssertEqual(canvas.contentOffset.y, 0)

        resize(canvas, width: 1_020)
        XCTAssertEqual(canvas.contentOffset.y, 0, "The title is still there")

        canvas.contentOffset.y = 500
        resize(canvas, width: 410)
        XCTAssertEqual(canvas.zoomScale, 0.5, accuracy: 0.001)
        XCTAssertEqual(canvas.contentOffset.y, 250, accuracy: 1)

        resize(canvas, width: 1_020)
        XCTAssertEqual(canvas.contentOffset.y, 500, accuracy: 1)
    }

    func testAZoomedPageStaysZoomedWhenTheWidthChanges() {
        let canvas = makeCanvas(width: 1_020)
        canvas.setZoomScale(2, animated: false)

        resize(canvas, width: 702)

        XCTAssertEqual(canvas.zoomScale, 2)
    }

    func testThePageScrollsNoFurtherThanItsEnds() {
        let canvas = makeCanvas(width: 900)
        canvas.pageHeight = 3_000
        canvas.layoutIfNeeded()
        let top = -canvas.adjustedContentInset.top
        let bottom = canvas.contentSize.height + canvas.adjustedContentInset.bottom - canvas.bounds.height

        canvas.scroll(by: 100)
        XCTAssertEqual(canvas.contentOffset.y, top + 100)
        canvas.scroll(by: 10_000)
        XCTAssertEqual(canvas.contentOffset.y, bottom)
        canvas.scroll(by: -10_000)
        XCTAssertEqual(canvas.contentOffset.y, top)
    }

    func testTouchesReachTheTextAtAnySize() throws {
        for width in [410.0, 504, 702, 1_020] {
            let canvas = makeCanvas(width: width)
            let text = canvas.sheet.text
            let title = canvas.sheet.title

            for view in [text, title] {
                let middle = canvas.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), from: view)
                let touched = try XCTUnwrap(canvas.hitTest(middle, with: nil))
                XCTAssertTrue(touched.isDescendant(of: view), "\(touched) at a width of \(width)")
            }

            canvas.sendsTouchesToSheet = false
            let middle = canvas.convert(CGPoint(x: text.bounds.midX, y: text.bounds.midY), from: text)
            XCTAssertFalse(try XCTUnwrap(canvas.hitTest(middle, with: nil)).isDescendant(of: text))
        }
    }

    func testTheGapBelowTheTitleBelongsToTheText() throws {
        let canvas = makeCanvas(width: 504)
        let sheet = canvas.sheet
        XCTAssertGreaterThan(sheet.text.frame.minY, sheet.title.frame.maxY)

        func view(atY y: CGFloat) throws -> UIView {
            let point = canvas.convert(CGPoint(x: PageMetrics.textLeft + 1, y: y), from: sheet)
            return try XCTUnwrap(canvas.hitTest(point, with: nil))
        }
        XCTAssertTrue(try view(atY: sheet.title.frame.maxY - 1).isDescendant(of: sheet.title))
        XCTAssertTrue(try view(atY: sheet.text.frame.minY - 1).isDescendant(of: sheet.text))
        XCTAssertTrue(try view(atY: sheet.text.frame.minY - 11).isDescendant(of: sheet.text))
        XCTAssertIdentical(try view(atY: sheet.text.frame.maxY + 1), sheet)
    }

    // MARK: - Drawing instead of typing

    /// The window gets higher when the on-screen keyboard closes. Nothing may move below the Pencil then.
    func testThePageStaysWhereItIsWhenDrawingClosesTheKeyboard() throws {
        let canvas = try makeLongPage(lineCount: 100, pageHeight: 3_200)
        canvas.frame.size.height = 600
        canvas.layoutIfNeeded()
        XCTAssertTrue(canvas.sheet.text.becomeFirstResponder())
        canvas.scroll(by: 10_000)
        let end = canvas.contentOffset.y

        canvas.takeKeyboard()
        XCTAssertTrue(canvas.isFirstResponder)
        canvas.frame.size.height = 1_000
        canvas.layoutIfNeeded()
        canvas.scroll(by: 0)
        XCTAssertEqual(canvas.contentOffset.y, end)

        canvas.scroll(by: -1_000)
        canvas.layoutIfNeeded()
        XCTAssertEqual(canvas.contentSize.height, 3_200, "The page ends where it did before")
    }

    func testInkThatChangesLeavesTheToolAlone() {
        let canvas = makeCanvas(width: 820)
        let drawing = PKDrawing(strokes: [makeStroke(in: CGRect(x: 0, y: 0, width: 80, height: 20), seed: 1)])

        for tool in [PKLassoTool(), PKEraserTool(.vector), PKInkingTool(.marker)] as [any PKTool] {
            canvas.tool = tool
            canvas.replaceDrawing(with: drawing)
            XCTAssertEqual(canvas.drawing, drawing)
            XCTAssertTrue(type(of: canvas.tool) == type(of: tool))
            canvas.replaceDrawing(with: PKDrawing())
        }
    }

    // MARK: - Selecting text

    func testThePageFollowsTheEndOfTheSelectionThatWasMoved() throws {
        let canvas = try makeLongPage()
        let lines = canvas.sheet.text.pageLayout().lines
        let shown = try linesInWindow(of: canvas, at: 10_000)
        /// Selects from the start of one line to the start of another, and returns how far the page scrolls.
        func select(_ first: Int, _ last: Int, _ focus: SelectionFocus) -> CGFloat {
            canvas.contentOffset.y = 10_000
            canvas.sheet.text.selectedRange = NSRange(lines[first].start..<lines[last].start)
            canvas.sheet.text.selectionFocus = focus
            canvas.revealSelection()
            return canvas.contentOffset.y - 10_000
        }

        // The page doesn't even move for the lines at the edges of the window. Otherwise the second tap of a double tap there
        // would hit something else.
        for line in [shown.lowerBound, shown.lowerBound + 10, shown.upperBound] {
            XCTAssertEqual(select(0, line, .end), 0, "line \(line)")
            XCTAssertEqual(select(line, 999, .start), 0, "line \(line)")
        }

        XCTAssertGreaterThan(select(0, shown.upperBound + 5, .end), 5 * 26)
        XCTAssertTrue(try linesInWindow(of: canvas).contains(shown.upperBound + 5))
        XCTAssertLessThan(select(shown.lowerBound - 5, 999, .start), -5 * 26)
        XCTAssertTrue(try linesInWindow(of: canvas).contains(shown.lowerBound - 5))
    }

    func testASelectionThatWasMadeInOneGoIsShownIfItFits() throws {
        let canvas = try makeLongPage()
        let lines = canvas.sheet.text.pageLayout().lines
        func select(_ first: Int, _ last: Int) {
            canvas.sheet.text.selectedRange = NSRange(lines[first].start..<lines[last].start)
            canvas.sheet.text.selectionFocus = .all
            canvas.revealSelection()
        }

        canvas.contentOffset.y = 10_000
        select(0, 999)
        XCTAssertEqual(canvas.contentOffset.y, 10_000)

        select(500, 510)
        let shown = try linesInWindow(of: canvas)
        XCTAssertTrue(shown.contains(500))
        XCTAssertTrue(shown.contains(510))
    }

    func testTheSelectionIsHighlightedWhereverThePageIsScrolled() throws {
        let canvas = try makeLongPage()
        let text = canvas.sheet.text
        XCTAssertTrue(text.becomeFirstResponder())
        text.selectAll(nil)
        CATransaction.flush()
        let selection = try XCTUnwrap(text.interactions.lazy.compactMap { $0 as? UITextSelectionDisplayInteraction }.first)

        for y in [0.0, 1_500, 25_000, 12_000] {
            canvas.contentOffset.y = y
            canvas.layoutIfNeeded()
            CATransaction.flush()

            let highlight = selection.highlightView.selectionRects.reduce(CGRect.null) { $0.union($1.rect) }
            let window = canvas.convert(canvas.bounds, to: text).intersection(text.bounds)
            XCTAssertLessThanOrEqual(highlight.minY, window.minY, "at \(y)")
            XCTAssertGreaterThanOrEqual(highlight.maxY, window.maxY - 1, "at \(y)")
        }
    }

    // MARK: - Drawing the text

    func testTheTextInTheWindowIsDrawnWhereverThePageIsScrolled() throws {
        let canvas = try makeLongPage()

        for zoom in [1.0, 2.5, 1] {
            canvas.setZoomScale(zoom, animated: false)
            for y in [0.0, 400, 900, 5_000, 12_345, 25_480, 24_000, 700, 0] {
                canvas.contentOffset.y = y * zoom
                canvas.layoutIfNeeded()

                let visible = try visibleText(on: canvas)
                let drawn = try drawnText(on: canvas)
                XCTAssertLessThanOrEqual(drawn.lowerBound, visible.lowerBound, "at \(y), zoom \(zoom)")
                XCTAssertGreaterThanOrEqual(drawn.upperBound, visible.upperBound, "at \(y), zoom \(zoom)")
                XCTAssertEqual(try linesMissingInWindow(of: canvas), [], "at \(y), zoom \(zoom)")
            }
        }
    }

    func testTextIsDrawnInTheRightPlaceRightAfterAllOfItWasFormatted() throws {
        let canvas = try makeLongPage()

        for (y, color) in [(20_000.0, PageTextStyle.Color.link), (3_000, .text), (25_000, .link)] {
            canvas.sheet.text.format(lineStyles(count: 1_000, style: PageTextStyle(color: color)))
            canvas.contentOffset.y = y
            canvas.layoutIfNeeded()

            XCTAssertEqual(try linesMissingInWindow(of: canvas), [], "at \(y)")
        }
    }

    func testTextIsDrawnWhereTheCaretScrollsAPageThatIsMoving() throws {
        let canvas = try makeLongPage()
        let text = canvas.sheet.text
        text.selectedRange = NSRange(location: 0, length: 0)
        XCTAssertTrue(text.becomeFirstResponder())
        CATransaction.flush()
        XCTAssertLessThan(canvas.contentOffset.y, 100)

        // The page is laid out because it moves, and then the text view scrolls it to the caret.
        canvas.contentOffset.y += 1
        text.selectedRange = NSRange(location: text.textStorage.length, length: 0)
        text.format(lineStyles(count: 1_000, style: PageTextStyle(color: .link)))
        CATransaction.flush()

        XCTAssertGreaterThan(canvas.contentOffset.y, 20_000)
        XCTAssertEqual(try linesMissingInWindow(of: canvas), [])
    }

    func testOnlyTheTextAroundTheWindowIsDrawn() throws {
        let canvas = try makeLongPage()
        canvas.contentOffset.y = 12_000
        canvas.layoutIfNeeded()
        let length = canvas.sheet.text.textStorage.length
        XCTAssertLessThan(try drawnText(on: canvas).count, length / 5)

        canvas.setZoomScale(4, animated: false)
        canvas.layoutIfNeeded()
        XCTAssertLessThan(try drawnText(on: canvas).count, length / 15)
    }

    func testAPageThatIsScrolledPastItsTextDrawsItAgainOnTheWayBack() throws {
        let canvas = try makeLongPage(lineCount: 10, pageHeight: 20_000)
        canvas.contentOffset.y = 15_000
        canvas.layoutIfNeeded()

        canvas.contentOffset.y = 0
        canvas.layoutIfNeeded()

        XCTAssertEqual(try drawnText(on: canvas), 0..<canvas.sheet.text.textStorage.length)
    }

    /// A page in a window, because text is only drawn there.
    private func makeLongPage(lineCount: Int = 1_000, pageHeight: Double = 26_500) throws -> PageCanvasView {
        let canvas = makeCanvas(width: 1_020)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.addSubview(canvas)
        window.isHidden = false
        addTeardownBlock { @MainActor in
            window.isHidden = true
        }

        let text = canvas.sheet.text
        text.replaceText(with: (1...lineCount).map { "Line \($0)" }.joined(separator: "\n"))
        text.format(lineStyles(count: lineCount, style: PageTextStyle()))
        text.frame.size.height = text.pageLayout().textBottom - PageMetrics.textTop
        canvas.pageHeight = pageHeight
        canvas.layoutIfNeeded()
        return canvas
    }

    private func lineStyles(count: Int, style: PageTextStyle) -> [PageLineStyle] {
        (1...count).map { line in
            let length = "Line \(line)".count + (line == count ? 0 : 1)
            return PageLineStyle(
                paragraph: PageParagraphStyle(),
                runs: [PageLineStyle.Run(range: 0..<length, style: style)]
            )
        }
    }

    /// The lines in the window that don't have their text exactly where it belongs, going by the pixels.
    private func linesMissingInWindow(of canvas: PageCanvasView) throws -> [Int] {
        let zoom = canvas.zoomScale
        let width = Int(PageMetrics.width * zoom)
        let height = Int(canvas.bounds.height)
        var pixels = [UInt8](repeating: 255, count: width * height)
        let context = try XCTUnwrap(
            CGContext(
                data: &pixels,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            )
        )
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        let top = -canvas.contentOffset.y
        context.translateBy(x: 0, y: top)
        context.scaleBy(x: zoom, y: zoom)
        context.translateBy(x: canvas.sheet.text.frame.minX, y: canvas.sheet.text.frame.minY)
        canvas.sheet.text.layer.render(in: context)
        context.flush()

        func isDrawn(inRow y: Double) -> Bool {
            let row = Int(y * zoom + top)
            let columns = Int(PageMetrics.textLeft * zoom)..<Int((PageMetrics.textLeft + 40) * zoom)
            return columns.contains { pixels[row * width + $0] < 200 }
        }
        return canvas.sheet.text.pageLayout().lines.enumerated().compactMap { index, line in
            let rows = line.top * zoom + top..<line.bottom * zoom + top
            guard rows.lowerBound >= 0, rows.upperBound < Double(height) else {
                return nil
            }
            // The letters are in the middle of the line, and there is nothing at its edges.
            return isDrawn(inRow: line.top + 13) && !isDrawn(inRow: line.top + 1) ? nil : index
        }
    }

    /// The characters on the lines that the window shows at least a part of.
    private func visibleText(on canvas: PageCanvasView) throws -> Range<Int> {
        let layout = canvas.sheet.text.pageLayout()
        let visible = canvas.convert(canvas.bounds, to: canvas.sheet)
        let lines = layout.lines.filter { $0.bottom > visible.minY && $0.top < visible.maxY }
        let first = try XCTUnwrap(lines.first)
        let last = try XCTUnwrap(lines.last)
        return first.start..<last.start + last.length
    }

    private func drawnText(on canvas: PageCanvasView) throws -> Range<Int> {
        let manager = try XCTUnwrap(canvas.sheet.text.textLayoutManager)
        let range = try XCTUnwrap(manager.textViewportLayoutController.viewportRange)
        let start = manager.documentRange.location
        return manager.offset(from: start, to: range.location)..<manager.offset(from: start, to: range.endLocation)
    }

    // MARK: - Helpers

    /// The lines that are completely visible above the tool bar.
    private func linesInWindow(of canvas: PageCanvasView, at offset: CGFloat? = nil) throws -> ClosedRange<Int> {
        canvas.contentOffset.y = offset ?? canvas.contentOffset.y
        let window = canvas.convert(canvas.bounds.inset(by: canvas.adjustedContentInset), to: canvas.sheet)
        let lines = canvas.sheet.text.pageLayout().lines
        let shown = lines.indices.filter { lines[$0].top >= window.minY && lines[$0].bottom <= window.maxY }
        return try XCTUnwrap(shown.first)...XCTUnwrap(shown.last)
    }

    private func makeCanvas(width: CGFloat) -> PageCanvasView {
        let canvas = PageCanvasView(frame: CGRect(x: 0, y: 0, width: width, height: 1_000))
        canvas.pageHeight = 3_000
        canvas.layoutIfNeeded()
        return canvas
    }

    private func resize(_ canvas: PageCanvasView, width: CGFloat) {
        canvas.frame.size.width = width
        canvas.layoutIfNeeded()
    }
}
