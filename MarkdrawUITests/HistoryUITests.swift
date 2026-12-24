import XCTest

@MainActor
final class HistoryUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--diagnostic-run-id", "ui-test-history"]
    }

    override func tearDown() async throws {
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "Application hierarchy"
        hierarchy.lifetime = .deleteOnSuccess
        add(hierarchy)
        app = nil
    }

    func testAnEarlierVersionIsFoundAndRestored() throws {
        launch()
        write("First idea")
        takeSnapshot(named: "Draft")
        write("\nSecond idea")

        app.buttons["note.history"].tap()
        XCTAssertTrue(pageText.waitForValue("First idea\nSecond idea"))
        XCTAssertEqual(app.staticTexts["history.time"].label, "Now")
        XCTAssertFalse(app.buttons["history.restore"].exists)

        version("Draft").tap()
        XCTAssertTrue(pageText.waitForValue("First idea"))
        app.buttons["history.restore"].tap()
        XCTAssertTrue(pageText.waitForNonExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, "First idea")

        app.buttons["page.undo"].tap()
        XCTAssertTrue(editor.waitForValue("First idea\nSecond idea"))
        app.buttons["note.history"].tap()
        XCTAssertTrue(version("Before restoring").waitForExistence(timeout: 5))
    }

    func testTextThatWasDeletedCanBecomeANewNote() throws {
        launch()
        let text = String(repeating: "This took a while to write. ", count: 8)
        write(text)
        app.buttons["note.save"].tap()
        editor.typeKey("a", modifierFlags: .command)
        editor.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertTrue(editor.waitForValue(""), editor.valueText)

        app.buttons["note.history"].tap()
        XCTAssertTrue(version("Before a big change").waitForExistence(timeout: 5))
        XCTAssertTrue(pageText.waitForValue(""))
        app.buttons["history.earlier"].tap()
        XCTAssertTrue(pageText.waitForValue(text))

        app.buttons["history.actions"].tap()
        app.buttons["Open as New Note"].firstMatch.tap()
        XCTAssertTrue(app.textFields["note.title"].waitForValue("Untitled Note 2"))
        XCTAssertEqual(editor.value as? String, text)
    }

    func testGoingBackInTimeShowsTheInkAndChangesNothing() throws {
        launch()
        app.buttons["tool.pen"].tap()
        let start = editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 200, dy: 100))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 200, dy: 40)))
        let ink = app.images["note.page.ink"]
        XCTAssertTrue(ink.waitForValue("1 stroke"))
        takeSnapshot(named: "")
        app.buttons["note.actions"].tap()
        app.buttons["note.clear"].tap()
        app.buttons["Erase drawing"].tap()
        XCTAssertTrue(ink.waitForNonExistence(timeout: 5))

        app.buttons["note.history"].tap()
        XCTAssertTrue(version("Snapshot").waitForExistence(timeout: 5))
        let pageInk = app.images["history.page.ink"]
        XCTAssertFalse(pageInk.exists)
        let timeline = app.sliders["history.timeline"]
        XCTAssertEqual(timeline.valueText, "Now")
        timeline.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: timeline.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)))
        XCTAssertTrue(pageInk.waitForValue("1 stroke"))
        app.buttons["history.later"].tap()
        XCTAssertTrue(pageInk.waitForNonExistence(timeout: 5))
        app.buttons["history.earlier"].tap()
        XCTAssertTrue(pageInk.waitForValue("1 stroke"))

        app.buttons["history.done"].tap()
        XCTAssertTrue(pageText.waitForNonExistence(timeout: 5))
        XCTAssertFalse(ink.exists)
    }

    func testVersionsCanBeNamedAndDeleted() throws {
        launch()
        write("Text")
        app.buttons["note.history"].tap()
        app.buttons["history.snapshot"].tap()
        enterName("", confirmingWith: "Take Snapshot")
        XCTAssertTrue(version("Snapshot").waitForExistence(timeout: 5))

        openMenu(version("Snapshot"), choosing: "Rename")
        enterName("Final", confirmingWith: "Rename")
        XCTAssertTrue(version("Final").waitForExistence(timeout: 5))

        openMenu(version("Final"), choosing: "Delete")
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(version("Final").waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["history.now"].exists)
        XCTAssertEqual(pageText.value as? String, "Text")
    }

    // MARK: - Helpers

    private func launch() {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
    }

    private var editor: XCUIElement {
        app.textViews["note.page.editor"]
    }

    /// The text of the version that can be seen.
    private var pageText: XCUIElement {
        app.textViews["history.page.text"]
    }

    /// The latest version with a certain name or description.
    private func version(_ description: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'history.version' AND label CONTAINS %@", description))
            .firstMatch
    }

    /// Goes on at the end of the text.
    private func write(_ text: String) {
        let newText = editor.valueText + text
        editor.tap()
        editor.typeText(text)
        XCTAssertTrue(editor.waitForValue(newText))
    }

    private func takeSnapshot(named name: String) {
        app.buttons["note.actions"].tap()
        app.buttons["note.snapshot"].tap()
        enterName(name, confirmingWith: "Take Snapshot")
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 5))
    }

    private func openMenu(_ version: XCUIElement, choosing action: String) {
        version.press(forDuration: 1)
        let button = app.buttons[action].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
    }

    private func enterName(_ name: String, confirmingWith button: String) {
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        if !name.isEmpty {
            field.typeText(name)
        }
        app.alerts.buttons[button].tap()
    }
}

private extension XCUIElement {
    func waitForValue(_ value: String) -> Bool {
        wait(for: \.valueText, toEqual: value, timeout: 5)
    }

    var valueText: String {
        value as? String ?? ""
    }
}
