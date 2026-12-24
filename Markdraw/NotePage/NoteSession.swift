import Combine
import Foundation

enum NoteSaveTrigger: String, Equatable, Sendable {
    case manual
    case autosave
    case background
    case noteImport = "note-import"
}

enum NoteSessionSaveOutcome: Equatable, Sendable {
    case saved(NoteArchiveSaveDisposition)
    case persistenceUnavailable
    case failed
}

typealias NoteArchiveSaveOperation = @Sendable (
    NoteArchive,
    UInt64
) async throws -> NoteArchiveSaveDisposition

struct NoteSessionBootstrap: Sendable {
    let result: NoteLoadResult
    let save: NoteArchiveSaveOperation
}

struct NoteSessionDependencies: Sendable {
    let diagnostics: DiagnosticsSink
    let now: @Sendable () -> Date
    let sleep: @Sendable (Duration) async throws -> Void
    let bootstrap: @Sendable (DiagnosticsSink) throws -> NoteSessionBootstrap

    static func live(
        diagnostics: DiagnosticsSink = .disabled,
        now: @escaping @Sendable () -> Date = Date.init,
        bootstrap: @escaping @Sendable (DiagnosticsSink) throws -> NoteSessionBootstrap
    ) -> NoteSessionDependencies {
        NoteSessionDependencies(
            diagnostics: diagnostics,
            now: now,
            sleep: { duration in
                try await Task.sleep(for: duration)
            },
            bootstrap: bootstrap
        )
    }
}

@MainActor
final class NoteSession: ObservableObject {
    @Published private(set) var document: NoteDocument
    @Published private(set) var statusMessage: String?

    /// Goes up with every change to the document.
    private(set) var revision: UInt64 = 0

    private let diagnostics: DiagnosticsSink
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (Duration) async throws -> Void
    private let saveArchive: NoteArchiveSaveOperation?
    private var autosaveTask: Task<Void, Never>?
    private var autosaveRevision: UInt64?

    init(dependencies: NoteSessionDependencies) {
        diagnostics = dependencies.diagnostics
        now = dependencies.now
        sleep = dependencies.sleep

        do {
            let bootstrap = try dependencies.bootstrap(diagnostics)
            document = bootstrap.result.archive.document
            saveArchive = bootstrap.save
            statusMessage = noteLoadStatus(bootstrap.result.origin)
            diagnostics.emit(
                DiagnosticEvent(
                    .noteLoaded,
                    publicFields: noteFields(
                        document,
                        origin: diagnosticName(bootstrap.result.origin)
                    )
                )
            )
        } catch {
            document = makeStarterNote()
            saveArchive = nil
            statusMessage = "Local autosave is unavailable: \(error.localizedDescription)"
            diagnostics.emit(
                DiagnosticEvent(
                    .noteLoadFailed,
                    publicFields: noteFields(document, origin: "starter-fallback"),
                    error: DiagnosticErrorSnapshot(error)
                )
            )
            diagnostics.emit(
                DiagnosticEvent(
                    .persistenceDisabled,
                    publicFields: ["reason": "bootstrap-failed"]
                )
            )
        }
    }

    var archive: NoteArchive {
        NoteArchive(document: document)
    }

    func rename(_ title: String) {
        apply(.rename(title: title, updatedAt: now()))
    }

    func updatePage(_ page: NotePage) {
        apply(.updatePage(page, updatedAt: now()))
    }

    /// Adds a drawing below everything on the page.
    func appendDrawing(_ drawingData: Data) throws {
        try applyThrowing(.appendDrawing(drawingData, updatedAt: now()))
    }

    /// Adds an imported note's page below everything on this one.
    func append(_ importedDocument: NoteDocument) throws {
        try applyThrowing(.appendPage(importedDocument.page, updatedAt: now()))
    }

    func replace(with importedDocument: NoteDocument) throws {
        try applyThrowing(.replace(document: importedDocument, updatedAt: now()))
    }

