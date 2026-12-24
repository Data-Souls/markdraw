import PencilKit
import XCTest

@testable import Markdraw

@MainActor
final class PageControllerTests: XCTestCase {
    private var time: TimeInterval = 0

    // MARK: - Touches

    /// A tap gives the text the keyboard before it puts the caret somewhere. The look of a line changes in between.
    func testTheFirstTapPutsTheCaretWhereItIs() throws {
        let page = makeController(makePageSession(NotePage(markdown: sampleMarkdown)))
        let window = try makeWindow(for: page)
        defer { window.isHidden = true }
        let text = text(of: page)
        let points = text.pageLayout().lines.map { line in
            text.convert(CGPoint(x: line.textMaxX, y: line.top + line.height / 2), from: page.canvas.sheet)
        }
        func positions() -> [Int] {
            points.map { point in
                text.closestPosition(to: point).map { text.offset(from: text.beginningOfDocument, to: $0) } ?? -1
            }
        }
        let expected = positions()
        XCTAssertEqual(expected, expected.sorted())
        XCTAssertEqual(Set(expected).count, points.count)

        XCTAssertTrue(text.becomeFirstResponder())
        XCTAssertEqual(positions(), expected)

        text.selectedRange = NSRange(location: 300, length: 0)
        XCTAssertEqual(positions(), expected)
    }

    /// The text view wants to go to the end of the text, because the lines look different when they are selected.
    func testSelectingEverythingGoesNowhere() throws {
        let markdown = String(repeating: "# Heading\n- Item\n", count: 200)
        let page = makeController(makePageSession(NotePage(markdown: markdown)))
        let window = try makeWindow(for: page)
        defer { window.isHidden = true }
        let text = text(of: page)
        text.selectedRange = NSRange(location: 0, length: 0)
        XCTAssertTrue(text.becomeFirstResponder())

        for caret in [0, 200] {
            text.selectedRange = NSRange(location: caret, length: 0)
            CATransaction.flush()
            let offset = page.canvas.contentOffset

            text.selectAll(nil)
            CATransaction.flush()

            XCTAssertEqual(text.selectedRange.length, text.textStorage.length)
            XCTAssertEqual(page.canvas.contentOffset, offset)
        }
    }

    func testThePageFollowsTheCaretAndTheEndOfTheSelectionThatMoves() throws {
        // The text view asks for its selection itself if the look of a line changes along with it, but not for plain lines.
        for lines in ["# Heading\n- Item\n", "Some\nplain\ntext\n"] {
            let page = makeController(makePageSession(NotePage(markdown: String(repeating: lines, count: 200))))
            let window = try makeWindow(for: page)
            defer { window.isHidden = true }
            let text = text(of: page)
            text.selectedRange = NSRange(location: 0, length: 0)
            XCTAssertTrue(text.becomeFirstResponder())
            CATransaction.flush()
            func select(_ range: Range<Int>) -> CGFloat {
                let offset = page.canvas.contentOffset.y
                text.selectedRange = NSRange(range)
                CATransaction.flush()
                return page.canvas.contentOffset.y - offset
            }

            XCTAssertGreaterThan(select(1_700..<1_700), 1_000)
            XCTAssertGreaterThan(select(1_700..<3_000), 1_000)
            XCTAssertGreaterThan(select(1_700..<3_001), -1, "The start is far above the window by now")
            XCTAssertLessThan(select(1_700..<1_800), -1_000)
            XCTAssertLessThan(select(200..<1_800), -1_000)
            XCTAssertGreaterThan(select(3_000..<3_000), 1_000)
        }
    }

    // MARK: - Text and ink

    func testTextAndInkReachTheNote() throws {
        let session = makePageSession()
        let page = makeController(session)

        type("One\nTwo", on: page)
        draw(makeStroke(in: CGRect(x: 300, y: 140, width: 80, height: 20), seed: 1), on: page)

        let ink = try XCTUnwrap(session.document.page.ink)
        XCTAssertEqual(session.document.page.markdown, "One\nTwo")
        XCTAssertEqual(ink.anchors.map(\.lineTop), [138])
        XCTAssertEqual(try PKDrawing(data: ink.drawingData).strokes.count, 1)
        XCTAssertTrue(page.hasInk)
    }

