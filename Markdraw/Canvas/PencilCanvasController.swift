import Combine
import PencilKit
import UIKit

typealias PencilDrawingChangeHandler = (Data) -> Void

enum CanvasTool: String, CaseIterable, Identifiable {
    case pen
    case marker
    case eraser

    var id: Self {
        self
    }

    var label: String {
        switch self {
        case .pen:
            "Pen"
        case .marker:
            "Marker"
        case .eraser:
            "Eraser"
        }
    }

    var systemImage: String {
        switch self {
        case .pen:
            "pencil.tip"
        case .marker:
            "highlighter"
        case .eraser:
            "eraser"
        }
    }

    var coreKind: DrawingToolKind {
        switch self {
        case .pen:
            .ink
        case .marker:
            .highlighter
        case .eraser:
            .eraser
        }
    }
}

@MainActor
final class PencilCanvasController: NSObject, ObservableObject, PKToolPickerObserver {
    private struct RetiredCanvasRecord {
        let canvasView: MarkdrawCanvasView
        let deadline: Date
    }

    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var hasDrawing = false
    @Published private(set) var selectedTool: CanvasTool? = .pen
    @Published private(set) var isToolPickerVisible = false

    private weak var canvasView: PKCanvasView?
    private let toolPicker = PKToolPicker()
    private var toolState = DrawingToolState.initial
    private var previousTool: CanvasTool = .pen
    private var toolBeforeEraser: CanvasTool = .pen
    private var isSynchronizingToolPicker = false
    private var drawingUndoManager = UndoManager()
    private var detachedDrawing: PKDrawing?
    private var isToolInteractionActive = false
    private var pendingReplacement: (drawing: PKDrawing, actionName: String)?
    private var pendingReplacementDeadline = Date.distantPast
    private var isReplacementRetryScheduled = false
    private var retiredCanvases: [RetiredCanvasRecord] = []
    private var isRetirementCheckScheduled = false
    private var isHistoryRefreshScheduled = false
    private var historyRefreshDeadline = Date.distantPast
    private var drawingChangeHandler: PencilDrawingChangeHandler?
    private var lastReportedDrawing: PKDrawing?
    private var isReportingDrawingChange = false
    private var hasPendingDrawingChange = false
    private var isApplyingDrawing = false

    override init() {
        super.init()
        configureUndoManager()
        observeUndoGroupClosures()
    }

    /// Connects the controller to the active PencilKit canvas.
    func connect(_ canvasView: PKCanvasView) {
        guard self.canvasView !== canvasView else {
            return
        }

        let isReplacingCanvas = self.canvasView != nil
        if let previousCanvas = self.canvasView {
            previousCanvas.isDrawingEnabled = false
            detachedDrawing = previousCanvas.drawing
            toolPicker.removeObserver(previousCanvas)
            retireCanvas(previousCanvas)
            resetUndoManager()
            isToolInteractionActive = false
        }

        self.canvasView = canvasView
        (canvasView as? MarkdrawCanvasView)?.managedUndoManager = drawingUndoManager
        if let detachedDrawing {
            applyDrawingWithoutHistory(detachedDrawing, to: canvasView)
        } else {
            detachedDrawing = canvasView.drawing
        }
        toolPicker.removeObserver(self)
        toolPicker.addObserver(self)
        toolPicker.addObserver(canvasView)
        selectTool(selectedTool ?? previousTool)
        synchronizeCanvasState()
        if isReplacingCanvas {
            reportDrawingChangeIfNeeded()
        } else if drawingChangeHandler != nil {
            lastReportedDrawing = activeDrawing
        }
        schedulePendingReplacement()
    }

    /// Installs an observer for completed drawing changes without reporting the current drawing.
    func setDrawingChangeHandler(_ handler: PencilDrawingChangeHandler?) {
        let hadHandler = drawingChangeHandler != nil
        drawingChangeHandler = handler

        if handler == nil {
            lastReportedDrawing = nil
            hasPendingDrawingChange = false
        } else if !hadHandler {
            lastReportedDrawing = activeDrawing
        }
    }

