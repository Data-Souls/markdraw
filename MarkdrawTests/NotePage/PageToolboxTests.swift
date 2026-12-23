import PencilKit
import XCTest

@testable import Markdraw

@MainActor
final class PageToolboxTests: XCTestCase {
    private var canvas: PageCanvasView!
    private var toolPicker: PKToolPicker!
    private var diagnostics: DiagnosticCapture!

    override func setUp() async throws {
        canvas = PageCanvasView()
        // Whatever was chosen in the app doesn't matter here, and stays the way it is.
        toolPicker = PKToolPicker()
        toolPicker.stateAutosaveName = nil
        toolPicker.selectedToolItem = PKToolPickerInkingItem(type: .pen)
        diagnostics = DiagnosticCapture()
    }

    override func tearDown() async throws {
        diagnostics.attach(to: self)
        canvas = nil
        toolPicker = nil
        diagnostics = nil
    }

    // MARK: - Touches

    func testWithAPencilTheFingersStillTypeAndScroll() {
        let tools = makeTools(allowsFingerDrawing: false)

        XCTAssertEqual(tools.selectedTool, .pen)
        XCTAssertTrue(canvas.isDrawingEnabled)
        XCTAssertEqual(canvas.drawingPolicy, .pencilOnly)
        XCTAssertEqual(canvas.sheet.ignoredTouchTypes, [.pencil])
        XCTAssertTrue(canvas.sendsTouchesToSheet)
    }

    func testWithoutAPencilThePageStartsOutWithText() {
        let tools = makeTools(allowsFingerDrawing: true)

        XCTAssertEqual(tools.selectedTool, .text)
        XCTAssertFalse(canvas.isDrawingEnabled)
        XCTAssertEqual(canvas.sheet.ignoredTouchTypes, [])
        XCTAssertTrue(canvas.sendsTouchesToSheet)
    }

    func testFingersThatDrawDoNotType() {
        let tools = makeTools(allowsFingerDrawing: true)

        tools.select(.pen)

        XCTAssertTrue(canvas.isDrawingEnabled)
        XCTAssertEqual(canvas.drawingPolicy, .anyInput)
        XCTAssertEqual(canvas.sheet.ignoredTouchTypes, [.direct, .indirectPointer, .pencil])
        XCTAssertFalse(canvas.sendsTouchesToSheet)

        tools.setAllowsFingerDrawing(false)

        XCTAssertEqual(canvas.drawingPolicy, .pencilOnly)
        XCTAssertTrue(canvas.sendsTouchesToSheet)
    }

    func testASelectionIsMovedWithFingers() {
        let tools = makeTools(allowsFingerDrawing: false)
        tools.setToolPickerVisible(true)

        toolPicker.selectedToolItem = PKToolPickerLassoItem()

        XCTAssertTrue(canvas.tool is PKLassoTool)
        XCTAssertNil(tools.selectedTool)
        XCTAssertFalse(canvas.sendsTouchesToSheet)

        tools.select(.pen)
        XCTAssertTrue(canvas.sendsTouchesToSheet)
    }

    // MARK: - Tools

    func testEveryToolReachesTheCanvas() {
        let tools = makeTools(allowsFingerDrawing: true)

        tools.select(.marker)
        XCTAssertEqual((canvas.tool as? PKInkingTool)?.inkType, .marker)
        tools.select(.eraser)
        XCTAssertTrue(canvas.tool is PKEraserTool)
        tools.select(.pen)
        XCTAssertEqual((canvas.tool as? PKInkingTool)?.inkType, .pen)

        XCTAssertEqual(
            diagnostics.events.filter { $0.code == .canvasToolChanged }.map { $0.publicFields["tool"] },
            ["marker", "eraser", "pen"]
        )
    }

    func testANewPageStartsWithTheLastPenButNeverWithTheEraser() throws {
        toolPicker.selectedToolItem = PKToolPickerInkingItem(type: .marker)
        XCTAssertEqual(makeTools(allowsFingerDrawing: false).selectedTool, .marker)

        toolPicker.selectedToolItem = try XCTUnwrap(toolPicker.toolItems.first { $0 is PKToolPickerEraserItem })
        XCTAssertEqual(makeTools(allowsFingerDrawing: false).selectedTool, .pen)
        XCTAssertEqual((canvas.tool as? PKInkingTool)?.inkType, .pen)
    }

    func testADoubleTapSwitchesToTheEraserAndBack() {
        let tools = makeTools(allowsFingerDrawing: false)
        tools.select(.marker)

        tools.pencilWasDoubleTapped(.switchEraser)
        XCTAssertEqual(tools.selectedTool, .eraser)
        tools.pencilWasDoubleTapped(.switchEraser)
        XCTAssertEqual(tools.selectedTool, .marker)
    }

