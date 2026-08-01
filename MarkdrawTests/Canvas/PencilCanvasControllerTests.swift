import PencilKit
import XCTest

@testable import Markdraw

@MainActor
final class PencilCanvasControllerTests: XCTestCase {
  func testDrawingChangesPublishCompletedToolInteractionOnce() throws {
    let controller = PencilCanvasController()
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
  }

  func testProgrammaticDrawingChangesPublishReplaceClearUndoAndRedo() async throws {
    let controller = PencilCanvasController()
    let canvas = MarkdrawCanvasView()
    controller.connect(canvas)
    var changes: [Data] = []
    controller.setDrawingChangeHandler { changes.append($0) }
    let drawing = makeTestDrawing()

    try controller.replaceDrawing(with: drawing.dataRepresentation())
    try controller.replaceDrawing(with: drawing.dataRepresentation())
    XCTAssertEqual(changes.count, 1)

    try await finishUndoEvent()
    controller.clear()
    controller.clear()
    XCTAssertEqual(changes.count, 2)
    XCTAssertTrue(try PKDrawing(data: XCTUnwrap(changes.last)).strokes.isEmpty)

    try await finishUndoEvent()
    controller.undo()
    XCTAssertEqual(changes.count, 3)
    XCTAssertEqual(try PKDrawing(data: XCTUnwrap(changes.last)).bounds, drawing.bounds)

    controller.redo()
    XCTAssertEqual(changes.count, 4)
    XCTAssertTrue(try PKDrawing(data: XCTUnwrap(changes.last)).strokes.isEmpty)
  }

  func testDrawingChangeHandlerDoesNotReenterWhenItMutatesTheDrawing() async throws {
    let controller = PencilCanvasController()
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
    try await finishUndoEvent()

    XCTAssertFalse(didReenter)
    XCTAssertEqual(changes.count, 2)
    XCTAssertEqual(try PKDrawing(data: XCTUnwrap(changes.first)).bounds, firstDrawing.bounds)
    XCTAssertEqual(try PKDrawing(data: XCTUnwrap(changes.last)).bounds, secondDrawing.bounds)
  }

  func testDisconnectPublishesAnUnreportedToolChange() throws {
    let controller = PencilCanvasController()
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
  }
}

private func finishUndoEvent() async throws {
  try await Task.sleep(for: .milliseconds(70))
}
