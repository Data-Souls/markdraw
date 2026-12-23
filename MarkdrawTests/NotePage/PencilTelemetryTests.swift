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

    private func makeTelemetry() -> PencilTelemetry {
        let telemetry = PencilTelemetry(diagnostics: .disabled) { [unowned self] in tapAction }
        telemetry.observe(view)
        return telemetry
    }
}
