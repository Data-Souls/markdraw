import Foundation

public struct StylusSample: Codable, Equatable, Sendable {
    public let location: DrawingPoint
    public let timestamp: Double
    public let force: Double
    public let maximumPossibleForce: Double
    public let altitudeAngle: Double
    public let azimuthAngle: Double
    public let rollAngle: Double?

    public init(
        location: DrawingPoint,
        timestamp: Double,
        force: Double,
        maximumPossibleForce: Double,
        altitudeAngle: Double,
        azimuthAngle: Double,
        rollAngle: Double? = nil
    ) {
        self.location = location
        self.timestamp = timestamp
        self.force = force
        self.maximumPossibleForce = maximumPossibleForce
        self.altitudeAngle = altitudeAngle
        self.azimuthAngle = azimuthAngle
        self.rollAngle = rollAngle
    }
}

public struct NormalizedStylusSample: Codable, Equatable, Sendable {
    public let location: DrawingPoint
    public let timestamp: Double
    public let pressure: Double
    public let altitudeAngle: Double
    public let azimuthAngle: Double
    public let rollAngle: Double?

    public var tilt: Double {
        coreUnitValue(1 - altitudeAngle / (Double.pi / 2))
    }

    public init(
        location: DrawingPoint,
        timestamp: Double,
        pressure: Double,
        altitudeAngle: Double,
        azimuthAngle: Double,
        rollAngle: Double? = nil
    ) {
        self.location = location
        self.timestamp = coreTimestamp(timestamp)
        self.pressure = coreUnitValue(pressure)
        self.altitudeAngle = coreClamped(
            coreFiniteOr(altitudeAngle, fallback: Double.pi / 2),
            lower: 0,
            upper: Double.pi / 2
        )
        self.azimuthAngle = coreNormalizedAngle(azimuthAngle)
        self.rollAngle = rollAngle.flatMap { $0.isFinite ? coreNormalizedAngle($0) : nil }
    }
}

public func normalizeStylusSample(_ sample: StylusSample) -> NormalizedStylusSample {
    let maximumForce = corePositiveValue(sample.maximumPossibleForce, fallback: 0)
    let pressure = maximumForce > 0 && sample.force.isFinite
        ? coreUnitValue(sample.force / maximumForce)
        : 0

    return NormalizedStylusSample(
        location: sample.location,
        timestamp: sample.timestamp,
        pressure: pressure,
        altitudeAngle: sample.altitudeAngle,
        azimuthAngle: sample.azimuthAngle,
        rollAngle: sample.rollAngle
    )
}
