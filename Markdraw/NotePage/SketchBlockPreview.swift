import PencilKit
import SwiftUI

struct SketchBlockPreview: View {
    @State private var didLogDecodeFailure = false

    private let drawing: PKDrawing?
    private let decodeError: DiagnosticErrorSnapshot?
    private let diagnostics: DiagnosticsSink

    init(drawingData: Data, diagnostics: DiagnosticsSink = .disabled) {
        self.diagnostics = diagnostics
        do {
            drawing = try PKDrawing(data: drawingData)
            decodeError = nil
        } catch {
            drawing = nil
            decodeError = DiagnosticErrorSnapshot(error)
        }
    }

    var body: some View {
        Group {
            if let drawing, !drawing.bounds.isEmpty {
                Image(uiImage: sketchPreviewImage(drawing))
                    .resizable()
                    .scaledToFit()
                    .padding(16)
                    .accessibilityLabel("Sketch preview")
            } else {
                ContentUnavailableView(
                    "Empty sketch",
                    systemImage: "pencil.and.scribble",
                    description: Text("Open the sketch editor to draw with Apple Pencil.")
                )
            }
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(4 / 3, contentMode: .fit)
        .background(Color(uiColor: .systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
        }
        .onAppear {
            guard !didLogDecodeFailure, let decodeError else {
                return
            }
            didLogDecodeFailure = true
            diagnostics.emit(
                DiagnosticEvent(
                    .pencilDrawingDecodeFailed,
                    publicFields: ["surface": "sketch-preview"],
                    error: decodeError
                )
            )
        }
    }
}

private func sketchPreviewImage(_ drawing: PKDrawing) -> UIImage {
    renderDrawingImage(
        drawing,
        padding: 24,
        scale: 1,
        maximumPixelDimension: 2_048
    )
}
