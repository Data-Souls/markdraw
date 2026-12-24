import XCTest

@testable import Markdraw

@MainActor
final class VersionBrowserTests: XCTestCase {
    private var directory: URL!
    private var storage: NoteWorkspaceStorage!
    private var workspace: NoteWorkspace!
    private var browser: VersionBrowser!

    /// Opens the history of a note that was changed every minute.
    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        storage = try makeWorkspaceStorage(in: directory)
        let clock = TestClock()
        workspace = NoteWorkspace(storage: storage, now: { clock.now })
        await workspace.addNote(makeStarterNote(title: "Plan", now: clock.now, page: NotePage(markdown: "First")))
        for text in ["Second", "Third", "Now"] {
            clock.advance(by: 60)
            workspace.openNote?.session.updatePage(NotePage(markdown: text))
            await workspace.openNote?.session.saveNow()
        }
        clock.advance(by: 60)
        browser = VersionBrowser(workspace: workspace)
        await browser.load()
    }

    override func tearDown() async throws {
        attachPersistenceManifest(for: directory, to: self)
        try removeWorkspaceStorage(in: directory)
        directory = nil
        storage = nil
        workspace = nil
        browser = nil
    }

    // MARK: - Moving through time

    func testItStartsWithTheNoteAsItIsNow() async throws {
        XCTAssertEqual(browser.versions.count, 4)
        XCTAssertEqual(browser.versions.map(\.date), browser.versions.map(\.date).sorted())
        XCTAssertEqual(browser.position, 3)
        XCTAssertEqual(browser.versions.map(browser.isNow), [false, false, false, true])

        let (document, changes) = try await readPage()
        XCTAssertEqual(document, workspace.openNote?.session.document)
        XCTAssertEqual(changes.lines, [0])
    }

    func testThePageFollowsTheSelection() async throws {
        browser.select(at: 1)
        let (second, changes) = try await readPage()
        XCTAssertEqual(second.page.markdown, "Second")
        XCTAssertEqual(changes.lines, [0])

        browser.select(browser.versions[0].id)
        let (first, noChanges) = try await readPage()
        XCTAssertEqual(first.page.markdown, "First")
        XCTAssertEqual(noChanges, PageChanges(), "Nothing is known about the time before")
    }

    func testDraggingThroughTimeEndsAtTheRightPage() async throws {
        for position in [2, 1, 0, 1, 2, 3, 2, 1, 0, 1, 2] {
            browser.select(at: position)
            await Task.yield()
        }

        let (document, _) = try await readPage()
        XCTAssertEqual(document.page.markdown, "Third")
        XCTAssertEqual(browser.page?.earlierID, browser.versions[1].id)
    }

    func testThereIsNothingBeyondTheEnds() async throws {
        browser.select(at: 4)
        XCTAssertEqual(browser.position, 3)

        browser.select(at: 0)
        browser.select(at: -1)
        XCTAssertEqual(browser.position, 0)
    }

    func testAVersionThatCannotBeReadIsNotInTheWayOfTheOthers() async throws {
        try damage(browser.versions[1])

        browser.select(at: 1)
        try await waitForPage()
        guard case let .problem(problem) = browser.page?.content else {
            return XCTFail("There is nothing to show")
        }
        XCTAssertEqual(problem.title, "The version couldn’t be opened")
        XCTAssertNil(browser.problem, "The page says it already")

        browser.select(at: 2)
        let (document, changes) = try await readPage()
        XCTAssertEqual(document.page.markdown, "Third")
        XCTAssertEqual(changes, PageChanges(), "There is nothing to compare it with")
    }

    func testAHistoryThatCannotBeReadIsReported() async throws {
        let noteID = try XCTUnwrap(workspace.openNote?.session.document.id)
        let listURL = storage.versions.rootURL.appendingPathComponent("\(noteID.uuidString)/Versions.plist")
        try FileManager.default.removeItem(at: listURL)
        try FileManager.default.createDirectory(at: listURL, withIntermediateDirectories: false)

        let browser = VersionBrowser(workspace: workspace)
        await browser.load()

        XCTAssertEqual(browser.problem?.title, "The history couldn’t be read")
        XCTAssertTrue(browser.versions.isEmpty)
    }

    // MARK: - Using versions

    func testTheSelectedVersionIsRestored() async throws {
        let isNowRestored = await browser.restoreSelection()
        XCTAssertFalse(isNowRestored)

        browser.select(at: 0)
        let isRestored = await browser.restoreSelection()

        XCTAssertTrue(isRestored)
        XCTAssertEqual(workspace.openNote?.session.document.page.markdown, "First")
    }

    func testAVersionThatCannotBeRestoredIsReported() async throws {
        try damage(browser.versions[0])
        browser.select(at: 0)

        let isRestored = await browser.restoreSelection()

        XCTAssertFalse(isRestored)
        XCTAssertEqual(browser.problem?.title, "The version couldn’t be restored")
        XCTAssertEqual(workspace.openNote?.session.document.page.markdown, "Now")
    }

    func testAVersionCanBecomeANoteOfItsOwn() async throws {
        let newNote = await browser.newNote(from: browser.versions[1])

        XCTAssertEqual(newNote?.title, "Plan")
        XCTAssertEqual(newNote?.page.markdown, "Second")
        XCTAssertNotEqual(newNote?.id, workspace.openNote?.session.document.id)

        try damage(browser.versions[0])
        let noNote = await browser.newNote(from: browser.versions[0])
        XCTAssertNil(noNote)
        XCTAssertEqual(browser.problem?.title, "The version couldn’t be opened")
    }

    func testASnapshotIsTheVersionBeforeNow() async throws {
        await browser.takeSnapshot(named: "Draft")

        XCTAssertEqual(browser.versions.count, 5)
        XCTAssertEqual(browser.versions[3].name, "Draft")
        XCTAssertEqual(browser.position, 4, "The note as it is now stays selected")
        let (document, changes) = try await readPage()
        XCTAssertEqual(document.page.markdown, "Now")
        XCTAssertEqual(changes, PageChanges(), "Nothing has changed since then")
    }

    func testAVersionKeepsItsPlaceWhenItGetsAName() async throws {
        browser.select(at: 1)

        await browser.rename(browser.versions[1], to: "Draft")

        XCTAssertEqual(browser.position, 1)
        XCTAssertEqual(browser.selection?.name, "Draft")
        XCTAssertEqual(browser.selection?.kind, .snapshot)
        XCTAssertNil(browser.problem)
    }

    func testTheNextVersionTakesThePlaceOfADeletedOne() async throws {
        browser.select(at: 1)
        _ = try await readPage()

        await browser.delete(browser.versions[1])

        XCTAssertEqual(browser.versions.count, 3)
        XCTAssertEqual(browser.position, 1)
        let (document, _) = try await readPage()
        XCTAssertEqual(document.page.markdown, "Third")
        XCTAssertEqual(browser.page?.earlierID, browser.versions[0].id)
    }

    func testDeletingAnotherVersionLeavesTheSelectionAlone() async throws {
        browser.select(at: 2)
        _ = try await readPage()

        await browser.delete(browser.versions[1])

        let (document, _) = try await readPage()
        XCTAssertEqual(document.page.markdown, "Third")
        XCTAssertEqual(browser.page?.earlierID, browser.versions[0].id, "It is compared with the one before that")
    }

    // MARK: - Descriptions

    func testVersionsAreListedByDayWithTheLatestFirst() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let midnight = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_798_027_200))
        let versions = [-90_000, -60, 0, 60].map { makeVersion("Text", at: midnight + $0) }

        let days = versionsByDay(versions, calendar: calendar)

        XCTAssertEqual(days.map(\.start), [0, -1, -2].map { calendar.date(byAdding: .day, value: $0, to: midnight) })
        XCTAssertEqual(days.map(\.versions), [[versions[3], versions[2]], [versions[1]], [versions[0]]])
        XCTAssertEqual(versionsByDay([NoteVersion]()), [])
    }

    /// Two rows with the same identity would confuse the list.
    func testADayThatComesTwiceIsListedTwice() {
        let date = Date(timeIntervalSince1970: 1_798_027_200)
        let versions = [0, 90_000, 0].map { makeVersion("Text", at: date + $0) }

        let days = versionsByDay(versions)

        XCTAssertEqual(days.count, 3)
        XCTAssertEqual(Set(days.map(\.id)).count, 3)
    }

    func testAVersionIsDescribedByWhatWasAddedAndRemoved() {
        let version = makeVersion("One two three")

        XCTAssertEqual(changeSummary(from: version, to: makeVersion("One two three four five")), "+2 words")
        XCTAssertEqual(changeSummary(from: version, to: makeVersion("One two")), "-1 word")
        XCTAssertEqual(changeSummary(from: version, to: makeVersion("One two", strokeCount: 1)), "-1 word, +1 stroke")
        XCTAssertEqual(changeSummary(from: version, to: makeVersion("One two", title: "Trip")), "New title, -1 word")
        XCTAssertNil(changeSummary(from: version, to: makeVersion("One two four")))
    }

    // MARK: - Helpers

    /// What the page shows once it has caught up with the selection.
    private func readPage() async throws -> (NoteDocument, PageChanges) {
        try await waitForPage()
        guard case let .document(document, changes) = browser.page?.content else {
            throw UnexpectedProblem(content: browser.page?.content)
        }
        return (document, changes)
    }

    private func waitForPage() async throws {
        let isCurrent = { [browser] in
            guard let page = browser!.page else {
                return false
            }
            let position = browser!.position
            return page.id == browser!.selectedID
                && page.earlierID == (position > 0 ? browser!.versions[position - 1].id : nil)
        }
        for _ in 0..<500 where !isCurrent() {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(isCurrent())
    }

    private func damage(_ version: NoteVersion) throws {
        let noteID = try XCTUnwrap(workspace.openNote?.session.document.id)
        let url = storage.versions.rootURL
            .appendingPathComponent("\(noteID.uuidString)/\(version.id.uuidString).markdrawnote")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        try Data("damaged".utf8).write(to: url)
    }

    private func makeVersion(
        _ markdown: String,
        title: String = "Plan",
        strokeCount: Int = 0,
        at date: Date = Date(timeIntervalSince1970: 1_798_027_200)
    ) -> NoteVersion {
        let ink = NoteInk(drawingData: Data(), anchors: Array(repeating: .page, count: strokeCount))
        let page = NotePage(markdown: markdown, ink: strokeCount > 0 ? ink : nil)
        return NoteVersion(of: makeStarterNote(title: title, page: page), kind: .automatic, date: date, byteCount: 0)
    }
}

private struct UnexpectedProblem: Error {
    let content: VersionPage.Content?
}
