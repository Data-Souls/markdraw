import PencilKit
import XCTest

@testable import Markdraw

@MainActor
final class NoteWorkspaceTests: XCTestCase {
    private var directory: URL!
    private var storage: NoteWorkspaceStorage!
    private var defaultsName: String!
    private var diagnostics: DiagnosticCapture!

    private var library: NoteLibrary {
        storage.library
    }

    override func setUp() async throws {
        diagnostics = DiagnosticCapture()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defaultsName = directory.lastPathComponent
        storage = NoteWorkspaceStorage(
            library: NoteLibrary(
                rootURL: directory.appendingPathComponent("Notes", isDirectory: true),
                moveToTrash: { [directory] url in
                    try FileManager.default.moveItem(
                        at: url,
                        to: directory!.appendingPathComponent("Trashed \(url.lastPathComponent)")
                    )
                }
            ),
            versions: NoteVersionStore(rootURL: directory.appendingPathComponent("Versions", isDirectory: true)),
            legacyNoteURL: directory.appendingPathComponent("Current.markdrawnote"),
            defaults: try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        )
    }

    override func tearDown() async throws {
        diagnostics.attach(to: self)
        attachPersistenceManifest(for: directory, to: self)
        storage.defaults.removePersistentDomain(forName: defaultsName)
        try FileManager.default.removeItem(at: directory)
        directory = nil
        storage = nil
        defaultsName = nil
        diagnostics = nil
    }

    // MARK: - Launch

    func testTheAppLooksWhereEarlierVersionsKeptTheirNote() throws {
        let applicationSupport = try XCTUnwrap(
            NSSearchPathForDirectoriesInDomains(.applicationSupportDirectory, .userDomainMask, true).first
        )
        let documents = try XCTUnwrap(
            NSSearchPathForDirectoriesInDomains(.documentDirectory, .userDomainMask, true).first
        )

        XCTAssertEqual(
            NoteWorkspaceStorage.live.legacyNoteURL.path,
            "\(applicationSupport)/Markdraw/Current.markdrawnote"
        )
        XCTAssertEqual(NoteWorkspaceStorage.live.library.rootURL.path, "\(documents)/Notes")
        XCTAssertEqual(NoteWorkspaceStorage.live.versions.rootURL.path, "\(applicationSupport)/Markdraw/Versions")
    }

    func testANewInstallOpensAStarterNote() throws {
        let workspace = makeWorkspace()

        let openNote = try XCTUnwrap(workspace.openNote)
        XCTAssertEqual(openNote.path.string, "Untitled Note.markdrawnote")
        XCTAssertEqual(openNote.session.document.title, "Untitled Note")
        XCTAssertEqual(workspace.selection, openNote.path)
        XCTAssertEqual(workspace.contents.allNotes.map(\.path), [openNote.path])
        XCTAssertNil(workspace.problem)
    }

    func testTheExistingNoteIsOpenAfterAnUpdate() throws {
        let archive = NoteArchive(document: note("My only note"))
        try saveNoteArchive(archive, to: storage.legacyNoteURL)

        let workspace = makeWorkspace()

        XCTAssertEqual(workspace.openNote?.path.string, "My only note.markdrawnote")
        XCTAssertEqual(workspace.openNote?.session.archive, archive)
        XCTAssertNil(workspace.openNote?.session.statusMessage)
        XCTAssertEqual(workspace.contents.allNotes.count, 1)
    }

    func testADamagedExistingNoteIsReportedOnTheNewOne() throws {
        try Data("damaged".utf8).write(to: storage.legacyNoteURL)

        let workspace = makeWorkspace()

        XCTAssertEqual(
            workspace.openNote?.session.statusMessage?.hasPrefix("Recovered from an unreadable note."),
            true
        )
    }

