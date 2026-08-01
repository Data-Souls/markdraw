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

public struct DrawingColor: Codable, Equatable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public static let black = DrawingColor(red: 0, green: 0, blue: 0)
    public static let yellow = DrawingColor(red: 1, green: 0.85, blue: 0)
    public static let clear = DrawingColor(red: 0, green: 0, blue: 0, alpha: 0)

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = coreUnitValue(red, fallback: 0)
        self.green = coreUnitValue(green, fallback: 0)
        self.blue = coreUnitValue(blue, fallback: 0)
        self.alpha = coreUnitValue(alpha, fallback: 1)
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
