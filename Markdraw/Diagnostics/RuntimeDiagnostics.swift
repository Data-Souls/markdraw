import Foundation
import OSLog

enum DiagnosticCategory: String, CaseIterable, Sendable {
    case lifecycle
    case note
    case persistence
    case fileTransfer = "file-transfer"
    case canvas
    case pencil
}

enum DiagnosticLevel: String, CaseIterable, Sendable {
    case debug
    case info
    case notice
    case error
    case fault

    var osLogType: OSLogType {
        switch self {
        case .debug:
            .debug
        case .info:
            .info
        case .notice:
            .default
        case .error:
            .error
        case .fault:
            .fault
        }
    }
}

enum DiagnosticCode: String, CaseIterable, Sendable {
    case appLaunch = "app.launch"
    case scenePhaseChanged = "scene.phase.changed"
    case backgroundSaveRequested = "scene.save.requested"
    case backgroundSaveCompleted = "scene.save.completed"
    case noteLoaded = "note.loaded"
    case noteLoadFailed = "note.load.failed"
    case noteMutationApplied = "note.mutation.applied"
    case noteMutationNoop = "note.mutation.noop"
    case noteMutationFailed = "note.mutation.failed"
    case autosaveScheduled = "autosave.scheduled"
    case autosaveCancelled = "autosave.cancelled"
    case saveStarted = "save.started"
    case saveFinished = "save.finished"
    case saveFailed = "save.failed"
    case persistenceDisabled = "persistence.disabled"
    case archiveLoaded = "archive.loaded"
    case archiveLoadFailed = "archive.load.failed"
    case archiveCreated = "archive.created"
    case archiveValidationFailed = "archive.validation.failed"
    case archiveRecovered = "archive.recovered"
    case archiveRecoveryFailed = "archive.recovery.failed"
    case legacyDrawingMigrated = "legacy-drawing.migrated"
    case legacyDrawingRejected = "legacy-drawing.rejected"
    case archiveWriteCompleted = "archive.write.completed"
    case archiveWriteSkipped = "archive.write.skipped"
    case archiveWriteFailed = "archive.write.failed"
    case libraryLoaded = "library.loaded"
    case libraryChanged = "library.changed"
    case libraryActionFailed = "library.action.failed"
    case importStarted = "import.started"
    case importSecurityScope = "import.security-scope"
    case importCompleted = "import.completed"
    case importFailed = "import.failed"
    case exportStarted = "export.started"
    case exportCompleted = "export.completed"
    case exportFailed = "export.failed"
    case canvasConnected = "canvas.connected"
    case canvasDisconnected = "canvas.disconnected"
    case canvasStaleCallback = "canvas.stale-callback"
    case canvasToolChanged = "canvas.tool.changed"
    case canvasInputPolicyChanged = "canvas.input-policy.changed"
    case canvasToolPickerChanged = "canvas.tool-picker.changed"
    case canvasInteractionStarted = "canvas.interaction.started"
    case canvasInteractionFinished = "canvas.interaction.finished"
    case canvasDrawingPublished = "canvas.drawing.published"
    case canvasDrawingCoalesced = "canvas.drawing.coalesced"
    case canvasUndoPerformed = "canvas.undo.performed"
    case canvasUndoRejected = "canvas.undo.rejected"
    case canvasRedoPerformed = "canvas.redo.performed"
    case canvasRedoRejected = "canvas.redo.rejected"
    case canvasReplacementRequested = "canvas.replacement.requested"
    case canvasReplacementNoop = "canvas.replacement.noop"
    case canvasReplacementDeferred = "canvas.replacement.deferred"
    case canvasReplacementApplied = "canvas.replacement.applied"
    case canvasReplacementExpired = "canvas.replacement.expired"
    case canvasRetired = "canvas.retired"
    case canvasRetirementReleased = "canvas.retirement.released"
    case canvasRetirementForced = "canvas.retirement.forced"
    case canvasHistoryRefreshExpired = "canvas.history-refresh.expired"
    case pencilInteractionSummary = "pencil.interaction.summary"
    case pencilHoverTransition = "pencil.hover.transition"
    case pencilDoubleTap = "pencil.double-tap"
    case pencilSqueeze = "pencil.squeeze"
    case pencilSample = "pencil.sample"
    case pencilHoverSample = "pencil.hover.sample"
    case pencilDrawingDecodeFailed = "pencil.drawing.decode.failed"
}

