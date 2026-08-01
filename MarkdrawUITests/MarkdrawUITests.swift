import XCTest

@MainActor
final class MarkdrawUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testStarterNoteAndPrimaryControlsAreAccessible() throws {
        let app = launchApp()

        XCTAssertTrue(app.textFields["note.title"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["note.title"].value as? String, "Untitled Note")
        XCTAssertTrue(markdownEditors(in: app).firstMatch.exists)
        XCTAssertTrue(sketchEditButtons(in: app).firstMatch.exists)
        XCTAssertTrue(app.buttons["note.add.markdown"].exists)
        XCTAssertTrue(app.buttons["note.add.sketch"].exists)
        XCTAssertTrue(app.buttons["note.save"].exists)
        XCTAssertTrue(app.buttons["note.actions"].exists)
    }

    func testMarkdownCanSwitchFromSourceToPreview() throws {
        let app = launchApp()
        let editor = markdownEditors(in: app).firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))

        editor.tap()
        editor.typeText("# Preview heading\n\n- First item")
        app.buttons["Preview"].firstMatch.tap()

        XCTAssertTrue(markdownPreviews(in: app).firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Preview heading"].exists)
    }

    func testSketchEditorRetainsDrawingControls() throws {
        let app = launchApp()
        let editSketch = sketchEditButtons(in: app).firstMatch
        XCTAssertTrue(editSketch.waitForExistence(timeout: 5))
        editSketch.tap()

        let canvas = app.descendants(matching: .any)
            .matching(identifier: "drawing.canvas")
            .firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["tool.pen"].exists)
        XCTAssertTrue(app.buttons["drawing.undo"].exists)
        XCTAssertTrue(app.buttons["drawing.redo"].exists)
        XCTAssertTrue(app.buttons["drawing.import"].exists)
        XCTAssertTrue(app.buttons["drawing.export"].exists)
        XCTAssertTrue(app.buttons["drawing.done"].exists)

        app.buttons["tool.marker"].tap()
        XCTAssertTrue(app.buttons["tool.marker"].isSelected)

        let strokeStart = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.25))
        let strokeEnd = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.45))
        strokeStart.press(forDuration: 0.1, thenDragTo: strokeEnd)
        XCTAssertTrue(app.buttons["Clear"].isEnabled)

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Clear"].isEnabled)

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Clear"].isEnabled)

        app.buttons["drawing.done"].tap()
        XCTAssertTrue(app.textFields["note.title"].waitForExistence(timeout: 5))

        sketchEditButtons(in: app).firstMatch.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Clear"].isEnabled)
    }

    func testBlocksCanBeAddedAndDeleted() throws {
        let app = launchApp()
        XCTAssertTrue(app.buttons["note.add.markdown"].waitForExistence(timeout: 5))

        app.buttons["note.add.markdown"].tap()
        XCTAssertEqual(markdownEditors(in: app).count, 2)

        app.buttons["Block actions"].firstMatch.tap()
        app.buttons["Delete Block"].tap()
        app.buttons["Delete block"].tap()

        XCTAssertEqual(markdownEditors(in: app).count, 1)
    }

    private func launchApp() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        app.launch()
        return app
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
