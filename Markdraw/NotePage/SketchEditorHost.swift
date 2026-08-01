import PencilKit
import SwiftUI

struct SketchEditorHost: View {
    @State private var exportURLs: [URL] = []
    @State private var showsShareSheet = false

    let initialDrawingData: Data
    let onDrawingChange: (Data) -> Void
    let onSave: DrawingDataHandler
    let onDone: () -> Void

    var body: some View {
        CanvasScreen(
            initialDrawingData: initialDrawingData,
            onSave: onSave,
            onExport: prepareDrawingExport,
            onDrawingChange: onDrawingChange,
            onDone: onDone
        )
        .sheet(isPresented: $showsShareSheet) {
            ShareSheet(activityItems: exportURLs)
        }
    }

    private func prepareDrawingExport(_ data: Data) throws {
        let drawing = try PKDrawing(data: data)
        let directory = try sketchExportDirectory()
        let export = try exportDrawing(drawing, to: directory)
        exportURLs = [export.pencilKit, export.png]
        showsShareSheet = true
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