    /// Disconnects a canvas that is leaving the SwiftUI hierarchy.
    @discardableResult
    func disconnect(_ canvasView: PKCanvasView) -> Bool {
        guard self.canvasView === canvasView else {
            return false
        }

        canvasView.isDrawingEnabled = false
        detachedDrawing = canvasView.drawing
        toolPicker.removeObserver(canvasView)
        toolPicker.removeObserver(self)
        retireCanvas(canvasView)
        self.canvasView = nil
        resetUndoManager()
        isToolInteractionActive = false
        synchronizeCanvasState()
        reportDrawingChangeIfNeeded()
        schedulePendingReplacement()
        return true
    }

    /// Selects the active drawing tool.
    func selectTool(_ tool: CanvasTool) {
        if let selectedTool, selectedTool != tool {
            previousTool = selectedTool
        }
        if selectedTool != tool {
            selectedTool = tool
        }
        toolState = reduceToolState(toolState, action: .select(tool.coreKind))
        applyActiveTool()

        if tool != .eraser {
            toolBeforeEraser = tool
        }
    }

    /// Switches between the pen and eraser.
    func togglePenAndEraser() {
        selectTool(selectedTool == .eraser ? toolBeforeEraser : .eraser)
    }

    /// Switches to the previously selected toolbar tool.
    func selectPreviousTool() {
        let target = previousTool
        if let selectedTool {
            previousTool = selectedTool
        }
        selectTool(target)
    }

    /// Applies the user’s preferred Apple Pencil gesture behavior.
    func performPreferredPencilAction(_ action: UIPencilPreferredAction) {
        switch action {
        case .switchEraser:
            togglePenAndEraser()
        case .switchPrevious:
            selectPreviousTool()
        case .showColorPalette, .showInkAttributes, .showContextualPalette:
            toggleToolPicker()
        case .ignore, .runSystemShortcut:
            break
        @unknown default:
            break
        }
    }

    /// Enables or disables drawing with a finger, mouse, or trackpad.
    func setAllowsFingerDrawing(_ allowsFingerDrawing: Bool) {
        if toolState.isFingerDrawingEnabled != allowsFingerDrawing {
            toolState = reduceToolState(
                toolState,
                action: .setFingerDrawingEnabled(allowsFingerDrawing)
            )
        }
        canvasView?.drawingPolicy = allowsFingerDrawing ? .anyInput : .pencilOnly
    }

    /// Shows or hides the system PencilKit tool picker.
    func setToolPickerVisible(_ visible: Bool) {
        if isToolPickerVisible != visible {
            isToolPickerVisible = visible
        }

        guard let canvasView else {
            return
        }

        if visible {
            canvasView.becomeFirstResponder()
            if let selectedTool {
                synchronizeToolPickerSelection(for: selectedTool)
            }
        }
        guard toolPicker.isVisible != visible else {
            return
        }
        toolPicker.setVisible(visible, forFirstResponder: canvasView)
    }

    /// Toggles the system PencilKit tool picker.
    func toggleToolPicker() {
        setToolPickerVisible(!isToolPickerVisible)
    }

    /// Undoes the most recent canvas edit.
    func undo() {
        guard
            !isToolInteractionActive,
            drawingUndoManager.groupingLevel == 0,
            drawingUndoManager.canUndo
        else {
            return
        }

        drawingUndoManager.undo()
        synchronizeCanvasState()
        reportDrawingChangeIfNeeded()
    }

    /// Redoes the most recently undone canvas edit.
    func redo() {
        guard
            !isToolInteractionActive,
            drawingUndoManager.groupingLevel == 0,
            drawingUndoManager.canRedo
        else {
            return
        }

        drawingUndoManager.redo()
        synchronizeCanvasState()
        reportDrawingChangeIfNeeded()
    }

    /// Removes every stroke from the canvas.
    func clear() {
        replaceActiveDrawing(
            with: PKDrawing(),
            actionName: "Clear Drawing"
        )
    }

    /// Returns PencilKit’s native drawing representation.
    func drawingData() -> Data? {
        activeDrawing.dataRepresentation()
    }

    /// Replaces the active canvas with a native PencilKit drawing.
    func replaceDrawing(with data: Data) throws {
        let drawing = try PKDrawing(data: data)
        replaceActiveDrawing(
            with: drawing,
            actionName: "Import Drawing"
        )
    }

