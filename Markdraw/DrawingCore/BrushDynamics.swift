import Foundation

public struct BrushConfiguration: Codable, Equatable, Sendable {
    public let minimumWidth: Double
    public let maximumWidth: Double
    public let minimumOpacity: Double
    public let maximumOpacity: Double
    public let pressureExponent: Double
    public let tiltInfluence: Double
    public let velocityInfluence: Double
    public let maximumVelocity: Double

    public static let ink = BrushConfiguration(
        minimumWidth: 1,
        maximumWidth: 12,
        minimumOpacity: 0.25,
        maximumOpacity: 1,
        pressureExponent: 1.35,
        tiltInfluence: 0.25,
        velocityInfluence: 0.2,
        maximumVelocity: 2_000
    )

    public init(
        minimumWidth: Double,
        maximumWidth: Double,
        minimumOpacity: Double,
        maximumOpacity: Double,
        pressureExponent: Double,
        tiltInfluence: Double,
        velocityInfluence: Double,
        maximumVelocity: Double
    ) {
        self.minimumWidth = minimumWidth
        self.maximumWidth = maximumWidth
        self.minimumOpacity = minimumOpacity
        self.maximumOpacity = maximumOpacity
        self.pressureExponent = pressureExponent
        self.tiltInfluence = tiltInfluence
        self.velocityInfluence = velocityInfluence
        self.maximumVelocity = maximumVelocity
    }
}

public struct BrushDynamics: Codable, Equatable, Sendable {
    public let width: Double
    public let opacity: Double
    public let orientation: Double
    public let velocity: Double
    public let normalizedVelocity: Double

    public init(
        width: Double,
        opacity: Double,
        orientation: Double,
        velocity: Double,
        normalizedVelocity: Double
    ) {
        self.width = width
        self.opacity = opacity
        self.orientation = orientation
        self.velocity = velocity
        self.normalizedVelocity = normalizedVelocity
    }
}

public func normalizeBrushConfiguration(_ configuration: BrushConfiguration) -> BrushConfiguration {
    let minimumWidth = coreClamped(
        coreFiniteOr(configuration.minimumWidth, fallback: 1),
        lower: 0.1,
        upper: 512
    )
    let maximumWidth = max(
        minimumWidth,
        coreClamped(
            coreFiniteOr(configuration.maximumWidth, fallback: minimumWidth),
            lower: 0.1,
            upper: 512
        )
    )
    let minimumOpacity = coreUnitValue(configuration.minimumOpacity)
    let maximumOpacity = max(
        minimumOpacity,
        coreUnitValue(configuration.maximumOpacity, fallback: minimumOpacity)
    )

    return BrushConfiguration(
        minimumWidth: minimumWidth,
        maximumWidth: maximumWidth,
        minimumOpacity: minimumOpacity,
        maximumOpacity: maximumOpacity,
        pressureExponent: coreClamped(
            corePositiveValue(configuration.pressureExponent, fallback: 1),
            lower: 0.05,
            upper: 8
        ),
        tiltInfluence: coreUnitValue(configuration.tiltInfluence),
        velocityInfluence: coreUnitValue(configuration.velocityInfluence),
        maximumVelocity: coreClamped(
            corePositiveValue(configuration.maximumVelocity, fallback: 1_000),
            lower: 1,
            upper: 1_000_000
        )
    )
}

public func calculateBrushDynamics(
    current: NormalizedStylusSample,
    previous: NormalizedStylusSample? = nil,
    configuration: BrushConfiguration = .ink
) -> BrushDynamics {
    let configuration = normalizeBrushConfiguration(configuration)
    let velocity = coreSampleVelocity(
        current: current,
        previous: previous,
        maximumVelocity: configuration.maximumVelocity
    )
    let normalizedVelocity = coreUnitValue(velocity / configuration.maximumVelocity)
    let pressureResponse = pow(current.pressure, configuration.pressureExponent)
    let widthResponse = coreUnitValue(
        pressureResponse
            + current.tilt * configuration.tiltInfluence * (1 - pressureResponse)
    )
    let velocityScale = 1 - normalizedVelocity * configuration.velocityInfluence
    let width = configuration.minimumWidth
        + (configuration.maximumWidth - configuration.minimumWidth) * widthResponse * velocityScale
    let opacity = configuration.minimumOpacity
        + (configuration.maximumOpacity - configuration.minimumOpacity) * pressureResponse

    return BrushDynamics(
        width: coreClamped(
            coreFiniteOr(width, fallback: configuration.minimumWidth),
            lower: configuration.minimumWidth,
            upper: configuration.maximumWidth
        ),
        opacity: coreClamped(
            coreFiniteOr(opacity, fallback: configuration.minimumOpacity),
            lower: configuration.minimumOpacity,
            upper: configuration.maximumOpacity
        ),
        orientation: current.rollAngle ?? current.azimuthAngle,
        velocity: velocity,
        normalizedVelocity: normalizedVelocity
    )
}

func coreSampleVelocity(
    current: NormalizedStylusSample,
    previous: NormalizedStylusSample?,
    maximumVelocity: Double
) -> Double {
    guard let previous else {
        return 0
    }

    let elapsed = current.timestamp - previous.timestamp
    guard elapsed.isFinite, elapsed > 0 else {
        return 0
    }

    let horizontal = current.location.x - previous.location.x
    let vertical = current.location.y - previous.location.y
    let scale = max(abs(horizontal), abs(vertical))
    let distance: Double

    if scale == 0 {
        distance = 0
    } else if scale.isFinite {
        let scaledHorizontal = horizontal / scale
        let scaledVertical = vertical / scale
        distance = scale * (scaledHorizontal * scaledHorizontal + scaledVertical * scaledVertical).squareRoot()
    } else {
        distance = .infinity
    }

    let velocity = distance / elapsed
    return velocity.isFinite ? min(max(velocity, 0), maximumVelocity) : maximumVelocity
}
