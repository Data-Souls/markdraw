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

    private let diagnostics: DiagnosticsSink
    private let timing: CanvasTiming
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

    init(
        diagnostics: DiagnosticsSink = .disabled,
        timing: CanvasTiming = .live
    ) {
        self.diagnostics = diagnostics
        self.timing = timing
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
            diagnostics.emit(
                DiagnosticEvent(
                    .canvasDisconnected,
                    publicFields: ["reason": "replaced"]
                )
            )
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
        diagnostics.emit(
            DiagnosticEvent(
                .canvasConnected,
                publicFields: [
                    "replaced": String(isReplacingCanvas),
                    "stroke_count": String(canvasView.drawing.strokes.count)
                ]
            )
        )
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
            emitStaleCallback("disconnect")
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
        diagnostics.emit(
            DiagnosticEvent(
                .canvasDisconnected,
                publicFields: ["reason": "dismantled"]
            )
        )
        return true
    }

    /// Selects the active drawing tool.
    func selectTool(_ tool: CanvasTool) {
        let changed = selectedTool != tool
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
        if changed {
            diagnostics.emit(
                DiagnosticEvent(
                    .canvasToolChanged,
                    publicFields: ["origin": "toolbar", "tool": tool.rawValue]
                )
            )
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
        let changed = toolState.isFingerDrawingEnabled != allowsFingerDrawing
        if toolState.isFingerDrawingEnabled != allowsFingerDrawing {
            toolState = reduceToolState(
                toolState,
                action: .setFingerDrawingEnabled(allowsFingerDrawing)
            )
        }
        canvasView?.drawingPolicy = allowsFingerDrawing ? .anyInput : .pencilOnly
        if changed {
            diagnostics.emit(
                DiagnosticEvent(
                    .canvasInputPolicyChanged,
                    publicFields: [
                        "policy": allowsFingerDrawing ? "any-input" : "pencil-only"
                    ]
                )
            )
        }
    }

    /// Shows or hides the system PencilKit tool picker.
    func setToolPickerVisible(_ visible: Bool) {
        let changed = isToolPickerVisible != visible
        if isToolPickerVisible != visible {
            isToolPickerVisible = visible
        }

        if changed {
            diagnostics.emit(
                DiagnosticEvent(
                    .canvasToolPickerChanged,
                    publicFields: [
                        "origin": "application",
                        "visible": String(visible)
                    ]
                )
            )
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
        if let reason = historyRejectionReason(canPerform: drawingUndoManager.canUndo) {
            diagnostics.emit(
                DiagnosticEvent(
                    .canvasUndoRejected,
                    publicFields: ["reason": reason]
                )
            )
            return
        }

        drawingUndoManager.undo()
        synchronizeCanvasState()
        reportDrawingChangeIfNeeded()
        diagnostics.emit(
            DiagnosticEvent(
                .canvasUndoPerformed,
                publicFields: historyStateFields
            )
        )
    }

    /// Redoes the most recently undone canvas edit.
    func redo() {
        if let reason = historyRejectionReason(canPerform: drawingUndoManager.canRedo) {
            diagnostics.emit(
                DiagnosticEvent(
                    .canvasRedoRejected,
                    publicFields: ["reason": reason]
                )
            )
            return
        }

        drawingUndoManager.redo()
        synchronizeCanvasState()
        reportDrawingChangeIfNeeded()
        diagnostics.emit(
            DiagnosticEvent(
                .canvasRedoPerformed,
                publicFields: historyStateFields
            )
        )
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
        do {
            let drawing = try PKDrawing(data: data)
            replaceActiveDrawing(
                with: drawing,
                actionName: "Import Drawing"
            )
        } catch {
            diagnostics.emit(
                DiagnosticEvent(
                    .pencilDrawingDecodeFailed,
                    publicFields: [
                        "byte_count": String(data.count),
                        "context": "replacement"
                    ],
                    error: DiagnosticErrorSnapshot(error)
                )
            )
            throw error
        }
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
            emitStaleCallback("drawing-change")
            return
        }

        detachedDrawing = canvasView.drawing
        synchronizeCanvasState()
        guard
            !isToolInteractionActive,
            drawingUndoManager.groupingLevel == 0,
            !isApplyingDrawing
        else {
            diagnostics.emit(
                DiagnosticEvent(
                    .canvasDrawingCoalesced,
                    publicFields: ["reason": drawingCoalescingReason]
                )
            )
            return
        }

        reportDrawingChangeIfNeeded()
    }

    /// Marks the beginning of a PencilKit tool interaction.
    func beginToolInteraction(on canvasView: PKCanvasView) {
        guard self.canvasView === canvasView else {
            emitStaleCallback("interaction-start")
            return
        }

        isToolInteractionActive = true
        synchronizeCanvasState()
        diagnostics.emit(DiagnosticEvent(.canvasInteractionStarted))
    }

    /// Refreshes undo availability after PencilKit closes its native history group.
    func finishToolInteraction(on canvasView: PKCanvasView) {
        guard self.canvasView === canvasView else {
            emitStaleCallback("interaction-finish")
            return
        }

        isToolInteractionActive = false
        synchronizeCanvasState()
        reportDrawingChangeIfNeeded()
        scheduleHistoryAvailabilityRefresh()
        schedulePendingReplacement()
        diagnostics.emit(
            DiagnosticEvent(
                .canvasInteractionFinished,
                publicFields: historyStateFields
            )
        )
    }

    func toolPickerSelectedToolItemDidChange(_ toolPicker: PKToolPicker) {
        guard !isSynchronizingToolPicker, let canvasView else {
            return
        }

        let selectedItem = toolPicker.selectedToolItem
        let toolKind: String
        if let inkingItem = selectedItem as? PKToolPickerInkingItem {
            canvasView.tool = inkingItem.inkingTool
            canvasView.isDrawingEnabled = true
            synchronizeToolbarSelection(with: inkingItem.inkingTool.inkType)
            toolKind = selectedTool?.rawValue ?? "ink"
        } else if let eraserItem = selectedItem as? PKToolPickerEraserItem {
            canvasView.tool = eraserItem.eraserTool
            canvasView.isDrawingEnabled = true
            synchronizeToolbarSelection(with: .eraser)
            toolKind = CanvasTool.eraser.rawValue
        } else if let lassoItem = selectedItem as? PKToolPickerLassoItem {
            canvasView.tool = lassoItem.lassoTool
            canvasView.isDrawingEnabled = true
            selectedTool = nil
            toolKind = "lasso"
        } else {
            canvasView.isDrawingEnabled = false
            selectedTool = nil
            toolKind = "unsupported"
        }
        diagnostics.emit(
            DiagnosticEvent(
                .canvasToolChanged,
                publicFields: ["origin": "tool-picker", "tool": toolKind]
            )
        )
    }

    func toolPickerVisibilityDidChange(_ toolPicker: PKToolPicker) {
        if isToolPickerVisible != toolPicker.isVisible {
            isToolPickerVisible = toolPicker.isVisible
            diagnostics.emit(
                DiagnosticEvent(
                    .canvasToolPickerChanged,
                    publicFields: [
                        "origin": "tool-picker",
                        "visible": String(toolPicker.isVisible)
                    ]
                )
            )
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
        actionName: String,
        recordsRequest: Bool = true
    ) {
        let replacement = replacementKind(actionName)
        if recordsRequest {
            diagnostics.emit(
                DiagnosticEvent(
                    .canvasReplacementRequested,
                    publicFields: [
                        "replacement": replacement,
                        "stroke_count": String(drawing.strokes.count)
                    ]
                )
            )
        }
        let previousDrawing = activeDrawing
        guard !drawingsMatch(previousDrawing, drawing) else {
            synchronizeCanvasState()
            diagnostics.emit(
                DiagnosticEvent(
                    .canvasReplacementNoop,
                    publicFields: ["replacement": replacement]
                )
            )
            return
        }
        guard !isToolInteractionActive, drawingUndoManager.groupingLevel == 0 else {
            pendingReplacement = (drawing, actionName)
            pendingReplacementDeadline = timing.now.addingTimeInterval(2)
            diagnostics.emit(
                DiagnosticEvent(
                    .canvasReplacementDeferred,
                    publicFields: [
                        "reason": replacementDeferralReason,
                        "replacement": replacement
                    ]
                )
            )
            schedulePendingReplacement()
            return
        }

        registerDrawingReplacement(previousDrawing, actionName: actionName)
        applyDrawingWithoutHistory(drawing)
        synchronizeCanvasState()
        reportDrawingChangeIfNeeded()
        scheduleHistoryAvailabilityRefresh()
        diagnostics.emit(
            DiagnosticEvent(
                .canvasReplacementApplied,
                publicFields: [
                    "replacement": replacement,
                    "stroke_count": String(drawing.strokes.count)
                ]
            )
        )
    }

    private func registerDrawingReplacement(
        _ drawing: PKDrawing,
        actionName: String
    ) {
        let createsGroup = drawingUndoManager.groupingLevel == 0
        let groupsByEvent = drawingUndoManager.groupsByEvent
        if createsGroup {
            drawingUndoManager.groupsByEvent = false
            drawingUndoManager.beginUndoGrouping()
        }
        drawingUndoManager.registerUndo(withTarget: self) { controller in
            controller.restoreDrawing(drawing, actionName: actionName)
        }
        drawingUndoManager.setActionName(actionName)
        if createsGroup {
            drawingUndoManager.endUndoGrouping()
            drawingUndoManager.groupsByEvent = groupsByEvent
        }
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
            diagnostics.emit(
                DiagnosticEvent(
                    .canvasDrawingCoalesced,
                    publicFields: ["reason": "reentrant-publication"]
                )
            )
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
            let data = drawing.dataRepresentation()
            drawingChangeHandler(data)
            diagnostics.emit(
                DiagnosticEvent(
                    .canvasDrawingPublished,
                    publicFields: [
                        "byte_count": String(data.count),
                        "stroke_count": String(drawing.strokes.count)
                    ]
                )
            )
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
        timing.schedule { [weak self] in
            self?.applyPendingReplacementIfReady()
        }
    }

    private func applyPendingReplacementIfReady() {
        isReplacementRetryScheduled = false
        guard let pendingReplacement else {
            return
        }
        guard !isToolInteractionActive, drawingUndoManager.groupingLevel == 0 else {
            guard timing.now < pendingReplacementDeadline else {
                self.pendingReplacement = nil
                diagnostics.emit(
                    DiagnosticEvent(
                        .canvasReplacementExpired,
                        publicFields: [
                            "reason": replacementDeferralReason,
                            "replacement": replacementKind(pendingReplacement.actionName)
                        ]
                    )
                )
                return
            }

            isReplacementRetryScheduled = true
            timing.schedule(after: 0.05) { [weak self] in
                self?.applyPendingReplacementIfReady()
            }
            return
        }

        self.pendingReplacement = nil
        replaceActiveDrawing(
            with: pendingReplacement.drawing,
            actionName: pendingReplacement.actionName,
            recordsRequest: false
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
                deadline: timing.now.addingTimeInterval(2)
            )
        )
        diagnostics.emit(
            DiagnosticEvent(
                .canvasRetired,
                publicFields: [
                    "grouping_level": String(canvasView.managedUndoManager?.groupingLevel ?? 0)
                ]
            )
        )
        scheduleRetirementCheck()
    }

    private func scheduleRetirementCheck() {
        guard !retiredCanvases.isEmpty, !isRetirementCheckScheduled else {
            return
        }

        isRetirementCheckScheduled = true
        timing.schedule { [weak self] in
            self?.releaseRetiredCanvasesIfReady()
        }
    }

    private func releaseRetiredCanvasesIfReady() {
        isRetirementCheckScheduled = false
        retiredCanvases.removeAll { record in
            let canvasView = record.canvasView
            guard let undoManager = canvasView.managedUndoManager else {
                diagnostics.emit(
                    DiagnosticEvent(
                        .canvasRetirementReleased,
                        publicFields: ["reason": "already-detached"]
                    )
                )
                return true
            }
            if undoManager.groupingLevel == 0 {
                undoManager.removeAllActions()
                canvasView.managedUndoManager = nil
                diagnostics.emit(
                    DiagnosticEvent(
                        .canvasRetirementReleased,
                        publicFields: ["reason": "history-idle"]
                    )
                )
                return true
            }
            if timing.now >= record.deadline {
                canvasView.managedUndoManager = nil
                diagnostics.emit(
                    DiagnosticEvent(
                        .canvasRetirementForced,
                        publicFields: [
                            "grouping_level": String(undoManager.groupingLevel)
                        ]
                    )
                )
                return true
            }
            return false
        }

        guard !retiredCanvases.isEmpty else {
            return
        }

        isRetirementCheckScheduled = true
        timing.schedule(after: 0.05) { [weak self] in
            self?.releaseRetiredCanvasesIfReady()
        }
    }

    private func scheduleHistoryAvailabilityRefresh() {
        historyRefreshDeadline = timing.now.addingTimeInterval(2)
        guard !isHistoryRefreshScheduled else {
            return
        }

        isHistoryRefreshScheduled = true
        timing.schedule { [weak self] in
            self?.refreshHistoryAvailability()
        }
    }

    private func refreshHistoryAvailability() {
        isHistoryRefreshScheduled = false
        synchronizeCanvasState()
        guard !isToolInteractionActive, drawingUndoManager.groupingLevel > 0 else {
            return
        }
        guard timing.now < historyRefreshDeadline else {
            diagnostics.emit(
                DiagnosticEvent(
                    .canvasHistoryRefreshExpired,
                    publicFields: [
                        "grouping_level": String(drawingUndoManager.groupingLevel)
                    ]
                )
            )
            return
        }

        isHistoryRefreshScheduled = true
        timing.schedule(after: 0.05) { [weak self] in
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

    private func emitStaleCallback(_ callback: String) {
        diagnostics.emit(
            DiagnosticEvent(
                .canvasStaleCallback,
                publicFields: ["callback": callback]
            )
        )
    }

    private func historyRejectionReason(canPerform: Bool) -> String? {
        if isToolInteractionActive {
            return "interaction-active"
        }
        if drawingUndoManager.groupingLevel > 0 {
            return "group-open"
        }
        if !canPerform {
            return "history-empty"
        }
        return nil
    }

    private var historyStateFields: [String: String] {
        [
            "can_redo": String(canRedo),
            "can_undo": String(canUndo),
            "grouping_level": String(drawingUndoManager.groupingLevel)
        ]
    }

    private var drawingCoalescingReason: String {
        if isToolInteractionActive {
            return "interaction-active"
        }
        if drawingUndoManager.groupingLevel > 0 {
            return "group-open"
        }
        if isApplyingDrawing {
            return "programmatic-application"
        }
        return "unknown"
    }

    private var replacementDeferralReason: String {
        if isToolInteractionActive {
            return "interaction-active"
        }
        if drawingUndoManager.groupingLevel > 0 {
            return "group-open"
        }
        return "unknown"
    }

    private func replacementKind(_ actionName: String) -> String {
        switch actionName {
        case "Clear Drawing":
            "clear"
        case "Import Drawing":
            "import"
        default:
            "internal"
        }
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
