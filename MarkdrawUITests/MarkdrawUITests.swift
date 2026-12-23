import XCTest

@MainActor
final class MarkdrawUITests: XCTestCase {
    private var launchedApp: XCUIApplication?

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func captureUITestDiagnostics() {
        defer {
            launchedApp = nil
            XCUIDevice.shared.orientation = .portrait
        }

        guard let launchedApp else {
            return
        }

        XCTContext.runActivity(named: "Capture UI test diagnostics") { activity in
            let screenshot = XCTAttachment(screenshot: launchedApp.screenshot())
            screenshot.name = "\(diagnosticRunID)-screenshot"
            screenshot.lifetime = .deleteOnSuccess
            activity.add(screenshot)

            let hierarchy = XCTAttachment(string: launchedApp.debugDescription)
            hierarchy.name = "\(diagnosticRunID)-application-hierarchy"
            hierarchy.lifetime = .deleteOnSuccess
            activity.add(hierarchy)

            let context = XCTAttachment(
                string: "test=\(name)\ndiagnostic_run_id=\(diagnosticRunID)\napplication_state=\(launchedApp.state.rawValue)"
            )
            context.name = "\(diagnosticRunID)-context"
            context.lifetime = .deleteOnSuccess
            activity.add(context)
        }
    }

    func testStarterPageAndPrimaryControlsAreAccessible() throws {
        let app = step("Launch an isolated starter note") {
            launchApp()
        }

        step("Verify the empty page and its controls") {
            XCTAssertTrue(app.textFields["note.title"].waitForExistence(timeout: 5))
            XCTAssertEqual(app.textFields["note.title"].value as? String, "Untitled Note")
            XCTAssertEqual(editor(in: app).value as? String, "")
            XCTAssertFalse(ink(in: app).exists)

            XCTAssertTrue(app.buttons["tool.text"].isSelected)
            for tool in ["pen", "marker", "eraser", "more"] {
                XCTAssertTrue(app.buttons["tool.\(tool)"].exists, tool)
                XCTAssertFalse(app.buttons["tool.\(tool)"].isSelected, tool)
            }
            XCTAssertTrue(app.buttons["tool.any-input"].exists)
            XCTAssertFalse(app.buttons["page.undo"].isEnabled)
            XCTAssertFalse(app.buttons["page.redo"].isEnabled)
            XCTAssertTrue(app.buttons["note.save"].exists)
            XCTAssertTrue(app.buttons["note.actions"].exists)
        }
    }

    func testMarkdownIsFormattedWhereItIsTyped() throws {
        let app = step("Launch an isolated note for writing") {
            launchApp()
        }
        let editor = editor(in: app)

        step("Write a heading and a task, and go on to the next line") {
            XCTAssertTrue(editor.waitForExistence(timeout: 5))
            editor.tap()
            editor.typeText("# Packing\n- [ ] Passport\n")
        }

        step("Tick the task off by tapping its box, and undo that") {
            // The box is where the brackets would be, on the line below the heading.
            point(x: 72, y: 60, in: app).tap()
            XCTAssertEqual(editor.value as? String, "# Packing\n- [x] Passport\n")

            app.buttons["page.undo"].tap()
            XCTAssertEqual(editor.value as? String, "# Packing\n- [ ] Passport\n")
        }

        step("Undo what was typed, line by line") {
            app.buttons["page.undo"].tap()
            XCTAssertEqual(editor.value as? String, "# Packing\n- [ ] Passport")
            app.buttons["page.undo"].tap()
            XCTAssertEqual(editor.value as? String, "# Packing")
            app.buttons["page.undo"].tap()
            XCTAssertEqual(editor.value as? String, "")
            XCTAssertFalse(app.buttons["page.undo"].isEnabled)
        }
    }