    @discardableResult
    func saveNow(
        message: String = "Note saved",
        trigger: NoteSaveTrigger = .manual
    ) async -> NoteSessionSaveOutcome {
        cancelAutosave(reason: trigger.rawValue)
        guard let saveArchive else {
            return .persistenceUnavailable
        }

        let snapshot = archive
        let snapshotRevision = revision
        let startedAt = now()
        diagnostics.emit(saveStartedEvent(trigger: trigger, revision: snapshotRevision))

        do {
            let disposition = try await saveArchive(snapshot, snapshotRevision)
            statusMessage = message
            diagnostics.emit(
                saveFinishedEvent(
                    trigger: trigger,
                    revision: snapshotRevision,
                    disposition: disposition,
                    duration: now().timeIntervalSince(startedAt)
                )
            )
            return .saved(disposition)
        } catch {
            statusMessage = "Save failed: \(error.localizedDescription)"
            diagnostics.emit(
                DiagnosticEvent(
                    .saveFailed,
                    publicFields: [
                        "revision": String(snapshotRevision),
                        "trigger": trigger.rawValue,
                        "duration_ms": String(
                            Int((now().timeIntervalSince(startedAt) * 1_000).rounded())
                        ),
                    ],
                    error: DiagnosticErrorSnapshot(error)
                )
            )
            return .failed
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
        let updatedDocument: NoteDocument
        do {
            updatedDocument = try reduceNote(document, action: action)
        } catch {
            diagnostics.emit(
                DiagnosticEvent(
                    .noteMutationFailed,
                    publicFields: ["action": diagnosticName(action)],
                    error: DiagnosticErrorSnapshot(error)
                )
            )
            throw error
        }

        guard updatedDocument != document else {
            diagnostics.emit(
                DiagnosticEvent(
                    .noteMutationNoop,
                    publicFields: [
                        "action": diagnosticName(action),
                        "revision": String(revision),
                    ]
                )
            )
            return
        }

        document = updatedDocument
        revision &+= 1
        diagnostics.emit(
            DiagnosticEvent(
                .noteMutationApplied,
                publicFields: noteFields(
                    document,
                    action: diagnosticName(action),
                    revision: revision
                )
            )
        )
        scheduleAutosave()
    }

    private func scheduleAutosave() {
        guard saveArchive != nil else {
            return
        }

        cancelAutosave(reason: "rescheduled")
        let snapshot = archive
        let snapshotRevision = revision
        autosaveRevision = snapshotRevision
        diagnostics.emit(
            DiagnosticEvent(
                .autosaveScheduled,
                publicFields: [
                    "delay_ms": "500",
                    "revision": String(snapshotRevision),
                ]
            )
        )

        autosaveTask = Task { [weak self] in
            guard let self, let saveArchive = self.saveArchive else {
                return
            }

            var saveStartedAt: Date?
            do {
                try await self.sleep(.milliseconds(500))
                try Task.checkCancellation()
                let startedAt = self.now()
                saveStartedAt = startedAt
                self.diagnostics.emit(
                    self.saveStartedEvent(trigger: .autosave, revision: snapshotRevision)
                )
                let disposition = try await saveArchive(snapshot, snapshotRevision)
                self.diagnostics.emit(
                    self.saveFinishedEvent(
                        trigger: .autosave,
                        revision: snapshotRevision,
                        disposition: disposition,
                        duration: self.now().timeIntervalSince(startedAt)
                    )
                )
                guard self.revision == snapshotRevision else {
                    return
                }
                self.autosaveTask = nil
                self.autosaveRevision = nil
                self.statusMessage = "Autosaved"
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self.autosaveRevision == snapshotRevision else {
                    return
                }
                self.autosaveTask = nil
                self.autosaveRevision = nil
                self.statusMessage = "Autosave failed: \(error.localizedDescription)"
                var fields = [
                    "revision": String(snapshotRevision),
                    "trigger": NoteSaveTrigger.autosave.rawValue,
                ]
                if let saveStartedAt {
                    fields["duration_ms"] = String(
                        Int((self.now().timeIntervalSince(saveStartedAt) * 1_000).rounded())
                    )
                }
                self.diagnostics.emit(
                    DiagnosticEvent(
                        .saveFailed,
                        publicFields: fields,
                        error: DiagnosticErrorSnapshot(error)
                    )
                )
            }
        }
    }

    private func cancelAutosave(reason: String) {
        guard let autosaveTask else {
            return
        }
        autosaveTask.cancel()
        self.autosaveTask = nil
        diagnostics.emit(
            DiagnosticEvent(
                .autosaveCancelled,
                publicFields: [
                    "reason": reason,
                    "revision": String(autosaveRevision ?? revision),
                ]
            )
        )
        autosaveRevision = nil
    }

    private func saveStartedEvent(
        trigger: NoteSaveTrigger,
        revision: UInt64
    ) -> DiagnosticEvent {
        DiagnosticEvent(
            .saveStarted,
            publicFields: [
                "revision": String(revision),
                "trigger": trigger.rawValue,
            ]
        )
    }

    private func saveFinishedEvent(
        trigger: NoteSaveTrigger,
        revision: UInt64,
        disposition: NoteArchiveSaveDisposition,
        duration: TimeInterval
    ) -> DiagnosticEvent {
        DiagnosticEvent(
            .saveFinished,
            publicFields: [
                "disposition": diagnosticName(disposition),
                "duration_ms": String(Int((duration * 1_000).rounded())),
                "revision": String(revision),
                "trigger": trigger.rawValue,
            ]
        )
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

private func diagnosticName(_ origin: NoteLoadOrigin) -> String {
    switch origin {
    case .existing:
        "existing"
    case .created:
        "created"
    case .migratedLegacy:
        "migrated-legacy"
    case .recoveredCorrupt:
        "recovered-corrupt"
    }
}

private func diagnosticName(_ disposition: NoteArchiveSaveDisposition) -> String {
    switch disposition {
    case .written:
        "written"
    case .skippedStale:
        "skipped-stale"
    case .skippedDuplicate:
        "skipped-duplicate"
    }
}

private func diagnosticName(_ action: NoteAction) -> String {
    switch action {
    case .rename:
        "rename"
    case .updatePage:
        "update-page"
    case .appendDrawing:
        "append-drawing"
    case .appendPage:
        "append-page"
    case .replace:
        "replace"
    }
}

private func noteFields(
    _ document: NoteDocument,
    origin: String? = nil,
    action: String? = nil,
    revision: UInt64? = nil
) -> [String: String] {
    var fields = notePageFields(document.page)
    if let origin {
        fields["origin"] = origin
    }
    if let action {
        fields["action"] = action
    }
    if let revision {
        fields["revision"] = String(revision)
    }
    return fields
}
