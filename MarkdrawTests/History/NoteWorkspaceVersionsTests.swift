import PencilKit
import XCTest

@testable import Markdraw

@MainActor
final class NoteWorkspaceVersionsTests: XCTestCase {
    private var directory: URL!
    private var storage: NoteWorkspaceStorage!
    private var diagnostics: DiagnosticCapture!
    private var clock: TestClock!

    private var library: NoteLibrary {
        storage.library
    }

    override func setUp() async throws {
        diagnostics = DiagnosticCapture()
        clock = TestClock()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        storage = try makeWorkspaceStorage(in: directory)
    }

    override func tearDown() async throws {
        diagnostics.attach(to: self)
        attachPersistenceManifest(for: directory, to: self)
        try removeWorkspaceStorage(in: directory)
        directory = nil
        storage = nil
        diagnostics = nil
        clock = nil
    }

    // MARK: - While a note changes

    func testTheNoteIsKeptTheWayItWasBeforeAChange() async throws {
        let workspace = try await openNote("The first text")
        let firstDate = clock.now
        clock.advance(by: 60)

        try await change(to: "The second text", in: workspace)

        let versions = try await workspace.versions()
        XCTAssertEqual(versions.map(\.kind), [.automatic])
        XCTAssertEqual(versions.map(\.date), [firstDate])
        try await assertVersions(["The first text"], in: workspace)
        XCTAssertEqual(actions(), ["add-note", "keep-version"])
    }

    func testOnlyTheLastTextOfEveryMinuteIsKept() async throws {
        let workspace = try await openNote("0")

        for text in ["1", "2", "3"] {
            try await change(to: text, in: workspace)
        }
        clock.advance(by: 60)
        for text in ["4", "5"] {
            try await change(to: text, in: workspace)
        }
        clock.advance(by: 60)
        try await change(to: "6", in: workspace)

        try await assertVersions(["3", "5"], in: workspace)
    }

    func testAChangeThatWasTakenBackKeepsNothingTwice() async throws {
        let text = String(repeating: "Something important. ", count: 20)
        let workspace = try await openNote(text)
        try await change(to: "Oops", in: workspace)
        try await change(to: text, in: workspace)

        clock.advance(by: 60)
        try await change(to: text + "And more.", in: workspace)

        try await assertVersions([text], in: workspace)
    }

    func testANewNoteStartsWithoutVersions() async throws {
        let workspace = makeWorkspace()
        await workspace.addNote()

        clock.advance(by: 600)
        try await change(to: "The first words", in: workspace)

        try await assertVersions([], in: workspace)
    }

    func testLookingAtANoteKeepsNothing() async throws {
        let workspace = try await openNote("Text")

        clock.advance(by: 600)
        await workspace.openNote?.session.saveNow()
        await workspace.refresh()

        try await assertVersions([], in: workspace)
        XCTAssertFalse(FileManager.default.fileExists(atPath: storage.versions.rootURL.path))
    }

    func testTextThatIsDeletedByAccidentIsStillThere() async throws {
        let text = String(repeating: "Something important. ", count: 20)
        let workspace = try await openNote(text)

        try await change(to: "", in: workspace)

        try await assertVersions([text], in: workspace)
        let versions = try await workspace.versions()
        XCTAssertEqual(versions.map(\.kind), [.beforeBigChange])
    }

    func testTheHistoryIncludesAChangeThatIsNotSavedYet() async throws {
        let workspace = try await openNote("Old")
        clock.advance(by: 60)

        workspace.openNote?.session.updatePage(NotePage(markdown: "New"))

        try await assertVersions(["Old"], in: workspace)
        XCTAssertEqual(try text(at: XCTUnwrap(workspace.openNote?.path)), "New")
    }

    func testANoteIsSavedEvenIfItCannotBeKeptTheWayItWas() async throws {
        let workspace = try await openNote("Old")
        try Data().write(to: storage.versions.rootURL)
        clock.advance(by: 60)

        workspace.openNote?.session.updatePage(NotePage(markdown: "New"))
        let outcome = await workspace.openNote?.session.saveNow()

        XCTAssertEqual(outcome, .saved(.written))
        XCTAssertEqual(try text(at: XCTUnwrap(workspace.openNote?.path)), "New")
        XCTAssertNil(workspace.problem)
        XCTAssertEqual(failedActions(), ["keep-version"])
    }

    // MARK: - Snapshots

