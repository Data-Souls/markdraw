import Foundation
import Synchronization
import XCTest

@testable import Markdraw

/// Storage in a folder of its own, for a library that is still empty.
func makeWorkspaceStorage(in directory: URL) throws -> NoteWorkspaceStorage {
    let storage = NoteWorkspaceStorage(
        library: NoteLibrary(
            rootURL: directory.appendingPathComponent("Notes", isDirectory: true),
            moveToTrash: { try FileManager.default.removeItem(at: $0) }
        ),
        versions: NoteVersionStore(rootURL: directory.appendingPathComponent("Versions", isDirectory: true)),
        legacyNoteURL: directory.appendingPathComponent("Current.markdrawnote"),
        defaults: try XCTUnwrap(UserDefaults(suiteName: directory.lastPathComponent))
    )
    try FileManager.default.createDirectory(at: storage.library.rootURL, withIntermediateDirectories: true)
    return storage
}

func removeWorkspaceStorage(in directory: URL) throws {
    UserDefaults.standard.removePersistentDomain(forName: directory.lastPathComponent)
    try FileManager.default.removeItem(at: directory)
}

/// A time that only goes on when a test wants it to.
final class TestClock: Sendable {
    private let time = Mutex(Date(timeIntervalSince1970: 1_798_027_200))

    var now: Date {
        time.withLock { $0 }
    }

    func advance(by interval: TimeInterval) {
        time.withLock { $0 += interval }
    }
}
