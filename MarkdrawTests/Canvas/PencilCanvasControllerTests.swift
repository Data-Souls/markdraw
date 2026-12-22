import PencilKit
import XCTest

@testable import Markdraw

@MainActor
final class PencilCanvasControllerTests: XCTestCase {
  func testDrawingChangesPublishCompletedToolInteractionOnce() throws {
    let (controller, _, capture) = makeController()
    defer { capture.attach(to: self) }
    let canvas = MarkdrawCanvasView()
    controller.connect(canvas)
    var changes: [Data] = []
    controller.setDrawingChangeHandler { changes.append($0) }
    let partialDrawing = makeTestDrawing()
    let completedDrawing = makeTestDrawing(offset: 80)

    controller.beginToolInteraction(on: canvas)
    canvas.drawing = partialDrawing
    controller.canvasDrawingDidChange(on: canvas)
    controller.canvasDrawingDidChange(on: canvas)
    canvas.drawing = completedDrawing
    controller.canvasDrawingDidChange(on: canvas)

    XCTAssertTrue(changes.isEmpty)

    controller.finishToolInteraction(on: canvas)
    controller.canvasDrawingDidChange(on: canvas)

    XCTAssertEqual(changes.count, 1)
    let reportedDrawing = try PKDrawing(data: XCTUnwrap(changes.first))
    XCTAssertEqual(reportedDrawing.strokes.count, completedDrawing.strokes.count)
    XCTAssertEqual(reportedDrawing.bounds, completedDrawing.bounds)
    XCTAssertEqual(
      capture.events.filter { $0.code == .canvasDrawingCoalesced }.count,
      3
    )
    XCTAssertEqual(
      capture.events.filter { $0.code == .canvasDrawingPublished }.count,
      1
    )
  }

  func testProgrammaticDrawingChangesPublishReplaceClearUndoAndRedo() throws {
    let (controller, timing, capture) = makeController()
    defer { capture.attach(to: self) }
    let canvas = MarkdrawCanvasView()
    controller.connect(canvas)
    var changes: [Data] = []
    controller.setDrawingChangeHandler { changes.append($0) }
    let drawing = makeTestDrawing()

    try controller.replaceDrawing(with: drawing.dataRepresentation())
    try controller.replaceDrawing(with: drawing.dataRepresentation())
    timing.runUntilIdle()
    XCTAssertEqual(changes.count, 1)

    controller.clear()
    controller.clear()
    timing.runUntilIdle()
    XCTAssertEqual(changes.count, 2)
    XCTAssertTrue(try PKDrawing(data: XCTUnwrap(changes.last)).strokes.isEmpty)

    controller.undo()
    XCTAssertEqual(changes.count, 3)
    XCTAssertEqual(try PKDrawing(data: XCTUnwrap(changes.last)).bounds, drawing.bounds)

    controller.redo()
    XCTAssertEqual(changes.count, 4)
    XCTAssertTrue(try PKDrawing(data: XCTUnwrap(changes.last)).strokes.isEmpty)
    XCTAssertEqual(capture.events.filter { $0.code == .canvasUndoPerformed }.count, 1)
    XCTAssertEqual(capture.events.filter { $0.code == .canvasRedoPerformed }.count, 1)
    XCTAssertEqual(capture.events.filter { $0.code == .canvasReplacementNoop }.count, 2)
  }

  func testDrawingChangeHandlerDoesNotReenterWhenItMutatesTheDrawing() throws {
    let (controller, timing, capture) = makeController()
    defer { capture.attach(to: self) }
    let canvas = MarkdrawCanvasView()
    controller.connect(canvas)
    let firstDrawing = makeTestDrawing()
    let secondDrawing = makeTestDrawing(offset: 80)
    var changes: [Data] = []
    var isHandlingChange = false
    var didReenter = false
    controller.setDrawingChangeHandler { data in
      if isHandlingChange {
        didReenter = true
      }
      isHandlingChange = true
      changes.append(data)
      if changes.count == 1 {
        try? controller.replaceDrawing(with: secondDrawing.dataRepresentation())
      }
      isHandlingChange = false
    }

    try controller.replaceDrawing(with: firstDrawing.dataRepresentation())
    timing.runUntilIdle()

    XCTAssertFalse(didReenter)
    XCTAssertEqual(changes.count, 2)
    XCTAssertEqual(try PKDrawing(data: XCTUnwrap(changes.first)).bounds, firstDrawing.bounds)
    XCTAssertEqual(try PKDrawing(data: XCTUnwrap(changes.last)).bounds, secondDrawing.bounds)
    XCTAssertTrue(
      capture.events.contains {
        $0.code == .canvasDrawingCoalesced
          && $0.publicFields["reason"] == "reentrant-publication"
      }
    )
  }

