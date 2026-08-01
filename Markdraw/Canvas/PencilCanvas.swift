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

    init(
        controller: PencilCanvasController,
        initialDrawingData: Data?,
        allowsFingerDrawing: Bool,
        onSample: @escaping CanvasSampleHandler,
        onHover: @escaping PencilHoverHandler,
        onDoubleTap: @escaping PencilTapHandler,
        onSqueeze: @escaping PencilSqueezeHandler,
        onDrawingChange: PencilDrawingChangeHandler? = nil
    ) {
        self.controller = controller
        self.initialDrawingData = initialDrawingData
        self.allowsFingerDrawing = allowsFingerDrawing
        self.onSample = onSample
        self.onHover = onHover
        self.onDoubleTap = onDoubleTap
        self.onSqueeze = onSqueeze
        self.onDrawingChange = onDrawingChange
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            controller: controller,
            onSample: onSample,
            onHover: onHover,
            onDoubleTap: onDoubleTap,
            onSqueeze: onSqueeze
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

        if
            let initialDrawingData,
            let drawing = try? PKDrawing(data: initialDrawingData)
        {
            canvasView.drawing = drawing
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
        var isActive = true
        weak var telemetryRecognizer: CanvasTelemetryGestureRecognizer?
        weak var hoverRecognizer: UIHoverGestureRecognizer?
        weak var pencilInteraction: UIPencilInteraction?

        init(
            controller: PencilCanvasController,
            onSample: @escaping CanvasSampleHandler,
            onHover: @escaping PencilHoverHandler,
            onDoubleTap: @escaping PencilTapHandler,
            onSqueeze: @escaping PencilSqueezeHandler
        ) {
            self.controller = controller
            self.onSample = onSample
            self.onHover = onHover
            self.onDoubleTap = onDoubleTap
            self.onSqueeze = onSqueeze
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
    }
}

private func reportedHoverRollAngle(_ angle: CGFloat) -> Double? {
    guard angle.isFinite else {
        return nil
    }
    return Double(angle)
}