    func testADoubleTapSwitchesBetweenTheLastTwoTools() {
        let tools = makeTools(allowsFingerDrawing: false)
        tools.select(.text)

        tools.pencilWasDoubleTapped(.switchPrevious)
        XCTAssertEqual(tools.selectedTool, .pen)
        tools.pencilWasDoubleTapped(.switchPrevious)
        XCTAssertEqual(tools.selectedTool, .text)
    }

    /// On iPadOS 27, the tool picker doesn't hear of double-taps that the app asks for.
    func testADoubleTapSwitchesToolsWhileTheToolPickerIsOpen() async throws {
        let tools = makeTools(allowsFingerDrawing: false)
        let pen = toolPicker.selectedToolItemIdentifier
        tools.setToolPickerVisible(true)

        tools.pencilWasDoubleTapped(.switchEraser)
        try await assertTool(.eraser, of: tools)
        XCTAssertTrue(toolPicker.selectedToolItem is PKToolPickerEraserItem)
        XCTAssertTrue(canvas.tool is PKEraserTool)
        XCTAssertEqual(diagnostics.events.last?.publicFields, ["origin": "pencil", "tool": "eraser"])

        tools.pencilWasDoubleTapped(.switchEraser)
        try await assertTool(.pen, of: tools)
        XCTAssertEqual(toolPicker.selectedToolItemIdentifier, pen)
        XCTAssertTrue(tools.isToolPickerVisible)
    }

    /// On iPadOS 26, both hear of them, and a second change would undo the first one.
    func testADoubleTapThatTheToolPickerAnswersSwitchesToolsOnce() async throws {
        let tools = makeTools(allowsFingerDrawing: false)
        let pen = toolPicker.selectedToolItem
        let eraser = try XCTUnwrap(toolPicker.toolItems.first { $0 is PKToolPickerEraserItem })
        tools.setToolPickerVisible(true)

        tools.pencilWasDoubleTapped(.switchEraser)
        toolPicker.selectedToolItem = eraser
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(tools.selectedTool, .eraser)

        // Now the tool picker is the first to know.
        toolPicker.selectedToolItem = pen
        tools.pencilWasDoubleTapped(.switchEraser)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(tools.selectedTool, .pen)

        // What was changed in the tool picker long before a double-tap has nothing to do with it.
        tools.pencilWasDoubleTapped(.switchEraser)
        try await assertTool(.eraser, of: tools)
    }

    /// It answers as soon as the squeeze begins, while the page only does so at the end.
    func testASqueezeIsLeftToAnOpenToolPicker() async throws {
        let tools = makeTools(allowsFingerDrawing: false)
        tools.setToolPickerVisible(true)

        tools.pencilWasSqueezed(.switchEraser)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(tools.selectedTool, .pen)

        tools.setToolPickerVisible(false)
        tools.pencilWasSqueezed(.switchEraser)
        XCTAssertEqual(tools.selectedTool, .eraser)
        tools.pencilWasSqueezed(.showContextualPalette)
        XCTAssertTrue(tools.isToolPickerVisible)
    }

    // MARK: - Tool picker

    func testTheToolPickerComesUpOnceAStrokeIsOver() async throws {
        let tools = makeTools(allowsFingerDrawing: false)

        tools.drawingDidBegin()
        tools.drawingDidEnd()
        XCTAssertFalse(tools.isToolPickerVisible)
        // The next part of a letter follows right away.
        tools.drawingDidBegin()
        try await assertToolPickerStaysClosed(tools)

        tools.drawingDidEnd()
        try await assertToolPickerComesUp(tools)
        XCTAssertEqual(diagnostics.events.last?.publicFields, ["origin": "drawing", "visible": "true"])
    }

    func testTheToolPickerStaysClosedOnceTheUserHasClosedIt() async throws {
        let tools = makeTools(allowsFingerDrawing: false)
        tools.setToolPickerVisible(true)
        tools.setToolPickerVisible(false)

        tools.drawingDidEnd()
        try await assertToolPickerStaysClosed(tools)

        tools.setToolPickerVisible(true)
        tools.editingDidBegin()
        XCTAssertFalse(tools.isToolPickerVisible)
        tools.drawingDidEnd()
        try await assertToolPickerComesUp(tools)
    }

    func testTheToolPickerDoesNotInterruptTyping() async throws {
        let tools = makeTools(allowsFingerDrawing: false)

        tools.drawingDidEnd()
        tools.editingDidGoOn()

        try await assertToolPickerStaysClosed(tools)
    }