    func testInkMovesWithItsTextAndBackWhenThatIsUndone() throws {
        let session = makePageSession(NotePage(markdown: "One\nTwo\nThree"))
        let page = makeController(session)
        draw(makeStroke(in: CGRect(x: 300, y: 114, width: 80, height: 20), seed: 1), on: page)
        draw(makeStroke(in: CGRect(x: 300, y: 166, width: 80, height: 20), seed: 2), on: page)
        let tops = inkTops(of: page)

        type("\n\n", at: 3, on: page)
        XCTAssertEqual(inkTops(of: page), [tops[0], tops[1] + 52])
        XCTAssertEqual(try savedInkTops(of: session), [tops[0], tops[1] + 52])

        page.undo()
        page.undo()
        XCTAssertEqual(text(of: page).text, "One\nTwo\nThree")
        XCTAssertEqual(inkTops(of: page), tops)
        XCTAssertEqual(try savedInkTops(of: session), tops)

        page.redo()
        XCTAssertEqual(inkTops(of: page), [tops[0], tops[1] + 26])
    }

    /// The system doesn't say that text has changed because it was dragged to another place. It only starts and ends editing.
    func testInkFollowsTextThatIsDraggedToAnotherPlace() {
        let markdown = "One\n- Two\nThree\nFour"
        for (moved, target, newMarkdown, distances) in [
            (NSRange(location: 4, length: 6), 16, "One\nThree\n- Two\nFour", [0.0, 26, -26, 0]),
            (NSRange(location: 10, length: 6), 0, "Three\nOne\n- Two\nFour", [26, 26, -52, 0]),
        ] {
            let session = makePageSession(NotePage(markdown: markdown))
            let page = makeController(session)
            let text = text(of: page)
            for line in 0..<4 {
                let place = CGRect(x: 200 + line * 130, y: 114 + line * 26, width: 80, height: 20)
                draw(makeStroke(in: place, seed: UInt32(line)), on: page)
            }
            let tops = inkTops(of: page)

            text.selectedRange = moved
            text.delegate?.textViewDidBeginEditing?(text)
            let changed = min(moved.lowerBound, target)..<max(moved.upperBound, target)
            text.textStorage.replaceCharacters(
                in: NSRange(changed),
                with: (newMarkdown as NSString).substring(with: NSRange(changed))
            )
            text.delegate?.textViewDidEndEditing?(text)

            XCTAssertEqual(session.document.page.markdown, newMarkdown)
            XCTAssertEqual(inkTops(of: page), zip(tops, distances).map { $0 + $1 })
            XCTAssertFalse(text.needsFormatting)

            page.undo()
            XCTAssertEqual(session.document.page.markdown, markdown)
            XCTAssertEqual(inkTops(of: page), tops)
        }
    }