    func testLaunchReopensTheNoteThatWasOpen() async throws {
        let work = try addFolder("Work")
        let first = try addNote("First", to: work)
        let second = try addNote("Second")
        let workspace = makeWorkspace()
        await workspace.open(second)
        await workspace.open(first)
        await workspace.move(work, to: try addFolder("Archive"))

        let relaunched = makeWorkspace()

        XCTAssertEqual(relaunched.openNote?.path.string, "Archive/Work/First.markdrawnote")
        XCTAssertEqual(relaunched.expandedFolders.map(\.string).sorted(), ["Archive", "Archive/Work"])
    }

    func testLaunchSkipsANoteThatCannotBeRead() async throws {
        let damaged = try addNote("Damaged")
        let readable = try addNote("Readable")
        await makeWorkspace().open(damaged)
        let damagedData = Data("damaged".utf8)
        try damagedData.write(to: library.url(for: damaged))

        let relaunched = makeWorkspace()

        XCTAssertEqual(relaunched.openNote?.path, readable)
        XCTAssertEqual(try Data(contentsOf: library.url(for: damaged)), damagedData)
        XCTAssertEqual(diagnostics.events.last(where: { $0.code == .libraryActionFailed })?.publicFields, ["action": "open"])
    }

    func testLaunchWithAnEmptyLibraryOpensNothing() async throws {
        let workspace = makeWorkspace()
        await workspace.delete(try XCTUnwrap(workspace.openNote?.path))

        let relaunched = makeWorkspace()

        XCTAssertNil(relaunched.openNote)
        XCTAssertEqual(relaunched.contents.allNotes, [])
        XCTAssertNil(relaunched.problem)
    }

    func testNotesToReopenStartsWithTheLastOpenThenTheMostRecent() {
        let notes = [("Old", 1), ("New", 3), ("Last", 2)].map { name, time in
            LibraryNote(path: LibraryPath(string: name), modifiedAt: Date(timeIntervalSince1970: time))
        }
        let contents = LibraryFolder(path: .root, folders: [], notes: notes)

        XCTAssertEqual(
            notesToReopen(in: contents, lastOpenPath: LibraryPath(string: "Last")).map(\.path.string),
            ["Last", "New", "Old"]
        )
        XCTAssertEqual(
            notesToReopen(in: contents, lastOpenPath: LibraryPath(string: "Gone")).map(\.path.string),
            ["New", "Last", "Old"]
        )
    }

    // MARK: - Switching notes

    func testOpeningAnotherNoteSavesTheFirstOne() async throws {
        let first = try addNote("First")
        let second = try addNote("Second")
        let workspace = makeWorkspace()
        await workspace.open(first)
        try type("Written just before switching", in: workspace)

        await workspace.open(second)

        XCTAssertEqual(workspace.openNote?.session.document.title, "Second")
        XCTAssertEqual(try text(at: first), "Written just before switching")
        XCTAssertEqual(try text(at: second), "")
    }

    func testASaveThatArrivesAfterSwitchingIsNotAFailure() async throws {
        let first = try addNote("First")
        let second = try addNote("Second")
        let workspace = makeWorkspace()
        await workspace.open(first)
        let session = try XCTUnwrap(workspace.openNote?.session)
        try type("Written just before switching", in: workspace)

        await workspace.open(second)
        let outcome = await session.saveNow(trigger: .background)

        XCTAssertEqual(outcome, .saved(.skippedDuplicate))
        XCTAssertFalse(diagnostics.events.contains { $0.code == .saveFailed })
        XCTAssertEqual(try text(at: first), "Written just before switching")
    }

    func testLookingAtNotesLeavesTheirFilesAlone() async throws {
        let first = try addNote("First")
        let second = try addNote("Second")
        let workspace = makeWorkspace()
        let fileNumbers = try [first, second].map(fileNumber)

        await workspace.open(first)
        await workspace.open(second)
        await workspace.refresh()
        await workspace.open(first)

        XCTAssertEqual(try [first, second].map(fileNumber), fileNumbers)
    }

