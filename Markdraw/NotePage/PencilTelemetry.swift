import Combine
import PencilKit
import UIKit

/// Follows what the Pencil reports on a page, for the diagnostics panel, the log and the Pencil's own gestures.
@MainActor
final class PencilTelemetry: NSObject, ObservableObject {
    @Published private(set) var state = PencilDiagnosticsState()

    /// Called with the Pencil's position in the view while it is close to the screen, and with nil when it moves away.
    var onHover: ((CGPoint?) -> Void)?
    /// Called for a double-tap with what the user has chosen for it in Settings.
    var onDoubleTap: ((UIPencilPreferredAction) -> Void)?
    /// Called at the end of a squeeze with what the user has chosen for it in Settings.
    var onSqueeze: ((UIPencilPreferredAction) -> Void)?

    /// Whether the system's tool picker is open. It then has its own answer to both gestures, such as its tools right at the
    /// Pencil's tip, but iPadOS 27 only tells it about those that the app doesn't ask for itself.
    var isToolPickerVisible = false {
        didSet {
            updateGestures()
        }
    }

    /// Whether the diagnostics can be seen, which need to know about every double-tap and squeeze.
    var isShown = false {
        didSet {
            updateGestures()
        }
    }

    /// Whether something else covers the page, where a gesture must neither change the tools nor open the tool picker. The
    /// page still asks for all of them then, so that the tool picker doesn't get them either.
    var isPageCovered = false {
        didSet {
            updateGestures()
        }
    }

    private let diagnostics: RuntimeDiagnostics
    private let preferredTapAction: () -> UIPencilPreferredAction
    private lazy var tapReceiver = PencilTapReceiver { [weak self] in self?.pencilWasTapped($0) }
    /// Asks for double-taps and squeezes.
    private lazy var gestures = UIPencilInteraction(delegate: self)
    /// Asks for double-taps alone.
    private lazy var taps = UIPencilInteraction(delegate: tapReceiver)
    private var activations: AnyCancellable?
    private var previousSample: NormalizedStylusSample?
    private var interaction = PencilInteractionAccumulator()
    private var lastHoverState: UIGestureRecognizer.State?

    init(
        diagnostics: RuntimeDiagnostics,
        preferredTapAction: @escaping () -> UIPencilPreferredAction = { UIPencilInteraction.preferredTapAction }
    ) {
        self.diagnostics = diagnostics
        self.preferredTapAction = preferredTapAction
    }

    func observe(_ view: UIView) {
        let touches = CanvasTelemetryGestureRecognizer(onSample: recordSample)
        touches.delegate = self
        view.addGestureRecognizer(touches)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(pencilDidHover(_:)))
        hover.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        hover.delegate = self
        view.addGestureRecognizer(hover)

