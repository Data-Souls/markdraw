import Combine
import PencilKit
import UIKit

enum PageTool: String, CaseIterable, Identifiable {
    case text
    case pen
    case marker
    case eraser

    var id: Self {
        self
    }

    var label: String {
        switch self {
        case .text:
            "Text"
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
        case .text:
            "character.cursor.ibeam"
        case .pen:
            "pencil.tip"
        case .marker:
            "highlighter"
        case .eraser:
            "eraser"
        }
    }

    /// The button for an item of the system's tool picker, if there is one.
    @MainActor
    fileprivate init?(_ item: PKToolPickerItem) {
        switch item {
        case let item as PKToolPickerInkingItem where item.inkingTool.inkType == .pen:
            self = .pen
        case let item as PKToolPickerInkingItem where item.inkingTool.inkType == .marker:
            self = .marker
        case is PKToolPickerEraserItem:
            self = .eraser
        case is PKToolPickerScribbleItem:
            // Handwriting that turns into text goes wherever text goes.
            self = .text
        default:
            return nil
        }
    }
}

/// The tools for a page, and which touches draw, type or scroll with them.
///
/// With a drawing tool, the Pencil draws while fingers still scroll and put the caret into the text. Once fingers may draw
/// as well, typing needs the text tool.
///
/// Everything that draws is an item of the system's tool picker, with the color and the width that were chosen there last.
/// The tool picker comes up when something is drawn, and goes away when text is edited.
@MainActor
final class PageToolbox: NSObject, ObservableObject {
    /// What is in use: the text tool, or an item of the tool picker by its identifier.
    private enum Choice: Equatable {
        case text
        case item(String)
    }

    /// Nil for a tool from the tool picker that has no button of its own.
    @Published private(set) var selectedTool: PageTool?
    @Published private(set) var allowsFingerDrawing: Bool
    @Published private(set) var isToolPickerVisible = false
    /// How much of the page's lower edge the tool picker covers in a narrow window, where it can't be moved. Nil if it floats.
    @Published private(set) var dockedToolPickerHeight: CGFloat?

    /// How long a stroke has to be over before the tool picker comes up, so that nothing moves in the middle of a word.
    private static let pauseAfterDrawing = Duration.milliseconds(300)
    /// How long an open tool picker gets to answer a double-tap. If it does at all, it does so right away.
    private static let toolPickerReactionTime = Duration.milliseconds(50)

    private let canvas: PageCanvasView
    private let diagnostics: DiagnosticsSink
    private let toolPicker: PKToolPicker
    private var choice: Choice
    private var previousChoice: Choice
    private var choiceBeforeEraser: Choice
    private var lastItem: String
    private var isSynchronizingToolPicker = false
    /// When something was last changed in the tool picker, and not by this toolbox.
    private var lastToolPickerChange: ContinuousClock.Instant?
    /// The view inside the canvas that the tool picker was opened for as well.
    private weak var inkView: UIView?
    /// Not anymore once the user has closed the tool picker, until they open it again.
    private var opensToolPickerAfterDrawing = true
    private var opening: Task<Void, Never>?

    init(
        canvas: PageCanvasView,
        allowsFingerDrawing: Bool,
        toolPicker: PKToolPicker = PKToolPicker(),
        diagnostics: DiagnosticsSink
    ) {
        self.canvas = canvas
        self.allowsFingerDrawing = allowsFingerDrawing
        self.toolPicker = toolPicker
        self.diagnostics = diagnostics

        // Drawing goes on with the pen that was used last, on whichever page that was, but never with the eraser.
        let lastItem = toolPicker.selectedToolItem
        let pen = toolPicker.toolItems.first { PageTool($0) == .pen }
        let item = lastItem is PKToolPickerInkingItem ? lastItem : pen ?? lastItem
        self.lastItem = item.identifier
        choice = allowsFingerDrawing ? .text : .item(item.identifier)
        previousChoice = .item(item.identifier)
        choiceBeforeEraser = .item(item.identifier)
        selectedTool = allowsFingerDrawing ? .text : PageTool(item)
        super.init()

        // The page has a button for that, and doesn't follow the system's setting.
        toolPicker.showsDrawingPolicyControls = false
        toolPicker.addObserver(self)
        takeUpLastItem()
        updateTouches()
    }

    var isTextSelected: Bool {
        choice == .text
    }

    func select(_ tool: PageTool) {
        guard selectedTool != tool, let choice = choice(for: tool) else {
            return
        }
        choose(choice, origin: "toolbar")
    }

    /// Lets fingers, a mouse and a trackpad draw, or only the Pencil.
    func setAllowsFingerDrawing(_ allowsFingerDrawing: Bool) {
        guard self.allowsFingerDrawing != allowsFingerDrawing else {
            return
        }
        self.allowsFingerDrawing = allowsFingerDrawing
        updateTouches()
        diagnostics.emit(
            DiagnosticEvent(
                .canvasInputPolicyChanged,
                publicFields: ["policy": allowsFingerDrawing ? "any-input" : "pencil-only"]
            )
        )
    }

