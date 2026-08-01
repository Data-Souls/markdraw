import PencilKit
import XCTest

@testable import Markdraw

final class NoteReducerTests: XCTestCase {
    func testStarterNoteContainsMarkdownAndSketchBlocks() throws {
        let timestamp = Date(timeIntervalSince1970: 100)
        let noteID = UUID()
        let markdownID = UUID()
        let sketchID = UUID()

        let note = makeStarterNote(
            now: timestamp,
            noteID: noteID,
            markdownBlockID: markdownID,
            sketchBlockID: sketchID
        )

        XCTAssertEqual(note.id, noteID)
        XCTAssertEqual(note.title, "Untitled Note")
        XCTAssertEqual(note.createdAt, timestamp)
        XCTAssertEqual(note.updatedAt, timestamp)
        XCTAssertEqual(note.blocks.count, 2)
        XCTAssertEqual(note.blocks[0], .markdown(id: markdownID, source: ""))
        XCTAssertEqual(note.blocks[1].id, sketchID)
        XCTAssertNotNil(try PKDrawing(data: XCTUnwrap(note.blocks[1].drawingData)))
    }

    func testEditingAndAddingBlocksUpdatesTheNote() throws {
        let original = makeStarterNote(now: Date(timeIntervalSince1970: 10))
        let markdownID = original.blocks[0].id
        let sketchID = original.blocks[1].id
        let addedMarkdownID = UUID()
        let addedSketchID = UUID()
        let drawingData = PKDrawing().dataRepresentation()

        let renamed = try reduceNote(
            original,
            action: .rename(title: "Meeting", updatedAt: Date(timeIntervalSince1970: 20))
        )
        let editedMarkdown = try reduceNote(
            renamed,
            action: .updateMarkdown(
                id: markdownID,
                source: "# Agenda",
                updatedAt: Date(timeIntervalSince1970: 30)
            )
        )
        let editedSketch = try reduceNote(
            editedMarkdown,
            action: .updateSketch(
                id: sketchID,
                drawingData: drawingData,
                updatedAt: Date(timeIntervalSince1970: 40)
            )
        )
        let withMarkdown = try reduceNote(
            editedSketch,
            action: .addMarkdown(
                id: addedMarkdownID,
                source: "Next",
                updatedAt: Date(timeIntervalSince1970: 50)
            )
        )
        let result = try reduceNote(
            withMarkdown,
            action: .addSketch(
                id: addedSketchID,
                drawingData: PKDrawing().dataRepresentation(),
                updatedAt: Date(timeIntervalSince1970: 60)
            )
        )

        XCTAssertEqual(result.title, "Meeting")
        XCTAssertEqual(result.blocks[0].markdownSource, "# Agenda")
        XCTAssertEqual(result.blocks[1].drawingData, drawingData)
        XCTAssertEqual(result.blocks[2], .markdown(id: addedMarkdownID, source: "Next"))
        XCTAssertEqual(result.blocks[3].id, addedSketchID)
        XCTAssertEqual(result.updatedAt, Date(timeIntervalSince1970: 60))
    }

    func testUpdatesNeverMoveTimestampBackwards() throws {
        let original = makeStarterNote(now: Date(timeIntervalSince1970: 20))

        let result = try reduceNote(
            original,
            action: .rename(title: "Earlier clock", updatedAt: Date(timeIntervalSince1970: 10))
        )

        XCTAssertEqual(result.updatedAt, original.updatedAt)
    }

    func testDeletingAndMovingBlocksPreservesOrder() throws {
        let original = makeStarterNote(now: Date(timeIntervalSince1970: 10))
        let markdownID = original.blocks[0].id
        let sketchID = original.blocks[1].id
        let moved = try reduceNote(
            original,
            action: .moveBlock(
                id: sketchID,
                direction: .up,
                updatedAt: Date(timeIntervalSince1970: 20)
            )
        )
        let result = try reduceNote(
            moved,
            action: .deleteBlock(
                id: markdownID,
                updatedAt: Date(timeIntervalSince1970: 30)
            )
        )

        XCTAssertEqual(moved.blocks.map(\.id), [sketchID, markdownID])
        XCTAssertEqual(result.blocks.map(\.id), [sketchID])
        XCTAssertEqual(result.updatedAt, Date(timeIntervalSince1970: 30))
    }

