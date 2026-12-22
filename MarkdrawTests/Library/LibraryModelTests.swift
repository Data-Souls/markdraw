import XCTest

@testable import Markdraw

final class LibraryModelTests: XCTestCase {
    func testPathSurvivesARoundTripThroughItsString() {
        let path = LibraryPath(components: ["Work", "Clients", "Plan.markdrawnote"])

        XCTAssertEqual(path.string, "Work/Clients/Plan.markdrawnote")
        XCTAssertEqual(LibraryPath(string: path.string), path)
        XCTAssertEqual(LibraryPath(string: ""), .root)
    }

    func testPathContainsItselfAndEverythingInsideIt() {
        let work = LibraryPath(string: "Work")

        XCTAssertTrue(work.contains(work))
        XCTAssertTrue(work.contains(LibraryPath(string: "Work/Clients/Plan.markdrawnote")))
        XCTAssertTrue(LibraryPath.root.contains(work))
        XCTAssertFalse(work.contains(.root))
        XCTAssertFalse(work.contains(LibraryPath(string: "Workshop")))
    }

    func testRelocatingAFolderCarriesWhatIsInside() {
        let source = LibraryPath(string: "Work/Clients")
        let destination = LibraryPath(string: "Archive/Clients 2")

        XCTAssertEqual(source.relocated(from: source, to: destination), destination)
        XCTAssertEqual(
            LibraryPath(string: "Work/Clients/Plan.markdrawnote").relocated(from: source, to: destination),
            LibraryPath(string: "Archive/Clients 2/Plan.markdrawnote")
        )
        XCTAssertEqual(
            LibraryPath(string: "Work/Notes").relocated(from: source, to: destination),
            LibraryPath(string: "Work/Notes")
        )
    }

    func testMoveDestinationsLeaveOutTheCurrentFolderAndTheItemItself() {
        let library = folder("", folders: [
            folder("Work", folders: [folder("Work/Clients")]),
            folder("Home"),
        ])

        XCTAssertEqual(
            moveDestinations(for: LibraryPath(string: "Work"), in: library).map(\.string),
            ["Home"]
        )
        XCTAssertEqual(
            moveDestinations(for: LibraryPath(string: "Work/Clients"), in: library).map(\.string),
            ["", "Home"]
        )
        XCTAssertEqual(
            moveDestinations(for: LibraryPath(string: "Plan.markdrawnote"), in: library).map(\.string),
            ["Work", "Work/Clients", "Home"]
        )
    }

    func testLibraryNameReplacesWhatAFileNameCannotHold() {
        XCTAssertEqual(libraryName(for: "Plan: 1/2", fallback: "Fallback"), "Plan- 1-2")
        XCTAssertEqual(libraryName(for: "One\nTwo\tThree", fallback: "Fallback"), "One Two Three")
        XCTAssertEqual(libraryName(for: "  Padded  ", fallback: "Fallback"), "Padded")
        XCTAssertEqual(libraryName(for: " ..hidden", fallback: "Fallback"), "hidden")
        XCTAssertEqual(libraryName(for: "Résumé 👩‍💻", fallback: "Fallback"), "Résumé 👩‍💻")
    }

    func testLibraryNameFallsBackWhenNothingIsLeft() {
        for title in ["", "   ", "\n", ".", "..", ". ."] {
            XCTAssertEqual(libraryName(for: title, fallback: "Fallback"), "Fallback", "Title: \(title.debugDescription)")
        }
    }

    func testNoteTitleKeepsAStoredTitleThatLeadsToTheSameFile() {
        XCTAssertEqual(noteTitle(stored: "Plan: 1/2", fileName: "Plan- 1-2"), "Plan: 1/2")
        XCTAssertEqual(noteTitle(stored: "Groceries", fileName: "Groceries"), "Groceries")
        XCTAssertEqual(noteTitle(stored: "", fileName: "Untitled Note"), "")
        XCTAssertEqual(noteTitle(stored: "", fileName: "Untitled Note 12"), "")
    }

    func testNoteTitleFollowsAFileThatWasRenamed() {
        XCTAssertEqual(noteTitle(stored: "Groceries", fileName: "Shopping"), "Shopping")
        XCTAssertEqual(noteTitle(stored: "Groceries", fileName: "Groceries 2"), "Groceries 2")
        XCTAssertEqual(noteTitle(stored: "", fileName: "Shopping"), "Shopping")
        XCTAssertEqual(noteTitle(stored: "", fileName: "Untitled Note draft"), "Untitled Note draft")
    }

    private func folder(_ path: String, folders: [LibraryFolder] = []) -> LibraryFolder {
        LibraryFolder(path: LibraryPath(string: path), folders: folders, notes: [])
    }
}