    func testOnlyTheLastOfSeveralPicksOpens() async throws {
        let paths = try (1...5).map { try addNote("Note \($0)") }
        let workspace = makeWorkspace()
        await workspace.open(paths[0])
        let loadedBefore = diagnostics.events.count(where: { $0.code == .noteLoaded })

        paths.dropLast().forEach(workspace.select)
        await workspace.open(try XCTUnwrap(paths.last))
        await workspace.refresh()

        XCTAssertEqual(workspace.openNote?.path, paths.last)
        XCTAssertEqual(workspace.selection, paths.last)
        XCTAssertEqual(diagnostics.events.count(where: { $0.code == .noteLoaded }) - loadedBefore, 1)
    }

    func testGoingBackToTheListKeepsTheNoteOpen() async throws {
        let workspace = makeWorkspace()
        let path = try XCTUnwrap(workspace.openNote?.path)

        workspace.select(nil)
        await Task.yield()
        await workspace.refresh()

        XCTAssertNil(workspace.selection)
        XCTAssertEqual(workspace.openNote?.path, path)
    }

    func testANoteThatCannotBeOpenedLeavesTheCurrentOneInPlace() async throws {
        let current = try addNote("Current")
        let damaged = try addNote("Damaged")
        let workspace = makeWorkspace()
        await workspace.open(current)
        try Data("damaged".utf8).write(to: library.url(for: damaged))

        await workspace.open(damaged)

        XCTAssertEqual(workspace.openNote?.path, current)
        XCTAssertEqual(workspace.selection, current)
        XCTAssertEqual(workspace.problem?.title, "The note couldn’t be opened")
    }

    func testANoteThatCannotBeSavedStaysOpenWithItsChanges() async throws {
        let first = try addNote("First")
        let second = try addNote("Second")
        let workspace = makeWorkspace()
        await workspace.open(first)
        try type("Not on disk yet", in: workspace)
        try setLibraryIsWritable(false)
        defer { try? setLibraryIsWritable(true) }

        await workspace.open(second)

        XCTAssertEqual(workspace.openNote?.path, first)
        XCTAssertEqual(workspace.selection, first)
        XCTAssertEqual(workspace.openNote?.session.document.page.markdown, "Not on disk yet")
        XCTAssertNotNil(workspace.problem)

        try setLibraryIsWritable(true)
        await workspace.open(second)

        XCTAssertEqual(workspace.openNote?.path, second)
        XCTAssertEqual(try text(at: first), "Not on disk yet")
    }

    // MARK: - Titles and file names

    func testChangingTheTitleRenamesTheFile() async throws {
        let work = try addFolder("Work")
        let path = try addNote("Plan", to: work)
        let workspace = makeWorkspace()
        await workspace.open(path)
        let session = try XCTUnwrap(workspace.openNote?.session)

        session.rename("Roadmap: 2027")
        let outcome = await session.saveNow()

        XCTAssertEqual(outcome, .saved(.written))
        XCTAssertEqual(workspace.openNote?.path.string, "Work/Roadmap- 2027.markdrawnote")
        XCTAssertEqual(workspace.selection, workspace.openNote?.path)
        XCTAssertEqual(workspace.contents.allNotes.map(\.name), ["Roadmap- 2027"])
        XCTAssertEqual(session.document.title, "Roadmap: 2027")
        XCTAssertEqual(makeWorkspace().openNote?.session.document.title, "Roadmap: 2027")
    }

    func testAutosaveRenamesTheFileToo() async throws {
        let path = try addNote("Plan")
        let workspace = makeWorkspace()
        await workspace.open(path)

        workspace.openNote?.session.rename("Roadmap")
        await diagnostics.wait(for: .saveFinished)

        XCTAssertEqual(workspace.contents.allNotes.map(\.name), ["Roadmap"])
    }