        view.addInteraction(gestures)
        view.addInteraction(taps)
        updateGestures()
        // The user may have been to Settings.
        activations = NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.updateGestures() }
    }

    /// Turns on one of the interactions at most, so that every gesture arrives once.
    private func updateGestures() {
        guard isToolPickerVisible, !isShown, !isPageCovered else {
            taps.isEnabled = false
            gestures.isEnabled = true
            return
        }
        gestures.isEnabled = false
        // The app can change the tool as well, but only the tool picker can open its own colors and widths.
        taps.isEnabled = switch preferredTapAction() {
        case .showColorPalette, .showInkAttributes, .showContextualPalette:
            false
        default:
            true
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
        let sample = normalizeStylusSample(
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
        let dynamics = calculateBrushDynamics(current: sample, previous: previousSample)
        state.recordSample(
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

        let phase = pencilInteractionPhase(phaseRawValue)
        let interactionSample = PencilInteractionSample(
            timestamp: timestamp,
            force: force,
            maximumPossibleForce: maximumPossibleForce,
            altitudeAngle: altitudeAngle,
            velocity: dynamics.velocity,
            inputKind: pencilInteractionInputKind(inputTypeRawValue)
        )
        if shouldLogPencilSamples(diagnostics) {
            diagnostics.sink.emit(
                pencilSampleDiagnosticEvent(
                    x: x,
                    y: y,
                    force: force,
                    maximumPossibleForce: maximumPossibleForce,
                    altitudeAngle: altitudeAngle,
                    azimuthAngle: azimuthAngle,
                    rollAngle: rollAngle,
                    sample: interactionSample,
                    phase: phase
                )
            )
        }
        if let summary = interaction.record(interactionSample, phase: phase) {
            diagnostics.sink.emit(pencilInteractionSummaryEvent(summary, phase: phase))
        }
        previousSample = phase.isTerminal ? nil : sample
    }

    @objc private func pencilDidHover(_ recognizer: UIHoverGestureRecognizer) {
        guard let view = recognizer.view else {
            return
        }
        let location = recognizer.location(in: view)
        let position = CGPoint(x: location.x - view.bounds.minX, y: location.y - view.bounds.minY)
        let azimuthAngle = Double(recognizer.azimuthAngle(in: view))
        let rollAngle = recognizer.rollAngle.isFinite ? Double(recognizer.rollAngle) : nil

        if lastHoverState != recognizer.state {
            diagnostics.sink.emit(
                DiagnosticEvent(
                    .pencilHoverTransition,
                    publicFields: [
                        "state": hoverStateName(recognizer.state),
                        "z_offset": pencilDiagnosticNumber(Double(recognizer.zOffset)),
                    ]
                )
            )
            lastHoverState = recognizer.state
        }
        if shouldLogPencilSamples(diagnostics) {
            diagnostics.sink.emit(
                DiagnosticEvent(
                    .pencilHoverSample,
                    publicFields: [
                        "altitude": pencilDiagnosticNumber(Double(recognizer.altitudeAngle)),
                        "azimuth": pencilDiagnosticNumber(azimuthAngle),
                        "roll": pencilDiagnosticNumber(rollAngle),
                        "state": hoverStateName(recognizer.state),
                        "z_offset": pencilDiagnosticNumber(Double(recognizer.zOffset)),
                    ],
                    privateFields: [
                        "x": pencilDiagnosticNumber(Double(position.x)),
                        "y": pencilDiagnosticNumber(Double(position.y)),
                    ]
                )
            )
        }
        state.recordHover(
            x: Double(position.x),
            y: Double(position.y),
            zOffset: Double(recognizer.zOffset),
            altitudeAngle: Double(recognizer.altitudeAngle),
            azimuthAngle: azimuthAngle,
            rollAngle: rollAngle,
            stateRawValue: recognizer.state.rawValue
        )
        onHover?(state.isHoverActive ? location : nil)
    }

    private func pencilWasTapped(_ tap: UIPencilInteraction.Tap) {
        guard !isPageCovered else {
            return
        }
        let action = preferredTapAction()
        let pose = PencilPose(tap.hoverPose)
        diagnostics.sink.emit(
            DiagnosticEvent(.pencilDoubleTap, publicFields: pose.fields(timestamp: tap.timestamp, action: action))
        )
        state.recordDoubleTap(
            x: pose.x,
            y: pose.y,
            altitudeAngle: pose.altitudeAngle,
            azimuthAngle: pose.azimuthAngle,
            rollAngle: pose.rollAngle
        )
        onDoubleTap?(action)
    }

    private func pencilWasSqueezed(_ squeeze: UIPencilInteraction.Squeeze) {
        guard !isPageCovered else {
            return
        }
        let action = UIPencilInteraction.preferredSqueezeAction
        let pose = PencilPose(squeeze.hoverPose)
        var fields = pose.fields(timestamp: squeeze.timestamp, action: action)
        fields["phase"] = squeezePhaseName(squeeze.phase)
        diagnostics.sink.emit(DiagnosticEvent(.pencilSqueeze, publicFields: fields))
        state.recordSqueeze(
            phaseRawValue: Int(squeeze.phase.rawValue),
            x: pose.x,
            y: pose.y,
            altitudeAngle: pose.altitudeAngle,
            azimuthAngle: pose.azimuthAngle,
            rollAngle: pose.rollAngle
        )
        if squeeze.phase == .ended {
            onSqueeze?(action)
        }
    }
}

extension PencilTelemetry: UIGestureRecognizerDelegate {
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }
}

extension PencilTelemetry: UIPencilInteractionDelegate {
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        pencilWasTapped(tap)
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        pencilWasSqueezed(squeeze)
    }
}

/// UIKit asks a delegate only for the gestures that it has a method for, and the page doesn't always want both.
private final class PencilTapReceiver: NSObject, UIPencilInteractionDelegate {
    private let onTap: (UIPencilInteraction.Tap) -> Void

    init(onTap: @escaping (UIPencilInteraction.Tap) -> Void) {
        self.onTap = onTap
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        onTap(tap)
    }
}

/// How the Pencil was held during a double-tap or a squeeze. Everything is nil if it was too far away from the screen.
private struct PencilPose {
    let x: Double?
    let y: Double?
    let altitudeAngle: Double?
    let azimuthAngle: Double?
    let rollAngle: Double?