    /// Refreshes history and drawing state after PencilKit changes.
    func synchronizeCanvasState() {
        let historyIsAvailable =
            !isToolInteractionActive
            && drawingUndoManager.groupingLevel == 0
        let nextCanUndo = historyIsAvailable && drawingUndoManager.canUndo
        let nextCanRedo = historyIsAvailable && drawingUndoManager.canRedo
        let nextHasDrawing = !activeDrawing.strokes.isEmpty

        if canUndo != nextCanUndo {
            canUndo = nextCanUndo
        }
        if canRedo != nextCanRedo {
            canRedo = nextCanRedo
        }
        if hasDrawing != nextHasDrawing {
            hasDrawing = nextHasDrawing
        }
    }

    /// Records a PencilKit drawing update and publishes it when no tool interaction is active.
    func canvasDrawingDidChange(on canvasView: PKCanvasView) {
        guard self.canvasView === canvasView else {
            return
        }

        detachedDrawing = canvasView.drawing
        synchronizeCanvasState()
        guard
            !isToolInteractionActive,
            drawingUndoManager.groupingLevel == 0,
            !isApplyingDrawing
        else {
            return
        }

        reportDrawingChangeIfNeeded()
    }

    /// Marks the beginning of a PencilKit tool interaction.
    func beginToolInteraction(on canvasView: PKCanvasView) {
        guard self.canvasView === canvasView else {
            return
        }

        isToolInteractionActive = true
        synchronizeCanvasState()
    }

    /// Refreshes undo availability after PencilKit closes its native history group.
    func finishToolInteraction(on canvasView: PKCanvasView) {
        guard self.canvasView === canvasView else {
            return
        }

        isToolInteractionActive = false
        synchronizeCanvasState()
        reportDrawingChangeIfNeeded()
        scheduleHistoryAvailabilityRefresh()
        schedulePendingReplacement()
    }

    func toolPickerSelectedToolItemDidChange(_ toolPicker: PKToolPicker) {
        guard !isSynchronizingToolPicker, let canvasView else {
            return
        }

        let selectedItem = toolPicker.selectedToolItem
        if let inkingItem = selectedItem as? PKToolPickerInkingItem {
            canvasView.tool = inkingItem.inkingTool
            canvasView.isDrawingEnabled = true
            synchronizeToolbarSelection(with: inkingItem.inkingTool.inkType)
        } else if let eraserItem = selectedItem as? PKToolPickerEraserItem {
            canvasView.tool = eraserItem.eraserTool
            canvasView.isDrawingEnabled = true
            synchronizeToolbarSelection(with: .eraser)
        } else if let lassoItem = selectedItem as? PKToolPickerLassoItem {
            canvasView.tool = lassoItem.lassoTool
            canvasView.isDrawingEnabled = true
            selectedTool = nil
        } else {
            canvasView.isDrawingEnabled = false
            selectedTool = nil
        }
    }

    func toolPickerVisibilityDidChange(_ toolPicker: PKToolPicker) {
        if isToolPickerVisible != toolPicker.isVisible {
            isToolPickerVisible = toolPicker.isVisible
        }
    }

    private func applyActiveTool() {
        guard let canvasView else {
            return
        }

        let activeTool = toolState.activeTool
        canvasView.isDrawingEnabled = true
        switch activeTool.kind {
        case .ink:
            canvasView.tool = PKInkingTool(
                .pen,
                color: platformColor(activeTool.color, opacity: activeTool.opacity),
                width: CGFloat(activeTool.width)
            )
        case .highlighter:
            canvasView.tool = PKInkingTool(
                .marker,
                color: platformColor(activeTool.color, opacity: activeTool.opacity),
                width: CGFloat(activeTool.width)
            )
        case .eraser:
            canvasView.tool = PKEraserTool(.vector)
        }

        if toolPicker.isVisible, let selectedTool {
            synchronizeToolPickerSelection(for: selectedTool)
        }
    }

    private var activeDrawing: PKDrawing {
        canvasView?.drawing ?? detachedDrawing ?? PKDrawing()
    }