    func testATitleThatIsTakenKeepsBothNotes() async throws {
        let taken = try addNote("Plan")
        let path = try addNote("Draft")
        let workspace = makeWorkspace()
        await workspace.open(path)
        let session = try XCTUnwrap(workspace.openNote?.session)
        try type("The draft", in: workspace)

        session.rename("Plan")
        await session.saveNow()

        XCTAssertEqual(workspace.contents.notes.map(\.name), ["Plan", "Plan 2"])
        XCTAssertEqual(session.document.title, "Plan", "The title mustn't change under someone who is typing it")
        XCTAssertEqual(try text(at: taken), "")
        XCTAssertEqual(try text(at: LibraryPath(string: "Plan 2.markdrawnote")), "The draft")
    }

    func testRenamingTheOpenNoteInTheSidebarChangesItsTitle() async throws {
        _ = try addNote("Taken")
        let path = try addNote("Plan")
        let workspace = makeWorkspace()
        await workspace.open(path)
        let session = try XCTUnwrap(workspace.openNote?.session)
        try type("Kept", in: workspace)

        await workspace.rename(path, to: "This/That")
        XCTAssertEqual(session.document.title, "This/That")
        XCTAssertEqual(workspace.openNote?.path.string, "This-That.markdrawnote")

        await workspace.rename(try XCTUnwrap(workspace.openNote?.path), to: "Taken")
        XCTAssertEqual(session.document.title, "Taken 2")
        await session.saveNow()

        XCTAssertEqual(workspace.contents.notes.map(\.name), ["Taken", "Taken 2"])
        XCTAssertEqual(try text(at: LibraryPath(string: "Taken 2.markdrawnote")), "Kept")
    }

    func testRenamingAnotherNoteLeavesTheOpenOneAlone() async throws {
        let other = try addNote("Other")
        let path = try addNote("Plan")
        let workspace = makeWorkspace()
        await workspace.open(path)

        await workspace.rename(other, to: "Renamed")

        XCTAssertEqual(workspace.openNote?.path, path)
        XCTAssertEqual(workspace.openNote?.session.document.title, "Plan")
        XCTAssertEqual(try library.loadNote(at: LibraryPath(string: "Renamed.markdrawnote")).document.title, "Renamed")
    }

    // MARK: - Folders

    func testTheOpenNoteKeepsSavingAfterTheFoldersAroundItChange() async throws {
        let work = try addFolder("Work")
        let clients = try addFolder("Clients", to: work)
        let archive = try addFolder("Archive")
        let path = try addNote("Plan", to: clients)
        let workspace = makeWorkspace()
        await workspace.open(path)

        await workspace.rename(clients, to: "Customers")
        try type("After the rename", in: workspace)
        await workspace.move(work, to: archive)
        await workspace.openNote?.session.saveNow()

        let moved = LibraryPath(string: "Archive/Work/Customers/Plan.markdrawnote")
        XCTAssertEqual(workspace.openNote?.path, moved)
        XCTAssertEqual(workspace.selection, moved)
        XCTAssertEqual(workspace.contents.allNotes.map(\.path), [moved])
        XCTAssertEqual(
            workspace.contents.allFolders.map(\.path.string),
            ["Archive", "Archive/Work", "Archive/Work/Customers"]
        )
        XCTAssertEqual(
            workspace.expandedFolders.map(\.string).sorted(),
            ["Archive", "Archive/Work", "Archive/Work/Customers"]
        )
        XCTAssertEqual(try text(at: moved), "After the rename")
    }

    func testMovingKeepsATitleThatWasJustTyped() async throws {
        let work = try addFolder("Work")
        let path = try addNote("Old", to: .root)
        let workspace = makeWorkspace()
        await workspace.open(path)
        workspace.openNote?.session.rename("New")

        await workspace.move(path, to: work)

        XCTAssertEqual(workspace.openNote?.path.string, "Work/New.markdrawnote")
        XCTAssertEqual(workspace.openNote?.session.document.title, "New")
        XCTAssertEqual(workspace.contents.allNotes.count, 1)
    }