    func testASnapshotIsTheNoteAsItIsNow() async throws {
        let workspace = try await openNote("Old")
        clock.advance(by: 60)
        workspace.openNote?.session.updatePage(NotePage(markdown: "Not saved yet"))

        try await workspace.takeSnapshot(named: "Sent to Ana")

        let versions = try await workspace.versions()
        XCTAssertEqual(versions.map(\.kind), [.automatic, .snapshot])
        XCTAssertEqual(versions.last?.name, "Sent to Ana")
        XCTAssertEqual(versions.last?.date, clock.now)
        let document = try await workspace.document(of: XCTUnwrap(versions.last))
        XCTAssertEqual(document, workspace.openNote?.session.document)
        XCTAssertEqual(document.page.markdown, "Not saved yet")
    }

    func testASnapshotIsNotKeptASecondTimeByTheNextChange() async throws {
        let workspace = try await openNote("Text")
        try await workspace.takeSnapshot(named: "")

        clock.advance(by: 600)
        try await change(to: "More text", in: workspace)

        try await assertVersions(["Text"], in: workspace)
    }

    func testVersionsCanBeNamedAndDeleted() async throws {
        let workspace = try await openNote("Old")
        clock.advance(by: 60)
        try await change(to: "New", in: workspace)
        let version = try await XCTUnwrapAsync(await workspace.versions().first)

        try await workspace.rename(version, to: "Before the meeting")
        let renamed = try await workspace.versions()
        XCTAssertEqual(renamed.map(\.name), ["Before the meeting"])
        XCTAssertEqual(renamed.map(\.kind), [.snapshot])

        try await workspace.delete(version)
        try await assertVersions([], in: workspace)
        XCTAssertEqual(workspace.openNote?.session.document.page.markdown, "New")
    }

    // MARK: - Restoring

    func testRestoringBringsBackTheTitleAndThePage() async throws {
        let ink = NoteInk(drawingData: makeTestDrawing().dataRepresentation(), anchors: [.page])
        let workspace = makeWorkspace()
        let oldNote = makeStarterNote(title: "Plan", now: clock.now, page: NotePage(markdown: "Old", ink: ink))
        await workspace.addNote(oldNote)
        clock.advance(by: 60)
        workspace.openNote?.session.rename("Roadmap")
        try await change(to: "New", in: workspace)
        clock.advance(by: 60)
        workspace.openNote?.session.updatePage(NotePage(markdown: "Newer, and not saved yet"))

        try await workspace.restore(try await XCTUnwrapAsync(await workspace.versions().first))

        let document = try XCTUnwrap(workspace.openNote?.session.document)
        XCTAssertEqual(document.title, "Plan")
        XCTAssertEqual(document.page, oldNote.page)
        XCTAssertEqual(document.id, oldNote.id)
        XCTAssertEqual(document.updatedAt, clock.now)
        XCTAssertEqual(workspace.openNote?.path.string, "Plan.markdrawnote")
        XCTAssertEqual(try library.loadNote(at: XCTUnwrap(workspace.openNote?.path)).document, document)
        try await assertVersions(["Old", "New", "Newer, and not saved yet"], in: workspace)
        let versions = try await workspace.versions()
        XCTAssertEqual(versions.map(\.kind), [.automatic, .automatic, .beforeRestore])
        XCTAssertEqual(versions.map(\.title), ["Plan", "Roadmap", "Roadmap"])
    }

    func testRestoringBackAndForthLosesNothing() async throws {
        let workspace = try await openNote("First")
        clock.advance(by: 60)
        try await change(to: "Second", in: workspace)

        try await workspace.restore(try await XCTUnwrapAsync(await workspace.versions().first))
        XCTAssertEqual(workspace.openNote?.session.document.page.markdown, "First")
        try await workspace.restore(try await XCTUnwrapAsync(await workspace.versions().last))
        XCTAssertEqual(workspace.openNote?.session.document.page.markdown, "Second")

        try await assertVersions(["First", "Second", "First"], in: workspace)
    }

    func testRestoringWhatIsAlreadyThereChangesNothing() async throws {
        let workspace = try await openNote("First")
        clock.advance(by: 60)
        try await change(to: "Second", in: workspace)
        let version = try await XCTUnwrapAsync(await workspace.versions().first)

        try await workspace.restore(version)
        let document = workspace.openNote?.session.document
        clock.advance(by: 60)
        try await workspace.restore(version)

        XCTAssertEqual(workspace.openNote?.session.document, document)
        try await assertVersions(["First", "Second"], in: workspace)
    }

