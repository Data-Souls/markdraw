import XCTest

@testable import Markdraw

final class InkAnchorTests: XCTestCase {
    /// The word “words” is between x = 104 and x = 154 on the second line, which starts at y = 138.
    private let layout = makePageLayout(for: "One\nTwo words\n\nLast")

    // MARK: - New ink

    func testInkOverTextBelongsToThatText() {
        let circle = CGRect(x: 104, y: 136, width: 50, height: 28)

        let anchor = inkAnchor(for: circle, in: layout, near: [])

        XCTAssertEqual(anchor.lineTop, 138)
        XCTAssertTrue((8..<13).contains(anchor.offset ?? -1), "\(anchor)")
    }

    func testAnUnderlineBelongsToTheTextAboveIt() {
        let underline = CGRect(x: 104, y: 164, width: 50, height: 4)

        let anchor = inkAnchor(for: underline, in: layout, near: [])

        XCTAssertEqual(anchor.lineTop, 138)
        XCTAssertTrue((8..<13).contains(anchor.offset ?? -1), "\(anchor)")
    }

    func testInkNextToTextBelongsToTheMiddleOfItsLine() {
        let word = CGRect(x: 300, y: 140, width: 100, height: 22)

        XCTAssertEqual(inkAnchor(for: word, in: layout, near: []), InkAnchor(offset: 9, lineTop: 138))
    }

    func testASketchBelongsToTheLineItStartsOn() {
        let sketch = CGRect(x: 300, y: 140, width: 200, height: 300)

        XCTAssertEqual(inkAnchor(for: sketch, in: layout, near: []).lineTop, 138)
    }

    func testInkRightNextToOtherInkJoinsIt() {
        let anchor = InkAnchor(offset: 9, lineTop: 138)
        let handwriting = AnchoredStroke(bounds: CGRect(x: 300, y: 140, width: 100, height: 22), anchor: anchor)
        let nextLine = CGRect(x: 300, y: 166, width: 100, height: 22)
        let furtherDown = CGRect(x: 300, y: 192, width: 100, height: 22)

        XCTAssertEqual(inkAnchor(for: nextLine, in: layout, near: [handwriting]), anchor)
        XCTAssertEqual(inkAnchor(for: furtherDown, in: layout, near: [handwriting]).lineTop, 190)
    }

    func testInkOverTextIgnoresOtherInk() {
        let sketch = AnchoredStroke(
            bounds: CGRect(x: 60, y: 160, width: 200, height: 200),
            anchor: InkAnchor(offset: 19, lineTop: 190)
        )
        let circle = CGRect(x: 104, y: 136, width: 50, height: 28)

        XCTAssertEqual(inkAnchor(for: circle, in: layout, near: [sketch]).lineTop, 138)
    }

    func testInkAboveTheTextBelongsToThePage() {
        XCTAssertEqual(inkAnchor(for: CGRect(x: 300, y: 60, width: 90, height: 22), in: layout, near: []), .page)
    }

    func testInkBelowTheTextBelongsToItsEnd() {
        XCTAssertEqual(
            inkAnchor(for: CGRect(x: 300, y: 400, width: 90, height: 22), in: layout, near: []),
            InkAnchor(offset: 19, lineTop: 190)
        )
    }

    // MARK: - Changes to the text

    func testInkMovesDownWithItsLine() {
        let edit = TextEdit(location: 0, oldLength: 0, newLength: 5)

        let (anchor, distance) = InkAnchor(offset: 9, lineTop: 138)
            .following(edit)
            .moved(to: makePageLayout(for: "Zero\nOne\nTwo words\n\nLast"))

        XCTAssertEqual(anchor, InkAnchor(offset: 14, lineTop: 164))
        XCTAssertEqual(distance, 26)
    }

    func testInkOfDeletedTextStaysWhereTheTextWas() {
        let edit = TextEdit(location: 4, oldLength: 10, newLength: 0)

        let (anchor, distance) = InkAnchor(offset: 9, lineTop: 138)
            .following(edit)
            .moved(to: makePageLayout(for: "One\n\nLast"))

        XCTAssertEqual(anchor, InkAnchor(offset: 4, lineTop: 138))
        XCTAssertEqual(distance, 0)
    }

    func testInkBelowTheTextMovesWithItsEnd() {
        let edit = TextEdit(location: 19, oldLength: 0, newLength: 5)

        let (anchor, distance) = InkAnchor(offset: 19, lineTop: 190)
            .following(edit)
            .moved(to: makePageLayout(for: "One\nTwo words\n\nLast\nMore"))

        XCTAssertEqual(anchor, InkAnchor(offset: 24, lineTop: 216))
        XCTAssertEqual(distance, 26)
    }

