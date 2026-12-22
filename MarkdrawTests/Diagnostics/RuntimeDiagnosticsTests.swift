import XCTest

@testable import Markdraw

final class RuntimeDiagnosticsTests: XCTestCase {
    func testConfigurationParsesFlagsAndSanitizesRunIdentifier() {
        let configuration = RuntimeDiagnosticsConfiguration.parse(
            arguments: [
                "Markdraw",
                "--uitesting",
                "--log-pencil-samples",
                "--diagnostic-run-id",
                "UI test / sketch #1",
            ],
            generatedRunID: "fallback"
        )

        XCTAssertEqual(configuration.runID, "UItestsketch1")
        XCTAssertTrue(configuration.isUITesting)
        XCTAssertTrue(configuration.logsPencilSamples)
    }

    func testConfigurationSupportsEqualsSyntaxAndFallsBackFromEmptyIdentifier() {
        let configured = RuntimeDiagnosticsConfiguration.parse(
            arguments: ["Markdraw", "--diagnostic-run-id=run-42"],
            generatedRunID: "fallback"
        )
        let fallback = RuntimeDiagnosticsConfiguration.parse(
            arguments: ["Markdraw", "--diagnostic-run-id", "///"],
            generatedRunID: "fallback_1"
        )
        let missingValue = RuntimeDiagnosticsConfiguration.parse(
            arguments: ["Markdraw", "--diagnostic-run-id", "--uitesting"],
            generatedRunID: "fallback_2"
        )

        XCTAssertEqual(configured.runID, "run-42")
        XCTAssertEqual(fallback.runID, "fallback_1")
        XCTAssertEqual(missingValue.runID, "fallback_2")
        XCTAssertFalse(configured.isUITesting)
        XCTAssertFalse(configured.logsPencilSamples)
    }

    func testDescriptorMapsRepresentativeEventsToStableCategoriesAndLevels() {
        let expectations: [([DiagnosticCode], DiagnosticCategory, DiagnosticLevel)] = [
            ([.appLaunch], .lifecycle, .notice),
            ([.scenePhaseChanged, .backgroundSaveRequested, .backgroundSaveCompleted], .lifecycle, .info),
            ([.noteLoaded, .saveFinished], .note, .notice),
            ([.noteLoadFailed, .noteMutationFailed, .saveFailed], .note, .error),
            ([.noteMutationApplied, .noteMutationNoop, .autosaveScheduled, .autosaveCancelled], .note, .debug),
            ([.saveStarted], .note, .info),
            ([.persistenceDisabled, .archiveLoaded, .archiveCreated, .archiveRecovered, .legacyDrawingMigrated, .archiveWriteCompleted], .persistence, .notice),
            ([.archiveLoadFailed, .archiveValidationFailed, .archiveRecoveryFailed, .legacyDrawingRejected, .archiveWriteFailed], .persistence, .error),
            ([.archiveWriteSkipped], .persistence, .debug),
            ([.libraryLoaded], .persistence, .info),
            ([.libraryChanged], .persistence, .notice),
            ([.libraryActionFailed], .persistence, .error),
            ([.importStarted, .importSecurityScope, .exportStarted], .fileTransfer, .info),
            ([.importCompleted, .exportCompleted], .fileTransfer, .notice),
            ([.importFailed, .exportFailed], .fileTransfer, .error),
            ([.canvasConnected, .canvasDisconnected, .canvasToolChanged, .canvasInputPolicyChanged, .canvasToolPickerChanged, .canvasInteractionStarted, .canvasInteractionFinished, .canvasDrawingPublished, .canvasUndoPerformed, .canvasRedoPerformed, .canvasReplacementRequested, .canvasReplacementApplied, .canvasRetired, .canvasRetirementReleased], .canvas, .info),
            ([.canvasStaleCallback, .canvasDrawingCoalesced, .canvasUndoRejected, .canvasRedoRejected, .canvasReplacementNoop, .canvasReplacementDeferred], .canvas, .debug),
            ([.canvasReplacementExpired, .canvasRetirementForced, .canvasHistoryRefreshExpired], .canvas, .fault),
            ([.pencilInteractionSummary, .pencilDoubleTap, .pencilSqueeze], .pencil, .info),
            ([.pencilHoverTransition, .pencilSample, .pencilHoverSample], .pencil, .debug),
            ([.pencilDrawingDecodeFailed], .pencil, .error),
        ]
        var covered = Set<DiagnosticCode>()

        for (codes, category, level) in expectations {
            for code in codes {
                XCTAssertTrue(covered.insert(code).inserted, "Duplicate expectation for \(code)")
                XCTAssertDescriptor(code, category: category, level: level)
            }
        }

        XCTAssertEqual(covered, Set(DiagnosticCode.allCases))
    }