    /// Opens or closes the tool picker because the user wants that. Once they have closed it, drawing leaves it closed.
    func setToolPickerVisible(_ isVisible: Bool) {
        opensToolPickerAfterDrawing = isVisible
        if isVisible {
            openToolPicker(origin: "application")
        } else {
            closeToolPicker()
        }
    }

    /// Does what the user has chosen for a double-tap in Settings.
    ///
    /// On iPadOS 26, an open tool picker does that by itself. iPadOS 27 doesn't tell it about a double-tap that the app has
    /// asked for as well. Changing the tool twice would undo it, so this waits to see if the tool picker does it.
    func pencilWasDoubleTapped(_ action: UIPencilPreferredAction) {
        guard isToolPickerVisible else {
            perform(action)
            return
        }
        // The tool picker may also have been the first to know.
        let start = ContinuousClock.now - Self.toolPickerReactionTime
        Task { [weak self] in
            try? await Task.sleep(for: Self.toolPickerReactionTime)
            guard let self, lastToolPickerChange.map({ $0 < start }) ?? true else {
                return
            }
            perform(action)
        }
    }

    /// Does what the user has chosen for a squeeze in Settings, unless the tool picker is open and does it by itself.
    func pencilWasSqueezed(_ action: UIPencilPreferredAction) {
        if !isToolPickerVisible {
            perform(action)
        }
    }

    private func perform(_ action: UIPencilPreferredAction) {
        switch action {
        case .switchEraser:
            if selectedTool == .eraser {
                choose(choiceBeforeEraser, origin: "pencil")
            } else if let eraser = choice(for: .eraser) {
                choose(eraser, origin: "pencil")
            }
        case .switchPrevious:
            choose(previousChoice, origin: "pencil")
        case .showColorPalette, .showInkAttributes, .showContextualPalette:
            setToolPickerVisible(true)
        case .ignore, .runSystemShortcut:
            break
        @unknown default:
            break
        }
    }

    // MARK: - Drawing and typing

    func drawingDidBegin() {
        opening?.cancel()
        // Selected ink takes the keyboard, but PencilKit drops the selection if the window gets higher because of that. If the
        // keyboard closes now, that is over before anything is selected.
        if canvas.tool is PKLassoTool {
            canvas.takeKeyboard()
        }
    }

    func drawingDidEnd() {
        opening?.cancel()
        guard opensToolPickerAfterDrawing, !isToolPickerVisible, !isTextSelected else {
            return
        }
        opening = Task { [weak self] in
            guard (try? await Task.sleep(for: Self.pauseAfterDrawing)) != nil else {
                return
            }
            self?.openToolPicker(origin: "drawing")
        }
    }

    /// The text or the title has the keyboard now. Only drawing brings the tool picker back, and not a tap on a checkbox.
    func editingDidBegin() {
        closeToolPicker()
    }

    /// Leaves the keyboard to the text, even if something was drawn a moment ago.
    func editingDidGoOn() {
        opening?.cancel()
    }

    // MARK: - Choosing

    private func choice(for tool: PageTool) -> Choice? {
        if tool == .text {
            return .text
        }
        return toolPicker.toolItems.first { PageTool($0) == tool }.map { .item($0.identifier) }
    }

    private func pageTool(for choice: Choice) -> PageTool? {
        switch choice {
        case .text:
            .text
        case let .item(identifier):
            toolPicker.toolItems.first { $0.identifier == identifier }.flatMap(PageTool.init)
        }
    }

    private func choose(_ newChoice: Choice, origin: String) {
        guard choice != newChoice else {
            return
        }
        let endsEditing = isTextSelected || allowsFingerDrawing
        remember(newChoice)
        takeUpLastItem()
        updateTouches()

        if isTextSelected {
            closeToolPicker()
        } else if endsEditing {
            canvas.takeKeyboard()
        }
        emitToolChange(selectedTool?.rawValue ?? toolName, origin: origin)
    }

    private func remember(_ newChoice: Choice) {
        if choice != newChoice {
            previousChoice = choice
            choice = newChoice
        }
        if case let .item(identifier) = newChoice {
            lastItem = identifier
        }
        let tool = pageTool(for: newChoice)
        if tool != .eraser {
            choiceBeforeEraser = newChoice
        }
        if selectedTool != tool {
            selectedTool = tool
        }
    }

