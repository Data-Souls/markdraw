import PencilKit
import XCTest

@testable import Markdraw

final class DrawingPersistenceTests: XCTestCase {
  func testDrawingScaleKeepsNormalExportsAtRequestedResolution() {
    let scale = boundedDrawingScale(
      for: CGRect(x: 0, y: 0, width: 500, height: 300),
      requestedScale: 2,
      maximumPixelDimension: 8_192
    )

    XCTAssertEqual(scale, 2)
  }

  func testDrawingScaleBoundsUnusuallyLargeExports() {
    let scale = boundedDrawingScale(
      for: CGRect(x: 0, y: 0, width: 1_000_000, height: 500_000),
      requestedScale: 2,
      maximumPixelDimension: 2_048
    )

    XCTAssertEqual(scale, 0.002048, accuracy: 0.0000001)
  }

  func testLargeDrawingPreviewIsBoundedToMaximumPixelDimension() throws {
    let firstDrawing = makeTestDrawing()
    let distantDrawing = makeTestDrawing(offset: 1_000_000)
    let drawing = PKDrawing(strokes: firstDrawing.strokes + distantDrawing.strokes)

    let image = renderDrawingImage(
      drawing,
      padding: 24,
      scale: 1,
      maximumPixelDimension: 2_048
    )
    let raster = try XCTUnwrap(image.cgImage)

    XCTAssertLessThanOrEqual(raster.width, 2_048)
    XCTAssertLessThanOrEqual(raster.height, 2_048)
  }

  func testDrawingExportReportsRedactedMetricsAndDuration() throws {
    let capture = DiagnosticCapture()
    defer { capture.attach(to: self) }
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer {
      attachPersistenceManifest(for: directory, to: self)
      try? FileManager.default.removeItem(at: directory)
    }
    var dates = [
      Date(timeIntervalSince1970: 10),
      Date(timeIntervalSince1970: 10.25),
    ]

    let export = try exportDrawing(
      makeTestDrawing(),
      to: directory,
      diagnostics: capture.sink,
      now: { dates.removeFirst() }
    )

    XCTAssertTrue(FileManager.default.fileExists(atPath: export.pencilKit.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: export.png.path))
    XCTAssertEqual(capture.events.map(\.code), [.exportStarted, .exportCompleted])
    XCTAssertEqual(capture.events.last?.publicFields["duration_ms"], "250")
    XCTAssertNotNil(capture.events.last?.publicFields["bounds_width"])
    XCTAssertNotNil(capture.events.last?.publicFields["bounds_height"])
    XCTAssertNotNil(capture.events.last?.publicFields["render_scale"])
    XCTAssertNil(capture.events.last?.publicFields["path"])
    XCTAssertNil(capture.events.last?.publicFields["filename"])
    let descriptor = diagnosticDescriptor(for: try XCTUnwrap(capture.events.last))
    XCTAssertTrue(descriptor.publicSummary.contains("drawing_byte_count="))
    XCTAssertTrue(descriptor.publicSummary.contains("png_byte_count="))
    XCTAssertFalse(descriptor.privateSummary.contains("drawing_byte_count="))
    XCTAssertFalse(descriptor.privateSummary.contains("png_byte_count="))
  }

  func testDrawingExportFailureReportsErrorWithoutLocation() throws {
    let capture = DiagnosticCapture()
    defer { capture.attach(to: self) }
    let parent = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    defer {
      attachPersistenceManifest(for: parent, to: self)
      try? FileManager.default.removeItem(at: parent)
    }
    let destination = parent.appendingPathComponent("not-a-directory")
    try Data([0]).write(to: destination)

    XCTAssertThrowsError(
      try exportDrawing(
        makeTestDrawing(),
        to: destination,
        diagnostics: capture.sink,
        now: { Date(timeIntervalSince1970: 10) }
      )
    )

    XCTAssertEqual(capture.events.map(\.code), [.exportStarted, .exportFailed])
    XCTAssertNotNil(capture.events.last?.error)
    XCTAssertNil(capture.events.last?.publicFields["path"])
    XCTAssertFalse(diagnosticTrace(capture.events).contains(destination.path))
  }

  func testSketchExportPreflightReportsDecodeFailureWithoutCallingDirectory() {
    let capture = DiagnosticCapture()
    defer { capture.attach(to: self) }
    let invalidData = Data("not-a-drawing".utf8)
    var resolvedDirectory = false

    XCTAssertThrowsError(
      try prepareSketchExport(
        data: invalidData,
        diagnostics: capture.sink,
        now: { Date(timeIntervalSince1970: 10) },
        directory: {
          resolvedDirectory = true
          return FileManager.default.temporaryDirectory
        }
      )
    )

    XCTAssertFalse(resolvedDirectory)
    XCTAssertEqual(capture.events.map(\.code), [.exportFailed])
    XCTAssertEqual(capture.events.last?.publicFields["stage"], "preflight")
    XCTAssertEqual(capture.events.last?.publicFields["byte_count"], String(invalidData.count))
    XCTAssertNotNil(capture.events.last?.error)
    let descriptor = diagnosticDescriptor(for: capture.events[0])
    XCTAssertTrue(descriptor.publicSummary.contains("stage=preflight"))
    XCTAssertFalse(diagnosticTrace(capture.events).contains("not-a-drawing"))
  }
}
