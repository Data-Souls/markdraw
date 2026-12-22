import PencilKit
import SwiftUI

struct SketchEditorHost: View {
    @State private var exportURLs: [URL] = []
    @State private var showsShareSheet = false

    let initialDrawingData: Data
    let diagnostics: RuntimeDiagnostics
    let onDrawingChange: (Data) -> Void
    let onSave: DrawingDataHandler
    let onDone: () -> Void

    var body: some View {
        CanvasScreen(
            initialDrawingData: initialDrawingData,
            onSave: onSave,
            onExport: prepareDrawingExport,
            onDrawingChange: onDrawingChange,
            onDone: onDone,
            runtimeDiagnostics: diagnostics
        )
        .sheet(isPresented: $showsShareSheet) {
            ShareSheet(activityItems: exportURLs)
        }
    }

    private func prepareDrawingExport(_ data: Data) throws {
        let prepared = try prepareSketchExport(
            data: data,
            diagnostics: diagnostics.sink,
            directory: { try sketchExportDirectory() }
        )
        let export = try exportDrawing(
            prepared.drawing,
            to: prepared.directory,
            diagnostics: diagnostics.sink
        )
        exportURLs = [export.pencilKit, export.png]
        showsShareSheet = true
    }
}

func prepareSketchExport(
    data: Data,
    diagnostics: DiagnosticsSink = .disabled,
    now: () -> Date = Date.init,
    directory: () throws -> URL
) throws -> (drawing: PKDrawing, directory: URL) {
    let startedAt = now()
    do {
        return (
            try PKDrawing(data: data),
            try directory()
        )
    } catch {
        diagnostics.emit(
            DiagnosticEvent(
                .exportFailed,
                publicFields: [
                    "byte_count": String(data.count),
                    "duration_ms": String(
                        Int((now().timeIntervalSince(startedAt) * 1_000).rounded())
                    ),
                    "kind": "drawing",
                    "stage": "preflight",
                ],
                error: DiagnosticErrorSnapshot(error)
            )
        )
        throw error
    }
}

private func sketchExportDirectory(fileManager: FileManager = .default) throws -> URL {
    let cachesDirectory = try fileManager.url(
        for: .cachesDirectory,
        in: .userDomainMask,
        appropriateFor: nil,
        create: true
    )
    return cachesDirectory
        .appendingPathComponent("Markdraw", isDirectory: true)
        .appendingPathComponent("SketchExports", isDirectory: true)
}
