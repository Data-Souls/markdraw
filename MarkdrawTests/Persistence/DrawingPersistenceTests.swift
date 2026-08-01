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
}
