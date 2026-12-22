import UIKit
import XCTest

@testable import Markdraw

final class PencilInteractionDiagnosticsTests: XCTestCase {
  func testAccumulatorClampsPressureAndTiltAndProducesTerminalSummary() throws {
    var accumulator = PencilInteractionAccumulator()

    XCTAssertNil(
      accumulator.record(
        PencilInteractionSample(
          timestamp: 10,
          force: 2,
          maximumPossibleForce: 1,
          altitudeAngle: -1,
          velocity: 20,
          inputKind: .pencil
        ),
        phase: .began
      )
    )
    let summary = try XCTUnwrap(
      accumulator.record(
        PencilInteractionSample(
          timestamp: 10.25,
          force: -1,
          maximumPossibleForce: 1,
          altitudeAngle: Double.pi,
          velocity: 500,
          inputKind: .pencil
        ),
        phase: .ended
      )
    )

    XCTAssertEqual(summary.sampleCount, 2)
    XCTAssertEqual(summary.duration, 0.25, accuracy: 0.0001)
    XCTAssertEqual(summary.inputKind, .pencil)
    XCTAssertEqual(summary.minimumPressure, 0)
    XCTAssertEqual(summary.maximumPressure, 1)
    XCTAssertEqual(summary.minimumTilt, 0)
    XCTAssertEqual(summary.maximumTilt, 1)
    XCTAssertEqual(summary.maximumVelocity, 500)
    XCTAssertEqual(summary.invalidSampleCount, 2)
    XCTAssertNil(accumulator.summary)
  }

  func testAccumulatorCountsUnknownAndNonfiniteSamples() throws {
    var accumulator = PencilInteractionAccumulator()

    XCTAssertNil(
      accumulator.record(
        PencilInteractionSample(
          timestamp: .nan,
          force: .infinity,
          maximumPossibleForce: -.infinity,
          altitudeAngle: .nan,
          velocity: -.infinity,
          inputKind: .unknown
        ),
        phase: .unknown
      )
    )
    let summary = try XCTUnwrap(
      accumulator.record(
        PencilInteractionSample(
          timestamp: 1,
          force: 0,
          maximumPossibleForce: 0,
          altitudeAngle: Double.pi / 2,
          velocity: 0,
          inputKind: .touch
        ),
        phase: .cancelled
      )
    )

    XCTAssertEqual(summary.sampleCount, 2)
    XCTAssertEqual(summary.inputKind, .mixed)
    XCTAssertEqual(summary.invalidSampleCount, 1)
    XCTAssertEqual(summary.duration, 1)
  }

  func testVerboseSampleLoggingRequiresFlagAndDebugLevel() {
    let enabledSink = DiagnosticsSink(isEnabled: { $0 == .debug }) { _ in }
    let disabledSink = DiagnosticsSink(isEnabled: { _ in false }) { _ in }
    let enabledConfiguration = RuntimeDiagnosticsConfiguration(
      runID: "pencil-test",
      logsPencilSamples: true,
      isUITesting: false
    )
    let defaultConfiguration = RuntimeDiagnosticsConfiguration(
      runID: "pencil-test",
      logsPencilSamples: false,
      isUITesting: false
    )

    XCTAssertTrue(
      shouldLogPencilSamples(
        RuntimeDiagnostics(configuration: enabledConfiguration, sink: enabledSink)
      )
    )
    XCTAssertFalse(
      shouldLogPencilSamples(
        RuntimeDiagnostics(configuration: defaultConfiguration, sink: enabledSink)
      )
    )
    XCTAssertFalse(
      shouldLogPencilSamples(
        RuntimeDiagnostics(configuration: enabledConfiguration, sink: disabledSink)
      )
    )
  }

