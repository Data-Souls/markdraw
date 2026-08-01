import Foundation

public enum DrawingToolKind: String, Codable, CaseIterable, Equatable, Sendable {
    case ink
    case highlighter
    case eraser
}

public struct DrawingToolParameters: Codable, Equatable, Sendable {
    public let color: DrawingColor
    public let width: Double
    public let opacity: Double

    public init(color: DrawingColor, width: Double, opacity: Double) {
        self.color = color
        self.width = coreClamped(
            coreFiniteOr(width, fallback: 1),
            lower: 0.1,
            upper: 512
        )
        self.opacity = coreUnitValue(opacity, fallback: 1)
    }
}

public struct DrawingTool: Codable, Equatable, Sendable {
    public let kind: DrawingToolKind
    public let color: DrawingColor
    public let width: Double
    public let opacity: Double

    public init(kind: DrawingToolKind, parameters: DrawingToolParameters) {
        self.kind = kind
        self.color = kind == .eraser ? .clear : parameters.color
        self.width = parameters.width
        self.opacity = kind == .eraser ? 1 : parameters.opacity
    }
}

public struct DrawingToolState: Codable, Equatable, Sendable {
    public let selectedTool: DrawingToolKind
    public let ink: DrawingToolParameters
    public let highlighter: DrawingToolParameters
    public let eraser: DrawingToolParameters
    public let isFingerDrawingEnabled: Bool

    public static let initial = DrawingToolState(
        selectedTool: .ink,
        ink: DrawingToolParameters(color: .black, width: 5, opacity: 1),
        highlighter: DrawingToolParameters(color: .yellow, width: 18, opacity: 0.35),
        eraser: DrawingToolParameters(color: .clear, width: 24, opacity: 1),
        isFingerDrawingEnabled: true
    )

    public var activeTool: DrawingTool {
        DrawingTool(kind: selectedTool, parameters: parameters(for: selectedTool))
    }

    public init(
        selectedTool: DrawingToolKind,
        ink: DrawingToolParameters,
        highlighter: DrawingToolParameters,
        eraser: DrawingToolParameters,
        isFingerDrawingEnabled: Bool
    ) {
        self.selectedTool = selectedTool
        self.ink = ink
        self.highlighter = highlighter
        self.eraser = eraser
        self.isFingerDrawingEnabled = isFingerDrawingEnabled
    }

    public func parameters(for kind: DrawingToolKind) -> DrawingToolParameters {
        switch kind {
        case .ink:
            ink
        case .highlighter:
            highlighter
        case .eraser:
            eraser
        }
    }
}

public enum DrawingToolAction: Equatable, Sendable {
    case select(DrawingToolKind)
    case setColor(DrawingColor)
    case setWidth(Double)
    case setOpacity(Double)
    case setFingerDrawingEnabled(Bool)
}

public func reduceToolState(
    _ state: DrawingToolState,
    action: DrawingToolAction
) -> DrawingToolState {
    switch action {
    case let .select(tool):
        return coreReplacingToolState(state, selectedTool: tool)
    case let .setColor(color):
        guard state.selectedTool != .eraser else {
            return state
        }

        let current = state.parameters(for: state.selectedTool)
        let updated = DrawingToolParameters(
            color: color,
            width: current.width,
            opacity: current.opacity
        )
        return coreReplacingToolParameters(state, kind: state.selectedTool, parameters: updated)
    case let .setWidth(width):
        let current = state.parameters(for: state.selectedTool)
        let updated = DrawingToolParameters(
            color: current.color,
            width: width,
            opacity: current.opacity
        )
        return coreReplacingToolParameters(state, kind: state.selectedTool, parameters: updated)
    case let .setOpacity(opacity):
        guard state.selectedTool != .eraser else {
            return state
        }

        let current = state.parameters(for: state.selectedTool)
        let updated = DrawingToolParameters(
            color: current.color,
            width: current.width,
            opacity: opacity
        )
        return coreReplacingToolParameters(state, kind: state.selectedTool, parameters: updated)
    case let .setFingerDrawingEnabled(isEnabled):
        return DrawingToolState(
            selectedTool: state.selectedTool,
            ink: state.ink,
            highlighter: state.highlighter,
            eraser: state.eraser,
            isFingerDrawingEnabled: isEnabled
        )
    }
}

func coreReplacingToolState(
    _ state: DrawingToolState,
    selectedTool: DrawingToolKind
) -> DrawingToolState {
    DrawingToolState(
        selectedTool: selectedTool,
        ink: state.ink,
        highlighter: state.highlighter,
        eraser: state.eraser,
        isFingerDrawingEnabled: state.isFingerDrawingEnabled
    )
}

func coreReplacingToolParameters(
    _ state: DrawingToolState,
    kind: DrawingToolKind,
    parameters: DrawingToolParameters
) -> DrawingToolState {
    DrawingToolState(
        selectedTool: state.selectedTool,
        ink: kind == .ink ? parameters : state.ink,
        highlighter: kind == .highlighter ? parameters : state.highlighter,
        eraser: kind == .eraser ? parameters : state.eraser,
        isFingerDrawingEnabled: state.isFingerDrawingEnabled
    )
}
