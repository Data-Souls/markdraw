import XCTest

@MainActor
final class LibraryUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--diagnostic-run-id", "ui-test-library"]
    }

    override func tearDown() async throws {
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "Application hierarchy"
        hierarchy.lifetime = .deleteOnSuccess
        add(hierarchy)
        app = nil
        XCUIDevice.shared.orientation = .portrait
    }

    func testNotesKeepTheirTextInFolders() throws {
        launch(in: .landscapeLeft)
        XCTAssertTrue(row("note", "Untitled Note.markdrawnote").waitForExistence(timeout: 5))

        addFolder("Work", from: app.buttons["library.add.folder"])
        openMenu(row("folder", "Work"), choosing: "New Note")
        XCTAssertTrue(row("note", "Work/Untitled Note.markdrawnote").waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Work"].waitForExistence(timeout: 5))

        let title = app.textFields["note.title"]
        title.tap()
        title.typeText("Plan")
        XCTAssertTrue(row("note", "Work/Plan.markdrawnote").waitForExistence(timeout: 5))
        XCTAssertFalse(row("note", "Work/Untitled Note.markdrawnote").exists)
        // Only works while the title still has the keyboard's attention after its file was renamed.
        title.typeText(" B")
        XCTAssertTrue(row("note", "Work/Plan B.markdrawnote").waitForExistence(timeout: 5))
        editor.tap()
        editor.typeText("First step")

        row("note", "Untitled Note.markdrawnote").tap()
        XCTAssertTrue(title.waitForValue("Untitled Note"))
        XCTAssertEqual(editor.value as? String, "")

        row("note", "Work/Plan B.markdrawnote").tap()
        XCTAssertTrue(title.waitForValue("Plan B"))
        XCTAssertEqual(editor.value as? String, "First step")

        row("folder", "Work").tap()
        XCTAssertTrue(row("note", "Work/Plan B.markdrawnote").waitForNonExistence(timeout: 5))
        XCTAssertEqual(title.value as? String, "Plan B", "Closing a folder leaves its note open")
    }

    func testItemsCanBeRenamedMovedAndDeleted() throws {
        launch(in: .landscapeLeft)
        let note = row("note", "Untitled Note.markdrawnote")
        XCTAssertTrue(note.waitForExistence(timeout: 5))

        openMenu(note, choosing: "Rename")
        enterName("Plan", confirmingWith: "Rename")
        XCTAssertTrue(row("note", "Plan.markdrawnote").waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["note.title"].waitForValue("Plan"))

        addFolder("Work", from: app.buttons["library.add.folder"])
        openMenu(row("note", "Plan.markdrawnote"), choosing: "Move To")
        app.buttons["Work"].firstMatch.tap()
        XCTAssertTrue(row("note", "Work/Plan.markdrawnote").waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["note.title"].value as? String, "Plan")

        XCTAssertEqual(row("folder", "Work").label, "Work")
        XCTAssertEqual(row("note", "Work/Plan.markdrawnote").label, "Plan")
        openMenu(row("folder", "Work"), choosing: "Delete")
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(app.staticTexts["No note open"].waitForExistence(timeout: 5))
        XCTAssertFalse(row("folder", "Work").exists)

        app.buttons["New Note"].firstMatch.tap()
        XCTAssertTrue(row("note", "Untitled Note.markdrawnote").waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["note.title"].exists)
    }

    func testTheSidebarClosesAndOpensInPortrait() throws {
        launch(in: .portrait)
        let title = app.textFields["note.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText(" A")
        XCTAssertTrue(title.waitForValue("Untitled Note A"))

        // Whether it is open at launch depends on the iPad.
        let hideSidebar = app.buttons["Hide Sidebar"].firstMatch
        if hideSidebar.exists {
            hideSidebar.tap()
        }
        let showSidebar = app.buttons["Show Sidebar"].firstMatch
        XCTAssertTrue(showSidebar.waitForExistence(timeout: 5))
        let first = row("note", "Untitled Note A.markdrawnote")
        XCTAssertFalse(first.isHittable)

        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(
            title.waitForValue("Untitled Note"),
            "Command-N adds a note while the sidebar is closed"
        )

        showSidebar.tap()
        XCTAssertTrue(row("note", "Untitled Note.markdrawnote").waitForExistence(timeout: 5))
        first.tap()
        XCTAssertTrue(title.waitForValue("Untitled Note A"))
    }

    private func launch(in orientation: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = orientation
        app.launch()
    }

    private var editor: XCUIElement {
        app.textViews.matching(NSPredicate(format: "identifier ENDSWITH %@", ".editor")).firstMatch
    }

    private func row(_ kind: String, _ path: String) -> XCUIElement {
        app.descendants(matching: .any)["library.\(kind).\(path)"].firstMatch
    }

    private func openMenu(_ row: XCUIElement, choosing action: String) {
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.press(forDuration: 1)
        let button = app.buttons[action].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
    }

    private func addFolder(_ name: String, from button: XCUIElement) {
        button.tap()
        enterName(name, confirmingWith: "Create")
        XCTAssertTrue(row("folder", name).waitForExistence(timeout: 5))
    }

    private func enterName(_ name: String, confirmingWith button: String) {
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        // The cursor starts at the end of the current name.
        let clearing = String(repeating: XCUIKeyboardKey.delete.rawValue, count: field.valueText.count)
        field.typeText(clearing + name)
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