  func testDisconnectPublishesAnUnreportedToolChange() throws {
    let (controller, _, capture) = makeController()
    defer { capture.attach(to: self) }
    let canvas = MarkdrawCanvasView()
    let initialDrawing = makeTestDrawing()
    canvas.drawing = initialDrawing
    var changes: [Data] = []
    controller.setDrawingChangeHandler { changes.append($0) }
    controller.connect(canvas)

    XCTAssertTrue(changes.isEmpty)

    let updatedDrawing = makeTestDrawing(offset: 80)
    controller.beginToolInteraction(on: canvas)
    canvas.drawing = updatedDrawing
    controller.canvasDrawingDidChange(on: canvas)
    controller.disconnect(canvas)

    XCTAssertEqual(changes.count, 1)
    XCTAssertEqual(try PKDrawing(data: XCTUnwrap(changes.first)).bounds, updatedDrawing.bounds)
    XCTAssertEqual(capture.events.last?.code, .canvasDisconnected)
  }

  func testControllerLogsLifecycleToolPolicyAndStaleCallbacks() {
    let (controller, _, capture) = makeController()
    defer { capture.attach(to: self) }
    let canvas = MarkdrawCanvasView()
    let staleCanvas = MarkdrawCanvasView()

    controller.connect(canvas)
    controller.selectTool(.marker)
    controller.setAllowsFingerDrawing(false)
    controller.canvasDrawingDidChange(on: staleCanvas)
    controller.beginToolInteraction(on: staleCanvas)
    controller.finishToolInteraction(on: staleCanvas)
    XCTAssertFalse(controller.disconnect(staleCanvas))
    XCTAssertTrue(controller.disconnect(canvas))

    XCTAssertTrue(capture.events.map(\.code).contains(.canvasConnected))
    XCTAssertTrue(capture.events.map(\.code).contains(.canvasToolChanged))
    XCTAssertTrue(capture.events.map(\.code).contains(.canvasInputPolicyChanged))
    XCTAssertEqual(capture.events.filter { $0.code == .canvasStaleCallback }.count, 4)
    XCTAssertTrue(capture.events.map(\.code).contains(.canvasDisconnected))
  }

  func testUndoAndRedoRejectionsExplainUnavailableState() throws {
    let (controller, timing, capture) = makeController()
    defer { capture.attach(to: self) }
    let canvas = MarkdrawCanvasView()
    controller.connect(canvas)

    controller.undo()
    controller.beginToolInteraction(on: canvas)
    controller.undo()
    controller.finishToolInteraction(on: canvas)
    timing.runUntilIdle()

    let undoManager = try XCTUnwrap(canvas.undoManager)
    undoManager.beginUndoGrouping()
    controller.redo()
    undoManager.endUndoGrouping()

    let undoReasons = capture.events
      .filter { $0.code == .canvasUndoRejected }
      .compactMap { $0.publicFields["reason"] }
    XCTAssertEqual(undoReasons, ["history-empty", "interaction-active"])
    XCTAssertEqual(
      capture.events.last(where: { $0.code == .canvasRedoRejected })?
        .publicFields["reason"],
      "group-open"
    )
  }

  func testDeferredReplacementAppliesAfterInteractionFinishes() {
    let (controller, timing, capture) = makeController()
    defer { capture.attach(to: self) }
    let canvas = MarkdrawCanvasView()
    canvas.drawing = makeTestDrawing()
    controller.connect(canvas)

    controller.beginToolInteraction(on: canvas)
    controller.clear()
    XCTAssertFalse(canvas.drawing.strokes.isEmpty)
    controller.finishToolInteraction(on: canvas)
    timing.runUntilIdle()

    XCTAssertTrue(canvas.drawing.strokes.isEmpty)
    XCTAssertTrue(capture.events.map(\.code).contains(.canvasReplacementDeferred))
    XCTAssertTrue(capture.events.map(\.code).contains(.canvasReplacementApplied))
  }

  func testDeferredReplacementExpiresWithoutApplyingLostWork() {
    let (controller, timing, capture) = makeController()
    defer { capture.attach(to: self) }
    let canvas = MarkdrawCanvasView()
    let drawing = makeTestDrawing()
    canvas.drawing = drawing
    controller.connect(canvas)

    controller.beginToolInteraction(on: canvas)
    controller.clear()
    timing.advance(by: 2.1)
    controller.finishToolInteraction(on: canvas)
    timing.runUntilIdle()

    XCTAssertEqual(canvas.drawing.bounds, drawing.bounds)
    XCTAssertEqual(capture.events.filter { $0.code == .canvasReplacementExpired }.count, 1)
  }

  func testPendingReplacementReschedulesAcrossCanvasReplacement() {
    let (controller, timing, capture) = makeController()
    defer { capture.attach(to: self) }
    let firstCanvas = MarkdrawCanvasView()
    firstCanvas.drawing = makeTestDrawing()
    controller.connect(firstCanvas)
    controller.beginToolInteraction(on: firstCanvas)
    controller.clear()

    let replacementCanvas = MarkdrawCanvasView()
    controller.connect(replacementCanvas)
    timing.runUntilIdle()

    XCTAssertTrue(replacementCanvas.drawing.strokes.isEmpty)
    XCTAssertTrue(capture.events.map(\.code).contains(.canvasReplacementApplied))
    XCTAssertTrue(capture.events.map(\.code).contains(.canvasRetirementReleased))
  }

