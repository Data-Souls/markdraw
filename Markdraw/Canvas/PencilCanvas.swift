import Foundation
import PencilKit
import SwiftUI
import UIKit

final class MarkdrawCanvasView: PKCanvasView {
    var managedUndoManager: UndoManager?

    override var undoManager: UndoManager? {
        managedUndoManager ?? super.undoManager
    }
}

typealias PencilTapHandler = (
    TimeInterval,
    Int,
    Double?,
    Double?,
    Double?,
    Double?,
    Double?
) -> Void

typealias PencilHoverHandler = (
    Double,
    Double,
    Double,
    Double,
    Double,
    Double?,
    Int
) -> Void

typealias PencilSqueezeHandler = (
    TimeInterval,
    Int,
    Int,
    Double?,
    Double?,
    Double?,
    Double?,
    Double?
) -> Void

struct PencilCanvas: UIViewRepresentable {
    let controller: PencilCanvasController
    let initialDrawingData: Data?
    let allowsFingerDrawing: Bool
    let onSample: CanvasSampleHandler
    let onHover: PencilHoverHandler
    let onDoubleTap: PencilTapHandler
    let onSqueeze: PencilSqueezeHandler
    let onDrawingChange: PencilDrawingChangeHandler?
    let runtimeDiagnostics: RuntimeDiagnostics

