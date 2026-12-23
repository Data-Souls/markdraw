import SwiftUI
import UIKit

struct PencilDiagnosticsState {
    var sampleCount = 0
    var doubleTapCount = 0
    var squeezeCount = 0
    var inputSource = "None"
    var force = 0.0
    var maximumPossibleForce = 0.0
    var altitudeAngle = 0.0
    var azimuthAngle = 0.0
    var rollAngle: Double?
    var x = 0.0
    var y = 0.0
    var hoverDistance = 0.0
    var hoverState = "Idle"
    var isHoverActive = false
    var lastEvent = "Waiting for Apple Pencil"
    var touchPhase = "Idle"
    var squeezePhase = "Idle"
    var calculatedWidth = 0.0
    var calculatedOpacity = 0.0
    var calculatedVelocity = 0.0

    var normalizedPressure: Double {
        guard maximumPossibleForce > 0 else {
            return 0
        }
        return min(max(force / maximumPossibleForce, 0), 1)
    }

    var altitudeDegrees: Double {
        altitudeAngle * 180 / .pi
    }

    var tiltDegrees: Double {
        90 - altitudeDegrees
    }

    var azimuthDegrees: Double {
        azimuthAngle * 180 / .pi
    }

    var rollDegrees: Double? {
        rollAngle.map { $0 * 180 / .pi }
    }

    mutating func recordSample(
        x: Double,
        y: Double,
        force: Double,
        maximumPossibleForce: Double,
        altitudeAngle: Double,
        azimuthAngle: Double,
        rollAngle: Double?,
        inputTypeRawValue: Int,
        phaseRawValue: Int,
        dynamics: BrushDynamics
    ) {
        sampleCount += 1
        self.x = x
        self.y = y
        self.force = force
        self.maximumPossibleForce = maximumPossibleForce
        self.altitudeAngle = altitudeAngle
        self.azimuthAngle = azimuthAngle
        self.rollAngle = rollAngle
        calculatedWidth = dynamics.width
        calculatedOpacity = dynamics.opacity
        calculatedVelocity = dynamics.velocity
        inputSource = inputSourceLabel(inputTypeRawValue)
        touchPhase = touchPhaseLabel(phaseRawValue)
        lastEvent = "\(inputSource) \(touchPhase.lowercased())"
    }

    mutating func recordHover(
        x: Double,
        y: Double,
        zOffset: Double,
        altitudeAngle: Double,
        azimuthAngle: Double,
        rollAngle: Double?,
        stateRawValue: Int
    ) {
        inputSource = "Apple Pencil"
        hoverDistance = min(max(zOffset, 0), 1)
        hoverState = hoverStateLabel(stateRawValue)
        isHoverActive = isActiveGestureState(stateRawValue)
        applyHoverPose(
            x: x,
            y: y,
            altitudeAngle: altitudeAngle,
            azimuthAngle: azimuthAngle,
            rollAngle: rollAngle
        )
        lastEvent = "Pencil hover \(hoverState.lowercased())"
    }

    mutating func recordDoubleTap(
        x: Double?,
        y: Double?,
        altitudeAngle: Double?,
        azimuthAngle: Double?,
        rollAngle: Double?
    ) {
        doubleTapCount += 1
        inputSource = "Apple Pencil"
        applyHoverPose(
            x: x,
            y: y,
            altitudeAngle: altitudeAngle,
            azimuthAngle: azimuthAngle,
            rollAngle: rollAngle
        )
        lastEvent = "Pencil double-tap"
    }

    mutating func recordSqueeze(
        phaseRawValue: Int,
        x: Double?,
        y: Double?,
        altitudeAngle: Double?,
        azimuthAngle: Double?,
        rollAngle: Double?
    ) {
        if phaseRawValue == Int(UIPencilInteraction.Phase.began.rawValue) {
            squeezeCount += 1
        }
        inputSource = "Apple Pencil"
        squeezePhase = squeezePhaseLabel(phaseRawValue)
        applyHoverPose(
            x: x,
            y: y,
            altitudeAngle: altitudeAngle,
            azimuthAngle: azimuthAngle,
            rollAngle: rollAngle
        )
        lastEvent = "Pencil squeeze \(squeezePhase.lowercased())"
    }

