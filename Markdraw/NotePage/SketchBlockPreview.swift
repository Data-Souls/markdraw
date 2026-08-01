import PencilKit
import SwiftUI

struct SketchBlockPreview: View {
    let drawingData: Data

    var body: some View {
        Group {
            if let drawing = try? PKDrawing(data: drawingData), !drawing.bounds.isEmpty {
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
