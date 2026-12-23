import PencilKit
import XCTest

@testable import Markdraw

final class NoteArchivePersistenceTests: XCTestCase {
    private var directory: URL!
    private var diagnostics: DiagnosticCapture!

    override func setUpWithError() throws {
        diagnostics = DiagnosticCapture()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let diagnostics {
            diagnostics.attach(to: self)
        }
        if let directory {
            attachPersistenceManifest(for: directory, to: self)
            try FileManager.default.removeItem(at: directory)
        }
        diagnostics = nil
        directory = nil
    }

    func testTextAndInkRoundTripAsABinaryPropertyList() throws {
        let archive = NoteArchive(
            document: NoteDocument(
                id: UUID(),
                title: "Mixed",
                createdAt: Date(timeIntervalSince1970: 10),
                updatedAt: Date(timeIntervalSince1970: 20),
                page: NotePage(
                    markdown: "# Heading",
                    ink: NoteInk(
                        drawingData: makeTestDrawing().dataRepresentation(),
                        anchors: [InkAnchor(offset: 2, lineTop: 112)]
                    )
                )
            )
        )

        let data = try encodeNoteArchive(archive)
        let restored = try decodeNoteArchive(data)

        XCTAssertEqual(String(data: data.prefix(8), encoding: .ascii), "bplist00")
        XCTAssertEqual(restored, archive)
    }