    private mutating func applyHoverPose(
        x: Double?,
        y: Double?,
        altitudeAngle: Double?,
        azimuthAngle: Double?,
        rollAngle: Double?
    ) {
        if let x {
            self.x = x
        }
        if let y {
            self.y = y
        }
        if let altitudeAngle {
            self.altitudeAngle = altitudeAngle
        }
        if let azimuthAngle {
            self.azimuthAngle = azimuthAngle
        }
        if let rollAngle {
            self.rollAngle = rollAngle
        } else {
            self.rollAngle = nil
        }
    }
}

struct PencilDiagnosticsPanel: View {
    let diagnostics: PencilDiagnosticsState

    @Environment(\.preferredPencilDoubleTapAction) private var doubleTapAction
    @Environment(\.preferredPencilSqueezeAction) private var squeezeAction

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                environmentNotice
                pressureSection
                angleSection
                dynamicsSection
                eventSection
            }
            .padding(20)
        }
        .background(.regularMaterial)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pencilDiagnostics")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Pencil diagnostics", systemImage: "pencil.and.scribble")
                .font(.title3.bold())
            Text(diagnostics.lastEvent)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Last Pencil event: \(diagnostics.lastEvent)")
        }
    }

    @ViewBuilder
    private var environmentNotice: some View {
#if targetEnvironment(simulator)
        Label(
            "Simulator strokes use mouse, trackpad, or touch. Pencil hardware telemetry remains unavailable.",
            systemImage: "ipad.gen2"
        )
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(12)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityIdentifier("simulatorPencilNotice")
#else
        Label(
            "Draw with a paired Apple Pencil to populate live hardware values.",
            systemImage: "applepencil"
        )
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(12)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
#endif
    }

    private var pressureSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Pressure")
                .font(.headline)
            ProgressView(value: diagnostics.normalizedPressure)
                .accessibilityLabel("Normalized Pencil pressure")
                .accessibilityValue(
                    Text(diagnostics.normalizedPressure, format: .percent.precision(.fractionLength(0)))
                )
            DiagnosticRow(
                label: "Raw force",
                value: diagnostics.force.formatted(.number.precision(.fractionLength(3)))
            )
            DiagnosticRow(
                label: "Maximum",
                value: diagnostics.maximumPossibleForce.formatted(.number.precision(.fractionLength(3)))
            )
        }
    }

    private var angleSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Pose")
                .font(.headline)
            DiagnosticRow(label: "Tilt", value: degreeText(diagnostics.tiltDegrees))
            DiagnosticRow(label: "Altitude", value: degreeText(diagnostics.altitudeDegrees))
            DiagnosticRow(label: "Azimuth", value: degreeText(diagnostics.azimuthDegrees))
            DiagnosticRow(
                label: "Reported roll",
                value: diagnostics.rollDegrees.map(degreeText) ?? "No Pencil sample"
            )
            Text("A reported 0° does not establish barrel-roll support. Use the physical capability gate.")
                .font(.caption)
                .foregroundStyle(.secondary)
            DiagnosticRow(
                label: "Location",
                value: "\(diagnostics.x.formatted(.number.precision(.fractionLength(1)))), \(diagnostics.y.formatted(.number.precision(.fractionLength(1))))"
            )
        }
    }

    private var dynamicsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Calculated brush")
                .font(.headline)
            DiagnosticRow(
                label: "Width",
                value: diagnostics.calculatedWidth.formatted(.number.precision(.fractionLength(2)))
            )
            DiagnosticRow(
                label: "Opacity",
                value: diagnostics.calculatedOpacity.formatted(.percent.precision(.fractionLength(0)))
            )
            DiagnosticRow(
                label: "Velocity",
                value: diagnostics.calculatedVelocity.formatted(.number.precision(.fractionLength(1)))
            )
        }
    }

    private var eventSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Events")
                .font(.headline)
            DiagnosticRow(label: "Input source", value: diagnostics.inputSource)
            DiagnosticRow(label: "Touch phase", value: diagnostics.touchPhase)
            DiagnosticRow(label: "Hover", value: diagnostics.hoverState)
            DiagnosticRow(
                label: "Hover distance",
                value: diagnostics.hoverDistance.formatted(.percent.precision(.fractionLength(0)))
            )
            DiagnosticRow(label: "Samples", value: diagnostics.sampleCount.formatted())
            DiagnosticRow(label: "Double-taps", value: diagnostics.doubleTapCount.formatted())
            DiagnosticRow(label: "Double-tap setting", value: preferredActionLabel(doubleTapAction))
            DiagnosticRow(label: "Squeezes", value: diagnostics.squeezeCount.formatted())
            DiagnosticRow(label: "Squeeze setting", value: preferredActionLabel(squeezeAction))
            DiagnosticRow(label: "Squeeze phase", value: diagnostics.squeezePhase)
        }
    }

    private func degreeText(_ value: Double) -> String {
        "\(value.formatted(.number.precision(.fractionLength(1))))°"
    }
}

