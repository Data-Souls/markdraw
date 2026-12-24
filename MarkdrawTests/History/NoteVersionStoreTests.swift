import PencilKit
import XCTest

@testable import Markdraw

final class NoteVersionStoreTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_027_200)
    private let day = 24 * 3_600.0
    private let plan = LibraryPath(string: "Work/Plan.markdrawnote")

    private var directory: URL!
    private var store: NoteVersionStore!
    private var library: NoteLibrary!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        store = NoteVersionStore(rootURL: directory.appendingPathComponent("Versions", isDirectory: true))
        library = NoteLibrary(rootURL: directory.appendingPathComponent("Notes", isDirectory: true))
        _ = try library.contents()
    }

    override func tearDownWithError() throws {
        attachPersistenceManifest(for: directory, to: self)
        try FileManager.default.removeItem(at: directory)
        directory = nil
        store = nil
        library = nil
    }

    // MARK: - Versions

    func testAVersionIsTheWholeNote() throws {
        let ink = NoteInk(drawingData: makeTestDrawing().dataRepresentation(), anchors: [.page])
        let note = makeStarterNote(title: "Trip", now: now, page: NotePage(markdown: "# Two words", ink: ink))

        let version = try XCTUnwrap(store.keep(note, as: .automatic, at: plan, now: now + 90))

        XCTAssertEqual(try store.document(of: version.id, ofNote: note.id), note)
        XCTAssertEqual(try store.versions(ofNote: note.id), [version])
        XCTAssertEqual(version.kind, .automatic)
        XCTAssertEqual(version.date, now, "That is when the note became like this")
        XCTAssertEqual(version.title, "Trip")
        XCTAssertEqual(version.wordCount, 2)
        XCTAssertEqual(version.strokeCount, 1)
        XCTAssertGreaterThan(version.byteCount, ink.drawingData.count)
    }

    func testEveryNoteHasItsOwnVersions() throws {
        let first = makeNote("First")
        let second = makeNote("Second")
        try store.keep(first, as: .automatic, at: plan)

        XCTAssertEqual(try store.versions(ofNote: first.id).count, 1)
        XCTAssertEqual(try store.versions(ofNote: second.id), [])
    }

    func testTheSameNoteIsOnlyKeptAgainAsASnapshot() throws {
        let note = makeNote("Text")
        let snapshot = try XCTUnwrap(store.keep(note, as: .snapshot, named: "Draft", at: plan, now: now + 60))

        XCTAssertNil(try store.keep(note, as: .automatic, at: plan))
        XCTAssertNil(try store.keep(note, as: .beforeRestore, at: plan))
        let changedAndChangedBack = makeNote("Text", id: note.id, at: note.updatedAt + 600)
        XCTAssertNil(try store.keep(changedAndChangedBack, as: .automatic, at: plan))
        XCTAssertEqual(try store.versions(ofNote: note.id), [snapshot])
        XCTAssertEqual(snapshot.name, "Draft")
        XCTAssertEqual(snapshot.date, now + 60)

        XCTAssertNotNil(try store.keep(note, as: .snapshot, at: plan, now: now + 120))
        XCTAssertEqual(try store.versions(ofNote: note.id).count, 2)
    }

    func testAnEmptyPageIsOnlyKeptAsASnapshot() throws {
        let note = makeNote("")

        XCTAssertNil(try store.keep(note, as: .beforeImport, at: plan))
        XCTAssertNotNil(try store.keep(note, as: .snapshot, at: plan))
    }

    func testVersionsWithoutAPlaceInTheListLeaveTheDiskToo() throws {
        let id = UUID()
        for minute in 0..<30 {
            let note = makeNote("Text \(minute)", id: id, at: now + Double(minute) * 60)
            try store.keep(note, as: .automatic, at: plan, now: now + Double(minute) * 60)
        }
        XCTAssertEqual(try versionFiles(of: id).count, 30)

        try store.keep(makeNote("Later", id: id, at: now + 7_200), as: .automatic, at: plan, now: now + 7_200)

        let versions = try store.versions(ofNote: id)
        XCTAssertEqual(versions.map(\.date), [540, 1_140, 1_740, 7_200].map { now + $0 })
        XCTAssertEqual(try versionFiles(of: id), Set(versions.map { "\($0.id.uuidString).markdrawnote" }))
    }

    func testAVersionWithANameIsASnapshot() throws {
        let note = makeNote("Text")
        let version = try XCTUnwrap(store.keep(note, as: .automatic, at: plan))

        try store.rename(version.id, ofNote: note.id, to: "Sent to Ana")

        let renamed = try XCTUnwrap(store.versions(ofNote: note.id).first)
        XCTAssertEqual(renamed.id, version.id)
        XCTAssertEqual(renamed.kind, .snapshot)
        XCTAssertEqual(renamed.name, "Sent to Ana")
        XCTAssertEqual(renamed.date, version.date)
    }

    func testDeletingAVersionRemovesItsFile() throws {
        let note = makeNote("Text")
        let kept = try XCTUnwrap(store.keep(note, as: .snapshot, at: plan))
        let deleted = try XCTUnwrap(store.keep(note, as: .snapshot, at: plan))

        try store.delete(deleted.id, ofNote: note.id)

        XCTAssertEqual(try store.versions(ofNote: note.id), [kept])
        XCTAssertEqual(try versionFiles(of: note.id), ["\(kept.id.uuidString).markdrawnote"])
        XCTAssertThrowsError(try store.document(of: deleted.id, ofNote: note.id))
    }

    func testADamagedListIsMadeAgainFromTheVersions() throws {
        let id = UUID()
        let notes = [makeNote("First", id: id, at: now), makeNote("Second", id: id, at: now + 60)]
        let versions = try notes.map { try XCTUnwrap(store.keep($0, as: .automatic, at: plan, now: now + 60)) }
        try Data("damaged".utf8).write(to: folder(of: id).appendingPathComponent("Versions.plist"))

        let recovered = try store.versions(ofNote: id)

        XCTAssertEqual(recovered.map(\.id), versions.map(\.id))
        XCTAssertEqual(recovered.map(\.date), versions.map(\.date))
        XCTAssertEqual(recovered.map(\.kind), [.snapshot, .snapshot], "None of them may be left out later")

        try store.delete(versions[0].id, ofNote: id)
        XCTAssertEqual(try store.versions(ofNote: id).map(\.id), [versions[1].id])
    }

    func testADamagedVersionLeavesTheOthersAlone() throws {
        let id = UUID()
        let first = try XCTUnwrap(store.keep(makeNote("First", id: id), as: .snapshot, at: plan))
        let second = try XCTUnwrap(store.keep(makeNote("Second", id: id), as: .snapshot, at: plan))
        try Data("damaged".utf8).write(to: folder(of: id).appendingPathComponent("\(second.id.uuidString).markdrawnote"))

        XCTAssertThrowsError(try store.document(of: second.id, ofNote: id))
        XCTAssertEqual(try store.document(of: first.id, ofNote: id).page.markdown, "First")
        XCTAssertNotNil(try store.keep(makeNote("Third", id: id), as: .automatic, at: plan))
    }

    // MARK: - Copies

    func testACopyOfANoteIsToldApartFromTheOriginal() throws {
        let note = makeNote("Text")
        let original = try library.addNote(note, to: .root)
        XCTAssertFalse(try store.isCopy(note.id, at: original, in: library), "It has no versions yet")
        try store.keep(note, as: .automatic, at: original)
        let copy = try library.addNote(note, to: .root)

        XCTAssertTrue(try store.isCopy(note.id, at: copy, in: library))
        XCTAssertFalse(try store.isCopy(note.id, at: original, in: library))
        XCTAssertFalse(try store.isCopy(UUID(), at: copy, in: library))
    }

    func testANoteThatWasRenamedInFilesIsNotACopy() throws {
        let note = makeNote("Text")
        let oldPath = try library.addNote(note, to: .root)
        try store.keep(note, as: .automatic, at: oldPath)
        let newPath = try library.rename(oldPath, to: "Another name")
        XCTAssertFalse(try store.isCopy(note.id, at: newPath, in: library))

        try saveNoteArchive(NoteArchive(document: makeNote("Another note")), to: library.url(for: oldPath))
        XCTAssertFalse(try store.isCopy(note.id, at: newPath, in: library))
    }

    func testVersionsFollowTheNoteToAnotherPlace() throws {
        let work = try library.addFolder(named: "Work", to: .root)
        let note = makeNote("Text")
        let path = try library.addNote(note, to: work)
        try store.keep(note, as: .automatic, at: path)

        let archive = try library.rename(work, to: "Archive")
        try store.follow(work, to: archive)
        let copy = try library.addNote(note, to: .root)

        XCTAssertTrue(try store.isCopy(note.id, at: copy, in: library))
        XCTAssertFalse(try store.isCopy(note.id, at: archive.appending(path.name), in: library))
    }

    // MARK: - Deleted notes

    func testVersionsOfADeletedNoteAreRemovedAfterAMonth() throws {
        let note = makeNote("Text")
        let path = try library.addNote(note, to: .root)
        let kept = makeNote("Kept")
        try store.keep(kept, as: .automatic, at: try library.addNote(kept, to: .root))
        try store.keep(note, as: .snapshot, at: path)
        try FileManager.default.removeItem(at: library.url(for: path))
        try store.follow(path, to: nil, now: now)
        // Another note with the same name has nothing to do with it.
        _ = try library.addNote(makeNote("Another note"), to: .root)

        XCTAssertEqual(try store.removeVersionsOfDeletedNotes(from: library, now: now + 30 * day), 0)
        XCTAssertEqual(try store.versions(ofNote: note.id).count, 1)

        XCTAssertEqual(try store.removeVersionsOfDeletedNotes(from: library, now: now + 31 * day), 1)
        XCTAssertEqual(try store.versions(ofNote: note.id), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder(of: note.id).path))
        XCTAssertEqual(try store.versions(ofNote: kept.id).count, 1)
    }

    func testANoteThatWasDeletedInFilesIsNoticed() throws {
        let note = makeNote("Text")
        let path = try library.addNote(note, to: .root)
        try store.keep(note, as: .automatic, at: path)
        try FileManager.default.removeItem(at: library.url(for: path))

        XCTAssertEqual(try store.removeVersionsOfDeletedNotes(from: library, now: now), 0)
        XCTAssertEqual(try store.removeVersionsOfDeletedNotes(from: library, now: now + 29 * day), 0)
        XCTAssertEqual(try store.removeVersionsOfDeletedNotes(from: library, now: now + 31 * day), 1)
    }

    func testANoteFromTheTrashStillHasItsVersions() throws {
        let note = makeNote("Text")
        let path = try library.addNote(note, to: .root)
        try store.keep(note, as: .automatic, at: path)
        try FileManager.default.removeItem(at: library.url(for: path))
        try store.removeVersionsOfDeletedNotes(from: library, now: now)

        XCTAssertEqual(try library.addNote(note, to: .root), path)
        XCTAssertEqual(try store.removeVersionsOfDeletedNotes(from: library, now: now + 31 * day), 0)
        try FileManager.default.removeItem(at: library.url(for: path))

        XCTAssertEqual(
            try store.removeVersionsOfDeletedNotes(from: library, now: now + 32 * day), 0,
            "The month starts again when it is deleted again"
        )
        XCTAssertEqual(try store.versions(ofNote: note.id).count, 1)
    }

    func testANoteThatOnlyHasAnotherNameKeepsItsVersions() throws {
        let note = makeNote("Text")
        let path = try library.addNote(note, to: .root)
        try store.keep(note, as: .automatic, at: path)
        let renamed = try library.rename(path, to: "Renamed in Files")

        XCTAssertEqual(try store.removeVersionsOfDeletedNotes(from: library, now: now), 0)
        XCTAssertEqual(try store.removeVersionsOfDeletedNotes(from: library, now: now + 40 * day), 0)
        XCTAssertEqual(try store.versions(ofNote: note.id).count, 1)

        let copy = try library.addNote(note, to: .root)
        XCTAssertTrue(try store.isCopy(note.id, at: copy, in: library), "Its place is known again")
        XCTAssertFalse(try store.isCopy(note.id, at: renamed, in: library))
    }

    func testNothingIsRemovedWhileANoteCannotBeRead() throws {
        let note = makeNote("Text")
        let path = try library.addNote(note, to: .root)
        try store.keep(note, as: .automatic, at: path)
        let renamed = try library.rename(path, to: "Renamed in Files")
        try store.removeVersionsOfDeletedNotes(from: library, now: now)
        try Data("damaged".utf8).write(to: library.url(for: renamed))

        XCTAssertThrowsError(try store.removeVersionsOfDeletedNotes(from: library, now: now + 40 * day))
        XCTAssertEqual(try store.versions(ofNote: note.id).count, 1)
    }

    func testALibraryWithoutVersionsHasNothingToRemove() throws {
        XCTAssertEqual(try store.removeVersionsOfDeletedNotes(from: library), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.rootURL.path))
    }

    // MARK: - Helpers

    private func makeNote(_ markdown: String, id: UUID = UUID(), at date: Date? = nil) -> NoteDocument {
        makeStarterNote(title: "Plan", now: date ?? now, noteID: id, page: NotePage(markdown: markdown))
    }

    private func folder(of noteID: UUID) -> URL {
        store.rootURL.appendingPathComponent(noteID.uuidString, isDirectory: true)
    }

    private func versionFiles(of noteID: UUID) throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: folder(of: noteID).path).filter { $0 != "Versions.plist" })
    }
}