struct DiagnosticErrorSnapshot: Equatable, Sendable {
    let type: String
    let domain: String
    let code: Int
    let description: String

    init(_ error: any Error) {
        let nsError = error as NSError
        type = String(reflecting: Swift.type(of: error))
        domain = nsError.domain
        code = nsError.code
        description = nsError.localizedDescription
    }
}

struct DiagnosticEvent: Equatable, Sendable {
    let code: DiagnosticCode
    let publicFields: [String: String]
    let privateFields: [String: String]
    let privateHashFields: [String: String]
    let error: DiagnosticErrorSnapshot?

    init(
        _ code: DiagnosticCode,
        publicFields: [String: String] = [:],
        privateFields: [String: String] = [:],
        privateHashFields: [String: String] = [:],
        error: DiagnosticErrorSnapshot? = nil
    ) {
        self.code = code
        self.publicFields = publicFields
        self.privateFields = privateFields
        self.privateHashFields = privateHashFields
        self.error = error
    }
}

struct DiagnosticDescriptor: Equatable, Sendable {
    let code: String
    let category: DiagnosticCategory
    let level: DiagnosticLevel
    let publicSummary: String
    let privateSummary: String
    let privateHashSummary: String
}

func diagnosticDescriptor(for event: DiagnosticEvent) -> DiagnosticDescriptor {
    let metadata = diagnosticMetadata(for: event.code)
    var publicFields = event.publicFields
    var privateFields = event.privateFields
    var privateHashFields = event.privateHashFields

    for key in Array(publicFields.keys) where diagnosticPrivacy(
        for: key,
        value: publicFields[key] ?? ""
    ) != .publicValue {
        guard let value = publicFields.removeValue(forKey: key) else {
            continue
        }
        switch diagnosticPrivacy(for: key, value: value) {
        case .publicValue:
            break
        case .privateValue:
            privateFields[key] = value
        case .privateHash:
            privateHashFields[key] = value
        }
    }

    if let error = event.error {
        publicFields["error_type"] = error.type
        publicFields["error_domain"] = error.domain
        publicFields["error_code"] = String(error.code)
        privateFields["error_description"] = error.description
    }

    return DiagnosticDescriptor(
        code: event.code.rawValue,
        category: metadata.category,
        level: metadata.level,
        publicSummary: diagnosticSummary(publicFields),
        privateSummary: diagnosticSummary(privateFields),
        privateHashSummary: diagnosticSummary(privateHashFields)
    )
}

struct DiagnosticsSink: Sendable {
    private let isLevelEnabled: @Sendable (DiagnosticLevel) -> Bool
    private let emitEvent: @Sendable (DiagnosticEvent) -> Void

    init(
        isEnabled: @escaping @Sendable (DiagnosticLevel) -> Bool = { _ in true },
        emit: @escaping @Sendable (DiagnosticEvent) -> Void
    ) {
        isLevelEnabled = isEnabled
        emitEvent = emit
    }

    func isEnabled(_ level: DiagnosticLevel) -> Bool {
        isLevelEnabled(level)
    }

    func emit(_ event: DiagnosticEvent) {
        emitEvent(event)
    }

    static let disabled = DiagnosticsSink(isEnabled: { _ in false }) { _ in }

    static func live(runID: String) -> DiagnosticsSink {
        DiagnosticsSink(
            isEnabled: { level in
                MarkdrawLoggers.pencilLog.isEnabled(type: level.osLogType)
            },
            emit: { event in
                let descriptor = diagnosticDescriptor(for: event)
                let logger = markdrawLogger(for: descriptor.category)
                logger.log(
                    level: descriptor.level.osLogType,
                    "event=\(descriptor.code, privacy: .public) run=\(runID, privacy: .public) public=\(descriptor.publicSummary, privacy: .public) private=\(descriptor.privateSummary, privacy: .private) hashes=\(descriptor.privateHashSummary, privacy: .private(mask: .hash))"
                )
            }
        )
    }
}

