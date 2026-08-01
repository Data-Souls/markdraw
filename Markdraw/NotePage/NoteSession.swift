import Combine
import Foundation
import PencilKit

@MainActor
final class NoteSession: ObservableObject {
    @Published private(set) var document: NoteDocument
    @Published private(set) var statusMessage: String?

    private let writer: NoteArchiveWriter?
    private var autosaveTask: Task<Void, Never>?
    private var revision: UInt64 = 0

    init(isUITesting: Bool = ProcessInfo.processInfo.arguments.contains("--uitesting")) {
        if isUITesting {
            document = makeStarterNote()
            writer = nil
            statusMessage = nil
            return
        }

        do {
            let storageURL = try noteStorageURL()
            let result = try loadCurrentNoteArchive()
            document = result.archive.document
            writer = NoteArchiveWriter(destinationURL: storageURL)
            statusMessage = noteLoadStatus(result.origin)
        } catch {
            document = makeStarterNote()
            writer = nil
            statusMessage = "Local autosave is unavailable: \(error.localizedDescription)"
        }
    }

    var archive: NoteArchive {
        NoteArchive(document: document)
    }

    func rename(_ title: String) {
        apply(.rename(title: title, updatedAt: Date()))
    }

    func updateMarkdown(id: UUID, source: String) {
        apply(.updateMarkdown(id: id, source: source, updatedAt: Date()))
    }

    func updateSketch(id: UUID, drawingData: Data) throws {
        _ = try PKDrawing(data: drawingData)
        try applyThrowing(.updateSketch(id: id, drawingData: drawingData, updatedAt: Date()))
    }

    func addMarkdown() {
        apply(.addMarkdown(id: UUID(), source: "", updatedAt: Date()))
    }

    func addSketch() {
        apply(
            .addSketch(
                id: UUID(),
                drawingData: PKDrawing().dataRepresentation(),
                updatedAt: Date()
            )
        )
    }

    func appendSketch(drawingData: Data) throws {
        _ = try PKDrawing(data: drawingData)
        try applyThrowing(
            .addSketch(id: UUID(), drawingData: drawingData, updatedAt: Date())
        )
    }

    func deleteBlock(id: UUID) {
        apply(.deleteBlock(id: id, updatedAt: Date()))
    }

    func moveBlock(id: UUID, direction: NoteMoveDirection) {
        apply(.moveBlock(id: id, direction: direction, updatedAt: Date()))
    }

    func replace(with importedDocument: NoteDocument) {
        apply(.replace(document: importedDocument, updatedAt: Date()))
    }

    func append(_ importedDocument: NoteDocument) {
        let identifiers = importedDocument.blocks.map { _ in UUID() }
        apply(
            .append(
                document: importedDocument,
                regeneratedBlockIDs: identifiers,
                updatedAt: Date()
            )
        )
    }

    func saveNow(message: String = "Note saved") async {
        autosaveTask?.cancel()
        guard let writer else {
            if ProcessInfo.processInfo.arguments.contains("--uitesting") {
                statusMessage = message
            }
            return
        }

        let snapshot = archive
        let snapshotRevision = revision

        do {
            _ = try await writer.save(snapshot, revision: snapshotRevision)
            statusMessage = message
        } catch {
            statusMessage = "Save failed: \(error.localizedDescription)"
        }
    }

    func report(_ message: String) {
        statusMessage = message
    }

    private func apply(_ action: NoteAction) {
        do {
            try applyThrowing(action)
        } catch {
            statusMessage = "Update failed: \(error.localizedDescription)"
        }
    }

    private func applyThrowing(_ action: NoteAction) throws {
        let updatedDocument = try reduceNote(document, action: action)
        guard updatedDocument != document else {
            return
        }

        document = updatedDocument
        revision &+= 1
        scheduleAutosave()
    }

    private func scheduleAutosave() {
        guard let writer else {
            return
        }

        autosaveTask?.cancel()
        let snapshot = archive
        let snapshotRevision = revision

        autosaveTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else {
                    return
                }
                _ = try await writer.save(snapshot, revision: snapshotRevision)
                guard let self, self.revision == snapshotRevision else {
                    return
                }
                self.statusMessage = "Autosaved"
            } catch is CancellationError {
                return
            } catch {
                self?.statusMessage = "Autosave failed: \(error.localizedDescription)"
            }
        }
    }
}

private func noteLoadStatus(_ origin: NoteLoadOrigin) -> String? {
    switch origin {
    case .existing, .created:
        return nil
    case .migratedLegacy:
        return "Previous drawing added to this note"
    case let .recoveredCorrupt(url):
        return "Recovered from an unreadable note. Backup: \(url.lastPathComponent)"
    }
}