    private func replaceActiveDrawing(
        with drawing: PKDrawing,
        actionName: String
    ) {
        let previousDrawing = activeDrawing
        guard !drawingsMatch(previousDrawing, drawing) else {
            synchronizeCanvasState()
            return
        }
        guard !isToolInteractionActive, drawingUndoManager.groupingLevel == 0 else {
            pendingReplacement = (drawing, actionName)
            pendingReplacementDeadline = Date().addingTimeInterval(2)
            schedulePendingReplacement()
            return
        }

        registerDrawingReplacement(previousDrawing, actionName: actionName)
        applyDrawingWithoutHistory(drawing)
        synchronizeCanvasState()
        reportDrawingChangeIfNeeded()
        scheduleHistoryAvailabilityRefresh()
    }

    private func registerDrawingReplacement(
        _ drawing: PKDrawing,
        actionName: String
    ) {
        drawingUndoManager.registerUndo(withTarget: self) { controller in
            controller.restoreDrawing(drawing, actionName: actionName)
        }
        drawingUndoManager.setActionName(actionName)
    }

    private func restoreDrawing(
        _ drawing: PKDrawing,
        actionName: String
    ) {
        registerDrawingReplacement(activeDrawing, actionName: actionName)
        applyDrawingWithoutHistory(drawing)
        synchronizeCanvasState()
        reportDrawingChangeIfNeeded()
    }

    private func applyDrawingWithoutHistory(_ drawing: PKDrawing) {
        detachedDrawing = drawing
        guard let canvasView else {
            return
        }

        applyDrawingWithoutHistory(drawing, to: canvasView)
    }

    private func applyDrawingWithoutHistory(
        _ drawing: PKDrawing,
        to canvasView: PKCanvasView
    ) {
        isApplyingDrawing = true
        defer {
            isApplyingDrawing = false
        }
        drawingUndoManager.disableUndoRegistration()
        canvasView.drawing = drawing
        drawingUndoManager.enableUndoRegistration()
        detachedDrawing = drawing
    }

    private func reportDrawingChangeIfNeeded() {
        guard drawingChangeHandler != nil else {
            return
        }
        guard !isReportingDrawingChange else {
            hasPendingDrawingChange = true
            return
        }

        isReportingDrawingChange = true
        defer {
            isReportingDrawingChange = false
        }

        repeat {
            hasPendingDrawingChange = false
            let drawing = activeDrawing
            guard
                lastReportedDrawing.map({ !drawingsMatch($0, drawing) }) ?? true,
                let drawingChangeHandler
            else {
                return
            }

            lastReportedDrawing = drawing
            drawingChangeHandler(drawing.dataRepresentation())
        } while hasPendingDrawingChange
    }

    private func configureUndoManager() {
        drawingUndoManager.levelsOfUndo = 50
    }

    private func resetUndoManager() {
        NotificationCenter.default.removeObserver(
            self,
            name: .NSUndoManagerDidCloseUndoGroup,
            object: drawingUndoManager
        )
        drawingUndoManager = UndoManager()
        configureUndoManager()
        observeUndoGroupClosures()
    }