    func testEveryDiagnosticCodeProducesItsStableRawCode() {
        let expected: [DiagnosticCode: String] = [
            .appLaunch: "app.launch",
            .archiveCreated: "archive.created",
            .archiveLoadFailed: "archive.load.failed",
            .archiveLoaded: "archive.loaded",
            .archiveRecovered: "archive.recovered",
            .archiveRecoveryFailed: "archive.recovery.failed",
            .archiveValidationFailed: "archive.validation.failed",
            .archiveWriteCompleted: "archive.write.completed",
            .archiveWriteFailed: "archive.write.failed",
            .archiveWriteSkipped: "archive.write.skipped",
            .autosaveCancelled: "autosave.cancelled",
            .autosaveScheduled: "autosave.scheduled",
            .backgroundSaveCompleted: "scene.save.completed",
            .backgroundSaveRequested: "scene.save.requested",
            .canvasConnected: "canvas.connected",
            .canvasDisconnected: "canvas.disconnected",
            .canvasDrawingCoalesced: "canvas.drawing.coalesced",
            .canvasDrawingPublished: "canvas.drawing.published",
            .canvasHistoryRefreshExpired: "canvas.history-refresh.expired",
            .canvasInputPolicyChanged: "canvas.input-policy.changed",
            .canvasInteractionFinished: "canvas.interaction.finished",
            .canvasInteractionStarted: "canvas.interaction.started",
            .canvasRedoPerformed: "canvas.redo.performed",
            .canvasRedoRejected: "canvas.redo.rejected",
            .canvasReplacementApplied: "canvas.replacement.applied",
            .canvasReplacementDeferred: "canvas.replacement.deferred",
            .canvasReplacementExpired: "canvas.replacement.expired",
            .canvasReplacementNoop: "canvas.replacement.noop",
            .canvasReplacementRequested: "canvas.replacement.requested",
            .canvasRetired: "canvas.retired",
            .canvasRetirementForced: "canvas.retirement.forced",
            .canvasRetirementReleased: "canvas.retirement.released",
            .canvasStaleCallback: "canvas.stale-callback",
            .canvasToolChanged: "canvas.tool.changed",
            .canvasToolPickerChanged: "canvas.tool-picker.changed",
            .canvasUndoPerformed: "canvas.undo.performed",
            .canvasUndoRejected: "canvas.undo.rejected",
            .exportCompleted: "export.completed",
            .exportFailed: "export.failed",
            .exportStarted: "export.started",
            .importCompleted: "import.completed",
            .importFailed: "import.failed",
            .importSecurityScope: "import.security-scope",
            .importStarted: "import.started",
            .legacyDrawingMigrated: "legacy-drawing.migrated",
            .legacyDrawingRejected: "legacy-drawing.rejected",
            .libraryActionFailed: "library.action.failed",
            .libraryChanged: "library.changed",
            .libraryLoaded: "library.loaded",
            .noteLoadFailed: "note.load.failed",
            .noteLoaded: "note.loaded",
            .noteMutationApplied: "note.mutation.applied",
            .noteMutationFailed: "note.mutation.failed",
            .noteMutationNoop: "note.mutation.noop",
            .pencilDoubleTap: "pencil.double-tap",
            .pencilDrawingDecodeFailed: "pencil.drawing.decode.failed",
            .pencilHoverSample: "pencil.hover.sample",
            .pencilHoverTransition: "pencil.hover.transition",
            .pencilInteractionSummary: "pencil.interaction.summary",
            .pencilSample: "pencil.sample",
            .pencilSqueeze: "pencil.squeeze",
            .persistenceDisabled: "persistence.disabled",
            .saveFailed: "save.failed",
            .saveFinished: "save.finished",
            .saveStarted: "save.started",
            .scenePhaseChanged: "scene.phase.changed",
        ]

        XCTAssertEqual(expected.count, DiagnosticCode.allCases.count)
        for code in DiagnosticCode.allCases {
            XCTAssertEqual(diagnosticDescriptor(for: DiagnosticEvent(code)).code, expected[code])
        }
    }

