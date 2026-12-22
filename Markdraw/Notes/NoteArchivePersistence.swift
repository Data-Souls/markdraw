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

enum NoteArchiveSaveDisposition: Equatable, Sendable {
    case written
    case skippedStale(latestSeenRevision: UInt64)
    case skippedDuplicate
}

actor NoteArchiveWriter {
    let destinationURL: URL

    private let fileManager: FileManager
    private let diagnostics: DiagnosticsSink
    private var highestSeenRevision: UInt64?
    private var latestSavedRevision: UInt64?

    init(
        destinationURL: URL,
        fileManager: FileManager = .default,
        diagnostics: DiagnosticsSink = .disabled
    ) {
        self.destinationURL = destinationURL
        self.fileManager = fileManager
        self.diagnostics = diagnostics
    }

    @discardableResult
    func save(
        _ archive: NoteArchive,
        revision: UInt64
    ) throws -> NoteArchiveSaveDisposition {
        if let highestSeenRevision, revision < highestSeenRevision {
            diagnostics.emit(
                DiagnosticEvent(
                    .archiveWriteSkipped,
                    publicFields: [
                        "latest_seen_revision": String(highestSeenRevision),
                        "reason": "stale",
                        "revision": String(revision),
                    ]
                )
            )
            return .skippedStale(latestSeenRevision: highestSeenRevision)
        }
        highestSeenRevision = revision

        if revision == latestSavedRevision {
            diagnostics.emit(
                DiagnosticEvent(
                    .archiveWriteSkipped,
                    publicFields: [
                        "reason": "duplicate",
                        "revision": String(revision),
                    ]
                )
            )
            return .skippedDuplicate
        }

        do {
            try saveNoteArchive(archive, to: destinationURL, fileManager: fileManager)
        } catch {
            diagnostics.emit(
                DiagnosticEvent(
                    .archiveWriteFailed,
                    publicFields: [
                        "revision": String(revision),
                        "stage": "writer",
                    ],
                    error: DiagnosticErrorSnapshot(error)
                )
            )
            throw error
        }
        latestSavedRevision = revision
        diagnostics.emit(
            DiagnosticEvent(
                .archiveWriteCompleted,
                publicFields: noteArchiveFields(archive, revision: revision)
            )
        )
        return .written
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
    fileManager: FileManager = .default,
    diagnostics: DiagnosticsSink = .disabled
) throws -> NoteLoadResult {
    if fileManager.fileExists(atPath: url.path) {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            diagnostics.emit(
                DiagnosticEvent(
                    .archiveLoadFailed,
                    publicFields: ["stage": "read"],
                    error: DiagnosticErrorSnapshot(error)
                )
            )
            throw error
        }

        do {
            let archive = try decodeNoteArchive(data)
            diagnostics.emit(
                DiagnosticEvent(
                    .archiveLoaded,
                    publicFields: noteArchiveFields(archive, byteCount: data.count)
                )
            )
            return NoteLoadResult(archive: archive, origin: .existing)
        } catch {
            diagnostics.emit(
                DiagnosticEvent(
                    .archiveValidationFailed,
                    publicFields: ["byte_count": String(data.count)],
                    error: DiagnosticErrorSnapshot(error)
                )
            )
            do {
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
                diagnostics.emit(
                    DiagnosticEvent(
                        .archiveRecovered,
                        publicFields: noteArchiveFields(archive),
                        privateHashFields: ["recovery_id": recoveryID.uuidString]
                    )
                )
                return NoteLoadResult(
                    archive: archive,
                    origin: .recoveredCorrupt(recoveryURL)
                )
            } catch {
                diagnostics.emit(
                    DiagnosticEvent(
                        .archiveRecoveryFailed,
                        error: DiagnosticErrorSnapshot(error)
                    )
                )
                throw error
            }
        }
    }

    let migratedDrawingData = loadLegacyDrawingData(
        from: legacyDrawingURL,
        fileManager: fileManager,
        diagnostics: diagnostics
    )
    let archive = makeStarterNoteArchive(
        now: now,
        noteID: noteID,
        markdownBlockID: markdownBlockID,
        sketchBlockID: sketchBlockID,
        sketchDrawingData: migratedDrawingData ?? PKDrawing().dataRepresentation()
    )
    do {
        try saveNoteArchive(archive, to: url, fileManager: fileManager)
    } catch {
        diagnostics.emit(
            DiagnosticEvent(
                .archiveWriteFailed,
                publicFields: ["stage": "initial-write"],
                error: DiagnosticErrorSnapshot(error)
            )
        )
        throw error
    }

    if migratedDrawingData != nil {
        diagnostics.emit(
            DiagnosticEvent(
                .legacyDrawingMigrated,
                publicFields: noteArchiveFields(archive)
            )
        )
    } else {
        diagnostics.emit(
            DiagnosticEvent(
                .archiveCreated,
                publicFields: noteArchiveFields(archive)
            )
        )
    }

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
    recoveryID: UUID = UUID(),
    diagnostics: DiagnosticsSink = .disabled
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
        fileManager: fileManager,
        diagnostics: diagnostics
    )
}

private func loadLegacyDrawingData(
    from url: URL?,
    fileManager: FileManager,
    diagnostics: DiagnosticsSink
) -> Data? {
    guard let url, fileManager.fileExists(atPath: url.path) else {
        return nil
    }

    do {
        let data = try Data(contentsOf: url)
        _ = try PKDrawing(data: data)
        return data
    } catch {
        diagnostics.emit(
            DiagnosticEvent(
                .legacyDrawingRejected,
                error: DiagnosticErrorSnapshot(error)
            )
        )
        return nil
    }
}

private func noteArchiveFields(
    _ archive: NoteArchive,
    revision: UInt64? = nil,
    byteCount: Int? = nil
) -> [String: String] {
    var fields = [
        "block_count": String(archive.document.blocks.count),
        "sketch_count": String(archive.document.blocks.lazy.compactMap(\.drawingData).count),
        "version": String(archive.version),
    ]
    if let revision {
        fields["revision"] = String(revision)
    }
    if let byteCount {
        fields["byte_count"] = String(byteCount)
    }
    return fields
}