struct RuntimeDiagnosticsConfiguration: Equatable, Sendable {
    let runID: String
    let logsPencilSamples: Bool
    let isUITesting: Bool

    static func parse(
        arguments: [String],
        generatedRunID: String = UUID().uuidString
    ) -> RuntimeDiagnosticsConfiguration {
        RuntimeDiagnosticsConfiguration(
            runID: diagnosticRunID(arguments: arguments, fallback: generatedRunID),
            logsPencilSamples: arguments.contains("--log-pencil-samples"),
            isUITesting: arguments.contains("--uitesting")
        )
    }
}

struct RuntimeDiagnostics: Sendable {
    let configuration: RuntimeDiagnosticsConfiguration
    let sink: DiagnosticsSink

    static let disabled = RuntimeDiagnostics(
        configuration: RuntimeDiagnosticsConfiguration(
            runID: "disabled",
            logsPencilSamples: false,
            isUITesting: false
        ),
        sink: .disabled
    )

    static func live(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        generatedRunID: String = UUID().uuidString
    ) -> RuntimeDiagnostics {
        let configuration = RuntimeDiagnosticsConfiguration.parse(
            arguments: arguments,
            generatedRunID: generatedRunID
        )
        return RuntimeDiagnostics(
            configuration: configuration,
            sink: .live(runID: configuration.runID)
        )
    }
}

private func diagnosticMetadata(
    for code: DiagnosticCode
) -> (category: DiagnosticCategory, level: DiagnosticLevel) {
    switch code {
    case .appLaunch, .scenePhaseChanged, .backgroundSaveRequested, .backgroundSaveCompleted:
        return (.lifecycle, code == .appLaunch ? .notice : .info)
    case .noteLoaded:
        return (.note, .notice)
    case .noteLoadFailed, .noteMutationFailed, .saveFailed:
        return (.note, .error)
    case .noteMutationApplied, .noteMutationNoop, .autosaveScheduled, .autosaveCancelled:
        return (.note, .debug)
    case .saveStarted:
        return (.note, .info)
    case .saveFinished:
        return (.note, .notice)
    case .persistenceDisabled:
        return (.persistence, .notice)
    case .archiveLoaded, .archiveCreated, .archiveWriteCompleted:
        return (.persistence, .notice)
    case .archiveLoadFailed, .archiveValidationFailed, .archiveRecoveryFailed,
         .legacyDrawingRejected, .archiveWriteFailed:
        return (.persistence, .error)
    case .archiveRecovered, .legacyDrawingMigrated:
        return (.persistence, .notice)
    case .archiveWriteSkipped:
        return (.persistence, .debug)
    case .libraryLoaded:
        return (.persistence, .info)
    case .libraryChanged:
        return (.persistence, .notice)
    case .libraryActionFailed:
        return (.persistence, .error)
    case .importStarted, .importSecurityScope, .exportStarted:
        return (.fileTransfer, .info)
    case .importCompleted, .exportCompleted:
        return (.fileTransfer, .notice)
    case .importFailed, .exportFailed:
        return (.fileTransfer, .error)
    case .canvasConnected, .canvasDisconnected, .canvasToolChanged,
         .canvasInputPolicyChanged, .canvasToolPickerChanged, .canvasInteractionStarted,
         .canvasInteractionFinished, .canvasDrawingPublished, .canvasUndoPerformed,
         .canvasRedoPerformed, .canvasReplacementRequested, .canvasReplacementApplied,
         .canvasRetired, .canvasRetirementReleased:
        return (.canvas, .info)
    case .canvasStaleCallback, .canvasDrawingCoalesced, .canvasUndoRejected,
         .canvasRedoRejected, .canvasReplacementNoop, .canvasReplacementDeferred:
        return (.canvas, .debug)
    case .canvasReplacementExpired, .canvasRetirementForced, .canvasHistoryRefreshExpired:
        return (.canvas, .fault)
    case .pencilInteractionSummary, .pencilDoubleTap, .pencilSqueeze:
        return (.pencil, .info)
    case .pencilHoverTransition, .pencilSample, .pencilHoverSample:
        return (.pencil, .debug)
    case .pencilDrawingDecodeFailed:
        return (.pencil, .error)
    }
}