    func testSavesNeverLeaveACopyBehindWhileTheFolderChanges() async throws {
        let path = try addNote("Plan", to: try addFolder("Folder"))
        let workspace = makeWorkspace()
        await workspace.open(path)
        let session = try XCTUnwrap(workspace.openNote?.session)

        for round in 1...20 {
            let folder = try XCTUnwrap(workspace.openNote?.path.parent)
            session.rename("Plan \(round)")
            async let save = session.saveNow()
            async let rename: Void = workspace.rename(folder, to: "Folder \(round)")
            _ = await (save, rename)
        }

        XCTAssertNil(workspace.problem)
        XCTAssertEqual(workspace.openNote?.path.string, "Folder 20/Plan 20.markdrawnote")
        XCTAssertEqual(try library.contents().allNotes.map(\.path), [workspace.openNote?.path])
        XCTAssertEqual(try library.contents().allFolders.count, 1)
    }

    func testNewNotesGoNextToTheOpenOne() async throws {
        let work = try addFolder("Work")
        let home = try addFolder("Home")
        let workspace = makeWorkspace()
        await workspace.open(try addNote("Plan", to: work))

        await workspace.addNote()
        XCTAssertEqual(workspace.openNote?.path.string, "Work/Untitled Note.markdrawnote")
        XCTAssertEqual(workspace.openNote?.session.document.title, "")

        await workspace.addNote(to: home)
        XCTAssertEqual(workspace.openNote?.path.string, "Home/Untitled Note.markdrawnote")
        XCTAssertEqual(workspace.selection, workspace.openNote?.path)
        XCTAssertTrue(workspace.expandedFolders.contains(home))
    }

    func testANewFolderShowsUpInsideItsParent() async throws {
        let work = try addFolder("Work")
        let workspace = makeWorkspace()

        await workspace.addFolder(named: "Clients", to: work)

        XCTAssertEqual(workspace.contents.allFolders.map(\.path.string), ["Work", "Work/Clients"])
        XCTAssertTrue(workspace.expandedFolders.contains(work))
    }

    func testAFailedMoveIsReported() async throws {
        let work = try addFolder("Work")
        let workspace = makeWorkspace()

        await workspace.move(work, to: work)

        XCTAssertEqual(
            workspace.problem,
            LibraryProblem(
                title: "The item couldn’t be moved",
                message: "A folder can’t be moved into itself."
            )
        )
        XCTAssertEqual(workspace.contents.allFolders.map(\.path), [work])
    }

    // MARK: - Deleting

    func testADeletedNoteStaysDeletedWithItsLastChanges() async throws {
        let path = try addNote("Plan")
        let workspace = makeWorkspace()
        await workspace.open(path)
        let session = try XCTUnwrap(workspace.openNote?.session)
        try type("Written just before deleting", in: workspace)

        await workspace.delete(path)
        session.rename("Back again")
        await session.saveNow()

        XCTAssertNil(workspace.openNote)
        XCTAssertNil(workspace.selection)
        XCTAssertEqual(try library.contents().allNotes, [])
        let trashed = try loadNoteArchive(
            from: directory.appendingPathComponent("Trashed Plan.markdrawnote")
        )
        XCTAssertEqual(trashed.document.page.markdown, "Written just before deleting")
    }

    func testDeletingAFolderClosesTheNoteInsideIt() async throws {
        let work = try addFolder("Work")
        let path = try addNote("Plan", to: work)
        let kept = try addNote("Kept")
        let workspace = makeWorkspace()
        await workspace.open(path)

        await workspace.delete(work)

        XCTAssertNil(workspace.openNote)
        XCTAssertEqual(workspace.contents.allFolders, [])
        XCTAssertEqual(workspace.contents.allNotes.map(\.path), [kept])
        XCTAssertEqual(workspace.expandedFolders, [])
    }