    @MainActor
    init(_ pose: UIPencilHoverPose?) {
        x = pose.map { Double($0.location.x) }
        y = pose.map { Double($0.location.y) }
        altitudeAngle = pose.map { Double($0.altitudeAngle) }
        azimuthAngle = pose.map { Double($0.azimuthAngle) }
        rollAngle = pose.map { Double($0.rollAngle) }
    }

    func fields(timestamp: TimeInterval, action: UIPencilPreferredAction) -> [String: String] {
        [
            "action_raw": String(action.rawValue),
            "altitude": pencilDiagnosticNumber(altitudeAngle),
            "azimuth": pencilDiagnosticNumber(azimuthAngle),
            "has_pose": String(altitudeAngle != nil),
            "roll": pencilDiagnosticNumber(rollAngle),
            "timestamp": pencilDiagnosticNumber(timestamp),
        ]
    }
}

func shouldLogPencilSamples(_ diagnostics: RuntimeDiagnostics) -> Bool {
    diagnostics.configuration.logsPencilSamples && diagnostics.sink.isEnabled(.debug)
}

func pencilSampleDiagnosticEvent(
    x: Double,
    y: Double,
    force: Double,
    maximumPossibleForce: Double,
    altitudeAngle: Double,
    azimuthAngle: Double,
    rollAngle: Double?,
    sample: PencilInteractionSample,
    phase: PencilInteractionPhase
) -> DiagnosticEvent {
    DiagnosticEvent(
        .pencilSample,
        publicFields: [
            "altitude": pencilDiagnosticNumber(altitudeAngle),
            "azimuth": pencilDiagnosticNumber(azimuthAngle),
            "force": pencilDiagnosticNumber(force),
            "input_kind": sample.inputKind.rawValue,
            "maximum_force": pencilDiagnosticNumber(maximumPossibleForce),
            "phase": phase.rawValue,
            "pressure": pencilDiagnosticNumber(sample.pressure),
            "roll": pencilDiagnosticNumber(rollAngle),
            "tilt": pencilDiagnosticNumber(sample.tilt),
            "velocity": pencilDiagnosticNumber(sample.velocity),
        ],
        privateFields: [
            "x": pencilDiagnosticNumber(x),
            "y": pencilDiagnosticNumber(y),
        ]
    )
}

func pencilInteractionSummaryEvent(
    _ summary: PencilInteractionSummary,
    phase: PencilInteractionPhase
) -> DiagnosticEvent {
    DiagnosticEvent(
        .pencilInteractionSummary,
        publicFields: [
            "duration": pencilDiagnosticNumber(summary.duration),
            "input_kind": summary.inputKind.rawValue,
            "invalid_sample_count": String(summary.invalidSampleCount),
            "maximum_pressure": pencilDiagnosticNumber(summary.maximumPressure),
            "maximum_tilt": pencilDiagnosticNumber(summary.maximumTilt),
            "maximum_velocity": pencilDiagnosticNumber(summary.maximumVelocity),
            "minimum_pressure": pencilDiagnosticNumber(summary.minimumPressure),
            "minimum_tilt": pencilDiagnosticNumber(summary.minimumTilt),
            "sample_count": String(summary.sampleCount),
            "terminal_phase": phase.rawValue,
        ]
    )
}

private func pencilInteractionInputKind(_ rawValue: Int) -> PencilInteractionInputKind {
    switch UITouch.TouchType(rawValue: rawValue) {
    case .direct:
        .touch
    case .indirect:
        .indirect
    case .pencil:
        .pencil
    case .indirectPointer:
        .pointer
    case nil:
        .unknown
    @unknown default:
        .unknown
    }
}

private func pencilInteractionPhase(_ rawValue: Int) -> PencilInteractionPhase {
    switch UITouch.Phase(rawValue: rawValue) {
    case .began:
        .began
    case .moved:
        .moved
    case .stationary:
        .stationary
    case .ended:
        .ended
    case .cancelled:
        .cancelled
    case .regionEntered, .regionMoved, .regionExited, nil:
        .unknown
    @unknown default:
        .unknown
    }
}

private func pencilDiagnosticNumber(_ value: Double?) -> String {
    guard let value else {
        return "unavailable"
    }
    guard value.isFinite else {
        return "invalid"
    }
    return String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), value)
}

private func hoverStateName(_ state: UIGestureRecognizer.State) -> String {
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

private func squeezePhaseName(_ phase: UIPencilInteraction.Phase) -> String {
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
