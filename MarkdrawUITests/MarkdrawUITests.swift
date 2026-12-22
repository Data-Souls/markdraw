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

    func testStarterNoteAndPrimaryControlsAreAccessible() throws {
        let app = step("Launch an isolated starter note") {
            launchApp()
        }

        step("Verify the starter content and primary controls") {
            XCTAssertTrue(app.textFields["note.title"].waitForExistence(timeout: 5))
            XCTAssertEqual(app.textFields["note.title"].value as? String, "Untitled Note")
            XCTAssertTrue(markdownEditors(in: app).firstMatch.exists)
            XCTAssertTrue(sketchEditButtons(in: app).firstMatch.exists)
            XCTAssertTrue(app.buttons["note.add.markdown"].exists)
            XCTAssertTrue(app.buttons["note.add.sketch"].exists)
            XCTAssertTrue(app.buttons["note.save"].exists)
            XCTAssertTrue(app.buttons["note.actions"].exists)
        }
    }

    func testMarkdownCanSwitchFromSourceToPreview() throws {
        let app = step("Launch an isolated note for Markdown editing") {
            launchApp()
        }
        let editor = markdownEditors(in: app).firstMatch

        step("Enter Markdown source") {
            XCTAssertTrue(editor.waitForExistence(timeout: 5))
            editor.tap()
            editor.typeText("# Preview heading\n\n- First item")
        }

        step("Switch to preview and verify rendered content") {
            app.buttons["Preview"].firstMatch.tap()
            XCTAssertTrue(markdownPreviews(in: app).firstMatch.waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["Preview heading"].exists)
        }
    }

    func testSketchEditorRetainsDrawingControls() throws {
        let app = step("Launch an isolated note for sketch editing") {
            launchApp()
        }
        let editSketch = sketchEditButtons(in: app).firstMatch

        step("Open the sketch editor") {
            XCTAssertTrue(editSketch.waitForExistence(timeout: 5))
            editSketch.tap()
        }

        let canvas = app.descendants(matching: .any)
            .matching(identifier: "drawing.canvas")
            .firstMatch

        step("Verify drawing controls") {
            XCTAssertTrue(canvas.waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["tool.pen"].exists)
            XCTAssertTrue(app.buttons["drawing.undo"].exists)
            XCTAssertTrue(app.buttons["drawing.redo"].exists)
            XCTAssertTrue(app.buttons["drawing.import"].exists)
            XCTAssertTrue(app.buttons["drawing.export"].exists)
            XCTAssertTrue(app.buttons["drawing.done"].exists)
        }

        step("Select the marker and draw a stroke") {
            app.buttons["tool.marker"].tap()
            XCTAssertTrue(app.buttons["tool.marker"].isSelected)

            let strokeStart = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.25))
            let strokeEnd = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.45))
            strokeStart.press(forDuration: 0.1, thenDragTo: strokeEnd)
            XCTAssertTrue(app.buttons["Clear"].isEnabled)
        }

        step("Rotate the device while retaining the drawing") {
            XCUIDevice.shared.orientation = .landscapeLeft
            XCTAssertTrue(canvas.waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["Clear"].isEnabled)

            XCUIDevice.shared.orientation = .portrait
            XCTAssertTrue(canvas.waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["Clear"].isEnabled)
        }

        step("Dismiss and reopen the sketch editor") {
            app.buttons["drawing.done"].tap()
            XCTAssertTrue(app.textFields["note.title"].waitForExistence(timeout: 5))

            sketchEditButtons(in: app).firstMatch.tap()
            XCTAssertTrue(canvas.waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["Clear"].isEnabled)
        }
    }

    func testBlocksCanBeAddedAndDeleted() throws {
        let app = step("Launch an isolated note for block editing") {
            launchApp()
        }

        step("Add a Markdown block") {
            XCTAssertTrue(app.buttons["note.add.markdown"].waitForExistence(timeout: 5))
            app.buttons["note.add.markdown"].tap()
            XCTAssertEqual(markdownEditors(in: app).count, 2)
        }

        step("Delete the added block after confirmation") {
            app.buttons["Block actions"].firstMatch.tap()
            app.buttons["Delete Block"].tap()
            app.buttons["Delete block"].tap()

            XCTAssertEqual(markdownEditors(in: app).count, 1)
        }
    }

    private func launchApp() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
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

    private func markdownEditors(in app: XCUIApplication) -> XCUIElementQuery {
        app.textViews.matching(
            NSPredicate(
                format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@",
                "note.markdown.",
                ".editor"
            )
        )
    }

    private func markdownPreviews(in app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(
            NSPredicate(
                format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@",
                "note.markdown.",
                ".preview"
            )
        )
    }

    private func sketchEditButtons(in app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(
            NSPredicate(
                format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@",
                "note.sketch.",
                ".edit"
            )
        )
    }
}