    func testDeletingAnotherNoteKeepsTheOpenOne() async throws {
        let path = try addNote("Plan")
        let other = try addNote("Other")
        let workspace = makeWorkspace()
        await workspace.open(path)

        await workspace.delete(other)

        XCTAssertEqual(workspace.openNote?.path, path)
        XCTAssertEqual(workspace.contents.allNotes.map(\.path), [path])
    }

    // MARK: - Changes made in Files

    func testRefreshPicksUpWhatChangedInFiles() async throws {
        let path = try addNote("Plan")
        let workspace = makeWorkspace()
        await workspace.open(path)
        let added = try addNote("Added", to: try addFolder("Work"))
        try FileManager.default.removeItem(at: library.url(for: path))

        await workspace.refresh()

        XCTAssertNil(workspace.openNote, "The open note is gone")
        XCTAssertEqual(workspace.contents.allNotes.map(\.path), [added])
    }

    func testRefreshKeepsChangesThatWereNotSavedYet() async throws {
        let path = try addNote("Plan")
        let workspace = makeWorkspace()
        await workspace.open(path)
        try type("Only in memory", in: workspace)
        try FileManager.default.removeItem(at: library.url(for: path))

        await workspace.refresh()

        XCTAssertEqual(workspace.openNote?.path, path)
        XCTAssertEqual(try text(at: path), "Only in memory")
    }

    // MARK: - Files from other apps

    func testAFileFromTheLibraryOpensWhereItIs() async throws {
        let path = try addNote("Plan", to: try addFolder("Work"))
        let workspace = makeWorkspace()
        await workspace.open(try addNote("Other"))

        await workspace.openFile(at: library.url(for: path))

        XCTAssertEqual(workspace.openNote?.path, path)
        XCTAssertEqual(try library.contents().allNotes.count, 2)
    }

    func testANoteFromAnotherAppIsAddedToTheLibrary() async throws {
        let workspace = makeWorkspace()
        let current = try XCTUnwrap(workspace.openNote?.path)
        let document = note("From a friend")
        let url = directory.appendingPathComponent("Attachment.markdrawnote")
        try saveNoteArchive(NoteArchive(document: document), to: url)

        await workspace.openFile(at: url)

        XCTAssertEqual(workspace.openNote?.session.document, document)
        XCTAssertEqual(workspace.openNote?.path.string, "From a friend.markdrawnote")
        XCTAssertTrue(workspace.contents.notes.map(\.path).contains(current))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(diagnostics.events.last(where: { $0.code == .importCompleted })?.publicFields["action"], "add-note")
    }

    func testADrawingFromAnotherAppJoinsTheOpenNote() async throws {
        let workspace = makeWorkspace()
        let session = try XCTUnwrap(workspace.openNote?.session)
        let url = directory.appendingPathComponent("Map.markdraw")
        try makeTestDrawing().dataRepresentation().write(to: url)

        await workspace.openFile(at: url)

        XCTAssertEqual(session.document.page.ink?.anchors.count, 1)
        XCTAssertEqual(workspace.contents.allNotes.count, 1)
    }

    func testADrawingKeptInTheLibraryJoinsTheOpenNoteToo() async throws {
        let workspace = makeWorkspace()
        let session = try XCTUnwrap(workspace.openNote?.session)
        let url = library.rootURL.appendingPathComponent("Map.markdraw")
        try makeTestDrawing().dataRepresentation().write(to: url)

        await workspace.openFile(at: url)

        XCTAssertNil(workspace.problem)
        XCTAssertEqual(session.document.page.ink?.anchors.count, 1)
    }

