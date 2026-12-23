import Foundation

public struct DrawingPoint: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double

    public static let zero = DrawingPoint(x: 0, y: 0)

    public init(x: Double, y: Double) {
        self.x = coreFiniteOr(x, fallback: 0)
        self.y = coreFiniteOr(y, fallback: 0)
    }
}

func coreFiniteOr(_ value: Double, fallback: Double) -> Double {
    value.isFinite ? value : fallback
}

func coreClamped(_ value: Double, lower: Double, upper: Double) -> Double {
    min(max(value, lower), upper)
}

func coreUnitValue(_ value: Double, fallback: Double = 0) -> Double {
    coreClamped(coreFiniteOr(value, fallback: fallback), lower: 0, upper: 1)
}

func coreTimestamp(_ value: Double) -> Double {
    max(0, coreFiniteOr(value, fallback: 0))
}

func corePositiveValue(_ value: Double, fallback: Double) -> Double {
    value.isFinite && value > 0 ? value : fallback
}

func coreNormalizedAngle(_ value: Double) -> Double {
    guard value.isFinite else {
        return 0
    }

    let fullTurn = Double.pi * 2
    let remainder = value.truncatingRemainder(dividingBy: fullTurn)
    return remainder < 0 ? remainder + fullTurn : remainder
}
