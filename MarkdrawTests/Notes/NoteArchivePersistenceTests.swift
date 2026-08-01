import PencilKit
import XCTest

@testable import Markdraw

final class NoteArchivePersistenceTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    func testMixedArchiveRoundTripsAsBinaryPropertyList() throws {
        let archive = NoteArchive(
            document: NoteDocument(
                id: UUID(),
                title: "Mixed",
                createdAt: Date(timeIntervalSince1970: 10),
                updatedAt: Date(timeIntervalSince1970: 20),
                blocks: [
                    .markdown(id: UUID(), source: "# Heading"),
                    .sketch(id: UUID(), drawingData: PKDrawing().dataRepresentation()),
                ]
            )
        )

        let data = try encodeNoteArchive(archive)
        let restored = try decodeNoteArchive(data)

        XCTAssertEqual(String(data: data.prefix(8), encoding: .ascii), "bplist00")
        XCTAssertEqual(restored, archive)
    }

    func testUnsupportedVersionIsRejected() {
        let archive = NoteArchive(version: 2, document: makeStarterNote())

        XCTAssertThrowsError(try encodeNoteArchive(archive)) { error in
            XCTAssertEqual(
                error as? NoteArchiveValidationError,
                .unsupportedVersion(expected: 1, received: 2)
            )
        }
    }

    func testDuplicateBlockIdentifiersAreRejected() {
        let duplicateID = UUID()
        let document = NoteDocument(
            id: UUID(),
            title: "Duplicate",
            createdAt: Date(),
            updatedAt: Date(),
            blocks: [
                .markdown(id: duplicateID, source: "One"),
                .sketch(id: duplicateID, drawingData: PKDrawing().dataRepresentation()),
            ]
        )

        XCTAssertThrowsError(try validateNoteDocument(document)) { error in
            XCTAssertEqual(
                error as? NoteArchiveValidationError,
                .duplicateBlockIdentifier(duplicateID)
            )
        }
    }

    func testInvalidPencilKitDataIsRejected() {
        let blockID = UUID()
        let document = NoteDocument(
            id: UUID(),
            title: "Invalid",
            createdAt: Date(),
            updatedAt: Date(),
            blocks: [.sketch(id: blockID, drawingData: Data([0, 1, 2]))]
        )

        XCTAssertThrowsError(try validateNoteDocument(document)) { error in
            XCTAssertEqual(
                error as? NoteArchiveValidationError,
                .invalidDrawingData(blockID)
            )
        }
    }

    func testMissingArchiveMigratesValidLegacyDrawingAndLeavesItUntouched() throws {
        let noteURL = directory.appendingPathComponent("Current.markdrawnote")
        let legacyURL = directory.appendingPathComponent("Current.markdraw")
        let legacyData = PKDrawing().dataRepresentation()
        try legacyData.write(to: legacyURL)

        let result = try loadOrCreateNoteArchive(
            at: noteURL,
            legacyDrawingURL: legacyURL,
            now: Date(timeIntervalSince1970: 100)
        )

        XCTAssertEqual(result.origin, .migratedLegacy)
        let migratedDrawing = try PKDrawing(
            data: XCTUnwrap(result.archive.document.blocks[1].drawingData)
        )
        let legacyDrawing = try PKDrawing(data: legacyData)
        XCTAssertEqual(migratedDrawing.strokes.count, legacyDrawing.strokes.count)
        XCTAssertEqual(migratedDrawing.bounds, legacyDrawing.bounds)
        XCTAssertEqual(try Data(contentsOf: legacyURL), legacyData)
        XCTAssertEqual(try loadNoteArchive(from: noteURL), result.archive)
    }

    func testMissingArchiveWithInvalidLegacyDrawingCreatesStarter() throws {
        let noteURL = directory.appendingPathComponent("Current.markdrawnote")
        let legacyURL = directory.appendingPathComponent("Current.markdraw")
        try Data([0, 1, 2]).write(to: legacyURL)

        let result = try loadOrCreateNoteArchive(
            at: noteURL,
            legacyDrawingURL: legacyURL
        )

        XCTAssertEqual(result.origin, .created)
        XCTAssertEqual(result.archive.document.title, "Untitled Note")
        XCTAssertNoThrow(
            try PKDrawing(data: XCTUnwrap(result.archive.document.blocks[1].drawingData))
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
            recoveryID: recoveryID
        )
        guard case let .recoveredCorrupt(recoveryURL) = result.origin else {
            return XCTFail("Expected a recovered corrupt archive")
        }

        XCTAssertEqual(try Data(contentsOf: recoveryURL), corruptData)
        XCTAssertTrue(recoveryURL.lastPathComponent.contains(recoveryID.uuidString))
        XCTAssertEqual(try loadNoteArchive(from: noteURL), result.archive)
    }

    func testExistingValidArchiveIsLoadedWithoutReplacement() throws {
        let noteURL = directory.appendingPathComponent("Current.markdrawnote")
        let archive = NoteArchive(document: makeStarterNote())
        try saveNoteArchive(archive, to: noteURL)

        let result = try loadOrCreateNoteArchive(at: noteURL)

        XCTAssertEqual(result, NoteLoadResult(archive: archive, origin: .existing))
    }

    func testExportUsesSanitizedTitleAndCanBeReopened() throws {
        let archive = NoteArchive(
            document: NoteDocument(
                id: UUID(),
                title: "  Product / Ideas?  ",
                createdAt: Date(),
                updatedAt: Date(),
                blocks: [.markdown(id: UUID(), source: "Text")]
            )
        )

        let url = try exportNoteArchive(archive, to: directory)

        XCTAssertEqual(url.lastPathComponent, "Product-Ideas.markdrawnote")
        XCTAssertEqual(try loadNoteArchive(from: url), archive)
    }

    func testWriterDropsOlderRevisions() async throws {
        let noteURL = directory.appendingPathComponent("Current.markdrawnote")
        let writer = NoteArchiveWriter(destinationURL: noteURL)
        let newer = NoteArchive(
            document: renamedStarterNote("Newer", at: Date(timeIntervalSince1970: 20))
        )
        let older = NoteArchive(
            document: renamedStarterNote("Older", at: Date(timeIntervalSince1970: 10))
        )

        let wroteNewer = try await writer.save(newer, revision: 2)
        let wroteOlder = try await writer.save(older, revision: 1)

        XCTAssertTrue(wroteNewer)
        XCTAssertFalse(wroteOlder)
        XCTAssertEqual(try loadNoteArchive(from: noteURL), newer)
    }

    private func renamedStarterNote(_ title: String, at date: Date) -> NoteDocument {
        let starter = makeStarterNote(now: date)
        return NoteDocument(
            id: starter.id,
            title: title,
            createdAt: starter.createdAt,
            updatedAt: starter.updatedAt,
            blocks: starter.blocks
        )
    }
}
