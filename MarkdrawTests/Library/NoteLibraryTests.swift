import PencilKit
import XCTest

@testable import Markdraw

final class NoteLibraryTests: XCTestCase {
    private var directory: URL!
    private var library: NoteLibrary!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        library = NoteLibrary(
            rootURL: directory.appendingPathComponent("Notes", isDirectory: true),
            moveToTrash: { try FileManager.default.removeItem(at: $0) }
        )
        _ = try library.contents()
    }

    override func tearDownWithError() throws {
        if let directory {
            attachPersistenceManifest(for: directory, to: self)
            try FileManager.default.removeItem(at: directory)
        }
        directory = nil
        library = nil
    }

    func testContentsCreatesAMissingLibrary() throws {
        try FileManager.default.removeItem(at: library.rootURL)

        let contents = try library.contents()

        XCTAssertEqual(contents, LibraryFolder(path: .root, folders: [], notes: []))
        XCTAssertTrue(FileManager.default.fileExists(atPath: library.rootURL.path))
    }

    func testContentsMirrorsTheFoldersOnDisk() throws {
        let work = try library.addFolder(named: "Work", to: .root)
        let clients = try library.addFolder(named: "Clients", to: work)
        _ = try library.addFolder(named: "Empty", to: .root)
        _ = try library.addNote(note("Plan"), to: clients)
        for title in ["Week 10", "Week 9", "week 1"] {
            _ = try library.addNote(note(title), to: .root)
        }

        let contents = try library.contents()

        XCTAssertEqual(contents.folders.map(\.name), ["Empty", "Work"])
        XCTAssertEqual(contents.notes.map(\.name), ["week 1", "Week 9", "Week 10"])
        XCTAssertEqual(contents.allFolders.map(\.path.string), ["Empty", "Work", "Work/Clients"])
        XCTAssertEqual(
            contents.allNotes.last?.path,
            LibraryPath(components: ["Work", "Clients", "Plan.markdrawnote"])
        )
    }

    func testContentsLeavesOutFilesThatAreNotNotes() throws {
        _ = try library.addNote(note("Plan"), to: .root)
        for name in [".hidden.markdrawnote", "Photo.png", "Sketch.markdraw"] {
            try Data([0]).write(to: library.rootURL.appendingPathComponent(name))
        }

        XCTAssertEqual(try library.contents().notes.map(\.name), ["Plan"])
    }

    func testAddingANoteNamesItsFileAfterTheTitle() throws {
        let document = note("Plan: 1/2")

        let path = try library.addNote(document, to: .root)

        XCTAssertEqual(path.name, "Plan- 1-2.markdrawnote")
        XCTAssertEqual(try library.loadNote(at: path), NoteArchive(document: document))
    }

    func testTakenNamesGetANumberWhateverTheirCase() throws {
        let titles = ["Plan", "plan", "Plan", "", ""]

        let names = try titles.map { try library.addNote(note($0), to: .root).name }
        let folders = try ["Work", "work"].map { try library.addFolder(named: $0, to: .root).name }

        XCTAssertEqual(
            names,
            [
                "Plan.markdrawnote", "plan 2.markdrawnote", "Plan 3.markdrawnote",
                "Untitled Note.markdrawnote", "Untitled Note 2.markdrawnote",
            ]
        )
        XCTAssertEqual(folders, ["Work", "work 2"])
        XCTAssertEqual(try library.contents().notes.count, titles.count)
    }

    func testLongTitlesFitInAFileNameInAnyScript() throws {
        for character in ["a", "é", "한", "ệ", "👩‍👩‍👧‍👦"] {
            let title = String(repeating: character, count: 300)

            let paths = try (0..<2).map { _ in try library.addNote(note(title), to: .root) }

            for path in paths {
                XCTAssertNoThrow(try library.loadNote(at: path), "Character: \(character)")
            }
        }
    }

    func testAddingToAMissingFolderFails() {
        XCTAssertThrowsError(try library.addNote(note("Plan"), to: LibraryPath(string: "Gone")))
        XCTAssertThrowsError(try library.addFolder(named: "Work", to: LibraryPath(string: "Gone")))
    }

    func testANoteRenamedInFilesTakesTheNewNameAsItsTitle() throws {
        let path = try library.addNote(note("Groceries"), to: .root)
        try FileManager.default.moveItem(
            at: library.url(for: path),
            to: library.rootURL.appendingPathComponent("Shopping.markdrawnote")
        )

        let archive = try library.loadNote(at: LibraryPath(string: "Shopping.markdrawnote"))

        XCTAssertEqual(archive.document.title, "Shopping")
    }

    func testRenamingKeepsTheContents() throws {
        let work = try library.addFolder(named: "Work", to: .root)
        let document = note("Plan", page: NotePage(markdown: "Call Ana"))
        let path = try library.addNote(document, to: work)

        let renamedNote = try library.rename(path, to: "Roadmap")
        let renamedFolder = try library.rename(work, to: "Office")

        XCTAssertEqual(renamedNote.string, "Work/Roadmap.markdrawnote")
        XCTAssertEqual(renamedFolder.string, "Office")
        let moved = try library.loadNote(at: LibraryPath(string: "Office/Roadmap.markdrawnote"))
        XCTAssertEqual(moved.document.page, document.page)
        XCTAssertEqual(try library.contents().allNotes.count, 1)
    }

    func testRenamingToATakenNameNeverReplacesTheOtherNote() throws {
        let first = note("First")
        let firstPath = try library.addNote(first, to: .root)
        let secondPath = try library.addNote(note("Second"), to: .root)

        let renamed = try library.rename(secondPath, to: "first")

        XCTAssertEqual(renamed.name, "first 2.markdrawnote")
        XCTAssertEqual(try library.loadNote(at: firstPath).document, first)
    }

    func testRenamingToTheSameNameLeavesTheFileInPlace() throws {
        _ = try library.addNote(note("Plan"), to: .root)
        let second = try library.addNote(note("Plan"), to: .root)

        XCTAssertEqual(try library.rename(second, to: "Plan 2"), second)
        XCTAssertEqual(try library.rename(second, to: "Plan"), second)
        XCTAssertEqual(try library.contents().notes.map(\.name), ["Plan", "Plan 2"])
    }

    func testRenamingCanChangeOnlyTheCase() throws {
        let path = try library.addNote(note("plan"), to: .root)

        let renamed = try library.rename(path, to: "Plan")

        XCTAssertEqual(renamed.name, "Plan.markdrawnote")
        XCTAssertEqual(try library.contents().notes.map(\.name), ["Plan"])
    }

    func testMovingANoteOrFolderIntoAnotherFolder() throws {
        let work = try library.addFolder(named: "Work", to: .root)
        let clients = try library.addFolder(named: "Clients", to: .root)
        let document = note("Plan")
        let path = try library.addNote(document, to: clients)

        let movedFolder = try library.move(clients, to: work)
        let movedNote = try library.move(path.relocated(from: clients, to: movedFolder), to: .root)

        XCTAssertEqual(movedFolder.string, "Work/Clients")
        XCTAssertEqual(movedNote.string, "Plan.markdrawnote")
        XCTAssertEqual(try library.loadNote(at: movedNote).document, document)
        XCTAssertEqual(try library.contents().allFolders.map(\.path.string), ["Work", "Work/Clients"])
    }

    func testMovingOntoATakenNameKeepsBothNotes() throws {
        let work = try library.addFolder(named: "Work", to: .root)
        let existing = note("Plan")
        let existingPath = try library.addNote(existing, to: work)
        let path = try library.addNote(note("Plan"), to: .root)

        let moved = try library.move(path, to: work)

        XCTAssertEqual(moved.string, "Work/Plan 2.markdrawnote")
        XCTAssertEqual(try library.loadNote(at: existingPath).document, existing)
    }

    func testMovingWithinTheSameFolderChangesNothing() throws {
        let path = try library.addNote(note("Plan"), to: .root)

        XCTAssertEqual(try library.move(path, to: .root), path)
        XCTAssertEqual(try library.contents().notes.map(\.path), [path])
    }

    func testAFolderCannotMoveIntoItself() throws {
        let work = try library.addFolder(named: "Work", to: .root)
        let clients = try library.addFolder(named: "Clients", to: work)

        for destination in [work, clients] {
            XCTAssertThrowsError(try library.move(work, to: destination)) { error in
                XCTAssertEqual(error as? NoteLibraryError, .folderMovedIntoItself)
            }
        }
        XCTAssertEqual(try library.contents().allFolders.count, 2)
    }

    func testDeletingRemovesTheItemFromTheLibrary() throws {
        let work = try library.addFolder(named: "Work", to: .root)
        _ = try library.addNote(note("Plan"), to: work)
        let kept = try library.addNote(note("Kept"), to: .root)

        try library.delete(work)

        let contents = try library.contents()
        XCTAssertEqual(contents.folders, [])
        XCTAssertEqual(contents.allNotes.map(\.path), [kept])
    }

    func testPathIsFoundOnlyForItemsInsideTheLibrary() throws {
        let path = LibraryPath(string: "Work/Plan.markdrawnote")

        XCTAssertEqual(library.path(for: library.url(for: path)), path)
        XCTAssertNil(library.path(for: library.rootURL))
        XCTAssertNil(library.path(for: directory.appendingPathComponent("Plan.markdrawnote")))
        XCTAssertNil(library.path(for: directory.appendingPathComponent("Notes 2/Plan.markdrawnote")))
    }

    func testPathIsFoundThroughASymbolicLink() throws {
        let path = try library.addNote(note("Plan"), to: .root)
        let link = directory.appendingPathComponent("Link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: library.rootURL)

        XCTAssertEqual(library.path(for: link.appendingPathComponent(path.name)), path)
    }

    func testANewInstallStartsWithAStarterNote() throws {
        try FileManager.default.removeItem(at: library.rootURL)

        let adopted = try XCTUnwrap(library.adoptLegacyNote(at: legacyNoteURL))

        XCTAssertEqual(adopted.origin, .created)
        XCTAssertEqual(adopted.path.string, "Untitled Note.markdrawnote")
        XCTAssertEqual(try library.contents().notes.map(\.path), [adopted.path])
        XCTAssertNil(try library.adoptLegacyNote(at: legacyNoteURL))
    }

    func testTheExistingNoteMovesIntoTheLibraryOnce() throws {
        try FileManager.default.removeItem(at: library.rootURL)
        let archive = NoteArchive(document: note("My only note"))
        try saveNoteArchive(archive, to: legacyNoteURL)

        let adopted = try XCTUnwrap(library.adoptLegacyNote(at: legacyNoteURL))

        XCTAssertEqual(adopted.origin, .existing)
        XCTAssertEqual(adopted.path.string, "My only note.markdrawnote")
        XCTAssertEqual(try library.loadNote(at: adopted.path), archive)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyNoteURL.path))
        XCTAssertNil(try library.adoptLegacyNote(at: legacyNoteURL))
        XCTAssertEqual(try library.contents().allNotes.count, 1)
    }

    func testAMoveThatWasInterruptedIsFinishedNextTime() throws {
        let archive = NoteArchive(document: note("My only note"))
        try saveNoteArchive(archive, to: legacyNoteURL)
        let other = try library.addNote(note("My only note"), to: .root)

        let adopted = try XCTUnwrap(library.adoptLegacyNote(at: legacyNoteURL))

        XCTAssertEqual(adopted.path.string, "My only note 2.markdrawnote")
        XCTAssertEqual(try library.contents().notes.map(\.path), [other, adopted.path])
    }

    func testTheOlderSingleDrawingStillBecomesANote() throws {
        try FileManager.default.removeItem(at: library.rootURL)
        let drawingURL = directory.appendingPathComponent("Current.markdraw")
        try makeTestDrawing().dataRepresentation().write(to: drawingURL)

        let adopted = try XCTUnwrap(library.adoptLegacyNote(at: legacyNoteURL))

        XCTAssertEqual(adopted.origin, .migratedLegacy)
        let document = try library.loadNote(at: adopted.path).document
        let drawing = try PKDrawing(data: XCTUnwrap(document.page.ink?.drawingData))
        XCTAssertEqual(drawing.strokes.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: drawingURL.path))
    }

    func testAnUnreadableExistingNoteIsKeptAsABackup() throws {
        try FileManager.default.removeItem(at: library.rootURL)
        let damaged = Data("damaged".utf8)
        try damaged.write(to: legacyNoteURL)

        let adopted = try XCTUnwrap(library.adoptLegacyNote(at: legacyNoteURL))

        guard case let .recoveredCorrupt(backupURL) = adopted.origin else {
            return XCTFail("Expected the damaged note to be kept as a backup")
        }
        XCTAssertEqual(try Data(contentsOf: backupURL), damaged)
        XCTAssertNoThrow(try library.loadNote(at: adopted.path))
    }

    /// The only test that uses the real trash, which only exists for items inside Documents.
    func testDeletedItemsGoToTheTrashInDocuments() throws {
        let name = "Trash test \(UUID().uuidString)"
        let url = URL.documentsDirectory.appendingPathComponent(name)
        let trashedURL = URL.documentsDirectory.appendingPathComponent(".Trash").appendingPathComponent(name)
        try Data("Kept".utf8).write(to: url)
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: trashedURL)
        }

        try moveItemToTrash(url)

        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(try Data(contentsOf: trashedURL), Data("Kept".utf8))
    }

    func testAnItemThatCannotBeTrashedStaysAndReportsWhy() throws {
        let url = directory.appendingPathComponent("Outside Documents")
        try Data([0]).write(to: url)

        XCTAssertThrowsError(try moveItemToTrash(url))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    private var legacyNoteURL: URL {
        directory.appendingPathComponent("Current.markdrawnote")
    }

    private func note(_ title: String, page: NotePage = .empty) -> NoteDocument {
        makeStarterNote(title: title, now: Date(timeIntervalSince1970: 100), page: page)
    }
}
