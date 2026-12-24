import UIKit
import XCTest

@testable import Markdraw

/// On iPadOS 27, PencilKit's tool picker only hears of a gesture if nothing else in the app asks for it.
@MainActor
final class PencilTelemetryTests: XCTestCase {
    private var view: UIView!
    private var tapAction = UIPencilPreferredAction.switchEraser

    override func setUp() async throws {
        view = UIView()
    }

    override func tearDown() async throws {
        view = nil
    }

    func testAnOpenToolPickerGetsTheSqueezes() {
        let telemetry = makeTelemetry()
        XCTAssertEqual(gestures, ["tap", "squeeze"])

        telemetry.isToolPickerVisible = true
        XCTAssertEqual(gestures, ["tap"])

        telemetry.isShown = true
        XCTAssertEqual(gestures, ["tap", "squeeze"], "The diagnostics count every squeeze")

        telemetry.isShown = false
        telemetry.isToolPickerVisible = false
        XCTAssertEqual(gestures, ["tap", "squeeze"])
    }

    /// The app can change the tool by itself, but it can't open the tool picker's colors and widths.
    func testAnOpenToolPickerGetsTheDoubleTapsThatOpenSomethingInIt() {
        let telemetry = makeTelemetry()
        for action in [UIPencilPreferredAction.showColorPalette, .showInkAttributes, .showContextualPalette] {
            tapAction = action
            telemetry.isToolPickerVisible = true
            XCTAssertEqual(gestures, [])

            telemetry.isShown = true
            XCTAssertEqual(gestures, ["tap", "squeeze"], "The diagnostics count every double-tap")

            telemetry.isShown = false
            telemetry.isToolPickerVisible = false
            XCTAssertEqual(gestures, ["tap", "squeeze"])
        }
    }

    func testANewSettingCountsAsSoonAsTheUserIsBack() {
        let telemetry = makeTelemetry()
        telemetry.isToolPickerVisible = true
        XCTAssertEqual(gestures, ["tap"])

        tapAction = .showColorPalette
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(gestures, [])

        tapAction = .switchPrevious
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(gestures, ["tap"])
    }

    /// The history has no tools, and the tool picker would open above it.
    func testACoveredPageTakesTheGesturesAndIgnoresThem() throws {
        let telemetry = makeTelemetry()
        var actions: [UIPencilPreferredAction] = []
        telemetry.onDoubleTap = { actions.append($0) }
        for action in [UIPencilPreferredAction.switchEraser, .showColorPalette] {
            tapAction = action
            telemetry.isToolPickerVisible = true
            telemetry.isPageCovered = true
            XCTAssertEqual(gestures, ["tap", "squeeze"], "The tool picker gets what the app doesn't ask for")

            let state = telemetry.state
            try doubleTap()
            try squeeze()
            XCTAssertEqual(actions, [])
            XCTAssertEqual(telemetry.state.doubleTapCount, state.doubleTapCount)
            XCTAssertEqual(telemetry.state.squeezeCount, state.squeezeCount)

            telemetry.isToolPickerVisible = false
            telemetry.isPageCovered = false
            try doubleTap()
            try squeeze()
            XCTAssertEqual(actions, [action])
            XCTAssertEqual(telemetry.state.doubleTapCount, state.doubleTapCount + 1)
            XCTAssertEqual(telemetry.state.squeezeCount, state.squeezeCount + 1)
            actions = []
        }
    }

    /// The gestures that the app asks for, which it never does twice.
    private var gestures: [String] {
        let interactions = view.interactions.compactMap { $0 as? UIPencilInteraction }.filter(\.isEnabled)
        XCTAssertLessThanOrEqual(interactions.count, 1)
        let methods = [
            "tap": #selector(UIPencilInteractionDelegate.pencilInteraction(_:didReceiveTap:)),
            "squeeze": #selector(UIPencilInteractionDelegate.pencilInteraction(_:didReceiveSqueeze:)),
        ]
        return ["tap", "squeeze"].filter { gesture in
            interactions.contains { $0.delegate?.responds(to: methods[gesture]) == true }
        }
    }

    private func doubleTap() throws {
        let interaction = try enabledInteraction()
        interaction.delegate?.pencilInteraction?(interaction, didReceiveTap: try makeGesture())
    }

    private func squeeze() throws {
        let interaction = try enabledInteraction()
        interaction.delegate?.pencilInteraction?(interaction, didReceiveSqueeze: try makeGesture())
    }

    private func enabledInteraction() throws -> UIPencilInteraction {
        try XCTUnwrap(view.interactions.compactMap { $0 as? UIPencilInteraction }.first(where: \.isEnabled))
    }

    /// Only UIKit may use the initializers of gestures, but one without any details is enough here.
    private func makeGesture<Gesture: NSObject>() throws -> Gesture {
        try XCTUnwrap(class_createInstance(Gesture.self, 0) as? Gesture)
    }

    private func makeTelemetry() -> PencilTelemetry {
        let telemetry = PencilTelemetry(diagnostics: .disabled) { [unowned self] in tapAction }
        telemetry.observe(view)
        return telemetry
    }
}
