import PencilKit
import XCTest

@testable import Markdraw

final class NoteReducerTests: XCTestCase {
    func testAStarterNoteIsAnEmptyPage() {
        let timestamp = Date(timeIntervalSince1970: 100)
        let noteID = UUID()

        let note = makeStarterNote(now: timestamp, noteID: noteID)

        XCTAssertEqual(note.id, noteID)
        XCTAssertEqual(note.title, "Untitled Note")
        XCTAssertEqual(note.createdAt, timestamp)
        XCTAssertEqual(note.updatedAt, timestamp)
        XCTAssertEqual(note.page, NotePage(markdown: ""))
    }

    func testTheTitleAndThePageChangeIndependently() throws {
        let original = makeStarterNote(now: Date(timeIntervalSince1970: 10))
        let page = NotePage(
            markdown: "# Agenda",
            ink: NoteInk(drawingData: makeTestDrawing().dataRepresentation(), anchors: [.page])
        )

        let renamed = try reduceNote(
            original,
            action: .rename(title: "Meeting", updatedAt: Date(timeIntervalSince1970: 20))
        )
        let result = try reduceNote(
            renamed,
            action: .updatePage(page, updatedAt: Date(timeIntervalSince1970: 30))
        )

        XCTAssertEqual(renamed.page, original.page)
        XCTAssertEqual(result.id, original.id)
        XCTAssertEqual(result.title, "Meeting")
        XCTAssertEqual(result.page, page)
        XCTAssertEqual(result.createdAt, original.createdAt)
        XCTAssertEqual(result.updatedAt, Date(timeIntervalSince1970: 30))
    }

    func testUpdatesNeverMoveTimestampBackwards() throws {
        let original = makeStarterNote(now: Date(timeIntervalSince1970: 20))

        let result = try reduceNote(
            original,
            action: .rename(title: "Earlier clock", updatedAt: Date(timeIntervalSince1970: 10))
        )

        XCTAssertEqual(result.updatedAt, original.updatedAt)
    }

    func testAnImportedDrawingGoesBelowTheText() throws {
        let original = makeStarterNote(page: NotePage(markdown: "Text"))

        let result = try reduceNote(
            original,
            action: .appendDrawing(makeTestDrawing().dataRepresentation(), updatedAt: Date())
        )

        XCTAssertEqual(result.title, original.title)
        XCTAssertEqual(result.page.markdown.trimmingCharacters(in: .newlines), "Text")
        XCTAssertEqual(result.page.ink?.anchors, [InkAnchor(offset: 6, lineTop: 164)])
    }

    func testAnImportedPageGoesBelowTheCurrentOne() throws {
        let original = makeStarterNote(page: NotePage(markdown: "Text"))
        let imported = NotePage(
            markdown: "More",
            ink: NoteInk(
                drawingData: PKDrawing(strokes: [
                    makeStroke(in: CGRect(x: 300, y: 114, width: 50, height: 20), seed: 1),
                ]).dataRepresentation(),
                anchors: [InkAnchor(offset: 4, lineTop: 112)]
            )
        )

        let result = try reduceNote(original, action: .appendPage(imported, updatedAt: Date()))

        XCTAssertEqual(result.title, original.title)
        XCTAssertEqual(result.page.markdown, "Text\n\nMore")
        XCTAssertEqual(result.page.ink?.anchors, [InkAnchor(offset: 10, lineTop: 112)])
    }

    func testReplaceUsesImportedContentAndRetainsCurrentIdentity() throws {
        let original = makeStarterNote(now: Date(timeIntervalSince1970: 10))
        let imported = NoteDocument(
            id: UUID(),
            title: "Imported",
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 2),
            page: NotePage(markdown: "Imported text")
        )

        let result = try reduceNote(
            original,
            action: .replace(document: imported, updatedAt: Date(timeIntervalSince1970: 30))
        )

        XCTAssertEqual(result.id, original.id)
        XCTAssertEqual(result.createdAt, original.createdAt)
        XCTAssertEqual(result.title, imported.title)
        XCTAssertEqual(result.page, imported.page)
        XCTAssertEqual(result.updatedAt, Date(timeIntervalSince1970: 30))
    }

    func testDamagedInkIsRejected() {
        let original = makeStarterNote(page: NotePage(markdown: "Text"))
        let damaged = Data([0, 1, 2])
        let damagedPage = NotePage(markdown: "", ink: NoteInk(drawingData: damaged, anchors: [.page]))

        XCTAssertThrowsError(
            try reduceNote(
                original,
                action: .replace(document: makeStarterNote(page: damagedPage), updatedAt: Date())
            )
        ) { error in
            XCTAssertEqual(error as? NoteArchiveValidationError, .invalidDrawingData)
        }
        XCTAssertThrowsError(try reduceNote(original, action: .appendDrawing(damaged, updatedAt: Date())))
        XCTAssertThrowsError(try reduceNote(original, action: .appendPage(damagedPage, updatedAt: Date())))
    }
}