    func testADrawingBecomesANoteWhenNothingIsOpen() async throws {
        let workspace = makeWorkspace()
        await workspace.delete(try XCTUnwrap(workspace.openNote?.path))
        let url = directory.appendingPathComponent("Map.markdraw")
        try makeTestDrawing().dataRepresentation().write(to: url)

        await workspace.openFile(at: url)

        let ink = try XCTUnwrap(workspace.openNote?.session.document.page.ink)
        XCTAssertEqual(try PKDrawing(data: ink.drawingData).strokes.count, 1)
    }

    func testAFileThatCannotBeReadIsReported() async throws {
        let workspace = makeWorkspace()
        let openNoteID = workspace.openNote?.id
        let url = directory.appendingPathComponent("Damaged.markdrawnote")
        try Data("damaged".utf8).write(to: url)

        await workspace.openFile(at: url)

        XCTAssertEqual(workspace.problem?.title, "The file couldn’t be imported")
        XCTAssertEqual(workspace.openNote?.id, openNoteID)
        XCTAssertEqual(workspace.contents.allNotes.count, 1)
    }

    // MARK: - Diagnostics

    func testDiagnosticsNeverNameNotesOrFolders() async throws {
        let secret = "Secret merger"
        let folder = try addFolder(secret)
        let workspace = makeWorkspace()
        await workspace.addNote(note(secret), to: folder)
        await workspace.rename(try XCTUnwrap(workspace.openNote?.path), to: "\(secret) 2")
        await workspace.move(folder, to: folder)
        await workspace.open(LibraryPath(string: "\(secret)/Gone.markdrawnote"))
        await workspace.delete(folder)

        let codes = Set(diagnostics.events.map(\.code))
        XCTAssertTrue(codes.isSuperset(of: [.libraryLoaded, .libraryChanged, .libraryActionFailed]))
        for event in diagnostics.events {
            XCTAssertFalse(diagnosticDescriptor(for: event).publicSummary.contains(secret))
        }
        let libraryEvents = diagnostics.events.filter {
            [.libraryLoaded, .libraryChanged, .libraryActionFailed].contains($0.code)
        }
        for event in libraryEvents {
            let publicSummary = diagnosticDescriptor(for: event).publicSummary
            for (key, value) in event.publicFields {
                XCTAssertTrue(publicSummary.contains("\(key)=\(value)"), "\(key)=\(value) isn't allowed to be public")
            }
        }
    }

    // MARK: - Helpers

    private func makeWorkspace() -> NoteWorkspace {
        NoteWorkspace(storage: storage, diagnostics: diagnostics.sink)
    }

    private func note(_ title: String) -> NoteDocument {
        makeStarterNote(title: title, now: Date(timeIntervalSince1970: 100))
    }

    private func addNote(_ title: String, to folder: LibraryPath = .root) throws -> LibraryPath {
        try FileManager.default.createDirectory(at: library.rootURL, withIntermediateDirectories: true)
        return try library.addNote(note(title), to: folder)
    }

    private func addFolder(_ name: String, to folder: LibraryPath = .root) throws -> LibraryPath {
        try FileManager.default.createDirectory(at: library.rootURL, withIntermediateDirectories: true)
        return try library.addFolder(named: name, to: folder)
    }

    private func type(_ text: String, in workspace: NoteWorkspace) throws {
        let session = try XCTUnwrap(workspace.openNote?.session)
        session.updatePage(NotePage(markdown: text))
    }

    private func text(at path: LibraryPath) throws -> String {
        try library.loadNote(at: path).document.page.markdown
    }

    /// Changes whenever a file is written again, because saving replaces the file.
    private func fileNumber(at path: LibraryPath) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: library.url(for: path).path)
        return try XCTUnwrap(attributes[.systemFileNumber] as? Int)
    }

    private func setLibraryIsWritable(_ isWritable: Bool) throws {
        try FileManager.default.setAttributes(
            [.posixPermissions: isWritable ? 0o755 : 0o555],
            ofItemAtPath: library.rootURL.path
        )
    }
}