    func testDescriptorSeparatesErrorsAndSensitiveFieldsFromPublicSummary() {
        let secret = "Secret note title"
        let identifier = UUID()
        let event = DiagnosticEvent(
            .importFailed,
            publicFields: [
                "absolute_url": "file:///private/notes/Secret.markdrawnote",
                "document": "Unrecognized document content",
                "identifier": identifier.uuidString,
                "kind": "note",
                "markdown_source": "# Confidential",
                "message": secret,
                "note_title": secret,
                "path": "/private/notes/Secret.markdrawnote",
                "title": secret,
            ],
            privateHashFields: ["block_id": UUID().uuidString],
            error: DiagnosticErrorSnapshot(TestDiagnosticError.failed(secret))
        )

        let descriptor = diagnosticDescriptor(for: event)

        XCTAssertEqual(descriptor.category, .fileTransfer)
        XCTAssertEqual(descriptor.level, .error)
        XCTAssertTrue(descriptor.publicSummary.contains("kind=note"))
        XCTAssertTrue(descriptor.publicSummary.contains("error_domain="))
        XCTAssertFalse(descriptor.publicSummary.contains(secret))
        XCTAssertFalse(descriptor.publicSummary.contains("Confidential"))
        XCTAssertFalse(descriptor.publicSummary.contains("Unrecognized document content"))
        XCTAssertFalse(descriptor.publicSummary.contains(identifier.uuidString))
        XCTAssertFalse(descriptor.publicSummary.contains("/private/notes"))
        XCTAssertTrue(descriptor.privateSummary.contains(secret))
        XCTAssertTrue(descriptor.privateHashSummary.contains(identifier.uuidString))
        XCTAssertFalse(diagnosticTrace([event]).contains(secret))
        XCTAssertTrue(diagnosticTrace([event]).contains("private=<redacted>"))
        XCTAssertTrue(diagnosticTrace([event]).contains("hashes=<redacted>"))
    }

    func testDisabledSinkReportsEveryLevelDisabled() {
        for level in DiagnosticLevel.allCases {
            XCTAssertFalse(DiagnosticsSink.disabled.isEnabled(level))
        }
    }

    func testApprovedOperationalFieldsRemainPublicAfterRouting() {
        let descriptor = diagnosticDescriptor(
            for: DiagnosticEvent(
                .importCompleted,
                publicFields: [
                    "byte_count": "128",
                    "duration_ms": "12.5000",
                    "kind": "drawing",
                    "mode": "replace",
                    "origin": "starter-fallback",
                ]
            )
        )

        XCTAssertTrue(descriptor.publicSummary.contains("byte_count=128"))
        XCTAssertTrue(descriptor.publicSummary.contains("duration_ms=12.5000"))
        XCTAssertTrue(descriptor.publicSummary.contains("kind=drawing"))
        XCTAssertTrue(descriptor.publicSummary.contains("mode=replace"))
        XCTAssertTrue(descriptor.publicSummary.contains("origin=starter-fallback"))
        XCTAssertTrue(descriptor.privateSummary.isEmpty)
    }