    func testInkThatBelongsToThePageNeverMoves() {
        let edit = TextEdit(location: 0, oldLength: 0, newLength: 5)

        let (anchor, distance) = InkAnchor.page.following(edit).moved(to: layout)

        XCTAssertEqual(anchor, .page)
        XCTAssertEqual(distance, 0)
    }

    // MARK: - Finding out what has changed

    func testAnEditLeadsFromTheOldTextToTheNewOne() {
        let texts = texts(of: ["a", "\n"], upToLength: 4)
        var failures: [String] = []
        for old in texts {
            for new in texts {
                for caret in 0...old.count {
                    let edit = TextEdit(from: old, to: new, caret: caret)
                    if applying(edit, to: old, takingFrom: new) != new || (edit == nil) != (old == new) {
                        failures.append("\(old.debugDescription) to \(new.debugDescription) at \(caret): \(String(describing: edit))")
                    }
                }
            }
        }

        XCTAssertEqual(failures, [])
    }

    func testANewBlankLineIsTheOneAtTheCaret() {
        for caret in 1...3 {
            XCTAssertEqual(
                TextEdit(from: "a\n\nb", to: "a\n\n\nb", caret: caret),
                TextEdit(location: caret, oldLength: 0, newLength: 1)
            )
        }
    }

    func testATypedLetterIsTheOneAtTheCaret() {
        XCTAssertEqual(
            TextEdit(from: "aa", to: "aaa", caret: 1),
            TextEdit(location: 1, oldLength: 0, newLength: 1)
        )
    }

    func testCharactersFollowAnEdit() {
        let edit = TextEdit(location: 4, oldLength: 3, newLength: 1)

        XCTAssertEqual((0...9).map(edit.newOffset), [0, 1, 2, 3, 4, 5, 5, 5, 6, 7])
    }

    func testEveryCharacterFollowsTextThatWasMoved() throws {
        let text = "abcdef"
        for start in 0..<6 {
            for end in start + 1...6 {
                for target in Array(0..<start) + Array(end + 1..<7) {
                    let (changed, newText) = moving(start..<end, to: target, in: text)
                    let move = try XCTUnwrap(
                        TextMove(of: NSRange(start..<end), within: changed, from: text, to: newText)
                    )
                    let characters = Array(newText)
                    XCTAssertEqual(String((0..<6).map { characters[move.newOffset(of: $0)] }), text, newText)
                    XCTAssertEqual(move.newOffset(of: 6), 6)
                }
            }
        }
    }

    func testReplacingTextIsNoMove() {
        let word = NSRange(location: 4, length: 3)

        XCTAssertNil(TextMove(of: word, within: 4..<7, from: "One two three", to: "One six three"))
        XCTAssertNil(TextMove(of: word, within: 4..<13, from: "One two three", to: "One the three"))
        XCTAssertNil(TextMove(of: word, within: 0..<13, from: "One two three", to: "three two One"))
        XCTAssertNil(TextMove(of: word, within: 4..<9, from: "One two three", to: "One three"))
        XCTAssertNil(TextMove(of: NSRange(location: 4, length: 0), within: 4..<5, from: "One two", to: "One  two"))
    }

    // MARK: - Layout

    func testOffsetsOutsideOfTheTextCountAsItsStartOrEnd() {
        XCTAssertEqual(layout.lineTop(at: -1), 112)
        XCTAssertEqual(layout.lineTop(at: 0), 112)
        XCTAssertEqual(layout.lineTop(at: 3), 112)
        XCTAssertEqual(layout.lineTop(at: 4), 138)
        XCTAssertEqual(layout.lineTop(at: 99), 190)
        XCTAssertNil(layout.line(startingAbove: 111))
        XCTAssertEqual(layout.line(startingAbove: 112)?.start, 0)
        XCTAssertEqual(layout.line(startingAbove: 999)?.start, 15)
    }

    // MARK: - Helpers

    private func texts(of characters: [String], upToLength length: Int) -> [String] {
        var texts = [""]
        var longest = [""]
        for _ in 0..<length {
            longest = longest.flatMap { text in characters.map { text + $0 } }
            texts += longest
        }
        return texts
    }

    /// Moves a part of a text, and returns the part in which that has changed something.
    private func moving(_ part: Range<Int>, to target: Int, in text: String) -> (changed: Range<Int>, text: String) {
        var characters = Array(text)
        let moved = characters[part]
        characters.removeSubrange(part)
        characters.insert(contentsOf: moved, at: target < part.lowerBound ? target : target - part.count)
        return (min(part.lowerBound, target)..<max(part.upperBound, target), String(characters))
    }

    private func applying(_ edit: TextEdit?, to old: String, takingFrom new: String) -> String {
        guard let edit else {
            return old
        }
        let replacement = new.dropFirst(edit.location).prefix(edit.newLength)
        return String(old.prefix(edit.location) + replacement + old.dropFirst(edit.location + edit.oldLength))
    }
}