    func testUnsupportedVersionIsRejected() throws {
        let archive = NoteArchive(version: 3, document: makeStarterNote())
        let expectedError = NoteArchiveValidationError.unsupportedVersion(expected: 2, received: 3)

        XCTAssertThrowsError(try encodeNoteArchive(archive)) { error in
            XCTAssertEqual(error as? NoteArchiveValidationError, expectedError)
        }
        // A later version may keep its notes in a completely different way.
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["version": 3, "pages": []] as [String: Any],
            format: .binary,
            options: 0
        )
        XCTAssertThrowsError(try decodeNoteArchive(data)) { error in
            XCTAssertEqual(error as? NoteArchiveValidationError, expectedError)
        }
    }

    func testInvalidPencilKitDataIsRejected() {
        let ink = NoteInk(drawingData: Data([0, 1, 2]), anchors: [.page])
        let document = makeStarterNote(page: NotePage(markdown: "Text", ink: ink))

        XCTAssertThrowsError(try validateNoteDocument(document)) { error in
            XCTAssertEqual(error as? NoteArchiveValidationError, .invalidDrawingData)
        }
    }

    func testMissingArchiveMigratesValidLegacyDrawingAndLeavesItUntouched() throws {
        let noteURL = directory.appendingPathComponent("Current.markdrawnote")
        let legacyURL = directory.appendingPathComponent("Current.markdraw")
        let legacyData = makeTestDrawing().dataRepresentation()
        try legacyData.write(to: legacyURL)

        let result = try loadOrCreateNoteArchive(
            at: noteURL,
            legacyDrawingURL: legacyURL,
            now: Date(timeIntervalSince1970: 100),
            diagnostics: diagnostics.sink
        )

        XCTAssertEqual(result.origin, .migratedLegacy)
        let migratedDrawing = try PKDrawing(
            data: XCTUnwrap(result.archive.document.page.ink?.drawingData)
        )
        let legacyDrawing = try PKDrawing(data: legacyData)
        XCTAssertEqual(migratedDrawing.strokes.count, legacyDrawing.strokes.count)
        XCTAssertEqual(migratedDrawing.bounds.width, legacyDrawing.bounds.width, accuracy: 1)
        XCTAssertEqual(migratedDrawing.bounds.height, legacyDrawing.bounds.height, accuracy: 1)
        XCTAssertGreaterThanOrEqual(migratedDrawing.bounds.minY, PageMetrics.textTop)
        XCTAssertEqual(try Data(contentsOf: legacyURL), legacyData)
        XCTAssertEqual(try loadNoteArchive(from: noteURL), result.archive)
        XCTAssertEqual(diagnostics.events.map(\.code), [.legacyDrawingMigrated])
    }

    func testMissingArchiveWithInvalidLegacyDrawingCreatesStarter() throws {
        let noteURL = directory.appendingPathComponent("Current.markdrawnote")
        let legacyURL = directory.appendingPathComponent("Current.markdraw")
        try Data([0, 1, 2]).write(to: legacyURL)

        let result = try loadOrCreateNoteArchive(
            at: noteURL,
            legacyDrawingURL: legacyURL,
            diagnostics: diagnostics.sink
        )

        XCTAssertEqual(result.origin, .created)
        XCTAssertEqual(result.archive.document.title, "Untitled Note")
        XCTAssertEqual(result.archive.document.page, .empty)
        XCTAssertEqual(
            diagnostics.events.map(\.code),
            [.legacyDrawingRejected, .archiveCreated]
        )
    }

    func testCorruptArchiveIsRecoveredBeforeFreshArchiveIsCreated() throws {
        let noteURL = directory.appendingPathComponent("Current.markdrawnote")
        let corruptData = Data("not a property list".utf8)
        try corruptData.write(to: noteURL)
        let recoveryID = UUID()

        let result = try loadOrCreateNoteArchive(
            at: noteURL,
            now: Date(timeIntervalSince1970: 123),
            recoveryID: recoveryID,
            diagnostics: diagnostics.sink
        )
        guard case let .recoveredCorrupt(recoveryURL) = result.origin else {
            return XCTFail("Expected a recovered corrupt archive")
        }

        XCTAssertEqual(try Data(contentsOf: recoveryURL), corruptData)
        XCTAssertTrue(recoveryURL.lastPathComponent.contains(recoveryID.uuidString))
        XCTAssertEqual(try loadNoteArchive(from: noteURL), result.archive)
        XCTAssertEqual(
            diagnostics.events.map(\.code),
            [.archiveValidationFailed, .archiveRecovered]
        )
        XCTAssertEqual(
            diagnostics.events.last?.privateHashFields["recovery_id"],
            recoveryID.uuidString
        )
    }

    func testExistingValidArchiveIsLoadedWithoutReplacement() throws {
        let noteURL = directory.appendingPathComponent("Current.markdrawnote")
        let archive = NoteArchive(document: makeStarterNote())
        try saveNoteArchive(archive, to: noteURL)

        let result = try loadOrCreateNoteArchive(at: noteURL, diagnostics: diagnostics.sink)

        XCTAssertEqual(result, NoteLoadResult(archive: archive, origin: .existing))
        XCTAssertEqual(diagnostics.events.map(\.code), [.archiveLoaded])
    }

    func testMissingArchiveCreatesStarterAndReportsOrigin() throws {
        let noteURL = directory.appendingPathComponent("Current.markdrawnote")

        let result = try loadOrCreateNoteArchive(at: noteURL, diagnostics: diagnostics.sink)

        XCTAssertEqual(result.origin, .created)
        XCTAssertEqual(diagnostics.events.map(\.code), [.archiveCreated])
    }

    func testUnreadableArchiveReportsReadFailure() throws {
        let noteURL = directory.appendingPathComponent("Current.markdrawnote", isDirectory: true)
        try FileManager.default.createDirectory(at: noteURL, withIntermediateDirectories: true)

        XCTAssertThrowsError(
            try loadOrCreateNoteArchive(at: noteURL, diagnostics: diagnostics.sink)
        )

        XCTAssertEqual(diagnostics.events.map(\.code), [.archiveLoadFailed])
        XCTAssertNotNil(diagnostics.events.last?.error)
    }

    func testInitialArchiveWriteFailureReportsStage() throws {
        let blockingFile = directory.appendingPathComponent("blocking-file")
        try Data([0]).write(to: blockingFile)
        let noteURL = blockingFile.appendingPathComponent("Current.markdrawnote")

        XCTAssertThrowsError(
            try loadOrCreateNoteArchive(at: noteURL, diagnostics: diagnostics.sink)
        )

        XCTAssertEqual(diagnostics.events.map(\.code), [.archiveWriteFailed])
        XCTAssertEqual(diagnostics.events.last?.publicFields["stage"], "initial-write")
        XCTAssertNotNil(diagnostics.events.last?.error)
    }

    func testRecoveryFailureReportsValidationThenRecoveryFailure() throws {
        let noteURL = directory.appendingPathComponent("Current.markdrawnote")
        try Data("corrupt".utf8).write(to: noteURL)
        let recoveryID = UUID()
        let now = Date(timeIntervalSince1970: 123)
        let recoveryURL = directory.appendingPathComponent(
            "Current.recovered-123000-\(recoveryID.uuidString).markdrawnote"
        )
        try Data("occupied".utf8).write(to: recoveryURL)

        XCTAssertThrowsError(
            try loadOrCreateNoteArchive(
                at: noteURL,
                now: now,
                recoveryID: recoveryID,
                diagnostics: diagnostics.sink
            )
        )

        XCTAssertEqual(
            diagnostics.events.map(\.code),
            [.archiveValidationFailed, .archiveRecoveryFailed]
        )
        XCTAssertNotNil(diagnostics.events.last?.error)
        XCTAssertEqual(try Data(contentsOf: noteURL), Data("corrupt".utf8))
    }

    func testExportUsesSanitizedTitleAndCanBeReopened() throws {
        let archive = NoteArchive(
            document: NoteDocument(
                id: UUID(),
                title: "  Product / Ideas?  ",
                createdAt: Date(),
                updatedAt: Date(),
                page: NotePage(markdown: "Text")
            )
        )

        let url = try exportNoteArchive(archive, to: directory)

        XCTAssertEqual(url.lastPathComponent, "Product-Ideas.markdrawnote")
        XCTAssertEqual(try loadNoteArchive(from: url), archive)
    }

    func testWriterDropsOlderRevisions() async throws {
        let noteURL = directory.appendingPathComponent("Current.markdrawnote")
        let writer = NoteArchiveWriter(destinationURL: noteURL, diagnostics: diagnostics.sink)
        let newer = NoteArchive(
            document: renamedStarterNote("Newer", at: Date(timeIntervalSince1970: 20))
        )
        let older = NoteArchive(
            document: renamedStarterNote("Older", at: Date(timeIntervalSince1970: 10))
        )

        let newerDisposition = try await writer.save(newer, revision: 2)
        let olderDisposition = try await writer.save(older, revision: 1)

        XCTAssertEqual(newerDisposition, .written)
        XCTAssertEqual(olderDisposition, .skippedStale(latestSeenRevision: 2))
        XCTAssertEqual(try loadNoteArchive(from: noteURL), newer)
        XCTAssertEqual(
            diagnostics.events.map(\.code),
            [.archiveWriteCompleted, .archiveWriteSkipped]
        )
        XCTAssertEqual(diagnostics.events.last?.publicFields["reason"], "stale")
    }

    func testWriterSkipsDuplicateRevision() async throws {
        let noteURL = directory.appendingPathComponent("Current.markdrawnote")
        let writer = NoteArchiveWriter(destinationURL: noteURL, diagnostics: diagnostics.sink)
        let archive = NoteArchive(document: makeStarterNote())

        let firstDisposition = try await writer.save(archive, revision: 1)
        let duplicateDisposition = try await writer.save(archive, revision: 1)

        XCTAssertEqual(firstDisposition, .written)
        XCTAssertEqual(duplicateDisposition, .skippedDuplicate)
        XCTAssertEqual(diagnostics.events.last?.code, .archiveWriteSkipped)
        XCTAssertEqual(diagnostics.events.last?.publicFields["reason"], "duplicate")
    }

    func testWriterLeavesTheFileAloneUntilTheNoteChanges() async throws {
        let noteURL = directory.appendingPathComponent("Plan.markdrawnote")
        let writer = NoteArchiveWriter(destinationURL: noteURL, savedRevision: 0)
        let archive = NoteArchive(document: makeStarterNote())

        let unchangedDisposition = try await writer.save(archive, revision: 0)
        XCTAssertEqual(unchangedDisposition, .skippedDuplicate)
        XCTAssertFalse(FileManager.default.fileExists(atPath: noteURL.path))

        let changedDisposition = try await writer.save(archive, revision: 1)
        XCTAssertEqual(changedDisposition, .written)
        XCTAssertEqual(try loadNoteArchive(from: noteURL), archive)
    }

    func testWriterFollowsAFileThatMoved() async throws {
        let oldURL = directory.appendingPathComponent("Old.markdrawnote")
        let newURL = directory.appendingPathComponent("New.markdrawnote")
        let writer = NoteArchiveWriter(destinationURL: oldURL)
        let edited = NoteArchive(
            document: renamedStarterNote("New", at: Date(timeIntervalSince1970: 20))
        )
        try await writer.save(NoteArchive(document: makeStarterNote()), revision: 1)
        try FileManager.default.moveItem(at: oldURL, to: newURL)

        await writer.relocate(to: newURL)
        try await writer.save(edited, revision: 2)

        XCTAssertEqual(try loadNoteArchive(from: newURL), edited)
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldURL.path))
    }

    func testWriterReportsInjectedWriteFailure() async throws {
        let blockingFile = directory.appendingPathComponent("blocking-file")
        try Data([0]).write(to: blockingFile)
        let noteURL = blockingFile.appendingPathComponent("Current.markdrawnote")
        let writer = NoteArchiveWriter(
            destinationURL: noteURL,
            diagnostics: diagnostics.sink
        )

        do {
            _ = try await writer.save(NoteArchive(document: makeStarterNote()), revision: 1)
            XCTFail("Expected the injected write failure")
        } catch {
            XCTAssertEqual(diagnostics.events.map(\.code), [.archiveWriteFailed])
            XCTAssertEqual(diagnostics.events.last?.publicFields["stage"], "writer")
            XCTAssertNotNil(diagnostics.events.last?.error)
        }
    }

    private func renamedStarterNote(_ title: String, at date: Date) -> NoteDocument {
        let starter = makeStarterNote(now: date)
        return NoteDocument(
            id: starter.id,
            title: title,
            createdAt: starter.createdAt,
            updatedAt: starter.updatedAt,
            page: starter.page
        )
    }
}