private func diagnosticSummary(_ fields: [String: String]) -> String {
    fields.keys.sorted().map { key in
        "\(key)=\(fields[key] ?? "")"
    }.joined(separator: " ")
}

private enum DiagnosticFieldPrivacy {
    case publicValue
    case privateValue
    case privateHash
}

private func diagnosticPrivacy(
    for key: String,
    value: String
) -> DiagnosticFieldPrivacy {
    let normalized = key.lowercased().replacingOccurrences(of: "-", with: "_")
    let tokens = normalized.split(separator: "_").map(String.init)
    if normalized == "run_id", sanitizedRunID(value) == value {
        return .publicValue
    }
    if normalized != "run_id",
       (tokens.contains("id") || tokens.contains("identifier") || tokens.contains("uuid")
        || containsUUID(value)) {
        return .privateHash
    }
    if normalized == "x" || normalized == "y"
        || tokens.contains("title")
        || tokens.contains("source")
        || tokens.contains("markdown")
        || tokens.contains("path")
        || tokens.contains("url")
        || tokens.contains("filename")
        || normalized.contains("file_name")
        || normalized.contains("drawing_data")
        || tokens.contains("timestamp") {
        return .privateValue
    }
    return isAllowedPublicDiagnosticField(key: normalized, value: value)
        ? .publicValue
        : .privateValue
}

private func isAllowedPublicDiagnosticField(
    key: String,
    value: String
) -> Bool {
    if diagnosticBooleanKeys.contains(key) {
        return value == "true" || value == "false"
    }
    if diagnosticIntegerKeys.contains(key) {
        return Int64(value) != nil || UInt64(value) != nil
    }
    if diagnosticNumberKeys.contains(key) {
        return Double(value)?.isFinite == true || value == "invalid" || value == "unavailable"
    }
    if key == "build" || key == "version" {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_"))
        return !value.isEmpty
            && value.count <= 40
            && value.unicodeScalars.allSatisfy(allowed.contains)
            && value.unicodeScalars.contains(where: CharacterSet.decimalDigits.contains)
    }
    return diagnosticCategoricalValues[key]?.contains(value) == true
}

private let diagnosticBooleanKeys: Set<String> = [
    "acquired",
    "can_redo",
    "can_undo",
    "has_pose",
    "pencil_samples",
    "replaced",
    "ui_testing",
    "visible",
]

private let diagnosticIntegerKeys: Set<String> = [
    "action_raw",
    "block_count",
    "byte_count",
    "delay_ms",
    "drawing_byte_count",
    "folder_count",
    "grouping_level",
    "invalid_sample_count",
    "latest_seen_revision",
    "note_count",
    "png_byte_count",
    "revision",
    "sample_count",
    "sketch_count",
    "stroke_count",
]

private let diagnosticNumberKeys: Set<String> = [
    "altitude",
    "azimuth",
    "bounds_height",
    "bounds_width",
    "duration",
    "duration_ms",
    "force",
    "maximum_force",
    "maximum_pressure",
    "maximum_tilt",
    "maximum_velocity",
    "minimum_pressure",
    "minimum_tilt",
    "pressure",
    "render_scale",
    "roll",
    "tilt",
    "velocity",
    "z_offset",
]

