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
    case invalidDrawingData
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
    private(set) var destinationURL: URL

    private let fileManager: FileManager
    private let diagnostics: DiagnosticsSink
    private var highestSeenRevision: UInt64?
    private var latestSavedRevision: UInt64?

    /// Pass `savedRevision` when the file already holds that revision, so that saving it again leaves the file alone.
    init(
        destinationURL: URL,
        savedRevision: UInt64? = nil,
        fileManager: FileManager = .default,
        diagnostics: DiagnosticsSink = .disabled
    ) {
        self.destinationURL = destinationURL
        self.fileManager = fileManager
        self.diagnostics = diagnostics
        highestSeenRevision = savedRevision
        latestSavedRevision = savedRevision
    }

    /// Sends later saves to the file's new location after it was renamed or moved.
    func relocate(to url: URL) {
        destinationURL = url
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

/// Where the app kept its only note before it had a library.
let legacyNoteStorageURL = URL.applicationSupportDirectory
    .appendingPathComponent("Markdraw", isDirectory: true)
    .appendingPathComponent("Current.markdrawnote")

func validateNoteDocument(_ document: NoteDocument) throws {
    guard let ink = document.page.ink else {
        return
    }
    do {
        _ = try PKDrawing(data: ink.drawingData)
    } catch {
        throw NoteArchiveValidationError.invalidDrawingData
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

/// Reads a note of any version. The file itself stays as it is until the note is saved again.
func decodeNoteArchive(_ data: Data) throws -> NoteArchive {
    let decoder = PropertyListDecoder()
    let version = try decoder.decode(NoteArchiveHeader.self, from: data).version
    guard version != NoteArchiveVersion1.version else {
        return try decoder.decode(NoteArchiveVersion1.self, from: data).upgraded()
    }
    guard version == NoteArchive.currentVersion else {
        throw NoteArchiveValidationError.unsupportedVersion(
            expected: NoteArchive.currentVersion,
            received: version
        )
    }

    let archive = try decoder.decode(NoteArchive.self, from: data)
    try validateNoteDocument(archive.document)
    return archive
}

private struct NoteArchiveHeader: Decodable {
    let version: Int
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
                let archive = NoteArchive(document: makeStarterNote(now: now, noteID: noteID))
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

    let migratedDrawing = loadLegacyDrawing(
        from: legacyDrawingURL,
        fileManager: fileManager,
        diagnostics: diagnostics
    )
    var builder = NotePageBuilder()
    if let migratedDrawing {
        builder.append(migratedDrawing)
    }
    let archive = NoteArchive(
        document: makeStarterNote(now: now, noteID: noteID, page: builder.page)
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

    if migratedDrawing != nil {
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
        origin: migratedDrawing == nil ? .created : .migratedLegacy
    )
}

private func loadLegacyDrawing(
    from url: URL?,
    fileManager: FileManager,
    diagnostics: DiagnosticsSink
) -> PKDrawing? {
    guard let url, fileManager.fileExists(atPath: url.path) else {
        return nil
    }

    do {
        return try PKDrawing(data: Data(contentsOf: url))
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
    var fields = notePageFields(archive.document.page)
    fields["version"] = String(archive.version)
    if let revision {
        fields["revision"] = String(revision)
    }
    if let byteCount {
        fields["byte_count"] = String(byteCount)
    }
    return fields
}

/// How much is on a page, without saying what.
func notePageFields(_ page: NotePage) -> [String: String] {
    [
        "character_count": String(page.markdown.utf16.count),
        "stroke_count": String(page.ink?.anchors.count ?? 0),
    ]
}