  func testVerboseSampleKeepsCoordinatesPrivate() {
    let sample = PencilInteractionSample(
      timestamp: 1,
      force: 0.5,
      maximumPossibleForce: 1,
      altitudeAngle: Double.pi / 4,
      velocity: 120,
      inputKind: .pencil
    )

    let event = pencilSampleDiagnosticEvent(
      x: 123.5,
      y: 456.5,
      force: 0.5,
      maximumPossibleForce: 1,
      altitudeAngle: Double.pi / 4,
      azimuthAngle: Double.pi,
      rollAngle: nil,
      sample: sample,
      phase: .moved
    )

    XCTAssertNil(event.publicFields["x"])
    XCTAssertNil(event.publicFields["y"])
    XCTAssertEqual(event.privateFields["x"], "123.5000")
    XCTAssertEqual(event.privateFields["y"], "456.5000")
    XCTAssertEqual(event.publicFields["input_kind"], "pencil")
    XCTAssertEqual(event.publicFields["phase"], "moved")
  }

  @MainActor
  func testSyntheticHoverClampingAndUnknownTouchLabels() {
    var state = PencilDiagnosticsState()
    let dynamics = BrushDynamics(
      width: 1,
      opacity: 1,
      orientation: 0,
      velocity: 0,
      normalizedVelocity: 0
    )

    state.recordHover(
      x: 1,
      y: 2,
      zOffset: -1,
      altitudeAngle: 0,
      azimuthAngle: 0,
      rollAngle: nil,
      stateRawValue: UIGestureRecognizer.State.began.rawValue
    )
    XCTAssertEqual(state.hoverDistance, 0)
    XCTAssertTrue(state.isHoverActive)

    state.recordHover(
      x: 1,
      y: 2,
      zOffset: 2,
      altitudeAngle: 0,
      azimuthAngle: 0,
      rollAngle: nil,
      stateRawValue: UIGestureRecognizer.State.ended.rawValue
    )
    XCTAssertEqual(state.hoverDistance, 1)
    XCTAssertFalse(state.isHoverActive)

    state.recordSample(
      x: 0,
      y: 0,
      force: 0,
      maximumPossibleForce: 0,
      altitudeAngle: 0,
      azimuthAngle: 0,
      rollAngle: nil,
      inputTypeRawValue: -1,
      phaseRawValue: -1,
      dynamics: dynamics
    )
    XCTAssertEqual(state.inputSource, "Unknown")
    XCTAssertEqual(state.touchPhase, "Unknown")
  }

  @MainActor
  func testSyntheticDoubleTapAndSqueezeLifecycleCountsExactlyOnce() {
    var state = PencilDiagnosticsState()

    state.recordDoubleTap(
      x: nil,
      y: nil,
      altitudeAngle: nil,
      azimuthAngle: nil,
      rollAngle: nil
    )
    XCTAssertEqual(state.doubleTapCount, 1)

    state.recordSqueeze(
      phaseRawValue: Int(UIPencilInteraction.Phase.began.rawValue),
      x: nil,
      y: nil,
      altitudeAngle: nil,
      azimuthAngle: nil,
      rollAngle: nil
    )
    state.recordSqueeze(
      phaseRawValue: Int(UIPencilInteraction.Phase.changed.rawValue),
      x: nil,
      y: nil,
      altitudeAngle: nil,
      azimuthAngle: nil,
      rollAngle: nil
    )
    state.recordSqueeze(
      phaseRawValue: Int(UIPencilInteraction.Phase.cancelled.rawValue),
      x: nil,
      y: nil,
      altitudeAngle: nil,
      azimuthAngle: nil,
      rollAngle: nil
    )
    XCTAssertEqual(state.squeezeCount, 1)
    XCTAssertEqual(state.squeezePhase, "Cancelled")

    state.recordSqueeze(
      phaseRawValue: Int(UIPencilInteraction.Phase.began.rawValue),
      x: nil,
      y: nil,
      altitudeAngle: nil,
      azimuthAngle: nil,
      rollAngle: nil
    )
    state.recordSqueeze(
      phaseRawValue: Int(UIPencilInteraction.Phase.ended.rawValue),
      x: nil,
      y: nil,
      altitudeAngle: nil,
      azimuthAngle: nil,
      rollAngle: nil
    )
    XCTAssertEqual(state.squeezeCount, 2)
    XCTAssertEqual(state.squeezePhase, "Ended")
  }
}
