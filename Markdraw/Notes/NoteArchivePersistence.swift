import Foundation
import PencilKit
import UniformTypeIdentifiers

extension UTType {
    static let markdrawNote = UTType(
        exportedAs: "com.gustavoalmeida.markdraw.note",
        conformingTo: .data
    )
}

enum NoteArchiveValidationError: Error, Equatable, Sendable {
    case unsupportedVersion(expected: Int, received: Int)
    case duplicateBlockIdentifier(UUID)
    case invalidDrawingData(UUID)
}

enum NoteLoadOrigin: Equatable, Sendable {
    case existing
    case created
    case migratedLegacy
    case recoveredCorrupt(URL)
}

struct NoteLoadResult: Equatable, Sendable {
    let archive: NoteArchive
    let origin: NoteLoadOrigin
}

actor NoteArchiveWriter {
    let destinationURL: URL

    private let fileManager: FileManager
    private var highestSeenRevision: UInt64?
    private var latestSavedRevision: UInt64?

    init(destinationURL: URL, fileManager: FileManager = .default) {
        self.destinationURL = destinationURL
        self.fileManager = fileManager
    }

    @discardableResult
    func save(_ archive: NoteArchive, revision: UInt64) throws -> Bool {
        if let highestSeenRevision, revision < highestSeenRevision {
            return false
        }
        highestSeenRevision = revision

        if revision == latestSavedRevision {
            return false
        }

        try saveNoteArchive(archive, to: destinationURL, fileManager: fileManager)
        latestSavedRevision = revision
        return true
    }
}

func noteStorageURL(fileManager: FileManager = .default) throws -> URL {
    let applicationSupport = try fileManager.url(
        for: .applicationSupportDirectory,
        in: .userDomainMask,
        appropriateFor: nil,
        create: true
    )
    let directory = applicationSupport.appendingPathComponent("Markdraw", isDirectory: true)
    try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory.appendingPathComponent("Current.markdrawnote")
}

func validateNoteDocument(_ document: NoteDocument) throws {
    var identifiers = Set<UUID>()

    for block in document.blocks {
        guard identifiers.insert(block.id).inserted else {
            throw NoteArchiveValidationError.duplicateBlockIdentifier(block.id)
        }

        if let drawingData = block.drawingData {
            do {
                _ = try PKDrawing(data: drawingData)
            } catch {
                throw NoteArchiveValidationError.invalidDrawingData(block.id)
            }
        }
    }
}

func validateNoteArchive(_ archive: NoteArchive) throws {
    guard archive.version == NoteArchive.currentVersion else {
        throw NoteArchiveValidationError.unsupportedVersion(
            expected: NoteArchive.currentVersion,
            received: archive.version
        )
    }
    try validateNoteDocument(archive.document)
}

func encodeNoteArchive(_ archive: NoteArchive) throws -> Data {
    try validateNoteArchive(archive)
    let encoder = PropertyListEncoder()
    encoder.outputFormat = .binary
    return try encoder.encode(archive)
}

func decodeNoteArchive(_ data: Data) throws -> NoteArchive {
    let archive = try PropertyListDecoder().decode(NoteArchive.self, from: data)
    try validateNoteArchive(archive)
    return archive
}

func loadNoteArchive(from url: URL) throws -> NoteArchive {
    try decodeNoteArchive(Data(contentsOf: url))
}

func saveNoteArchive(
    _ archive: NoteArchive,
    to url: URL,
    fileManager: FileManager = .default
) throws {
    try fileManager.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    try encodeNoteArchive(archive).write(to: url, options: .atomic)
}

func noteExportFilename(for title: String) -> String {
    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
    let components = trimmed
        .components(separatedBy: allowed.inverted)
        .filter { !$0.isEmpty }
    let joined = components.joined(separator: "-")
    let basename = String((joined.isEmpty ? "Untitled-Note" : joined).prefix(80))
    return basename + ".markdrawnote"
}

func exportNoteArchive(
    _ archive: NoteArchive,
    to directory: URL,
    fileManager: FileManager = .default
) throws -> URL {
    try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appendingPathComponent(noteExportFilename(for: archive.document.title))
    try saveNoteArchive(archive, to: url, fileManager: fileManager)
    return url
}

func recoverCorruptNote(
    at url: URL,
    now: Date = Date(),
    recoveryID: UUID = UUID(),
    fileManager: FileManager = .default
) throws -> URL {
    let milliseconds = Int64((now.timeIntervalSince1970 * 1_000).rounded(.down))
    let filename = "\(url.deletingPathExtension().lastPathComponent).recovered-\(milliseconds)-\(recoveryID.uuidString).markdrawnote"
    let recoveryURL = url.deletingLastPathComponent().appendingPathComponent(filename)
    try fileManager.moveItem(at: url, to: recoveryURL)
    return recoveryURL
}

func loadOrCreateNoteArchive(
    at url: URL,
    legacyDrawingURL: URL? = nil,
    now: Date = Date(),
    noteID: UUID = UUID(),
    markdownBlockID: UUID = UUID(),
    sketchBlockID: UUID = UUID(),
    recoveryID: UUID = UUID(),
    fileManager: FileManager = .default
) throws -> NoteLoadResult {
    if fileManager.fileExists(atPath: url.path) {
        let data = try Data(contentsOf: url)

        do {
            return NoteLoadResult(archive: try decodeNoteArchive(data), origin: .existing)
        } catch {
            let recoveryURL = try recoverCorruptNote(
                at: url,
                now: now,
                recoveryID: recoveryID,
                fileManager: fileManager
            )
            let archive = makeStarterNoteArchive(
                now: now,
                noteID: noteID,
                markdownBlockID: markdownBlockID,
                sketchBlockID: sketchBlockID
            )
            try saveNoteArchive(archive, to: url, fileManager: fileManager)
            return NoteLoadResult(
                archive: archive,
                origin: .recoveredCorrupt(recoveryURL)
            )
        }
    }

    let migratedDrawingData = legacyDrawingURL.flatMap { legacyURL -> Data? in
        guard
            fileManager.fileExists(atPath: legacyURL.path),
            let data = try? Data(contentsOf: legacyURL),
            (try? PKDrawing(data: data)) != nil
        else {
            return nil
        }
        return data
    }
    let archive = makeStarterNoteArchive(
        now: now,
        noteID: noteID,
        markdownBlockID: markdownBlockID,
        sketchBlockID: sketchBlockID,
        sketchDrawingData: migratedDrawingData ?? PKDrawing().dataRepresentation()
    )
    try saveNoteArchive(archive, to: url, fileManager: fileManager)

    return NoteLoadResult(
        archive: archive,
        origin: migratedDrawingData == nil ? .created : .migratedLegacy
    )
}

func loadCurrentNoteArchive(
    fileManager: FileManager = .default,
    now: Date = Date(),
    noteID: UUID = UUID(),
    markdownBlockID: UUID = UUID(),
    sketchBlockID: UUID = UUID(),
    recoveryID: UUID = UUID()
) throws -> NoteLoadResult {
    let url = try noteStorageURL(fileManager: fileManager)
    let legacyDrawingURL = url
        .deletingLastPathComponent()
        .appendingPathComponent("Current.markdraw")
    return try loadOrCreateNoteArchive(
        at: url,
        legacyDrawingURL: legacyDrawingURL,
        now: now,
        noteID: noteID,
        markdownBlockID: markdownBlockID,
        sketchBlockID: sketchBlockID,
        recoveryID: recoveryID,
        fileManager: fileManager
    )
}
