import UIKit

typealias CanvasSampleHandler = (
    Double,
    Double,
    Double,
    Double,
    Double,
    Double,
    Double?,
    TimeInterval,
    Int,
    Int
) -> Void

@MainActor
final class CanvasTelemetryGestureRecognizer: UIGestureRecognizer {
    var onSample: CanvasSampleHandler
    private var activeTouches: Set<ObjectIdentifier> = []

    init(onSample: @escaping CanvasSampleHandler) {
        self.onSample = onSample
        super.init(target: nil, action: nil)
        allowedTouchTypes = [
            NSNumber(value: UITouch.TouchType.direct.rawValue),
            NSNumber(value: UITouch.TouchType.pencil.rawValue),
            NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)
        ]
        requiresExclusiveTouchType = false
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        activeTouches.formUnion(touches.map(ObjectIdentifier.init))
        emitSamples(from: touches, event: event)
        state = state == .possible ? .began : .changed
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        emitSamples(from: touches, event: event)
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        emitSamples(from: touches, event: event)
        activeTouches.subtract(touches.map(ObjectIdentifier.init))
        state = activeTouches.isEmpty ? .ended : .changed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        emitSamples(from: touches, event: event)
        activeTouches.subtract(touches.map(ObjectIdentifier.init))
        state = activeTouches.isEmpty ? .cancelled : .changed
    }

    override func touchesEstimatedPropertiesUpdated(_ touches: Set<UITouch>) {
        emitSamples(from: touches, event: nil)
    }

    override func reset() {
        activeTouches.removeAll()
        super.reset()
    }

    private func emitSamples(from touches: Set<UITouch>, event: UIEvent?) {
        guard let view else {
            return
        }

        for touch in touches {
            let samples = event?.coalescedTouches(for: touch) ?? [touch]
            for sample in samples {
                let location = sample.preciseLocation(in: view)
                let isPencil = sample.type == .pencil
                onSample(
                    Double(location.x),
                    Double(location.y),
                    Double(sample.force),
                    Double(sample.maximumPossibleForce),
                    isPencil ? Double(sample.altitudeAngle) : Double.pi / 2,
                    isPencil ? Double(sample.azimuthAngle(in: view)) : 0,
                    reportedRollAngle(sample.rollAngle, touchType: sample.type),
                    sample.timestamp,
                    sample.type.rawValue,
                    sample.phase.rawValue
                )
            }
        }
    }
}

private func reportedRollAngle(
    _ angle: CGFloat,
    touchType: UITouch.TouchType
) -> Double? {
    guard touchType == .pencil, angle.isFinite else {
        return nil
    }
    return Double(angle)
}
