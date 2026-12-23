import XCTest

@testable import Markdraw

final class NoteFileImportTests: XCTestCase {
    private var directory: URL!
    private var diagnostics: DiagnosticCapture!

    override func setUpWithError() throws {
        diagnostics = DiagnosticCapture()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        diagnostics.attach(to: self)
        try FileManager.default.removeItem(at: directory)
        directory = nil
        diagnostics = nil
    }

    func testReadsANote() throws {
        let archive = NoteArchive(document: makeStarterNote(title: "Plan", now: Date(timeIntervalSince1970: 100)))
        let url = directory.appendingPathComponent("Plan.markdrawnote")
        try saveNoteArchive(archive, to: url)

        let fileImport = try NoteFileImport(readingFrom: url, diagnostics: diagnostics.sink)

        XCTAssertEqual(fileImport.file, .note(archive.document))
        XCTAssertEqual(diagnostics.events.map(\.code), [.importStarted, .importSecurityScope, .importCompleted])
        XCTAssertEqual(diagnostics.events.last?.publicFields["action"], "validated")
    }

    func testReadsANoteThatConsistsOfBlocks() throws {
        let fileImport = try NoteFileImport(readingFrom: version1NoteURL, diagnostics: diagnostics.sink)

        guard case let .note(document) = fileImport.file else {
            return XCTFail("Expected a note")
        }
        XCTAssertEqual(document.title, "Old trip plan")
        XCTAssertEqual(diagnostics.events.last?.publicFields["stroke_count"], "6")
    }

    func testReadsADrawing() throws {
        let data = makeTestDrawing().dataRepresentation()
        let url = directory.appendingPathComponent("Map.MARKDRAW")
        try data.write(to: url)

        let fileImport = try NoteFileImport(readingFrom: url, diagnostics: diagnostics.sink)

        XCTAssertEqual(fileImport.file, .drawing(data))
        XCTAssertEqual(diagnostics.events.last?.publicFields["kind"], "drawing")
    }

    func testTreatsAnUnknownExtensionAsANote() throws {
        let archive = NoteArchive(document: makeStarterNote(title: "Plan", now: Date(timeIntervalSince1970: 100)))
        let url = directory.appendingPathComponent("Plan.plist")
        try saveNoteArchive(archive, to: url)

        let fileImport = try NoteFileImport(readingFrom: url, diagnostics: diagnostics.sink)

        XCTAssertEqual(fileImport.file, .note(archive.document))
        XCTAssertEqual(diagnostics.events.last?.publicFields["action"], "validated-fallback-type")
    }

    func testRejectsDamagedFiles() throws {
        for name in ["Note.markdrawnote", "Drawing.markdraw"] {
            let url = directory.appendingPathComponent(name)
            try Data([0, 1, 2]).write(to: url)

            XCTAssertThrowsError(try NoteFileImport(readingFrom: url, diagnostics: diagnostics.sink), name)
            XCTAssertEqual(diagnostics.events.last?.code, .importFailed)
            XCTAssertEqual(diagnostics.events.last?.publicFields["stage"], "read-or-validate")
        }
    }
}