    func testAVersionThatCannotBeReadLeavesTheNoteAlone() async throws {
        let workspace = try await openNote("Old")
        clock.advance(by: 60)
        try await change(to: "New", in: workspace)
        let version = try await XCTUnwrapAsync(await workspace.versions().first)
        let noteID = try XCTUnwrap(workspace.openNote?.session.document.id)
        let url = storage.versions.rootURL
            .appendingPathComponent(noteID.uuidString)
            .appendingPathComponent("\(version.id.uuidString).markdrawnote")
        try Data("damaged".utf8).write(to: url)

        do {
            try await workspace.restore(version)
            XCTFail("The version can't be read")
        } catch {
            XCTAssertEqual(error.title, "The version couldn’t be restored")
        }

        XCTAssertEqual(workspace.openNote?.session.document.page.markdown, "New")
        XCTAssertNil(workspace.problem, "Whoever has asked for it shows the problem")
        XCTAssertEqual(failedActions(), ["restore-version"])
    }

    func testANoteThatCannotBeKeptIsNotReplaced() async throws {
        let workspace = try await openNote("Old")
        try Data().write(to: storage.versions.rootURL)

        let isReplaced = await workspace.replaceOpenNote(with: makeStarterNote(title: "Imported"))

        XCTAssertFalse(isReplaced)
        XCTAssertEqual(workspace.problem?.title, "The note couldn’t be replaced")
        XCTAssertEqual(workspace.openNote?.session.document.page.markdown, "Old")
    }

    func testAnImportedNoteLeavesTheOneItReplacesAsAVersion() async throws {
        let workspace = try await openNote("Mine")
        let id = workspace.openNote?.session.document.id
        let imported = makeStarterNote(title: "Imported", page: NotePage(markdown: "Theirs"))

        let isReplaced = await workspace.replaceOpenNote(with: imported)

        XCTAssertTrue(isReplaced)
        XCTAssertEqual(workspace.openNote?.session.document.page, imported.page)
        XCTAssertEqual(workspace.openNote?.session.document.id, id)
        XCTAssertEqual(workspace.openNote?.path.string, "Imported.markdrawnote")
        try await assertVersions(["Mine"], in: workspace)
        let versions = try await workspace.versions()
        XCTAssertEqual(versions.map(\.kind), [.beforeImport])
    }

    // MARK: - Files

    func testVersionsStayWithANoteThatIsRenamedAndMoved() async throws {
        let workspace = try await openNote("Old")
        let folder = try library.addFolder(named: "Work", to: .root)
        clock.advance(by: 60)
        try await change(to: "New", in: workspace)
        let id = workspace.openNote?.session.document.id

        await workspace.rename(try XCTUnwrap(workspace.openNote?.path), to: "Renamed")
        await workspace.move(try XCTUnwrap(workspace.openNote?.path), to: folder)
        await workspace.addNote()
        await workspace.rename(folder, to: "Archive")
        await workspace.open(LibraryPath(string: "Archive/Renamed.markdrawnote"))

        XCTAssertEqual(workspace.openNote?.session.document.id, id)
        let first = try await XCTUnwrapAsync(await workspace.versions().first)
        let document = try await workspace.document(of: first)
        XCTAssertEqual(document.page.markdown, "Old")
    }

    func testACopyMadeInFilesGetsItsOwnVersions() async throws {
        let workspace = try await openNote("Old")
        clock.advance(by: 60)
        try await change(to: "New", in: workspace)
        let original = try XCTUnwrap(workspace.openNote?.path)
        let id = try XCTUnwrap(workspace.openNote?.session.document.id)
        let copy = LibraryPath(string: "A copy.markdrawnote")
        try FileManager.default.copyItem(at: library.url(for: original), to: library.url(for: copy))

        await workspace.open(copy)
        let copyID = try XCTUnwrap(workspace.openNote?.session.document.id)
        XCTAssertNotEqual(copyID, id)
        XCTAssertEqual(try library.loadNote(at: copy).document.id, copyID)
        XCTAssertEqual(workspace.openNote?.session.document.page.markdown, "New")
        try await workspace.takeSnapshot(named: "Of the copy")
        try await assertVersions(["New"], in: workspace)

        await workspace.open(original)
        XCTAssertEqual(workspace.openNote?.session.document.id, id)
        try await assertVersions(["Old"], in: workspace)

        await workspace.open(copy)
        XCTAssertEqual(workspace.openNote?.session.document.id, copyID)
        try await assertVersions(["New"], in: workspace)
    }