    func testCapturesRemainIsolatedUnderConcurrentEmission() {
        let first = DiagnosticCapture()
        let second = DiagnosticCapture()

        DispatchQueue.concurrentPerform(iterations: 200) { index in
            let target = index.isMultiple(of: 2) ? first.sink : second.sink
            target.emit(
                DiagnosticEvent(
                    index.isMultiple(of: 2) ? .noteMutationApplied : .canvasDrawingPublished,
                    publicFields: ["iteration": String(index)]
                )
            )
        }

        XCTAssertEqual(first.events.count, 100)
        XCTAssertEqual(second.events.count, 100)
        XCTAssertTrue(first.events.allSatisfy { $0.code == .noteMutationApplied })
        XCTAssertTrue(second.events.allSatisfy { $0.code == .canvasDrawingPublished })
    }

    func testPersistenceManifestOmitsFileNamesAndAbsoluteLocations() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let secretName = "Customer-Secret-\(UUID().uuidString).markdrawnote"
        try Data([0, 1, 2]).write(to: directory.appendingPathComponent(secretName))

        let manifest = persistenceManifest(for: directory)

        XCTAssertTrue(manifest.contains("kind=note-archive"))
        XCTAssertTrue(manifest.contains("byte_count=3"))
        XCTAssertFalse(manifest.contains(secretName))
        XCTAssertFalse(manifest.contains(directory.path))
    }

    func testFileTransferHelperEmitsSuccessfulImportSequence() throws {
        let capture = DiagnosticCapture()
        defer { capture.attach(to: self) }
        var dates = [
            Date(timeIntervalSince1970: 10),
            Date(timeIntervalSince1970: 10.125),
        ]

        let result: String = try performDiagnosticFileTransfer(
            direction: .importFile,
            kind: "note",
            diagnostics: capture.sink,
            now: { dates.removeFirst() }
        ) {
            ("validated", ["action": "validated", "byte_count": "64"])
        }

        XCTAssertEqual(result, "validated")
        XCTAssertEqual(capture.events.map(\.code), [.importStarted, .importCompleted])
        XCTAssertEqual(capture.events.last?.publicFields["duration_ms"], "125")
        let descriptor = diagnosticDescriptor(for: try XCTUnwrap(capture.events.last))
        XCTAssertTrue(descriptor.publicSummary.contains("action=validated"))
        XCTAssertTrue(descriptor.privateSummary.isEmpty)
    }

    func testFileTransferHelperEmitsRedactedExportFailureSequence() {
        let capture = DiagnosticCapture()
        defer { capture.attach(to: self) }
        let secret = "private transfer failure"

        XCTAssertThrowsError(
            try performDiagnosticFileTransfer(
                direction: .exportFile,
                kind: "note",
                failureFields: ["stage": "write"],
                diagnostics: capture.sink,
                now: { Date(timeIntervalSince1970: 10) }
            ) { () -> (result: String, completionFields: [String: String]) in
                throw TestDiagnosticError.failed(secret)
            }
        )

        XCTAssertEqual(capture.events.map(\.code), [.exportStarted, .exportFailed])
        XCTAssertEqual(capture.events.last?.publicFields["stage"], "write")
        XCTAssertFalse(diagnosticTrace(capture.events).contains(secret))
    }
}

private enum TestDiagnosticError: LocalizedError {
    case failed(String)

    var errorDescription: String? {
        switch self {
        case let .failed(message):
            message
        }
    }
}

private func XCTAssertDescriptor(
    _ code: DiagnosticCode,
    category: DiagnosticCategory,
    level: DiagnosticLevel,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    let descriptor = diagnosticDescriptor(for: DiagnosticEvent(code))
    XCTAssertEqual(descriptor.category, category, file: file, line: line)
    XCTAssertEqual(descriptor.level, level, file: file, line: line)
}