private let diagnosticCategoricalValues: [String: Set<String>] = [
    "action": [
        "add-folder", "add-markdown", "add-note", "add-sketch", "adopt-note", "append",
        "append-blocks", "append-sketch", "delete", "delete-block", "list", "move",
        "move-block", "open", "rename", "replace", "replace-note", "update-markdown",
        "update-sketch", "validated", "validated-fallback-type",
    ],
    "callback": ["disconnect", "drawing-change", "interaction-finish", "interaction-start"],
    "context": ["initial-canvas", "replacement"],
    "disposition": ["skipped-duplicate", "skipped-stale", "written"],
    "file_kind": ["drawing", "note", "unknown"],
    "from": ["active", "background", "inactive", "unknown"],
    "input_kind": ["indirect", "mixed", "pencil", "pointer", "touch", "unknown"],
    "kind": ["drawing", "note", "unknown"],
    "mode": ["append", "replace"],
    "origin": [
        "application", "created", "existing", "migrated-legacy", "recovered-corrupt",
        "starter-fallback", "tool-picker", "toolbar",
    ],
    "outcome": ["failed", "persistence-unavailable", "saved"],
    "phase": [
        "active", "background", "began", "cancelled", "changed", "ended", "inactive",
        "moved", "possible", "stationary", "unknown",
    ],
    "policy": ["any-input", "pencil-only"],
    "reason": [
        "already-detached", "autosave", "background", "bootstrap-failed", "dismantled",
        "duplicate", "group-open", "history-empty", "history-idle", "interaction-active",
        "manual", "note-import", "programmatic-application", "reentrant-publication",
        "replaced", "rescheduled", "sketch", "stale", "unknown",
    ],
    "replacement": ["clear", "import", "internal"],
    "stage": [
        "initial-write", "preflight", "read", "read-or-validate", "selection", "write", "writer",
    ],
    "state": ["began", "cancelled", "changed", "ended", "failed", "possible", "unknown"],
    "surface": ["sketch-preview"],
    "terminal_phase": ["cancelled", "ended"],
    "to": ["active", "background", "inactive", "unknown"],
    "tool": ["eraser", "highlighter", "ink", "lasso", "marker", "pen", "unsupported"],
    "trigger": ["autosave", "background", "manual", "note-import", "sketch"],
]

private func containsUUID(_ value: String) -> Bool {
    guard value.count >= 36 else {
        return false
    }

    for start in value.indices {
        guard let end = value.index(start, offsetBy: 36, limitedBy: value.endIndex) else {
            break
        }
        if UUID(uuidString: String(value[start..<end])) != nil {
            return true
        }
    }
    return false
}

private func diagnosticRunID(arguments: [String], fallback: String) -> String {
    let prefix = "--diagnostic-run-id="
    if let argument = arguments.first(where: { $0.hasPrefix(prefix) }) {
        let value = String(argument.dropFirst(prefix.count))
        if let sanitized = sanitizedRunID(value) {
            return sanitized
        }
    }

    if let index = arguments.firstIndex(of: "--diagnostic-run-id"),
       arguments.indices.contains(index + 1),
       !arguments[index + 1].hasPrefix("--") {
        if let sanitized = sanitizedRunID(arguments[index + 1]) {
            return sanitized
        }
    }

    return sanitizedRunID(fallback) ?? "unknown"
}

private func sanitizedRunID(_ value: String) -> String? {
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
    let sanitized = String(value.unicodeScalars.filter(allowed.contains).prefix(64))
    return sanitized.isEmpty ? nil : sanitized
}

private func markdrawLogger(for category: DiagnosticCategory) -> Logger {
    switch category {
    case .lifecycle:
        MarkdrawLoggers.lifecycle
    case .note:
        MarkdrawLoggers.note
    case .persistence:
        MarkdrawLoggers.persistence
    case .fileTransfer:
        MarkdrawLoggers.fileTransfer
    case .canvas:
        MarkdrawLoggers.canvas
    case .pencil:
        MarkdrawLoggers.pencil
    }
}

private enum MarkdrawLoggers {
    static let lifecycle = Logger(subsystem: subsystem, category: DiagnosticCategory.lifecycle.rawValue)
    static let note = Logger(subsystem: subsystem, category: DiagnosticCategory.note.rawValue)
    static let persistence = Logger(subsystem: subsystem, category: DiagnosticCategory.persistence.rawValue)
    static let fileTransfer = Logger(subsystem: subsystem, category: DiagnosticCategory.fileTransfer.rawValue)
    static let canvas = Logger(subsystem: subsystem, category: DiagnosticCategory.canvas.rawValue)
    static let pencil = Logger(subsystem: subsystem, category: DiagnosticCategory.pencil.rawValue)
    static let pencilLog = OSLog(subsystem: subsystem, category: DiagnosticCategory.pencil.rawValue)

    private static let subsystem = "com.gustavoalmeida.markdraw"
}