    /// Has the tool picker and the canvas use the last tool that wasn't text.
    private func takeUpLastItem() {
        if toolPicker.selectedToolItemIdentifier != lastItem {
            isSynchronizingToolPicker = true
            toolPicker.selectedToolItemIdentifier = lastItem
            isSynchronizingToolPicker = false
        }
        if let tool = toolPicker.selectedToolItem.tool {
            canvas.tool = tool
        }
    }

    private func updateTouches() {
        let isDrawing = !isTextSelected
        let drawingTouches: Set<UITouch.TouchType> = allowsFingerDrawing
            ? [.direct, .indirectPointer, .pencil]
            : [.pencil]
        // A selection and the ruler are moved with fingers, so PencilKit has to get those touches.
        let isMovedWithFingers = canvas.tool is PKLassoTool || canvas.isRulerActive

        canvas.isDrawingEnabled = isDrawing
        canvas.drawingPolicy = isDrawing && allowsFingerDrawing ? .anyInput : .pencilOnly
        canvas.sheet.ignoredTouchTypes = isDrawing ? drawingTouches : []
        canvas.sendsTouchesToSheet = !isDrawing || !allowsFingerDrawing && !isMovedWithFingers
    }

    // MARK: - Tool picker

    /// The tool picker is only there for as long as the canvas or something in it has the keyboard, so editing text closes it.
    private func openToolPicker(origin: String) {
        opening?.cancel()
        guard !isToolPickerVisible else {
            return
        }
        if isTextSelected {
            choose(.item(lastItem), origin: "toolbar")
        }
        takeUpLastItem()
        isToolPickerVisible = true
        canvas.takeKeyboard()
        toolPicker.setVisible(true, forFirstResponder: canvas)
        // PencilKit only does this by itself for ink that is selected while the tool picker is open.
        inkView = canvas.focusedInkView
        if let inkView {
            toolPicker.setVisible(true, forFirstResponder: inkView)
        }
        emitToolPickerChange(origin: origin)
    }

    private func closeToolPicker() {
        opening?.cancel()
        if isToolPickerVisible {
            isToolPickerVisible = false
            emitToolPickerChange(origin: "application")
        }
        // Even if it is hidden already, it would come back as soon as one of these has the keyboard again.
        for view in [canvas, canvas.focusedInkView, inkView].compactMap(\.self) {
            toolPicker.setVisible(false, forFirstResponder: view)
        }
    }

    private var toolName: String {
        switch toolPicker.selectedToolItem {
        case is PKToolPickerInkingItem:
            "ink"
        case is PKToolPickerLassoItem:
            "lasso"
        default:
            "unsupported"
        }
    }

    private func emitToolChange(_ tool: String, origin: String) {
        diagnostics.emit(DiagnosticEvent(.canvasToolChanged, publicFields: ["origin": origin, "tool": tool]))
    }

    private func emitToolPickerChange(origin: String) {
        diagnostics.emit(
            DiagnosticEvent(
                .canvasToolPickerChanged,
                publicFields: ["origin": origin, "visible": String(isToolPickerVisible)]
            )
        )
    }
}

extension PageToolbox: PKToolPickerObserver {
    /// Also called when the color or the width changes.
    func toolPickerSelectedToolItemDidChange(_ toolPicker: PKToolPicker) {
        // The tool picker also reports its own first choice when it starts being observed, which nobody has made.
        guard isToolPickerVisible, !isSynchronizingToolPicker else {
            return
        }
        lastToolPickerChange = .now
        let item = toolPicker.selectedToolItem
        if let tool = item.tool {
            canvas.tool = tool
        }
        remember(PageTool(item) == .text ? .text : .item(item.identifier))
        updateTouches()
        emitToolChange(selectedTool?.rawValue ?? toolName, origin: "tool-picker")
    }

    func toolPickerIsRulerActiveDidChange(_ toolPicker: PKToolPicker) {
        canvas.isRulerActive = toolPicker.isRulerActive
        updateTouches()
    }

    func toolPickerVisibilityDidChange(_ toolPicker: PKToolPicker) {
        guard isToolPickerVisible != toolPicker.isVisible else {
            return
        }
        isToolPickerVisible = toolPicker.isVisible
        emitToolPickerChange(origin: "tool-picker")
    }

    func toolPickerFramesObscuredDidChange(_ toolPicker: PKToolPicker) {
        let frame = toolPicker.frameObscured(in: canvas)
        let height = frame.isNull ? nil : max(0, canvas.bounds.maxY - frame.minY)
        if dockedToolPickerHeight != height {
            dockedToolPickerHeight = height
        }
    }
}

private extension PKToolPickerItem {
    /// What the canvas works with while the item is selected.
    var tool: (any PKTool)? {
        switch self {
        case let item as PKToolPickerInkingItem:
            item.inkingTool
        case let item as PKToolPickerEraserItem:
            item.eraserTool
        case let item as PKToolPickerLassoItem:
            item.lassoTool
        default:
            nil
        }
    }
}
