import Foundation

enum PencilInteractionInputKind: String, CaseIterable, Equatable, Sendable {
    case pencil
    case touch
    case pointer
    case indirect
    case unknown
    case mixed
}

enum PencilInteractionPhase: String, CaseIterable, Equatable, Sendable {
    case began
    case moved
    case stationary
    case ended
    case cancelled
    case unknown

    var isTerminal: Bool {
        self == .ended || self == .cancelled
    }
}

struct PencilInteractionSample: Equatable, Sendable {
    let timestamp: Double
    let pressure: Double
    let tilt: Double
    let velocity: Double
    let inputKind: PencilInteractionInputKind
    let isValid: Bool

    init(
        timestamp: Double,
        force: Double,
        maximumPossibleForce: Double,
        altitudeAngle: Double,
        velocity: Double,
        inputKind: PencilInteractionInputKind
    ) {
        let maximumForce = maximumPossibleForce.isFinite && maximumPossibleForce > 0
            ? maximumPossibleForce
            : 0
        let pressure = maximumForce > 0 && force.isFinite
            ? force / maximumForce
            : 0
        let tilt = 1 - altitudeAngle / (Double.pi / 2)

        self.timestamp = coreTimestamp(timestamp)
        self.pressure = coreUnitValue(pressure)
        self.tilt = coreUnitValue(tilt)
        self.velocity = corePositiveValue(velocity, fallback: 0)
        self.inputKind = inputKind
        isValid = timestamp.isFinite
            && timestamp >= 0
            && force.isFinite
            && force >= 0
            && maximumPossibleForce.isFinite
            && maximumPossibleForce >= 0
            && (maximumPossibleForce == 0 ? force == 0 : force <= maximumPossibleForce)
            && altitudeAngle.isFinite
            && altitudeAngle >= 0
            && altitudeAngle <= Double.pi / 2
            && velocity.isFinite
            && velocity >= 0
            && inputKind != .unknown
            && inputKind != .mixed
    }
}

struct PencilInteractionSummary: Equatable, Sendable {
    let sampleCount: Int
    let duration: Double
    let inputKind: PencilInteractionInputKind
    let minimumPressure: Double
    let maximumPressure: Double
    let minimumTilt: Double
    let maximumTilt: Double
    let maximumVelocity: Double
    let invalidSampleCount: Int
}

struct PencilInteractionAccumulator: Equatable, Sendable {
    private var sampleCount = 0
    private var startTimestamp = 0.0
    private var lastTimestamp = 0.0
    private var inputKind: PencilInteractionInputKind?
    private var minimumPressure = 1.0
    private var maximumPressure = 0.0
    private var minimumTilt = 1.0
    private var maximumTilt = 0.0
    private var maximumVelocity = 0.0
    private var invalidSampleCount = 0

    mutating func record(
        _ sample: PencilInteractionSample,
        phase: PencilInteractionPhase
    ) -> PencilInteractionSummary? {
        if phase == .began, sampleCount > 0 {
            reset()
        }

        if sampleCount == 0 {
            startTimestamp = sample.timestamp
            inputKind = sample.inputKind
        } else if inputKind != sample.inputKind {
            inputKind = .mixed
        }

        sampleCount += 1
        lastTimestamp = max(lastTimestamp, sample.timestamp)
        minimumPressure = min(minimumPressure, sample.pressure)
        maximumPressure = max(maximumPressure, sample.pressure)
        minimumTilt = min(minimumTilt, sample.tilt)
        maximumTilt = max(maximumTilt, sample.tilt)
        maximumVelocity = max(maximumVelocity, sample.velocity)
        if !sample.isValid || phase == .unknown {
            invalidSampleCount += 1
        }

        guard phase.isTerminal else {
            return nil
        }

        let completed = summary
        reset()
        return completed
    }

    var summary: PencilInteractionSummary? {
        guard sampleCount > 0 else {
            return nil
        }

        return PencilInteractionSummary(
            sampleCount: sampleCount,
            duration: max(0, lastTimestamp - startTimestamp),
            inputKind: inputKind ?? .unknown,
            minimumPressure: minimumPressure,
            maximumPressure: maximumPressure,
            minimumTilt: minimumTilt,
            maximumTilt: maximumTilt,
            maximumVelocity: maximumVelocity,
            invalidSampleCount: invalidSampleCount
        )
    }

    mutating func reset() {
        self = PencilInteractionAccumulator()
    }
}
