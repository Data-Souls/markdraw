import XCTest

@testable import Markdraw

final class PageHistoryTests: XCTestCase {
    private var history = PageHistory<String>()
    private var current = ""
    private var time: TimeInterval = 0

    func testStepsAreUndoneAndRedoneInOrder() {
        change(to: "one", .other)
        change(to: "two", .other)

        XCTAssertEqual(undo(), "one")
        XCTAssertEqual(undo(), "")
        XCTAssertNil(undo())
        XCTAssertFalse(history.canUndo)
        XCTAssertEqual(redo(), "one")
        XCTAssertEqual(redo(), "two")
        XCTAssertNil(redo())
        XCTAssertFalse(history.canRedo)
    }

    func testTypingInARowIsOneStep() {
        type("Trip")

        XCTAssertEqual(undo(), "")
        XCTAssertEqual(redo(), "Trip")
    }

    func testEveryNewLineStartsAStep() {
        type("One\nTwo")

        XCTAssertEqual(undo(), "One")
        XCTAssertEqual(undo(), "")
    }

    func testAPauseStartsAStep() {
        type("One")
        time += 2
        type(" two")

        XCTAssertEqual(undo(), "One")
        XCTAssertEqual(undo(), "")
    }

    func testTypingSomewhereElseStartsAStep() {
        type("ac")
        change(to: "bac", .typing(TextEdit(location: 0, oldLength: 0, newLength: 1), startsLine: false))

        XCTAssertEqual(undo(), "ac")
    }

    func testMovingTheCaretStartsAStep() {
        type("One")
        history.endTyping()
        type(" two")

        XCTAssertEqual(undo(), "One")
    }

    func testDeletingIsAStepOfItsOwn() {
        type("Trips")
        change(to: "Trip", .typing(TextEdit(location: 4, oldLength: 1, newLength: 0), startsLine: false))
        change(to: "Tri", .typing(TextEdit(location: 3, oldLength: 1, newLength: 0), startsLine: false))

        XCTAssertEqual(undo(), "Trips")
        XCTAssertEqual(undo(), "")
    }

    func testAChangeInBetweenEndsTyping() {
        type("One")
        change(to: "One*", .other)
        change(to: "One*!", .typing(TextEdit(location: 4, oldLength: 0, newLength: 1), startsLine: false))

        XCTAssertEqual(undo(), "One*")
        XCTAssertEqual(undo(), "One")
        XCTAssertEqual(undo(), "")
    }

    func testANewChangeReplacesWhatCouldBeRedone() {
        change(to: "one", .other)
        _ = undo()
        change(to: "two", .other)

        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(undo(), "")
    }

    func testTheOldestStepsAreForgotten() {
        history = PageHistory(limit: 3)
        for number in 1...5 {
            change(to: String(number), .other)
        }

        XCTAssertEqual([undo(), undo(), undo(), undo()], ["4", "3", "2", nil])
    }

    // MARK: - Helpers

    private func type(_ text: String) {
        for character in text {
            time += 0.1
            let edit = TextEdit(location: current.utf16.count, oldLength: 0, newLength: 1)
            change(to: current + String(character), .typing(edit, startsLine: character == "\n"))
        }
    }

    private func change(to new: String, _ change: PageHistory<String>.Change) {
        history.record(change, from: current, at: time)
        current = new
    }

    private func undo() -> String? {
        let state = history.undo(from: current)
        current = state ?? current
        return state
    }

    private func redo() -> String? {
        let state = history.redo(from: current)
        current = state ?? current
        return state
    }
}
