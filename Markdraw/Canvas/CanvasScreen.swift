import SwiftUI
import UIKit
import UniformTypeIdentifiers

typealias DrawingDataHandler = (Data) throws -> Void

struct CanvasScreen: View {
    @StateObject private var controller = PencilCanvasController()
    @State private var diagnostics = PencilDiagnosticsState()
    @State private var allowsFingerDrawing = defaultAllowsFingerDrawing()
    @State private var showsClearConfirmation = false
    @State private var statusMessage: String?
    @State private var previousStylusSample: NormalizedStylusSample?
    @State private var showsDrawingImporter = false

    let initialDrawingData: Data?
    let onSave: DrawingDataHandler
    let onExport: DrawingDataHandler
    let onDrawingChange: (Data) -> Void
    let onDone: (() -> Void)?
    let onInputSample: CanvasSampleHandler
    let onPencilHover: PencilHoverHandler
    let onPencilDoubleTap: PencilTapHandler
    let onPencilSqueeze: PencilSqueezeHandler

    init(
        initialDrawingData: Data? = nil,
        onSave: @escaping DrawingDataHandler,
        onExport: @escaping DrawingDataHandler,
        onDrawingChange: @escaping (Data) -> Void = { _ in },
        onDone: (() -> Void)? = nil,
        onInputSample: @escaping CanvasSampleHandler = { _, _, _, _, _, _, _, _, _, _ in },
        onPencilHover: @escaping PencilHoverHandler = { _, _, _, _, _, _, _ in },
        onPencilDoubleTap: @escaping PencilTapHandler = { _, _, _, _, _, _, _ in },
        onPencilSqueeze: @escaping PencilSqueezeHandler = { _, _, _, _, _, _, _, _ in }
    ) {
        self.initialDrawingData = initialDrawingData
        self.onSave = onSave
        self.onExport = onExport
        self.onDrawingChange = onDrawingChange
        self.onDone = onDone
        self.onInputSample = onInputSample
        self.onPencilHover = onPencilHover
        self.onPencilDoubleTap = onPencilDoubleTap
        self.onPencilSqueeze = onPencilSqueeze
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                canvasControls
                Divider()
                GeometryReader { geometry in
                    let isWide = geometry.size.width >= 720
                    let layout = isWide
                        ? AnyLayout(HStackLayout(spacing: 0))
                        : AnyLayout(VStackLayout(spacing: 0))

                    layout {
                        canvas
                        Divider()
                        PencilDiagnosticsPanel(diagnostics: diagnostics)
                            .frame(
                                width: isWide ? 300 : nil,
                                height: isWide ? nil : min(280, geometry.size.height * 0.42)
                            )
                    }
                }
            }
            .navigationTitle("Sketch")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let onDone {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", action: onDone)
                            .accessibilityIdentifier("drawing.done")
                    }
                }
            }
            .confirmationDialog(
                "Clear the entire canvas?",
                isPresented: $showsClearConfirmation,
                titleVisibility: .visible
            ) {
                Button("Clear canvas", role: .destructive) {
                    controller.clear()
                    statusMessage = "Canvas cleared"
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes every stroke from the current canvas.")
            }
            .fileImporter(
                isPresented: $showsDrawingImporter,
                allowedContentTypes: [.markdrawDrawing]
            ) { result in
                switch result {
                case let .success(url):
                    importDrawing(from: url)
                case let .failure(error):
                    statusMessage = "Import failed: \(error.localizedDescription)"
                }
            }
        }
    }

    private var canvas: some View {
        ZStack(alignment: .topLeading) {
            PencilCanvas(
                controller: controller,
                initialDrawingData: initialDrawingData,
                allowsFingerDrawing: allowsFingerDrawing,
                onSample: recordSample,
                onHover: recordHover,
                onDoubleTap: recordDoubleTap,
                onSqueeze: recordSqueeze,
                onDrawingChange: onDrawingChange
            )

            if diagnostics.isHoverActive {
                Circle()
                    .stroke(.tint, lineWidth: 2)
                    .background(Circle().fill(.tint.opacity(0.12)))
                    .frame(width: 24, height: 24)
                    .offset(x: diagnostics.x - 12, y: diagnostics.y - 12)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .clipped()
        .background(Color(uiColor: .systemBackground))
    }

    private var canvasControls: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                toolButton(.pen)
                toolButton(.marker)
                toolButton(.eraser)

                Button {
                    controller.toggleToolPicker()
                } label: {
                    Label(
                        controller.isToolPickerVisible ? "Hide tools" : "More tools",
                        systemImage: "paintpalette"
                    )
                }
                .buttonStyle(.bordered)
                .accessibilityHint("Shows or hides the system PencilKit tool picker.")

                Divider()
                    .frame(height: 28)

                Toggle(isOn: $allowsFingerDrawing) {
                    Label("Any input", systemImage: "hand.draw")
                }
                .toggleStyle(.button)
                .accessibilityHint(
                    allowsFingerDrawing
                        ? "Finger, mouse, trackpad, and Apple Pencil can draw."
                        : "Only Apple Pencil can draw."
                )

                Button {
                    controller.undo()
                } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(.bordered)
                .disabled(!controller.canUndo)
                .keyboardShortcut("z", modifiers: .command)
                .accessibilityIdentifier("drawing.undo")

                Button {
                    controller.redo()
                } label: {
                    Label("Redo", systemImage: "arrow.uturn.forward")
                }
                .buttonStyle(.bordered)
                .disabled(!controller.canRedo)
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .accessibilityIdentifier("drawing.redo")

                Button(role: .destructive) {
                    showsClearConfirmation = true
                } label: {
                    Label("Clear", systemImage: "trash")
                }
                .buttonStyle(.bordered)
                .disabled(!controller.hasDrawing)
                .accessibilityHint("Asks for confirmation before removing every stroke.")

                Divider()
                    .frame(height: 28)

                Button {
                    showsDrawingImporter = true
                } label: {
                    Label("Import", systemImage: "doc.badge.arrow.up")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("drawing.import")

                Button(action: saveDrawing) {
                    Label("Save", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("s", modifiers: .command)
                .accessibilityIdentifier("drawing.save")

                Button(action: exportDrawing) {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .keyboardShortcut("e", modifiers: .command)
                .accessibilityIdentifier("drawing.export")

                if let statusMessage {
                    Label(statusMessage, systemImage: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Status: \(statusMessage)")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .scrollIndicators(.hidden)
        .background(.bar)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Canvas controls")
    }

    private func toolButton(_ tool: CanvasTool) -> some View {
        Button {
            controller.selectTool(tool)
        } label: {
            Label(tool.label, systemImage: tool.systemImage)
        }
        .buttonStyle(.bordered)
        .tint(controller.selectedTool == tool ? .accentColor : .secondary)
        .accessibilityIdentifier("tool.\(tool.rawValue)")
        .accessibilityAddTraits(controller.selectedTool == tool ? .isSelected : [])
        .accessibilityHint("Selects the \(tool.label.lowercased()) drawing tool.")
    }

    private func saveDrawing() {
        guard let data = controller.drawingData() else {
            statusMessage = "Nothing to save"
            return
        }

        do {
            try onSave(data)
            statusMessage = "Drawing saved"
        } catch {
            statusMessage = "Save failed: \(error.localizedDescription)"
        }
    }

    private func exportDrawing() {
        guard let data = controller.drawingData() else {
            statusMessage = "Nothing to export"
            return
        }

        do {
            try onExport(data)
            statusMessage = "Export ready"
        } catch {
            statusMessage = "Export failed: \(error.localizedDescription)"
        }
    }

    private func importDrawing(from url: URL) {
        let hasScopedAccess = url.startAccessingSecurityScopedResource()
        defer {
            if hasScopedAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }

        do {
            try controller.replaceDrawing(with: Data(contentsOf: url))
            statusMessage = "Drawing imported"
        } catch {
            statusMessage = "Import failed: \(error.localizedDescription)"
        }
    }

    private func recordSample(
        x: Double,
        y: Double,
        force: Double,
        maximumPossibleForce: Double,
        altitudeAngle: Double,
        azimuthAngle: Double,
        rollAngle: Double?,
        timestamp: TimeInterval,
        inputTypeRawValue: Int,
        phaseRawValue: Int
    ) {
        let normalizedSample = normalizeStylusSample(
            StylusSample(
                location: DrawingPoint(x: x, y: y),
                timestamp: timestamp,
                force: force,
                maximumPossibleForce: maximumPossibleForce,
                altitudeAngle: altitudeAngle,
                azimuthAngle: azimuthAngle,
                rollAngle: rollAngle
            )
        )
        let dynamics = calculateBrushDynamics(
            current: normalizedSample,
            previous: previousStylusSample
        )

        diagnostics.recordSample(
            x: x,
            y: y,
            force: force,
            maximumPossibleForce: maximumPossibleForce,
            altitudeAngle: altitudeAngle,
            azimuthAngle: azimuthAngle,
            rollAngle: rollAngle,
            inputTypeRawValue: inputTypeRawValue,
            phaseRawValue: phaseRawValue,
            dynamics: dynamics
        )
        previousStylusSample = isTerminalTouchPhase(phaseRawValue) ? nil : normalizedSample
        onInputSample(
            x,
            y,
            force,
            maximumPossibleForce,
            altitudeAngle,
            azimuthAngle,
            rollAngle,
            timestamp,
            inputTypeRawValue,
            phaseRawValue
        )
    }

    private func recordHover(
        x: Double,
        y: Double,
        zOffset: Double,
        altitudeAngle: Double,
        azimuthAngle: Double,
        rollAngle: Double?,
        stateRawValue: Int
    ) {
        diagnostics.recordHover(
            x: x,
            y: y,
            zOffset: zOffset,
            altitudeAngle: altitudeAngle,
            azimuthAngle: azimuthAngle,
            rollAngle: rollAngle,
            stateRawValue: stateRawValue
        )
        onPencilHover(
            x,
            y,
            zOffset,
            altitudeAngle,
            azimuthAngle,
            rollAngle,
            stateRawValue
        )
    }

    private func recordDoubleTap(
        timestamp: TimeInterval,
        preferredActionRawValue: Int,
        x: Double?,
        y: Double?,
        altitudeAngle: Double?,
        azimuthAngle: Double?,
        rollAngle: Double?
    ) {
        diagnostics.recordDoubleTap(
            x: x,
            y: y,
            altitudeAngle: altitudeAngle,
            azimuthAngle: azimuthAngle,
            rollAngle: rollAngle
        )
        onPencilDoubleTap(
            timestamp,
            preferredActionRawValue,
            x,
            y,
            altitudeAngle,
            azimuthAngle,
            rollAngle
        )
    }

    private func recordSqueeze(
        timestamp: TimeInterval,
        phaseRawValue: Int,
        preferredActionRawValue: Int,
        x: Double?,
        y: Double?,
        altitudeAngle: Double?,
        azimuthAngle: Double?,
        rollAngle: Double?
    ) {
        diagnostics.recordSqueeze(
            phaseRawValue: phaseRawValue,
            x: x,
            y: y,
            altitudeAngle: altitudeAngle,
            azimuthAngle: azimuthAngle,
            rollAngle: rollAngle
        )
        onPencilSqueeze(
            timestamp,
            phaseRawValue,
            preferredActionRawValue,
            x,
            y,
            altitudeAngle,
            azimuthAngle,
            rollAngle
        )
    }
}

private func defaultAllowsFingerDrawing() -> Bool {
#if targetEnvironment(simulator)
    true
#else
    false
#endif
}

private func isTerminalTouchPhase(_ rawValue: Int) -> Bool {
    guard let phase = UITouch.Phase(rawValue: rawValue) else {
        return false
    }
    return phase == .ended || phase == .cancelled
}