    init(
        controller: PencilCanvasController,
        initialDrawingData: Data?,
        allowsFingerDrawing: Bool,
        onSample: @escaping CanvasSampleHandler,
        onHover: @escaping PencilHoverHandler,
        onDoubleTap: @escaping PencilTapHandler,
        onSqueeze: @escaping PencilSqueezeHandler,
        onDrawingChange: PencilDrawingChangeHandler? = nil,
        runtimeDiagnostics: RuntimeDiagnostics = .disabled
    ) {
        self.controller = controller
        self.initialDrawingData = initialDrawingData
        self.allowsFingerDrawing = allowsFingerDrawing
        self.onSample = onSample
        self.onHover = onHover
        self.onDoubleTap = onDoubleTap
        self.onSqueeze = onSqueeze
        self.onDrawingChange = onDrawingChange
        self.runtimeDiagnostics = runtimeDiagnostics
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            controller: controller,
            onSample: onSample,
            onHover: onHover,
            onDoubleTap: onDoubleTap,
            onSqueeze: onSqueeze,
            runtimeDiagnostics: runtimeDiagnostics
        )
    }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvasView = MarkdrawCanvasView(frame: .zero)
        canvasView.backgroundColor = .systemBackground
        canvasView.isOpaque = true
        canvasView.alwaysBounceVertical = true
        canvasView.alwaysBounceHorizontal = true
        canvasView.bouncesZoom = true
        canvasView.minimumZoomScale = 0.5
        canvasView.maximumZoomScale = 4
        canvasView.contentSize = CGSize(width: 2_048, height: 2_732)
        canvasView.drawingPolicy = allowsFingerDrawing ? .anyInput : .pencilOnly
        canvasView.isAccessibilityElement = true
        canvasView.accessibilityIdentifier = "drawing.canvas"
        canvasView.accessibilityLabel = "Drawing canvas"
        canvasView.accessibilityHint = "Draw with Apple Pencil, or enable any input to draw with touch, mouse, or trackpad."

        if let initialDrawingData {
            do {
                canvasView.drawing = try PKDrawing(data: initialDrawingData)
            } catch {
                runtimeDiagnostics.sink.emit(
                    DiagnosticEvent(
                        .pencilDrawingDecodeFailed,
                        publicFields: [
                            "byte_count": String(initialDrawingData.count),
                            "context": "initial-canvas"
                        ],
                        error: DiagnosticErrorSnapshot(error)
                    )
                )
            }
        }

        canvasView.delegate = context.coordinator
        controller.setDrawingChangeHandler(onDrawingChange)
        let telemetryRecognizer = CanvasTelemetryGestureRecognizer(onSample: onSample)
        telemetryRecognizer.delegate = context.coordinator
        canvasView.addGestureRecognizer(telemetryRecognizer)
        context.coordinator.telemetryRecognizer = telemetryRecognizer

        let hoverRecognizer = UIHoverGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handlePencilHover(_:))
        )
        hoverRecognizer.allowedTouchTypes = [
            NSNumber(value: UITouch.TouchType.pencil.rawValue)
        ]
        hoverRecognizer.delegate = context.coordinator
        canvasView.addGestureRecognizer(hoverRecognizer)
        context.coordinator.hoverRecognizer = hoverRecognizer

        let pencilInteraction = UIPencilInteraction(delegate: context.coordinator)
        canvasView.addInteraction(pencilInteraction)
        context.coordinator.pencilInteraction = pencilInteraction

        DispatchQueue.main.async { [weak canvasView, weak coordinator = context.coordinator] in
            guard let canvasView, coordinator?.isActive == true else {
                return
            }

            controller.connect(canvasView)
            canvasView.becomeFirstResponder()
            controller.setToolPickerVisible(controller.isToolPickerVisible)
        }

        return canvasView
    }

    func updateUIView(_ canvasView: PKCanvasView, context: Context) {
        context.coordinator.onSample = onSample
        context.coordinator.onHover = onHover
        context.coordinator.onDoubleTap = onDoubleTap
        context.coordinator.onSqueeze = onSqueeze
        context.coordinator.telemetryRecognizer?.onSample = onSample
        controller.setDrawingChangeHandler(onDrawingChange)
        controller.setAllowsFingerDrawing(allowsFingerDrawing)
        controller.setToolPickerVisible(controller.isToolPickerVisible)
    }

    static func dismantleUIView(_ canvasView: PKCanvasView, coordinator: Coordinator) {
        coordinator.isActive = false
        if coordinator.controller.disconnect(canvasView) {
            coordinator.controller.setDrawingChangeHandler(nil)
        }
    }

    @MainActor
    final class Coordinator: NSObject, PKCanvasViewDelegate, UIGestureRecognizerDelegate, UIPencilInteractionDelegate {
        let controller: PencilCanvasController
        var onSample: CanvasSampleHandler
        var onHover: PencilHoverHandler
        var onDoubleTap: PencilTapHandler
        var onSqueeze: PencilSqueezeHandler
        let runtimeDiagnostics: RuntimeDiagnostics
        var isActive = true
        var lastHoverStateRawValue: Int?
        weak var telemetryRecognizer: CanvasTelemetryGestureRecognizer?
        weak var hoverRecognizer: UIHoverGestureRecognizer?
        weak var pencilInteraction: UIPencilInteraction?

        init(
            controller: PencilCanvasController,
            onSample: @escaping CanvasSampleHandler,
            onHover: @escaping PencilHoverHandler,
            onDoubleTap: @escaping PencilTapHandler,
            onSqueeze: @escaping PencilSqueezeHandler,
            runtimeDiagnostics: RuntimeDiagnostics
        ) {
            self.controller = controller
            self.onSample = onSample
            self.onHover = onHover
            self.onDoubleTap = onDoubleTap
            self.onSqueeze = onSqueeze
            self.runtimeDiagnostics = runtimeDiagnostics
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            controller.canvasDrawingDidChange(on: canvasView)
        }

        func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
            controller.beginToolInteraction(on: canvasView)
        }

        func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
            controller.finishToolInteraction(on: canvasView)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }

        @objc func handlePencilHover(_ recognizer: UIHoverGestureRecognizer) {
            guard let view = recognizer.view else {
                return
            }

            let location = recognizer.location(in: view)
            let viewportLocation = CGPoint(
                x: location.x - view.bounds.minX,
                y: location.y - view.bounds.minY
            )
            if lastHoverStateRawValue != recognizer.state.rawValue {
                runtimeDiagnostics.sink.emit(
                    DiagnosticEvent(
                        .pencilHoverTransition,
                        publicFields: [
                            "state": hoverStateLogLabel(recognizer.state),
                            "z_offset": diagnosticNumber(Double(recognizer.zOffset))
                        ]
                    )
                )
                lastHoverStateRawValue = recognizer.state.rawValue
            }
            if logsVerbosePencilSamples {
                runtimeDiagnostics.sink.emit(
                    DiagnosticEvent(
                        .pencilHoverSample,
                        publicFields: [
                            "altitude": diagnosticNumber(Double(recognizer.altitudeAngle)),
                            "azimuth": diagnosticNumber(Double(recognizer.azimuthAngle(in: view))),
                            "roll": optionalDiagnosticNumber(reportedHoverRollAngle(recognizer.rollAngle)),
                            "state": hoverStateLogLabel(recognizer.state),
                            "z_offset": diagnosticNumber(Double(recognizer.zOffset))
                        ],
                        privateFields: [
                            "x": diagnosticNumber(Double(viewportLocation.x)),
                            "y": diagnosticNumber(Double(viewportLocation.y))
                        ]
                    )
                )
            }
            onHover(
                Double(viewportLocation.x),
                Double(viewportLocation.y),
                Double(recognizer.zOffset),
                Double(recognizer.altitudeAngle),
                Double(recognizer.azimuthAngle(in: view)),
                reportedHoverRollAngle(recognizer.rollAngle),
                recognizer.state.rawValue
            )
        }

        func pencilInteraction(
            _ interaction: UIPencilInteraction,
            didReceiveTap tap: UIPencilInteraction.Tap
        ) {
            let pose = tap.hoverPose
            let preferredAction = UIPencilInteraction.preferredTapAction
            runtimeDiagnostics.sink.emit(
                DiagnosticEvent(
                    .pencilDoubleTap,
                    publicFields: pencilPosePublicFields(
                        timestamp: tap.timestamp,
                        actionRawValue: preferredAction.rawValue,
                        altitudeAngle: pose.map { Double($0.altitudeAngle) },
                        azimuthAngle: pose.map { Double($0.azimuthAngle) },
                        rollAngle: pose.map { Double($0.rollAngle) }
                    )
                )
            )
            onDoubleTap(
                tap.timestamp,
                preferredAction.rawValue,
                pose.map { Double($0.location.x) },
                pose.map { Double($0.location.y) },
                pose.map { Double($0.altitudeAngle) },
                pose.map { Double($0.azimuthAngle) },
                pose.map { Double($0.rollAngle) }
            )
            controller.performPreferredPencilAction(preferredAction)
        }

        func pencilInteraction(
            _ interaction: UIPencilInteraction,
            didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze
        ) {
            let pose = squeeze.hoverPose
            let preferredAction = UIPencilInteraction.preferredSqueezeAction
            var publicFields = pencilPosePublicFields(
                timestamp: squeeze.timestamp,
                actionRawValue: preferredAction.rawValue,
                altitudeAngle: pose.map { Double($0.altitudeAngle) },
                azimuthAngle: pose.map { Double($0.azimuthAngle) },
                rollAngle: pose.map { Double($0.rollAngle) }
            )
            publicFields["phase"] = squeezePhaseLogLabel(squeeze.phase)
            runtimeDiagnostics.sink.emit(
                DiagnosticEvent(
                    .pencilSqueeze,
                    publicFields: publicFields
                )
            )
            onSqueeze(
                squeeze.timestamp,
                Int(squeeze.phase.rawValue),
                preferredAction.rawValue,
                pose.map { Double($0.location.x) },
                pose.map { Double($0.location.y) },
                pose.map { Double($0.altitudeAngle) },
                pose.map { Double($0.azimuthAngle) },
                pose.map { Double($0.rollAngle) }
            )

            if squeeze.phase == .ended {
                controller.performPreferredPencilAction(preferredAction)
            }
        }

        private var logsVerbosePencilSamples: Bool {
            shouldLogPencilSamples(runtimeDiagnostics)
        }
    }
}