    func testACopyThatWasOpenLastIsToldApartAtLaunch() async throws {
        let workspace = try await openNote("Old")
        try await workspace.takeSnapshot(named: "")
        let original = try XCTUnwrap(workspace.openNote)
        let copy = LibraryPath(string: "A copy.markdrawnote")
        try FileManager.default.copyItem(at: library.url(for: original.path), to: library.url(for: copy))
        storage.defaults.set(copy.string, forKey: "library.last-open-note")

        let relaunched = makeWorkspace()

        XCTAssertEqual(relaunched.openNote?.path, copy)
        XCTAssertNotEqual(relaunched.openNote?.session.document.id, original.session.document.id)
    }

    func testVersionsOfADeletedNoteAreRemovedAtLaunchAfterAMonth() async throws {
        let workspace = try await openNote("Text")
        try await workspace.takeSnapshot(named: "")
        let note = try XCTUnwrap(workspace.openNote)

        await workspace.delete(note.path)
        clock.advance(by: 20 * 24 * 3_600)
        await launch()
        XCTAssertEqual(try storage.versions.versions(ofNote: note.session.document.id).count, 1)

        clock.advance(by: 11 * 24 * 3_600)
        await launch()
        XCTAssertEqual(try storage.versions.versions(ofNote: note.session.document.id).count, 0)
        XCTAssertEqual(actions().last, "remove-versions")
    }

    // MARK: - Diagnostics

    func testDiagnosticsNeverNameVersions() async throws {
        let secret = "Secret merger"
        let workspace = try await openNote(secret)
        try await workspace.takeSnapshot(named: secret)
        let version = try await XCTUnwrapAsync(await workspace.versions().first)
        try await workspace.rename(version, to: "\(secret) 2")
        try await workspace.restore(version)
        _ = await workspace.replaceOpenNote(with: makeStarterNote(title: secret))
        try await workspace.delete(version)
        _ = try? await workspace.document(of: version)
        _ = try? await workspace.restore(version)

        for event in diagnostics.events {
            let publicSummary = diagnosticDescriptor(for: event).publicSummary
            XCTAssertFalse(publicSummary.contains(secret))
            for (key, value) in event.publicFields {
                XCTAssertTrue(publicSummary.contains("\(key)=\(value)"), "\(key)=\(value) isn't allowed to be public")
            }
        }
        XCTAssertEqual(failedActions(), ["open-version", "restore-version"])
    }

    // MARK: - Helpers

    private func makeWorkspace() -> NoteWorkspace {
        NoteWorkspace(storage: storage, diagnostics: diagnostics.sink, now: { [clock] in clock!.now })
    }

    /// Makes a workspace and waits for the work that it starts with.
    @discardableResult
    private func launch() async -> NoteWorkspace {
        let workspace = makeWorkspace()
        // The first one gives the work the time to get in line, and the second one comes after it.
        await workspace.refresh()
        await workspace.refresh()
        return workspace
    }

    /// A workspace with a note that was changed last at the current time.
    private func openNote(_ markdown: String) async throws -> NoteWorkspace {
        let workspace = await launch()
        await workspace.addNote(makeStarterNote(title: "Plan", now: clock.now, page: NotePage(markdown: markdown)))
        XCTAssertEqual(workspace.openNote?.path.string, "Plan.markdrawnote")
        return workspace
    }

    private func change(to markdown: String, in workspace: NoteWorkspace) async throws {
        let session = try XCTUnwrap(workspace.openNote?.session)
        session.updatePage(NotePage(markdown: markdown))
        let outcome = await session.saveNow()
        XCTAssertEqual(outcome, .saved(.written))
    }

    private func assertVersions(
        _ texts: [String],
        in workspace: NoteWorkspace,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        var versionTexts: [String] = []
        for version in try await workspace.versions() {
            versionTexts.append(try await workspace.document(of: version).page.markdown)
        }
        XCTAssertEqual(versionTexts, texts, file: file, line: line)
    }

    private func text(at path: LibraryPath) throws -> String {
        try library.loadNote(at: path).document.page.markdown
    }

    private func actions() -> [String] {
        diagnostics.events.filter { $0.code == .libraryChanged }.compactMap { $0.publicFields["action"] }
    }

    private func failedActions() -> [String] {
        diagnostics.events.filter { $0.code == .libraryActionFailed }.compactMap { $0.publicFields["action"] }
    }
}

private func XCTUnwrapAsync<Value>(
    _ value: Value?,
    file: StaticString = #filePath,
    line: UInt = #line
) async throws -> Value {
    try XCTUnwrap(value, file: file, line: line)
}
