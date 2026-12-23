import PencilKit
import XCTest

@testable import Markdraw

final class NoteArchiveVersion1Tests: XCTestCase {
    func testBlocksBecomeOnePageInTheirOrder() throws {
        let archive = try loadNoteArchive(from: version1NoteURL)
        let document = archive.document
        let markdown = document.page.markdown
        let ink = try XCTUnwrap(document.page.ink)

        XCTAssertEqual(archive.version, NoteArchive.currentVersion)
        XCTAssertEqual(document.id, UUID(uuidString: "E14AEFCC-9A98-40A2-8C3E-76E5BAD24DA4"))
        XCTAssertEqual(document.title, "Old trip plan")
        XCTAssertEqual(document.createdAt, Date(timeIntervalSince1970: 1_789_000_000))
        XCTAssertEqual(document.updatedAt, Date(timeIntervalSince1970: 1_789_000_000))
        XCTAssertEqual(
            markdown.split(separator: "\n"),
            [
                "# Packing", "- [x] Passport", "- [ ] Charger", "- [ ] **Warm** socks",
                "# Route", "1. Take the *ferry* at 9:00", "2. Walk to the hut",
                "Back on Sunday.",
            ]
        )

        XCTAssertEqual(try PKDrawing(data: ink.drawingData).strokes.count, 6)
        let offsets = ink.anchors.compactMap(\.offset)
        let route = try offset(of: "# Route", in: markdown)
        let back = try offset(of: "Back on Sunday.", in: markdown)
        XCTAssertEqual(offsets.count, 6)
        XCTAssertTrue(offsets[..<4].allSatisfy { $0 < route })
        XCTAssertTrue(offsets[4...].allSatisfy { $0 > route && $0 < back })
    }

    func testTheUpgradedNoteCanBeSavedAndReadAgain() throws {
        let archive = try loadNoteArchive(from: version1NoteURL)

        XCTAssertEqual(try decodeNoteArchive(encodeNoteArchive(archive)), archive)
    }

    func testAnEmptyNoteBecomesAnEmptyPage() throws {
        let archive = try decodeNoteArchive(
            version1Archive(blocks: [
                ["type": "markdown", "id": UUID().uuidString, "source": ""],
                ["type": "sketch", "id": UUID().uuidString, "drawingData": PKDrawing().dataRepresentation()],
            ])
        )

        XCTAssertEqual(archive.document.page, .empty)
    }

    func testADamagedSketchIsReported() throws {
        let data = try version1Archive(blocks: [
            ["type": "sketch", "id": UUID().uuidString, "drawingData": Data([0, 1, 2])],
        ])

        XCTAssertThrowsError(try decodeNoteArchive(data)) { error in
            XCTAssertEqual(error as? NoteArchiveValidationError, .invalidDrawingData)
        }
    }

    private func version1Archive(blocks: [[String: Any]]) throws -> Data {
        let document: [String: Any] = [
            "id": UUID().uuidString,
            "title": "Old",
            "createdAt": Date(timeIntervalSince1970: 10),
            "updatedAt": Date(timeIntervalSince1970: 20),
            "blocks": blocks,
        ]
        return try PropertyListSerialization.data(
            fromPropertyList: ["version": 1, "document": document] as [String: Any],
            format: .binary,
            options: 0
        )
    }

    private func offset(of text: String, in markdown: String) throws -> Int {
        try XCTUnwrap(markdown.range(of: text)).lowerBound.utf16Offset(in: markdown)
    }
}