    func testTheToolPickerBringsBackTheLastDrawingTool() {
        let tools = makeTools(allowsFingerDrawing: true)
        tools.select(.marker)
        tools.select(.text)

        tools.setToolPickerVisible(true)
        XCTAssertEqual(tools.selectedTool, .marker)
        XCTAssertTrue(tools.isToolPickerVisible)

        tools.select(.text)
        XCTAssertFalse(tools.isToolPickerVisible)
    }

    func testAToolFromTheToolPickerIsUsed() {
        let tools = makeTools(allowsFingerDrawing: true)
        toolPicker.selectedToolItem = PKToolPickerInkingItem(type: .marker)
        XCTAssertEqual(tools.selectedTool, .text, "Nobody can choose anything from a tool picker that isn’t there")

        tools.setToolPickerVisible(true)
        toolPicker.selectedToolItem = PKToolPickerInkingItem(type: .pencil)
        XCTAssertNil(tools.selectedTool)
        XCTAssertEqual((canvas.tool as? PKInkingTool)?.inkType, .pencil)
        XCTAssertEqual(diagnostics.events.last?.publicFields, ["origin": "tool-picker", "tool": "ink"])
    }

    func testTheButtonsUseTheColorsAndWidthsOfTheToolPicker() {
        let redPen = PKInkingTool(.pen, color: .red, width: 7)
        toolPicker = PKToolPicker(toolItems: [
            PKToolPickerEraserItem(type: .vector),
            PKToolPickerInkingItem(type: .pen, color: redPen.color, width: redPen.width),
        ])
        toolPicker.stateAutosaveName = nil

        let tools = makeTools(allowsFingerDrawing: false)
        XCTAssertEqual(canvas.tool as? PKInkingTool, redPen)
        tools.select(.eraser)
        XCTAssertEqual((canvas.tool as? PKEraserTool)?.eraserType, .vector)
        tools.select(.pen)
        XCTAssertEqual(canvas.tool as? PKInkingTool, redPen)
    }

    func testEveryDiagnosticValueIsPublic() async throws {
        let tools = makeTools(allowsFingerDrawing: true)
        PageTool.allCases.forEach(tools.select)
        tools.setAllowsFingerDrawing(false)
        tools.pencilWasDoubleTapped(.switchEraser)
        tools.drawingDidEnd()
        try await assertToolPickerComesUp(tools)
        toolPicker.selectedToolItem = PKToolPickerLassoItem()
        tools.setToolPickerVisible(false)

        XCTAssertEqual(
            Set(diagnostics.events.compactMap { $0.publicFields["origin"] }),
            ["application", "drawing", "pencil", "tool-picker", "toolbar"]
        )
        for event in diagnostics.events {
            XCTAssertEqual(diagnosticDescriptor(for: event).privateSummary, "")
        }
    }

    // MARK: - Touch filter

    func testIgnoredTouchesComeBack() {
        let filter = TouchTypeFilter()
        let tap = UITapGestureRecognizer()
        let types = tap.allowedTouchTypes
        filter.add(tap)

        filter.ignoredTypes = [.pencil]
        XCTAssertFalse(tap.allowedTouchTypes.contains(NSNumber(value: UITouch.TouchType.pencil.rawValue)))
        XCTAssertTrue(tap.allowedTouchTypes.contains(NSNumber(value: UITouch.TouchType.direct.rawValue)))

        let laterTap = UITapGestureRecognizer()
        filter.add(laterTap)
        XCTAssertEqual(laterTap.allowedTouchTypes, tap.allowedTouchTypes)

        filter.ignoredTypes = []
        XCTAssertEqual(tap.allowedTouchTypes, types)
        XCTAssertEqual(laterTap.allowedTouchTypes, types)
    }

    // MARK: - Helpers

    private func makeTools(allowsFingerDrawing: Bool) -> PageToolbox {
        PageToolbox(
            canvas: canvas,
            allowsFingerDrawing: allowsFingerDrawing,
            toolPicker: toolPicker,
            diagnostics: diagnostics.sink
        )
    }

    private func assertTool(_ tool: PageTool, of tools: PageToolbox, line: UInt = #line) async throws {
        for _ in 0..<100 where tools.selectedTool != tool {
            try await Task.sleep(for: .milliseconds(20))
        }
        // It stays that way.
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(tools.selectedTool, tool, line: line)
    }

    private func assertToolPickerComesUp(_ tools: PageToolbox, line: UInt = #line) async throws {
        for _ in 0..<100 where !tools.isToolPickerVisible {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(tools.isToolPickerVisible, line: line)
    }

    private func assertToolPickerStaysClosed(_ tools: PageToolbox, line: UInt = #line) async throws {
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertFalse(tools.isToolPickerVisible, line: line)
    }
}
