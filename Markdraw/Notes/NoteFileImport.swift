import Foundation
import PencilKit

enum ImportedFile: Equatable, Sendable {
    case note(NoteDocument)
    case drawing(Data)
}

/// A note or drawing from outside the library that was read and checked, but not used for anything yet.
struct NoteFileImport: Sendable {
    let file: ImportedFile

    private let byteCount: Int
    private let startedAt: Date

    init(readingFrom url: URL, diagnostics: DiagnosticsSink) throws {
        startedAt = Date()
        let kind = importedFileKind(url)
        diagnostics.emit(DiagnosticEvent(.importStarted, publicFields: ["kind": kind]))
        let hasScopedAccess = url.startAccessingSecurityScopedResource()
        diagnostics.emit(
            DiagnosticEvent(
                .importSecurityScope,
                publicFields: ["acquired": String(hasScopedAccess), "kind": kind]
            )
        )
        defer {
            if hasScopedAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }

        do {
            let data = try Data(contentsOf: url)
            byteCount = data.count
            if kind == "drawing" {
                _ = try PKDrawing(data: data)
                file = .drawing(data)
            } else {
                file = .note(try decodeNoteArchive(data).document)
            }
        } catch {
            diagnostics.emit(
                DiagnosticEvent(
                    .importFailed,
                    publicFields: [
                        "duration_ms": importDuration(since: startedAt),
                        "kind": kind,
                        "stage": "read-or-validate",
                    ],
                    error: DiagnosticErrorSnapshot(error)
                )
            )
            throw error
        }
        diagnostics.emit(
            completedEvent(action: kind == "unknown" ? "validated-fallback-type" : "validated")
        )
    }

    /// Reports how long the import took, up to `action`.
    func completedEvent(action: String) -> DiagnosticEvent {
        var fields = [
            "action": action,
            "byte_count": String(byteCount),
            "duration_ms": importDuration(since: startedAt),
        ]
        switch file {
        case let .note(document):
            fields["kind"] = "note"
            fields.merge(notePageFields(document.page)) { current, _ in current }
        case .drawing:
            fields["kind"] = "drawing"
        }
        return DiagnosticEvent(.importCompleted, publicFields: fields)
    }
}

private func importedFileKind(_ url: URL) -> String {
    switch url.pathExtension.lowercased() {
    case "markdraw":
        "drawing"
    case noteFileExtension:
        "note"
    default:
        "unknown"
    }
}

private func importDuration(since start: Date) -> String {
    String(Int((Date().timeIntervalSince(start) * 1_000).rounded()))
}