    func testSelectingTextScrollsThePage() throws {
        let app = step("Launch an isolated note for writing") {
            launchApp()
        }
        let editor = editor(in: app)

        step("Write more lines than the window shows, and go back to the first one") {
            XCTAssertTrue(editor.waitForExistence(timeout: 5))
            editor.tap()
            editor.typeText("First\n" + String(repeating: "a\n", count: 120) + "Last")
            editor.typeKey(.upArrow, modifierFlags: .command)
        }
        // The text's own frame ends at the edge of the screen.
        let title = app.textFields["note.title"]
        let top = title.frame.minY

        step("Select the first word, and drag the end of the selection to the bottom of the window") {
            point(x: 80, y: 13, in: app).doubleTap()
            let word = ("First" as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 17)])
            point(x: 64 + word.width, y: 27, in: app).press(
                forDuration: 0.1,
                thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.97)),
                withVelocity: .default,
                thenHoldForDuration: 1
            )
            XCTAssertLessThan(title.frame.minY, top - 500, "The page shows the end of the selection")
        }

        step("Replace what is selected") {
            editor.typeText("X")
            XCTAssertTrue(editor.valueText.hasPrefix("X"))
            XCTAssertLessThan(editor.valueText.count, 140, "The window alone shows about 50 of the lines")
        }
    }

    func testInkSharesThePageWithTheTextAndMovesAlong() throws {
        let app = step("Launch an isolated note for writing and drawing") {
            launchApp()
        }
        let editor = editor(in: app)
        let ink = ink(in: app)

        step("Write three lines") {
            XCTAssertTrue(editor.waitForExistence(timeout: 5))
            editor.tap()
            editor.typeText("One\nTwo\nThree")
        }

        step("Underline the second line and draw next to it") {
            app.buttons["tool.pen"].tap()
            XCTAssertTrue(app.buttons["tool.pen"].isSelected)
            draw(from: CGPoint(x: 66, y: 50), to: CGPoint(x: 100, y: 50), in: app)
            draw(from: CGPoint(x: 300, y: 32), to: CGPoint(x: 420, y: 48), in: app)
            XCTAssertTrue(ink.wait(for: \.valueText, toEqual: "2 strokes", timeout: 5))
            XCTAssertEqual(editor.value as? String, "One\nTwo\nThree", "Drawing on text leaves the text alone")
        }
        let frame = ink.frame

        step("Add a line above and see the ink move down with its line") {
            app.buttons["tool.text"].tap()
            point(x: 400, y: 14, in: app).tap()
            editor.typeText("\nMore")
            XCTAssertEqual(editor.value as? String, "One\nMore\nTwo\nThree")
            XCTAssertEqual(ink.frame.minY, frame.minY + 26 * scale(in: app), accuracy: 1)
            XCTAssertEqual(ink.frame.minX, frame.minX, accuracy: 1)
        }

        step("Undo the line, and then the ink") {
            app.buttons["page.undo"].tap()
            XCTAssertEqual(editor.value as? String, "One\nTwo\nThree")
            XCTAssertEqual(ink.frame.minY, frame.minY, accuracy: 1)

            app.buttons["page.undo"].tap()
            XCTAssertEqual(ink.valueText, "1 stroke")
            app.buttons["page.undo"].tap()
            XCTAssertFalse(ink.exists)
            XCTAssertEqual(editor.value as? String, "One\nTwo\nThree")
        }
    }

    func testANewNoteCanBeDrawnOnDownToTheTools() throws {
        let app = step("Launch an isolated note for drawing") {
            launchApp()
        }
        let editor = editor(in: app)
        let ink = ink(in: app)

        step("Draw right above the tools, far below the text") {
            XCTAssertTrue(editor.waitForExistence(timeout: 5))
            let pen = app.buttons["tool.pen"]
            pen.tap()
            let y = pen.frame.minY - 40
            let start = app.coordinate(withNormalizedOffset: .zero)
            start.withOffset(CGVector(dx: editor.frame.minX + 100, dy: y))
                .press(
                    forDuration: 0.05,
                    thenDragTo: start.withOffset(CGVector(dx: editor.frame.minX + 300, dy: y))
                )
            XCTAssertTrue(ink.waitForExistence(timeout: 5))
            XCTAssertEqual(ink.valueText, "1 stroke")
            XCTAssertEqual(ink.frame.midY, y, accuracy: 5)
        }
    }

    func testWhatWasUndoneStaysAwayWhenDrawingGoesOn() throws {
        let app = step("Launch an isolated note for drawing") {
            launchApp()
        }
        let ink = ink(in: app)
        let undo = app.buttons["page.undo"]

        step("Draw a line, undo it, and draw another one") {
            XCTAssertTrue(editor(in: app).waitForExistence(timeout: 5))
            app.buttons["tool.pen"].tap()
            draw(from: CGPoint(x: 200, y: 160), to: CGPoint(x: 400, y: 160), in: app)
            XCTAssertTrue(ink.wait(for: \.valueText, toEqual: "1 stroke", timeout: 5))
            undo.tap()
            XCTAssertTrue(ink.waitForNonExistence(timeout: 5))

            draw(from: CGPoint(x: 200, y: 260), to: CGPoint(x: 400, y: 260), in: app)
            XCTAssertTrue(ink.waitForExistence(timeout: 5))
            XCTAssertEqual(ink.valueText, "1 stroke")
        }

        step("Cut the line in two, undo that, and draw another one") {
            let eraser = app.buttons["Eraser"]
            XCTAssertTrue(app.buttons["Lasso"].waitForExistence(timeout: 5))
            eraser.tap()
            draw(from: CGPoint(x: 300, y: 220), to: CGPoint(x: 300, y: 300), in: app)
            XCTAssertTrue(ink.wait(for: \.valueText, toEqual: "2 strokes", timeout: 5))
            undo.tap()
            XCTAssertTrue(ink.wait(for: \.valueText, toEqual: "1 stroke", timeout: 5))

            app.buttons["Pen"].tap()
            draw(from: CGPoint(x: 200, y: 360), to: CGPoint(x: 400, y: 360), in: app)
            XCTAssertTrue(ink.wait(for: \.valueText, toEqual: "2 strokes", timeout: 5))
        }
    }

    func testTextThatIsDraggedToAnotherLineTakesItsInkAlong() throws {
        let app = step("Launch an isolated note for writing and drawing") {
            launchApp()
        }
        let editor = editor(in: app)
        let ink = ink(in: app)
        let text = "One\n- Two, which is long enough to be held in the middle\nThree\nFour\nFive"

        step("Write some lines, and draw next to the second one") {
            XCTAssertTrue(editor.waitForExistence(timeout: 5))
            editor.tap()
            editor.typeText(text)
            app.buttons["tool.pen"].tap()
            draw(from: CGPoint(x: 560, y: 32), to: CGPoint(x: 660, y: 48), in: app)
            XCTAssertTrue(ink.wait(for: \.valueText, toEqual: "1 stroke", timeout: 5))
        }
        let frame = ink.frame

        step("Select the second line, and drag it below the third one") {
            app.buttons["tool.text"].tap()
            point(x: 400, y: 14, in: app).tap()
            editor.typeKey(.rightArrow, modifierFlags: [])
            editor.typeKey(.downArrow, modifierFlags: .shift)
            // The text goes to the line above the finger, which would hide its own line.
            point(x: 250, y: 39, in: app).press(
                forDuration: 1.2,
                thenDragTo: point(x: 70, y: 124, in: app),
                withVelocity: .slow,
                thenHoldForDuration: 0.5
            )
            XCTAssertEqual(
                editor.valueText,
                "One\nThree\n- Two, which is long enough to be held in the middle\nFour\nFive"
            )
            XCTAssertEqual(ink.frame.minY, frame.minY + 26 * scale(in: app), accuracy: 1)
        }

        step("Undo it in one step") {
            app.buttons["page.undo"].tap()
            XCTAssertEqual(editor.valueText, text)
            XCTAssertEqual(ink.frame.minY, frame.minY, accuracy: 1)
        }
    }

    func testTheToolPickerComesUpForDrawingAndLeavesForTyping() throws {
        let app = step("Launch an isolated note for writing and drawing") {
            launchApp()
        }
        let editor = editor(in: app)
        let toolPicker = app.buttons["tool.more"]
        /// A tool that only the tool picker has.
        let lasso = app.buttons["Lasso"]

        step("Draw, and get all the tools") {
            XCTAssertTrue(editor.waitForExistence(timeout: 5))
            app.buttons["tool.pen"].tap()
            XCTAssertFalse(toolPicker.isSelected)
            draw(from: CGPoint(x: 200, y: 160), to: CGPoint(x: 400, y: 220), in: app)
            XCTAssertTrue(lasso.waitForExistence(timeout: 5))
            XCTAssertTrue(toolPicker.isSelected)
            XCTAssertFalse(app.buttons["tool.pen"].exists, "The tool picker has a pen as well")
        }

        step("Write, and get the keyboard instead") {
            app.buttons["tool.text"].tap()
            XCTAssertTrue(lasso.waitForNonExistence(timeout: 5))
            editor.tap()
            editor.typeText("One")
            XCTAssertEqual(editor.valueText, "One")
            XCTAssertFalse(toolPicker.isSelected)
        }

        step("Draw again, and go on writing on a hardware keyboard") {
            app.buttons["tool.pen"].tap()
            draw(from: CGPoint(x: 200, y: 260), to: CGPoint(x: 400, y: 320), in: app)
            XCTAssertTrue(lasso.waitForExistence(timeout: 5))
            app.typeKey("s", modifierFlags: [])
            XCTAssertTrue(editor.wait(for: \.valueText, toEqual: "Ones", timeout: 5))
            XCTAssertTrue(lasso.waitForNonExistence(timeout: 5))
        }

        step("Close the tool picker, and draw without it") {
            draw(from: CGPoint(x: 200, y: 360), to: CGPoint(x: 400, y: 420), in: app)
            XCTAssertTrue(lasso.waitForExistence(timeout: 5))
            toolPicker.tap()
            XCTAssertTrue(lasso.waitForNonExistence(timeout: 5))
            draw(from: CGPoint(x: 200, y: 460), to: CGPoint(x: 400, y: 520), in: app)
            XCTAssertTrue(ink(in: app).wait(for: \.valueText, toEqual: "4 strokes", timeout: 5))
            XCTAssertFalse(lasso.waitForExistence(timeout: 1))
        }
    }

    func testSelectedInkIsMovedAndPutBack() throws {
        let app = step("Launch an isolated note for drawing") {
            launchApp()
        }
        let ink = ink(in: app)
        let editor = editor(in: app)
        let toolPicker = app.buttons["tool.more"]
        let lasso = app.buttons["Lasso"]

        step("Write something, draw a line, and choose the lasso") {
            XCTAssertTrue(editor.waitForExistence(timeout: 5))
            editor.tap()
            editor.typeText("One")
            app.buttons["tool.pen"].tap()
            draw(from: CGPoint(x: 200, y: 160), to: CGPoint(x: 400, y: 160), in: app)
            XCTAssertTrue(lasso.waitForExistence(timeout: 5))
            lasso.tap()
        }

        step("Write some more, which closes the tool picker") {
            app.typeKey("s", modifierFlags: [])
            XCTAssertTrue(editor.wait(for: \.valueText, toEqual: "Ones", timeout: 5))
            XCTAssertTrue(lasso.waitForNonExistence(timeout: 5))
        }

        step("Select the line, and open the tool picker for it") {
            point(x: 300, y: 400, in: app).tap()
            let selectAll = app.menuItems["Select All"]
            XCTAssertTrue(selectAll.waitForExistence(timeout: 5))
            selectAll.tap()
            XCTAssertTrue(selectAll.waitForNonExistence(timeout: 5))
            toolPicker.tap()
            XCTAssertTrue(lasso.waitForExistence(timeout: 5))
        }
        let frame = ink.frame

        step("Move it further down") {
            draw(from: CGPoint(x: 300, y: 160), to: CGPoint(x: 300, y: 460), in: app)
            XCTAssertGreaterThan(ink.frame.minY, frame.minY + 200 * scale(in: app))
            XCTAssertTrue(lasso.exists)
            XCTAssertTrue(toolPicker.isSelected)
        }

        step("Undo that in the tool picker") {
            app.buttons.matching(NSPredicate(format: "label == 'Undo' AND identifier != 'page.undo'")).element.tap()
            XCTAssertEqual(ink.frame.minY, frame.minY, accuracy: 1)
            XCTAssertEqual(ink.valueText, "1 stroke")
            XCTAssertTrue(lasso.exists)
        }

        step("Go on writing") {
            app.typeKey("t", modifierFlags: [])
            XCTAssertTrue(editor.wait(for: \.valueText, toEqual: "Onest", timeout: 5))
        }
    }

    func testInkSurvivesRotationAndReopening() throws {
        let app = step("Launch an isolated note next to the sidebar") {
            launchApp(in: .landscapeLeft)
        }
        let editor = editor(in: app)
        let ink = ink(in: app)

        step("Draw with the marker") {
            XCTAssertTrue(editor.waitForExistence(timeout: 5))
            app.buttons["tool.marker"].tap()
            draw(from: CGPoint(x: 100, y: 60), to: CGPoint(x: 300, y: 160), in: app)
            XCTAssertTrue(ink.wait(for: \.valueText, toEqual: "1 stroke", timeout: 5))
        }
        let position = position(of: ink, in: app)

        step("Rotate the device while retaining the ink") {
            XCUIDevice.shared.orientation = .portrait
            XCTAssertTrue(ink.waitForExistence(timeout: 5))
            XCTAssertEqual(ink.valueText, "1 stroke")

            XCUIDevice.shared.orientation = .landscapeLeft
            XCTAssertTrue(ink.waitForExistence(timeout: 5))
            XCTAssertEqual(ink.valueText, "1 stroke")
        }

        step("Go to another note and back") {
            app.buttons["library.add.note"].tap()
            XCTAssertTrue(ink.waitForNonExistence(timeout: 5))

            app.descendants(matching: .any)["library.note.Untitled Note.markdrawnote"].firstMatch.tap()
            XCTAssertTrue(ink.waitForExistence(timeout: 5))
            XCTAssertEqual(ink.valueText, "1 stroke")
            XCTAssertEqual(self.position(of: ink, in: app).x, position.x, accuracy: 1)
            XCTAssertEqual(self.position(of: ink, in: app).y, position.y, accuracy: 1)
        }
    }

    func testErasingTheDrawingNeedsConfirmationAndCanBeUndone() throws {
        let app = step("Launch an isolated note for writing and drawing") {
            launchApp()
        }
        let editor = editor(in: app)
        let ink = ink(in: app)

        step("Write and draw") {
            XCTAssertTrue(editor.waitForExistence(timeout: 5))
            editor.tap()
            editor.typeText("Text")
            app.buttons["tool.pen"].tap()
            draw(from: CGPoint(x: 200, y: 60), to: CGPoint(x: 400, y: 120), in: app)
            XCTAssertTrue(ink.waitForExistence(timeout: 5))
        }

        step("Erase the drawing") {
            app.buttons["note.actions"].tap()
            app.buttons["note.clear"].tap()
            let confirm = app.buttons["Erase drawing"]
            XCTAssertTrue(confirm.waitForExistence(timeout: 5))
            XCTAssertTrue(ink.exists)
            confirm.tap()
            XCTAssertTrue(ink.waitForNonExistence(timeout: 5))
            XCTAssertEqual(editor.value as? String, "Text")
        }

        step("Bring it back") {
            app.buttons["page.undo"].tap()
            XCTAssertTrue(ink.waitForExistence(timeout: 5))
        }
    }

    private func launchApp(in orientation: UIDeviceOrientation = .portrait) -> XCUIApplication {
        XCUIDevice.shared.orientation = orientation
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--diagnostic-run-id", diagnosticRunID]
        launchedApp = app
        addTeardownBlock { @MainActor [weak self] in
            self?.captureUITestDiagnostics()
        }
        app.launch()
        return app
    }

    private var diagnosticRunID: String {
        let testName = name
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .last
            .map(String.init) ?? "unknown"
        return "ui-test-\(testName)"
    }

    private func step<Result>(
        _ name: String,
        _ body: () throws -> Result
    ) rethrows -> Result {
        try XCTContext.runActivity(named: name) { _ in
            try body()
        }
    }

    private func editor(in app: XCUIApplication) -> XCUIElement {
        app.textViews["note.page.editor"]
    }

    /// Everything that is drawn on the page. Only there if something is.
    private func ink(in app: XCUIApplication) -> XCUIElement {
        app.images["note.page.ink"]
    }

    /// Lines of plain text are 26 points high, and there are 820 points from the left edge of the page to the right one.
    private func scale(in app: XCUIApplication) -> CGFloat {
        editor(in: app).frame.width / 820
    }

    /// A place on the page, counted from its left edge and from the top of the text.
    private func point(x: CGFloat, y: CGFloat, in app: XCUIApplication) -> XCUICoordinate {
        let scale = scale(in: app)
        return editor(in: app)
            .coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: x * scale, dy: y * scale))
    }

    private func draw(from start: CGPoint, to end: CGPoint, in app: XCUIApplication) {
        point(x: start.x, y: start.y, in: app)
            .press(forDuration: 0.05, thenDragTo: point(x: end.x, y: end.y, in: app))
    }

    /// Where something is relative to the text, whatever the size of the page is.
    private func position(of element: XCUIElement, in app: XCUIApplication) -> CGPoint {
        let page = editor(in: app).frame
        let scale = scale(in: app)
        return CGPoint(x: (element.frame.minX - page.minX) / scale, y: (element.frame.minY - page.minY) / scale)
    }
}

private extension XCUIElement {
    var valueText: String {
        value as? String ?? ""
    }
}