    private func schedulePendingReplacement() {
        guard pendingReplacement != nil, !isReplacementRetryScheduled else {
            return
        }

        isReplacementRetryScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.applyPendingReplacementIfReady()
        }
    }

    private func applyPendingReplacementIfReady() {
        isReplacementRetryScheduled = false
        guard let pendingReplacement else {
            return
        }
        guard !isToolInteractionActive, drawingUndoManager.groupingLevel == 0 else {
            guard Date() < pendingReplacementDeadline else {
                return
            }

            isReplacementRetryScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.applyPendingReplacementIfReady()
            }
            return
        }

        self.pendingReplacement = nil
        replaceActiveDrawing(
            with: pendingReplacement.drawing,
            actionName: pendingReplacement.actionName
        )
    }

    private func retireCanvas(_ canvasView: PKCanvasView) {
        guard let canvasView = canvasView as? MarkdrawCanvasView else {
            return
        }

        canvasView.delegate = nil
        retiredCanvases.append(
            RetiredCanvasRecord(
                canvasView: canvasView,
                deadline: Date().addingTimeInterval(2)
            )
        )
        scheduleRetirementCheck()
    }

    private func scheduleRetirementCheck() {
        guard !retiredCanvases.isEmpty, !isRetirementCheckScheduled else {
            return
        }

        isRetirementCheckScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.releaseRetiredCanvasesIfReady()
        }
    }

    private func releaseRetiredCanvasesIfReady() {
        isRetirementCheckScheduled = false
        retiredCanvases.removeAll { record in
            let canvasView = record.canvasView
            guard let undoManager = canvasView.managedUndoManager else {
                return true
            }
            if undoManager.groupingLevel == 0 {
                undoManager.removeAllActions()
                canvasView.managedUndoManager = nil
                return true
            }
            if Date() >= record.deadline {
                canvasView.managedUndoManager = nil
                return true
            }
            return false
        }

        guard !retiredCanvases.isEmpty else {
            return
        }

        isRetirementCheckScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.releaseRetiredCanvasesIfReady()
        }
    }

    private func scheduleHistoryAvailabilityRefresh() {
        historyRefreshDeadline = Date().addingTimeInterval(2)
        guard !isHistoryRefreshScheduled else {
            return
        }

        isHistoryRefreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.refreshHistoryAvailability()
        }
    }

    private func refreshHistoryAvailability() {
        isHistoryRefreshScheduled = false
        synchronizeCanvasState()
        guard
            !isToolInteractionActive,
            drawingUndoManager.groupingLevel > 0,
            Date() < historyRefreshDeadline
        else {
            return
        }

        isHistoryRefreshScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.refreshHistoryAvailability()
        }
    }

    private func observeUndoGroupClosures() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleUndoGroupClosed(_:)),
            name: .NSUndoManagerDidCloseUndoGroup,
            object: drawingUndoManager
        )
    }

    @objc private func handleUndoGroupClosed(_ notification: Notification) {
        guard
            let observedUndoManager = notification.object as? UndoManager,
            drawingUndoManager === observedUndoManager
        else {
            return
        }

        synchronizeCanvasState()
        if !isToolInteractionActive {
            reportDrawingChangeIfNeeded()
        }
        schedulePendingReplacement()
    }

    private func synchronizeToolbarSelection(with inkType: PKInkingTool.InkType) {
        switch inkType {
        case .pen:
            synchronizeToolbarSelection(with: CanvasTool.pen)
        case .marker:
            synchronizeToolbarSelection(with: CanvasTool.marker)
        default:
            selectedTool = nil
        }
    }

    private func synchronizeToolbarSelection(with tool: CanvasTool) {
        if let selectedTool, selectedTool != tool {
            previousTool = selectedTool
        }
        if selectedTool != tool {
            selectedTool = tool
        }
        toolState = reduceToolState(toolState, action: .select(tool.coreKind))
        if tool != .eraser {
            toolBeforeEraser = tool
        }
    }

    private func synchronizeToolPickerSelection(for tool: CanvasTool) {
        let matchingItem = toolPicker.toolItems.first { item in
            switch tool {
            case .pen:
                (item as? PKToolPickerInkingItem)?.inkingTool.inkType == .pen
            case .marker:
                (item as? PKToolPickerInkingItem)?.inkingTool.inkType == .marker
            case .eraser:
                item is PKToolPickerEraserItem
            }
        }
        guard
            let matchingItem,
            toolPicker.selectedToolItem.identifier != matchingItem.identifier
        else {
            return
        }

        isSynchronizingToolPicker = true
        toolPicker.selectedToolItem = matchingItem
        isSynchronizingToolPicker = false
    }
}

private func drawingsMatch(_ lhs: PKDrawing, _ rhs: PKDrawing) -> Bool {
    if lhs.strokes.isEmpty, rhs.strokes.isEmpty {
        return true
    }
    return lhs == rhs
}

private func platformColor(_ color: DrawingColor, opacity: Double) -> UIColor {
    UIColor(
        red: CGFloat(color.red),
        green: CGFloat(color.green),
        blue: CGFloat(color.blue),
        alpha: CGFloat(color.alpha * opacity)
    )
}