  func testRetiredCanvasReleasesNormallyAndForcesReleaseAtDeadline() throws {
    let (controller, timing, capture) = makeController()
    defer { capture.attach(to: self) }
    let idleCanvas = MarkdrawCanvasView()
    controller.connect(idleCanvas)
    controller.connect(MarkdrawCanvasView())
    timing.runUntilIdle()

    let groupedCanvas = MarkdrawCanvasView()
    controller.connect(groupedCanvas)
    timing.runUntilIdle()
    let groupedUndoManager = try XCTUnwrap(groupedCanvas.undoManager)
    groupedUndoManager.beginUndoGrouping()
    controller.connect(MarkdrawCanvasView())
    timing.advance(by: 2.1)
    groupedUndoManager.endUndoGrouping()

    XCTAssertTrue(capture.events.map(\.code).contains(.canvasRetirementReleased))
    XCTAssertEqual(capture.events.filter { $0.code == .canvasRetirementForced }.count, 1)
    XCTAssertNil(groupedCanvas.managedUndoManager)
  }

  func testHistoryRefreshLogsFaultWhenNativeGroupNeverCloses() throws {
    let (controller, timing, capture) = makeController()
    defer { capture.attach(to: self) }
    let canvas = MarkdrawCanvasView()
    controller.connect(canvas)
    let undoManager = try XCTUnwrap(canvas.undoManager)

    controller.beginToolInteraction(on: canvas)
    undoManager.beginUndoGrouping()
    controller.finishToolInteraction(on: canvas)
    timing.advance(by: 2.1)
    undoManager.endUndoGrouping()

    XCTAssertEqual(capture.events.filter { $0.code == .canvasHistoryRefreshExpired }.count, 1)
  }

  func testInvalidReplacementLogsRedactedDecodeFailure() {
    let (controller, _, capture) = makeController()
    defer { capture.attach(to: self) }
    let data = Data("not-a-pencilkit-drawing".utf8)

    XCTAssertThrowsError(try controller.replaceDrawing(with: data))

    let event = capture.events.last
    XCTAssertEqual(event?.code, .pencilDrawingDecodeFailed)
    XCTAssertEqual(event?.publicFields["byte_count"], String(data.count))
    XCTAssertEqual(event?.publicFields["context"], "replacement")
    XCTAssertNotNil(event?.error)
    XCTAssertFalse(event?.publicFields.values.contains("not-a-pencilkit-drawing") ?? true)
  }

  private func makeController() -> (
    PencilCanvasController,
    ManualCanvasTiming,
    DiagnosticCapture
  ) {
    let timing = ManualCanvasTiming()
    let capture = DiagnosticCapture()
    let controller = PencilCanvasController(
      diagnostics: capture.sink,
      timing: timing.dependencies
    )
    return (controller, timing, capture)
  }
}

@MainActor
private final class ManualCanvasTiming {
  private struct ScheduledOperation {
    let deadline: Date
    let order: Int
    let operation: CanvasTiming.Operation
  }

  private var currentDate = Date(timeIntervalSince1970: 1_000)
  private var nextOrder = 0
  private var scheduledOperations: [ScheduledOperation] = []

  var dependencies: CanvasTiming {
    CanvasTiming(
      now: { [self] in currentDate },
      schedule: { [self] operation in
        enqueue(operation, after: 0)
      },
      scheduleAfter: { [self] delay, operation in
        enqueue(operation, after: delay)
      }
    )
  }

  func runUntilIdle(limit: Int = 200) {
    for _ in 0..<limit {
      guard runNext() else {
        return
      }
    }
    XCTFail("Manual canvas timing exceeded its operation limit")
  }

  func advance(by interval: TimeInterval) {
    let target = currentDate.addingTimeInterval(interval)
    while let index = nextOperationIndex, scheduledOperations[index].deadline <= target {
      runOperation(at: index)
    }
    currentDate = target
  }

  private func enqueue(
    _ operation: @escaping CanvasTiming.Operation,
    after delay: TimeInterval
  ) {
    scheduledOperations.append(
      ScheduledOperation(
        deadline: currentDate.addingTimeInterval(max(0, delay)),
        order: nextOrder,
        operation: operation
      )
    )
    nextOrder += 1
  }

  private var nextOperationIndex: Int? {
    scheduledOperations.indices.min { left, right in
      let leftOperation = scheduledOperations[left]
      let rightOperation = scheduledOperations[right]
      if leftOperation.deadline == rightOperation.deadline {
        return leftOperation.order < rightOperation.order
      }
      return leftOperation.deadline < rightOperation.deadline
    }
  }

  @discardableResult
  private func runNext() -> Bool {
    guard let index = nextOperationIndex else {
      return false
    }
    runOperation(at: index)
    return true
  }

  private func runOperation(at index: Int) {
    let scheduled = scheduledOperations.remove(at: index)
    currentDate = max(currentDate, scheduled.deadline)
    scheduled.operation()
  }
}