    func testBoundaryMoveLeavesDocumentUnchanged() throws {
        let original = makeStarterNote(now: Date(timeIntervalSince1970: 10))

        let movingFirstUp = try reduceNote(
            original,
            action: .moveBlock(
                id: original.blocks[0].id,
                direction: .up,
                updatedAt: Date(timeIntervalSince1970: 20)
            )
        )
        let movingLastDown = try reduceNote(
            original,
            action: .moveBlock(
                id: original.blocks[1].id,
                direction: .down,
                updatedAt: Date(timeIntervalSince1970: 20)
            )
        )

        XCTAssertEqual(movingFirstUp, original)
        XCTAssertEqual(movingLastDown, original)
    }

    func testDuplicateAddAndWrongBlockTypeAreRejected() throws {
        let original = makeStarterNote()
        let markdownID = original.blocks[0].id

        XCTAssertThrowsError(
            try reduceNote(
                original,
                action: .addMarkdown(id: markdownID, source: "", updatedAt: Date())
            )
        ) { error in
            XCTAssertEqual(error as? NoteUpdateError, .duplicateBlockIdentifier(markdownID))
        }
        XCTAssertThrowsError(
            try reduceNote(
                original,
                action: .updateSketch(
                    id: markdownID,
                    drawingData: PKDrawing().dataRepresentation(),
                    updatedAt: Date()
                )
            )
        ) { error in
            XCTAssertEqual(error as? NoteUpdateError, .blockTypeMismatch(markdownID))
        }
    }

    func testReplaceUsesImportedContentAndRetainsCurrentIdentity() throws {
        let original = makeStarterNote(now: Date(timeIntervalSince1970: 10))
        let imported = NoteDocument(
            id: UUID(),
            title: "Imported",
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 2),
            blocks: [.markdown(id: UUID(), source: "Imported text")]
        )

        let result = try reduceNote(
            original,
            action: .replace(document: imported, updatedAt: Date(timeIntervalSince1970: 30))
        )

        XCTAssertEqual(result.id, original.id)
        XCTAssertEqual(result.createdAt, original.createdAt)
        XCTAssertEqual(result.title, imported.title)
        XCTAssertEqual(result.blocks, imported.blocks)
        XCTAssertEqual(result.updatedAt, Date(timeIntervalSince1970: 30))
    }

    func testReplaceRejectsInvalidImportedContentWithoutChangingSourceValue() {
        let original = makeStarterNote()
        let invalidBlockID = UUID()
        let imported = NoteDocument(
            id: UUID(),
            title: "Invalid",
            createdAt: Date(),
            updatedAt: Date(),
            blocks: [.sketch(id: invalidBlockID, drawingData: Data([0, 1, 2]))]
        )

        XCTAssertThrowsError(
            try reduceNote(
                original,
                action: .replace(document: imported, updatedAt: Date())
            )
        ) { error in
            XCTAssertEqual(
                error as? NoteArchiveValidationError,
                .invalidDrawingData(invalidBlockID)
            )
        }
        XCTAssertEqual(original.blocks.count, 2)
        XCTAssertEqual(original.title, "Untitled Note")
    }

    func testAppendRetainsTitleAndRegeneratesEveryIdentifier() throws {
        let original = makeStarterNote(now: Date(timeIntervalSince1970: 10))
        let imported = makeStarterNote(now: Date(timeIntervalSince1970: 5))
        let regeneratedIDs = [UUID(), UUID()]

        let result = try reduceNote(
            original,
            action: .append(
                document: imported,
                regeneratedBlockIDs: regeneratedIDs,
                updatedAt: Date(timeIntervalSince1970: 20)
            )
        )

        XCTAssertEqual(result.title, original.title)
        XCTAssertEqual(Array(result.blocks.suffix(2).map(\.id)), regeneratedIDs)
        XCTAssertEqual(result.blocks[2].markdownSource, imported.blocks[0].markdownSource)
        XCTAssertEqual(result.blocks[3].drawingData, imported.blocks[1].drawingData)
        XCTAssertTrue(Set(result.blocks.map(\.id)).isSuperset(of: regeneratedIDs))
        XCTAssertEqual(Set(result.blocks.map(\.id)).count, result.blocks.count)
    }

    func testAppendRejectsInvalidIdentifierSetsWithoutChangingSourceValue() throws {
        let original = makeStarterNote()
        let imported = makeStarterNote()

        XCTAssertThrowsError(
            try reduceNote(
                original,
                action: .append(
                    document: imported,
                    regeneratedBlockIDs: [UUID()],
                    updatedAt: Date()
                )
            )
        ) { error in
            XCTAssertEqual(
                error as? NoteUpdateError,
                .invalidRegeneratedIdentifierCount(expected: 2, received: 1)
            )
        }
        XCTAssertEqual(original.blocks.count, 2)
    }
}
