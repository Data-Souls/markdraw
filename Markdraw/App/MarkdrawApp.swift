import SwiftUI

@main
struct MarkdrawApp: App {
    private let diagnostics: RuntimeDiagnostics

    init() {
        let diagnostics = RuntimeDiagnostics.live()
        self.diagnostics = diagnostics
        diagnostics.sink.emit(
            DiagnosticEvent(
                .appLaunch,
                publicFields: appLaunchFields(configuration: diagnostics.configuration)
            )
        )
    }

    var body: some Scene {
        WindowGroup {
            MarkdrawRootView(diagnostics: diagnostics)
        }
    }
}

struct MarkdrawRootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var workspace: NoteWorkspace

    let diagnostics: RuntimeDiagnostics

    init(diagnostics: RuntimeDiagnostics) {
        self.diagnostics = diagnostics
        _workspace = StateObject(
            wrappedValue: NoteWorkspace(
                storage: diagnostics.configuration.isUITesting ? .uiTesting() : .live,
                diagnostics: diagnostics.sink
            )
        )
    }

    var body: some View {
        LibraryView(workspace: workspace, diagnostics: diagnostics)
            .onChange(of: scenePhase) { oldPhase, newPhase in
                diagnostics.sink.emit(
                    DiagnosticEvent(
                        .scenePhaseChanged,
                        publicFields: [
                            "from": diagnosticName(oldPhase),
                            "to": diagnosticName(newPhase),
                        ]
                    )
                )
                if newPhase == .active {
                    Task {
                        await workspace.refresh()
                    }
                    return
                }
                guard let session = workspace.openNote?.session else {
                    return
                }
                diagnostics.sink.emit(
                    DiagnosticEvent(
                        .backgroundSaveRequested,
                        publicFields: ["phase": diagnosticName(newPhase)]
                    )
                )
                Task {
                    let outcome = await session.saveNow(
                        message: "Note saved before backgrounding",
                        trigger: .background
                    )
                    diagnostics.sink.emit(
                        DiagnosticEvent(
                            .backgroundSaveCompleted,
                            publicFields: backgroundSaveFields(
                                phase: newPhase,
                                outcome: outcome
                            )
                        )
                    )
                }
            }
    }
}

private func appLaunchFields(
    configuration: RuntimeDiagnosticsConfiguration,
    bundle: Bundle = .main
) -> [String: String] {
    [
        "build": bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown",
        "pencil_samples": String(configuration.logsPencilSamples),
        "ui_testing": String(configuration.isUITesting),
        "version": bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
    ]
}

private func diagnosticName(_ phase: ScenePhase) -> String {
    switch phase {
    case .active:
        "active"
    case .inactive:
        "inactive"
    case .background:
        "background"
    @unknown default:
        "unknown"
    }
}

private func backgroundSaveFields(
    phase: ScenePhase,
    outcome: NoteSessionSaveOutcome
) -> [String: String] {
    var fields = ["phase": diagnosticName(phase)]
    switch outcome {
    case let .saved(disposition):
        fields["outcome"] = "saved"
        switch disposition {
        case .written:
            fields["disposition"] = "written"
        case .skippedStale:
            fields["disposition"] = "skipped-stale"
        case .skippedDuplicate:
            fields["disposition"] = "skipped-duplicate"
        }
    case .persistenceUnavailable:
        fields["outcome"] = "persistence-unavailable"
    case .failed:
        fields["outcome"] = "failed"
    }
    return fields
}
