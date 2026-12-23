import Foundation

enum DiagnosticFileTransferDirection: Sendable {
    case importFile
    case exportFile
}

func performDiagnosticFileTransfer<Result>(
    direction: DiagnosticFileTransferDirection,
    kind: String,
    startFields: [String: String] = [:],
    failureFields: [String: String] = [:],
    diagnostics: DiagnosticsSink = .disabled,
    now: () -> Date = Date.init,
    operation: () throws -> (result: Result, completionFields: [String: String])
) throws -> Result {
    let startedAt = now()
    diagnostics.emit(
        DiagnosticEvent(
            direction.startedCode,
            publicFields: diagnosticTransferFields(kind: kind, additional: startFields)
        )
    )

    do {
        let completed = try operation()
        var fields = diagnosticTransferFields(
            kind: kind,
            additional: completed.completionFields
        )
        fields["duration_ms"] = diagnosticTransferDuration(startedAt: startedAt, now: now())
        diagnostics.emit(DiagnosticEvent(direction.completedCode, publicFields: fields))
        return completed.result
    } catch {
        var fields = diagnosticTransferFields(kind: kind, additional: failureFields)
        fields["duration_ms"] = diagnosticTransferDuration(startedAt: startedAt, now: now())
        diagnostics.emit(
            DiagnosticEvent(
                direction.failedCode,
                publicFields: fields,
                error: DiagnosticErrorSnapshot(error)
            )
        )
        throw error
    }
}

private extension DiagnosticFileTransferDirection {
    var startedCode: DiagnosticCode {
        switch self {
        case .importFile:
            .importStarted
        case .exportFile:
            .exportStarted
        }
    }

    var completedCode: DiagnosticCode {
        switch self {
        case .importFile:
            .importCompleted
        case .exportFile:
            .exportCompleted
        }
    }

    var failedCode: DiagnosticCode {
        switch self {
        case .importFile:
            .importFailed
        case .exportFile:
            .exportFailed
        }
    }
}

private func diagnosticTransferFields(
    kind: String,
    additional: [String: String]
) -> [String: String] {
    var fields = additional
    fields["kind"] = kind
    return fields
}

private func diagnosticTransferDuration(startedAt: Date, now: Date) -> String {
    String(Int((max(0, now.timeIntervalSince(startedAt)) * 1_000).rounded()))
}