private struct DiagnosticRow: View {
    let label: String
    let value: String

    var body: some View {
        LabeledContent(label, value: value)
            .font(.subheadline.monospacedDigit())
    }
}

private func touchPhaseLabel(_ rawValue: Int) -> String {
    switch UITouch.Phase(rawValue: rawValue) {
    case .began:
        "Began"
    case .moved:
        "Moved"
    case .stationary:
        "Stationary"
    case .ended:
        "Ended"
    case .cancelled:
        "Cancelled"
    case .regionEntered:
        "Region entered"
    case .regionMoved:
        "Region moved"
    case .regionExited:
        "Region exited"
    case nil:
        "Unknown"
    @unknown default:
        "Unknown"
    }
}

/// What the user has chosen for one of the Pencil's gestures in Settings.
private func preferredActionLabel(_ action: PencilPreferredAction) -> String {
    switch action {
    case .ignore:
        "Off"
    case .switchEraser:
        "Eraser"
    case .switchPrevious:
        "Last tool"
    case .showColorPalette:
        "Colors"
    case .showInkAttributes:
        "Ink attributes"
    case .showContextualPalette:
        "Tool palette"
    case .runSystemShortcut:
        "Shortcut"
    default:
        "Unknown"
    }
}

private func squeezePhaseLabel(_ rawValue: Int) -> String {
    switch UIPencilInteraction.Phase(rawValue: UInt(rawValue)) {
    case .began:
        "Began"
    case .changed:
        "Changed"
    case .ended:
        "Ended"
    case .cancelled:
        "Cancelled"
    case nil:
        "Unknown"
    @unknown default:
        "Unknown"
    }
}

private func inputSourceLabel(_ rawValue: Int) -> String {
    switch UITouch.TouchType(rawValue: rawValue) {
    case .direct:
        "Finger"
    case .indirect:
        "Indirect input"
    case .pencil:
        "Apple Pencil"
    case .indirectPointer:
        "Pointer"
    case nil:
        "Unknown"
    @unknown default:
        "Unknown"
    }
}

private func hoverStateLabel(_ rawValue: Int) -> String {
    switch UIGestureRecognizer.State(rawValue: rawValue) {
    case .possible:
        "Possible"
    case .began:
        "Began"
    case .changed:
        "Changed"
    case .ended:
        "Ended"
    case .cancelled:
        "Cancelled"
    case .failed:
        "Failed"
    case nil:
        "Unknown"
    @unknown default:
        "Unknown"
    }
}

private func isActiveGestureState(_ rawValue: Int) -> Bool {
    let state = UIGestureRecognizer.State(rawValue: rawValue)
    return state == .began || state == .changed
}
