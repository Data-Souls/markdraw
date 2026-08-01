import CoreGraphics
import Foundation
import PencilKit

func makeTestDrawing(offset: CGFloat = 0) -> PKDrawing {
  let points = [
    PKStrokePoint(
      location: CGPoint(x: 40 + offset, y: 60 + offset),
      timeOffset: 0,
      size: CGSize(width: 12, height: 12),
      opacity: 1,
      force: 0.45,
      azimuth: 0,
      altitude: .pi / 2
    ),
    PKStrokePoint(
      location: CGPoint(x: 100 + offset, y: 90 + offset),
      timeOffset: 0.1,
      size: CGSize(width: 14, height: 14),
      opacity: 1,
      force: 0.7,
      azimuth: .pi / 8,
      altitude: .pi / 3
    ),
    PKStrokePoint(
      location: CGPoint(x: 180 + offset, y: 130 + offset),
      timeOffset: 0.2,
      size: CGSize(width: 16, height: 16),
      opacity: 1,
      force: 0.9,
      azimuth: .pi / 4,
      altitude: .pi / 4
    ),
  ]
  let path = PKStrokePath(
    controlPoints: points,
    creationDate: Date(timeIntervalSince1970: 1)
  )
  let stroke = PKStroke(
    ink: PKInk(.pen, color: .black),
    path: path,
    randomSeed: 42
  )
  return PKDrawing(strokes: [stroke])
}