    /// Some letters take several keys, such as those of Japanese or an accent and the letter below it.
    func testComposedTextIsFormattedOnceItIsComplete() throws {
        let session = makePageSession(NotePage(markdown: "# "))
        let page = makeController(session)
        let window = try makeWindow(for: page)
        defer { window.isHidden = true }
        let text = text(of: page)
        text.selectedRange = NSRange(location: 2, length: 0)
        XCTAssertTrue(text.becomeFirstResponder())
        func fontSize(at offset: Int) -> CGFloat? {
            (text.textStorage.attribute(.font, at: offset, effectiveRange: nil) as? UIFont)?.pointSize
        }

        text.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0))
        XCTAssertNotNil(text.markedTextRange)
        text.insertText("á")
        XCTAssertEqual(session.document.page.markdown, "# á")
        let headingSize = fontSize(at: 2)
        XCTAssertNotEqual(headingSize, PageTextStyle().font.pointSize)

        text.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0))
        text.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0))
        XCTAssertNotNil(text.markedTextRange)
        text.unmarkText()
        XCTAssertEqual(session.document.page.markdown, "# áにほ")
        XCTAssertFalse(text.needsFormatting)
        XCTAssertEqual(fontSize(at: 4), headingSize)
    }

    func testALargerFontAboveInkMovesItToo() {
        let page = makeController(makePageSession(NotePage(markdown: "One\nTwo")))
        draw(makeStroke(in: CGRect(x: 300, y: 140, width: 80, height: 20), seed: 1), on: page)
        let tops = inkTops(of: page)

        type("# ", at: 0, on: page)

        XCTAssertEqual(inkTops(of: page), [tops[0] + 18])
    }

    func testTextThatChangesDuringAStrokeMovesTheInkAfterwards() {
        let page = makeController(makePageSession(NotePage(markdown: "One\nTwo")))
        draw(makeStroke(in: CGRect(x: 300, y: 140, width: 80, height: 20), seed: 1), on: page)
        let tops = inkTops(of: page)

        page.canvasViewDidBeginUsingTool(page.canvas)
        type("\n", at: 0, on: page)
        XCTAssertEqual(inkTops(of: page), tops)

        page.canvasViewDidEndUsingTool(page.canvas)
        XCTAssertEqual(inkTops(of: page), [tops[0] + 26])
    }

    // MARK: - Undo

    func testTextAndInkAreUndoneInTheOrderTheyWereMade() {
        let session = makePageSession()
        let page = makeController(session)
        type("One", on: page)
        draw(makeStroke(in: CGRect(x: 300, y: 114, width: 80, height: 20), seed: 1), on: page)
        type(" two", on: page)

        func contents() -> [String] {
            [text(of: page).text, String(page.canvas.drawing.strokes.count)]
        }
        XCTAssertEqual(contents(), ["One two", "1"])
        page.undo()
        XCTAssertEqual(contents(), ["One", "1"])
        page.undo()
        XCTAssertEqual(contents(), ["One", "0"])
        XCTAssertFalse(page.hasInk)
        page.undo()
        XCTAssertEqual(contents(), ["", "0"])
        XCTAssertFalse(page.canUndo)

        page.redo()
        page.redo()
        page.redo()
        XCTAssertEqual(contents(), ["One two", "1"])
        XCTAssertFalse(page.canRedo)
        XCTAssertEqual(session.document.page.markdown, "One two")
    }

    /// The canvas would merge it with the later one, and what was undone would be back with the next stroke. That itself only
    /// happens to strokes that are really drawn, as in the UI tests.
    func testUndoAndRedoDontGiveTheCanvasAnotherVersionOfItsDrawing() {
        let page = makeController(makePageSession())
        draw(makeStroke(in: CGRect(x: 300, y: 114, width: 80, height: 20), seed: 1), on: page)
        let earlier = page.canvas.drawing
        draw(makeStroke(in: CGRect(x: 300, y: 166, width: 80, height: 20), seed: 2), on: page)
        let later = page.canvas.drawing

        page.undo()
        XCTAssertEqual(page.canvas.drawing.strokes.count, 1)
        XCTAssertNotEqual(page.canvas.drawing, earlier)

        page.canvasViewDrawingDidChange(page.canvas)
        XCTAssertTrue(page.canRedo, "The canvas announces the page's own drawing")

        page.redo()
        XCTAssertEqual(page.canvas.drawing.strokes.count, 2)
        XCTAssertNotEqual(page.canvas.drawing, later)
    }

    /// The keyboard hands over fast typing late: only once something else is about to change the text.
    func testUndoTakesBackWhatTheKeyboardStillHolds() {
        let page = makeController(makePageSession(NotePage(markdown: "One")))
        let keyboard = HoldingKeyboard()
        text(of: page).inputDelegate = keyboard
        text(of: page).selectedRange = NSRange(location: 3, length: 0)
        keyboard.heldText = " two"

        page.undo()
        XCTAssertEqual(text(of: page).text, "One")

        page.redo()
        XCTAssertEqual(text(of: page).text, "One two")
    }

    func testUndoPutsTheCaretBack() {
        let page = makeController(makePageSession(NotePage(markdown: "One\nTwo")))
        type("!", at: 3, on: page)
        text(of: page).selectedRange = NSRange(location: 8, length: 0)

        page.undo()

        XCTAssertEqual(text(of: page).selectedRange, NSRange(location: 3, length: 0))
    }

    func testAccentsAndEmojiSurviveUndo() {
        let page = makeController(makePageSession(NotePage(markdown: "👍")))
        time += 10
        text(of: page).selectedRange = NSRange(location: 0, length: 2)
        text(of: page).insertText("👎")
        XCTAssertEqual(text(of: page).text, "👎")

        page.undo()
        XCTAssertEqual(text(of: page).text, "👍")
        page.redo()
        XCTAssertEqual(text(of: page).text, "👎")
    }

    func testErasingTheInkLeavesTheTextAndCanBeUndone() {
        let session = makePageSession(NotePage(markdown: "One"))
        let page = makeController(session)
        draw(makeStroke(in: CGRect(x: 300, y: 114, width: 80, height: 20), seed: 1), on: page)

        page.clearInk()
        XCTAssertFalse(page.hasInk)
        XCTAssertEqual(page.canvas.drawing.strokes.count, 0)
        XCTAssertEqual(session.document.page, NotePage(markdown: "One"))

        page.undo()
        XCTAssertTrue(page.hasInk)
        XCTAssertEqual(page.canvas.drawing.strokes.count, 1)
        XCTAssertEqual(session.document.page.ink?.anchors.count, 1)
    }

    func testNothingIsUndoneDuringAStroke() {
        let capture = DiagnosticCapture()
        defer { capture.attach(to: self) }
        let page = makeController(makePageSession(), diagnostics: capture)
        type("One", on: page)

        page.canvasViewDidBeginUsingTool(page.canvas)
        page.undo()
        XCTAssertEqual(text(of: page).text, "One")
        XCTAssertEqual(capture.events.last?.code, .canvasUndoRejected)
        XCTAssertEqual(capture.events.last?.publicFields["reason"], "interaction-active")

        page.canvasViewDidEndUsingTool(page.canvas)
        page.undo()
        XCTAssertEqual(text(of: page).text, "")
        XCTAssertEqual(capture.events.last?.code, .canvasUndoPerformed)
    }

    func testTheSystemsUndoButtonsUseTheSameHistory() throws {
        let page = makeController(makePageSession())
        let undoManager = try XCTUnwrap(page.canvas.undoManager)
        XCTAssertTrue(text(of: page).undoManager === undoManager)
        XCTAssertFalse(undoManager.canUndo)

        let announcement = expectation(forNotification: .NSUndoManagerCheckpoint, object: undoManager)
        type("One", on: page)
        wait(for: [announcement], timeout: 1)
        XCTAssertTrue(undoManager.canUndo)

        undoManager.undo()
        XCTAssertEqual(text(of: page).text, "")
        XCTAssertTrue(undoManager.canRedo)

        undoManager.redo()
        XCTAssertEqual(text(of: page).text, "One")
    }

    /// Nothing can be undone while a tool is in use, and not every use of one is a change.
    func testTheSystemsUndoButtonsComeBackAfterSelectingInk() throws {
        let page = makeController(makePageSession())
        let undoManager = try XCTUnwrap(page.canvas.undoManager)
        type("One", on: page)

        page.canvasViewDidBeginUsingTool(page.canvas)
        XCTAssertFalse(undoManager.canUndo)
        let announcement = expectation(forNotification: .NSUndoManagerCheckpoint, object: undoManager)
        page.canvasViewDidEndUsingTool(page.canvas)

        wait(for: [announcement], timeout: 1)
        XCTAssertTrue(undoManager.canUndo)
    }

    /// Those undo buttons, and the shortcuts and gestures, act on whatever has the keyboard.
    func testThePageHasTheKeyboardAfterAChange() throws {
        let page = makeController(makePageSession(NotePage(markdown: "One")))
        let window = try makeWindow(for: page)
        defer { window.isHidden = true }

        XCTAssertTrue(page.canvas.sheet.title.becomeFirstResponder())
        draw(makeStroke(in: CGRect(x: 300, y: 114, width: 80, height: 20), seed: 1), on: page)
        XCTAssertTrue(page.canvas.isFirstResponder)

        XCTAssertTrue(page.canvas.resignFirstResponder())
        page.undo()
        XCTAssertTrue(page.canvas.isFirstResponder)

        XCTAssertTrue(text(of: page).becomeFirstResponder())
        draw(makeStroke(in: CGRect(x: 300, y: 114, width: 80, height: 20), seed: 2), on: page)
        XCTAssertTrue(text(of: page).isFirstResponder, "The tool picker takes it a moment later")
    }

    func testTheToolPickerAndTheKeyboardTakeTurns() async throws {
        let page = makeController(makePageSession(NotePage(markdown: "One")))
        let window = try makeWindow(for: page)
        defer { window.isHidden = true }
        let isToolPickerVisible = page.tools.$isToolPickerVisible

        XCTAssertTrue(text(of: page).becomeFirstResponder())
        draw(makeStroke(in: CGRect(x: 300, y: 114, width: 80, height: 20), seed: 1), on: page)
        for await isVisible in isToolPickerVisible.values where isVisible {
            break
        }
        XCTAssertTrue(page.canvas.isFirstResponder)

        for field in [text(of: page), page.canvas.sheet.title] {
            page.tools.setToolPickerVisible(true)
            XCTAssertTrue(field.becomeFirstResponder())
            XCTAssertFalse(page.tools.isToolPickerVisible)

            // Only drawing brings it back, and not a change like ticking off a task.
            page.clearInk()
            page.undo()
            XCTAssertFalse(page.tools.isToolPickerVisible)
        }
    }

    /// Whatever covers the page would otherwise be below the tool picker, and shortcuts would change what nobody can see.
    func testACoveredPageHasNeitherTheKeyboardNorTheToolPicker() async throws {
        let page = makeController(makePageSession(NotePage(markdown: "One")))
        let window = try makeWindow(for: page)
        defer { window.isHidden = true }
        let isToolPickerVisible = page.tools.$isToolPickerVisible

        for view in [text(of: page), page.canvas.sheet.title, page.canvas] as [UIView] {
            XCTAssertTrue(view.becomeFirstResponder())
            page.willBeCovered()
            XCTAssertFalse(view.isFirstResponder)
            XCTAssertTrue(page.telemetry.isPageCovered, "The Pencil's gestures would open the tool picker as well")
            page.wasUncovered()
            XCTAssertTrue(page.canvas.isFirstResponder)
            XCTAssertFalse(page.telemetry.isPageCovered)
        }

        draw(makeStroke(in: CGRect(x: 300, y: 114, width: 80, height: 20), seed: 1), on: page)
        page.willBeCovered()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertFalse(page.tools.isToolPickerVisible, "It would be open by now if the page could be seen")
        XCTAssertFalse(page.canvas.isFirstResponder)

        page.wasUncovered()
        page.tools.setToolPickerVisible(true)
        page.willBeCovered()
        for await isVisible in isToolPickerVisible.values where !isVisible {
            break
        }
        page.wasUncovered()
        for await isVisible in isToolPickerVisible.values where isVisible {
            break
        }
        XCTAssertTrue(page.canvas.isFirstResponder)
    }

    // MARK: - Notes

    func testOpeningANoteChangesNothing() throws {
        let document = try loadNoteArchive(from: version1NoteURL).document
        let session = makePageSession(document.page)
        let page = makeController(session)

        runMainQueue()

        XCTAssertEqual(session.revision, 0)
        XCTAssertFalse(page.canUndo)
        XCTAssertEqual(page.canvas.drawing.strokes.count, 6)
    }

    func testSketchesOfAnOldNoteDoNotCoverItsText() throws {
        let page = makeController(makePageSession(try loadNoteArchive(from: version1NoteURL).document.page))
        let lines = text(of: page).pageLayout().lines.filter { $0.textMaxX > $0.textMinX }

        XCTAssertGreaterThan(lines.count, 7)
        for stroke in page.canvas.drawing.strokes {
            for line in lines {
                XCTAssertFalse(
                    stroke.renderBounds.maxY > line.top && stroke.renderBounds.minY < line.bottom,
                    "The ink at \(stroke.renderBounds) is on the text at \(line.top)"
                )
            }
        }
    }

    func testAnImportShowsUpAndCanBeUndone() throws {
        let session = makePageSession(NotePage(markdown: "One"))
        let page = makeController(session)

        try session.append(makeStarterNote(page: NotePage(markdown: "Two")))
        try session.appendDrawing(makeTestDrawing().dataRepresentation())
        runMainQueue()
        XCTAssertTrue(text(of: page).text.hasPrefix("One\n\nTwo\n\n"))
        XCTAssertTrue(page.hasInk)

        page.undo()
        XCTAssertEqual(text(of: page).text, "One")
        XCTAssertFalse(page.hasInk)
        XCTAssertEqual(session.document.page, NotePage(markdown: "One"))
    }

    /// An import goes below everything else, which can be far below what the window shows.
    func testThePageGoesToAnImport() throws {
        let markdown = String(repeating: "Line\n", count: 200)
        let session = makePageSession(NotePage(markdown: markdown))
        let page = makeController(session)
        let window = try makeWindow(for: page)
        defer { window.isHidden = true }
        text(of: page).selectedRange = NSRange(location: 9, length: 0)
        func visiblePart() -> ClosedRange<Double> {
            let visible = page.canvas.convert(page.canvas.bounds, to: page.canvas.sheet)
            return visible.minY...visible.maxY
        }

        try session.appendDrawing(makeTestDrawing().dataRepresentation())
        runMainQueue()
        XCTAssertTrue(visiblePart().contains(page.canvas.drawing.bounds.minY))
        XCTAssertTrue(visiblePart().contains(page.canvas.drawing.bounds.maxY))
        XCTAssertEqual(text(of: page).selectedRange, NSRange(location: 9, length: 0))

        // This one doesn't fit in the window, so its start is what matters.
        let start = text(of: page).pageLayout().textBottom
        try session.append(makeStarterNote(page: NotePage(markdown: markdown)))
        runMainQueue()
        XCTAssertTrue(visiblePart().contains(start))
        XCTAssertLessThan(start - visiblePart().lowerBound, 200)

        try session.replace(with: makeStarterNote(page: NotePage(markdown: markdown)))
        runMainQueue()
        XCTAssertTrue(visiblePart().contains(0))
    }

    func testThePageGoesToTheStartOfANoteThatReplacesADrawing() throws {
        let session = makePageSession()
        let page = makeController(session)
        let window = try makeWindow(for: page)
        defer { window.isHidden = true }
        draw(makeStroke(in: CGRect(x: 300, y: 1_800, width: 80, height: 20), seed: 1), on: page)

        try session.replace(
            with: makeStarterNote(page: NotePage(markdown: String(repeating: "Line\n", count: 200)))
        )
        runMainQueue()
        XCTAssertEqual(page.canvas.bounds.minY, -page.canvas.adjustedContentInset.top)
    }

    func testTheTitleGoesBothWays() {
        let session = makePageSession()
        let page = makeController(session)
        let title = page.canvas.sheet.title
        XCTAssertEqual(title.text, "Trip")

        title.text = "Trip plan"
        title.sendActions(for: .editingChanged)
        XCTAssertEqual(session.document.title, "Trip plan")

        session.rename("Renamed in the sidebar")
        runMainQueue()
        XCTAssertEqual(title.text, "Renamed in the sidebar")
    }

    /// Dragging a word to another place in the title is only announced by starting and ending to edit.
    func testTheTitleIsTakenOverWhenEditingEnds() {
        let session = makePageSession()
        let page = makeController(session)
        let title = page.canvas.sheet.title
        let document = session.document

        title.delegate?.textFieldDidEndEditing?(title)
        XCTAssertEqual(session.document, document, "Nothing has changed")

        title.text = "Trip plan"
        title.delegate?.textFieldDidEndEditing?(title)
        XCTAssertEqual(session.document.title, "Trip plan")
    }

    func testThePageHasRoomBelowItsContent() {
        let page = makeController(makePageSession(NotePage(markdown: "One")))
        XCTAssertEqual(page.canvas.pageHeight, 138 + PageMetrics.room)

        draw(makeStroke(in: CGRect(x: 300, y: 1_000, width: 80, height: 20), seed: 1), on: page)
        XCTAssertEqual(page.canvas.pageHeight, 1_020 + PageMetrics.room, accuracy: 4)
    }

    func testThePlaceholderIsOnlyThereOnAnEmptyPage() {
        let page = makeController(makePageSession())
        let placeholder = page.canvas.sheet.placeholder
        XCTAssertFalse(placeholder.isHidden)

        type("O", on: page)
        XCTAssertTrue(placeholder.isHidden)
        page.undo()
        XCTAssertFalse(placeholder.isHidden)
        draw(makeStroke(in: CGRect(x: 300, y: 114, width: 80, height: 20), seed: 1), on: page)
        XCTAssertTrue(placeholder.isHidden)
    }

    // MARK: - Menus

    func testOnlyLinksCanBeOpened() throws {
        let source = "A [link](https://example.com) and [a file](notes.md)"
        let page = makeController(makePageSession(NotePage(markdown: source)))
        func menu(at text: String) -> UIMenu? {
            page.textView(
                self.text(of: page),
                editMenuForTextIn: NSRange(location: (source as NSString).range(of: text).location + 1, length: 0),
                suggestedActions: []
            )
        }

        XCTAssertEqual(menu(at: "link")?.children.map(\.title), ["Open Link"])
        XCTAssertNil(menu(at: " and"))
        XCTAssertNil(menu(at: "a file"), "There is nothing that a relative address could lead to")
    }

    // MARK: - Helpers

    private func makeController(_ session: NoteSession, diagnostics: DiagnosticCapture? = nil) -> PageController {
        PageController(
            session: session,
            diagnostics: RuntimeDiagnostics(
                configuration: RuntimeDiagnostics.disabled.configuration,
                sink: diagnostics?.sink ?? .disabled
            ),
            allowsFingerDrawing: false,
            now: { [unowned self] in time }
        )
    }

    private func makeWindow(for page: PageController) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        page.canvas.frame = window.bounds
        window.addSubview(page.canvas)
        window.isHidden = false
        window.layoutIfNeeded()
        return window
    }

    private func text(of page: PageController) -> PageTextView {
        page.canvas.sheet.text
    }

    /// Types one character after the other, long after whatever happened before.
    private func type(_ string: String, at offset: Int? = nil, on page: PageController) {
        let text = text(of: page)
        time += 10
        text.selectedRange = NSRange(location: offset ?? text.textStorage.length, length: 0)
        for character in string {
            time += 0.1
            text.insertText(String(character))
        }
    }

    private func draw(_ stroke: PKStroke, on page: PageController) {
        page.canvasViewDidBeginUsingTool(page.canvas)
        page.canvas.drawing.append(PKDrawing(strokes: [stroke]))
        page.canvasViewDidEndUsingTool(page.canvas)
    }

    private func inkTops(of page: PageController) -> [Double] {
        page.canvas.drawing.strokes.map(top)
    }

    private func savedInkTops(of session: NoteSession) throws -> [Double] {
        try PKDrawing(data: XCTUnwrap(session.document.page.ink?.drawingData)).strokes.map(top)
    }

    private func top(of stroke: PKStroke) -> Double {
        (stroke.renderBounds.minY * 100).rounded() / 100
    }

    /// Lets everything happen that was left for later on the main queue.
    private func runMainQueue() {
        let done = expectation(description: "Main queue")
        DispatchQueue.main.async {
            DispatchQueue.main.async {
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 2)
    }
}

/// Behaves like the system's keyboard, which types ahead of the text view.
@MainActor
private final class HoldingKeyboard: NSObject, UITextInputDelegate {
    var heldText = ""

    func textWillChange(_ textInput: (any UITextInput)?) {
        let text = heldText
        heldText = ""
        if !text.isEmpty {
            textInput?.insertText(text)
        }
    }

    func textDidChange(_ textInput: (any UITextInput)?) {}

    func selectionWillChange(_ textInput: (any UITextInput)?) {}

    func selectionDidChange(_ textInput: (any UITextInput)?) {}

    @available(iOS 18.4, *)
    func conversationContext(_ context: UIConversationContext?, didChange textInput: (any UITextInput)?) {}
}
