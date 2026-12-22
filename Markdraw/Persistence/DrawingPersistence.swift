import Foundation
import PencilKit
import UIKit
import UniformTypeIdentifiers

extension UTType {
    static let markdrawDrawing = UTType(
        exportedAs: "com.gustavoalmeida.markdraw.drawing",
        conformingTo: .data
    )
}

struct DrawingExport: Equatable {
    let pencilKit: URL
    let png: URL
}

enum DrawingPersistenceError: Error, Equatable {
    case pngEncodingFailed
}

/// Returns the application support URL used for the active PencilKit drawing.
func drawingStorageURL(fileManager: FileManager = .default) throws -> URL {
    let applicationSupport = try fileManager.url(
        for: .applicationSupportDirectory,
        in: .userDomainMask,
        appropriateFor: nil,
        create: true
    )
    let directory = applicationSupport.appendingPathComponent("Markdraw", isDirectory: true)
    try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory.appendingPathComponent("Current.markdraw")
}

/// Loads a PencilKit drawing or returns an empty drawing when no saved document exists.
func loadDrawing(from url: URL, fileManager: FileManager = .default) throws -> PKDrawing {
    guard fileManager.fileExists(atPath: url.path) else {
        return PKDrawing()
    }
    return try PKDrawing(data: Data(contentsOf: url))
}

/// Persists a PencilKit drawing atomically.
func saveDrawing(_ drawing: PKDrawing, to url: URL) throws {
    try drawing.dataRepresentation().write(to: url, options: .atomic)
}

/// Produces a shareable image while preserving transparent canvas pixels.
func renderDrawingImage(
    _ drawing: PKDrawing,
    fallbackBounds: CGRect = CGRect(x: 0, y: 0, width: 1366, height: 1024),
    padding: CGFloat = 32,
    scale: CGFloat = 2,
    maximumPixelDimension: CGFloat = 8_192
) -> UIImage {
    let render = drawingRenderMetrics(
        drawing,
        fallbackBounds: fallbackBounds,
        padding: padding,
        requestedScale: scale,
        maximumPixelDimension: maximumPixelDimension
    )
    return drawing.image(from: render.bounds, scale: render.scale)
}

func boundedDrawingScale(
    for bounds: CGRect,
    requestedScale: CGFloat,
    maximumPixelDimension: CGFloat
) -> CGFloat {
    let largestDimension = max(bounds.width, bounds.height)
    guard
        largestDimension.isFinite,
        largestDimension > 0,
        requestedScale.isFinite,
        requestedScale > 0,
        maximumPixelDimension.isFinite,
        maximumPixelDimension > 0
    else {
        return 1
    }

    return min(requestedScale, maximumPixelDimension / largestDimension)
}

/// Writes native PencilKit and PNG representations into a shareable directory.
func exportDrawing(
    _ drawing: PKDrawing,
    to directory: URL,
    fileManager: FileManager = .default,
    diagnostics: DiagnosticsSink = .disabled,
    now: () -> Date = Date.init
) throws -> DrawingExport {
    let startedAt = now()
    let render = drawingRenderMetrics(drawing)
    diagnostics.emit(
        DiagnosticEvent(
            .exportStarted,
            publicFields: drawingExportFields(drawing, render: render)
        )
    )

    do {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let pencilKitURL = directory.appendingPathComponent("Markdraw.markdraw")
        let pngURL = directory.appendingPathComponent("Markdraw.png")
        let drawingData = drawing.dataRepresentation()

        try drawingData.write(to: pencilKitURL, options: .atomic)
        guard let png = renderDrawingImage(drawing).pngData() else {
            throw DrawingPersistenceError.pngEncodingFailed
        }
        try png.write(to: pngURL, options: .atomic)

        var fields = drawingExportFields(drawing, render: render)
        fields["drawing_byte_count"] = String(drawingData.count)
        fields["duration_ms"] = String(Int((now().timeIntervalSince(startedAt) * 1_000).rounded()))
        fields["png_byte_count"] = String(png.count)
        diagnostics.emit(DiagnosticEvent(.exportCompleted, publicFields: fields))
        return DrawingExport(pencilKit: pencilKitURL, png: pngURL)
    } catch {
        diagnostics.emit(
            DiagnosticEvent(
                .exportFailed,
                publicFields: [
                    "duration_ms": String(Int((now().timeIntervalSince(startedAt) * 1_000).rounded())),
                    "kind": "drawing",
                ],
                error: DiagnosticErrorSnapshot(error)
            )
        )
        throw error
    }
}

private func drawingRenderMetrics(
    _ drawing: PKDrawing,
    fallbackBounds: CGRect = CGRect(x: 0, y: 0, width: 1366, height: 1024),
    padding: CGFloat = 32,
    requestedScale: CGFloat = 2,
    maximumPixelDimension: CGFloat = 8_192
) -> (bounds: CGRect, scale: CGFloat) {
    let contentBounds = drawing.bounds.isEmpty ? fallbackBounds : drawing.bounds
    let bounds = contentBounds.insetBy(dx: -padding, dy: -padding)
    return (
        bounds,
        boundedDrawingScale(
            for: bounds,
            requestedScale: requestedScale,
            maximumPixelDimension: maximumPixelDimension
        )
    )
}

private func drawingExportFields(
    _ drawing: PKDrawing,
    render: (bounds: CGRect, scale: CGFloat)
) -> [String: String] {
    [
        "bounds_height": String(format: "%.2f", render.bounds.height),
        "bounds_width": String(format: "%.2f", render.bounds.width),
        "kind": "drawing",
        "render_scale": String(format: "%.4f", render.scale),
        "stroke_count": String(drawing.strokes.count),
    ]
}