func shouldLogPencilSamples(_ runtimeDiagnostics: RuntimeDiagnostics) -> Bool {
    runtimeDiagnostics.configuration.logsPencilSamples
        && runtimeDiagnostics.sink.isEnabled(.debug)
}

private func reportedHoverRollAngle(_ angle: CGFloat) -> Double? {
    guard angle.isFinite else {
        return nil
    }
    return Double(angle)
}

private func diagnosticNumber(_ value: Double) -> String {
    guard value.isFinite else {
        return "invalid"
    }
    return String(
        format: "%.4f",
        locale: Locale(identifier: "en_US_POSIX"),
        value
    )
}

private func optionalDiagnosticNumber(_ value: Double?) -> String {
    value.map(diagnosticNumber) ?? "unavailable"
}

private func hoverStateLogLabel(_ state: UIGestureRecognizer.State) -> String {
    switch state {
    case .possible:
        "possible"
    case .began:
        "began"
    case .changed:
        "changed"
    case .ended:
        "ended"
    case .cancelled:
        "cancelled"
    case .failed:
        "failed"
    @unknown default:
        "unknown"
    }
}

private func squeezePhaseLogLabel(_ phase: UIPencilInteraction.Phase) -> String {
    switch phase {
    case .began:
        "began"
    case .changed:
        "changed"
    case .ended:
        "ended"
    case .cancelled:
        "cancelled"
    @unknown default:
        "unknown"
    }
}

private func pencilPosePublicFields(
    timestamp: TimeInterval,
    actionRawValue: Int,
    altitudeAngle: Double?,
    azimuthAngle: Double?,
    rollAngle: Double?
) -> [String: String] {
    [
        "action_raw": String(actionRawValue),
        "altitude": optionalDiagnosticNumber(altitudeAngle),
        "azimuth": optionalDiagnosticNumber(azimuthAngle),
        "has_pose": String(altitudeAngle != nil),
        "roll": optionalDiagnosticNumber(rollAngle),
        "timestamp": diagnosticNumber(timestamp)
    ]
}
