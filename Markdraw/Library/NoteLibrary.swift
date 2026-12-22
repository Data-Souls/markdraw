import Foundation

enum NoteLibraryError: LocalizedError, Equatable {
    case folderMovedIntoItself

    var errorDescription: String? {
        switch self {
        case .folderMovedIntoItself:
            "A folder can’t be moved into itself."
        }
    }
}

/// Notes kept as files in real folders. The folder tree on disk is the library, so there is no index to keep in step.
struct NoteLibrary: Sendable {
    let rootURL: URL
    var moveToTrash: @Sendable (URL) throws -> Void = moveItemToTrash

    private var fileManager: FileManager {
        .default
    }

    func url(for path: LibraryPath) -> URL {
        path.components.reduce(rootURL) { $0.appendingPathComponent($1) }
    }

    /// The place of a note that was opened from outside the app, or nil when it isn't one of the library's.
    func path(for url: URL) -> LibraryPath? {
        let root = rootURL.resolvingSymlinksInPath().pathComponents
        let item = url.resolvingSymlinksInPath().pathComponents
        guard isNoteFile(url), item.count > root.count, item.starts(with: root) else {
            return nil
        }
        return LibraryPath(components: Array(item.dropFirst(root.count)))
    }

    func contents() throws -> LibraryFolder {
        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        return try folder(at: .root)
    }

    /// Reads a note, taking its title from the file name when the two have drifted apart.
    func loadNote(at path: LibraryPath) throws -> NoteArchive {
        let document = try loadNoteArchive(from: url(for: path)).document
        return NoteArchive(
            document: NoteDocument(
                id: document.id,
                title: noteTitle(stored: document.title, fileName: noteName(ofFile: path.name)),
                createdAt: document.createdAt,
                updatedAt: document.updatedAt,
                blocks: document.blocks
            )
        )
    }

    func addNote(_ document: NoteDocument, to folder: LibraryPath) throws -> LibraryPath {
        let path = try availablePath(forNote: document.title, in: folder)
        try saveNoteArchive(NoteArchive(document: document), to: url(for: path))
        return path
    }

    /// Moves the note from before the app had a library into it. A new library without one gets a starter note.
    ///
    /// Returns nil when there was nothing to move, which is every launch after the first.
    func adoptLegacyNote(
        at noteURL: URL,
        diagnostics: DiagnosticsSink = .disabled
    ) throws -> (path: LibraryPath, origin: NoteLoadOrigin)? {
        let isNewLibrary = !fileManager.fileExists(atPath: rootURL.path)
        guard isNewLibrary || fileManager.fileExists(atPath: noteURL.path) else {
            return nil
        }

        let result = try loadOrCreateNoteArchive(
            at: noteURL,
            legacyDrawingURL: noteURL
                .deletingLastPathComponent()
                .appendingPathComponent("Current.markdraw"),
            diagnostics: diagnostics
        )
        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let path = try availablePath(forNote: result.archive.document.title, in: .root)
        try fileManager.moveItem(at: noteURL, to: url(for: path))
        return (path, result.origin)
    }

    func addFolder(named name: String, to parent: LibraryPath) throws -> LibraryPath {
        let path = try availablePath(
            for: libraryName(for: name, fallback: untitledFolderName),
            in: parent
        )
        try fileManager.createDirectory(at: url(for: path), withIntermediateDirectories: false)
        return path
    }

    /// Renames a folder or note, adding a number when the name is taken. Returns where the item ended up.
    func rename(_ path: LibraryPath, to name: String) throws -> LibraryPath {
        try relocate(path, to: path.parent, named: name)
    }

    /// Moves a folder or note, adding a number when its name is taken there. Returns where the item ended up.
    func move(_ path: LibraryPath, to folder: LibraryPath) throws -> LibraryPath {
        guard !path.contains(folder) else {
            throw NoteLibraryError.folderMovedIntoItself
        }
        return try relocate(path, to: folder, named: nil)
    }

    func delete(_ path: LibraryPath) throws {
        try moveToTrash(url(for: path))
    }

    private func folder(at path: LibraryPath) throws -> LibraryFolder {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isDirectoryKey]
        let entries = try fileManager.contentsOfDirectory(
            at: url(for: path),
            includingPropertiesForKeys: Array(keys),
            options: .skipsHiddenFiles
        )
        var folders: [LibraryFolder] = []
        var notes: [LibraryNote] = []

        for entry in entries {
            let values = try entry.resourceValues(forKeys: keys)
            let entryPath = path.appending(entry.lastPathComponent)
            if values.isDirectory == true {
                folders.append(try folder(at: entryPath))
            } else if isNoteFile(entry) {
                notes.append(
                    LibraryNote(
                        path: entryPath,
                        modifiedAt: values.contentModificationDate ?? .distantPast
                    )
                )
            }
        }

        return LibraryFolder(
            path: path,
            folders: folders.sorted { isOrderedBefore($0.name, $1.name) },
            notes: notes.sorted { isOrderedBefore($0.name, $1.name) }
        )
    }

    private func relocate(
        _ path: LibraryPath,
        to parent: LibraryPath,
        named newName: String?
    ) throws -> LibraryPath {
        let isFolder = try url(for: path)
            .resourceValues(forKeys: [.isDirectoryKey])
            .isDirectory == true
        let currentName = isFolder ? path.name : noteName(ofFile: path.name)
        let name = newName.map {
            libraryName(for: $0, fallback: isFolder ? untitledFolderName : untitledNoteName)
        } ?? currentName

        guard parent != path.parent || name != currentName else {
            return path
        }

        let destination = try availablePath(
            for: name,
            fileExtension: isFolder ? nil : noteFileExtension,
            in: parent,
            ignoring: path
        )
        guard destination != path else {
            return path
        }
        try fileManager.moveItem(at: url(for: path), to: url(for: destination))
        return destination
    }

    private func availablePath(forNote title: String, in folder: LibraryPath) throws -> LibraryPath {
        try availablePath(
            for: libraryName(for: title, fallback: untitledNoteName),
            fileExtension: noteFileExtension,
            in: folder
        )
    }

    /// The first of "Name", "Name 2", "Name 3"… that nothing else in `folder` uses.
    ///
    /// Names that differ only in case count as taken, so the folder still works when it is copied to a Mac.
    private func availablePath(
        for name: String,
        fileExtension: String? = nil,
        in folder: LibraryPath,
        ignoring ignoredPath: LibraryPath? = nil
    ) throws -> LibraryPath {
        let suffix = fileExtension.map { ".\($0)" } ?? ""
        let takenNames = Set(
            try fileManager.contentsOfDirectory(atPath: url(for: folder).path)
                .filter { folder.appending($0) != ignoredPath }
                .map { $0.lowercased() }
        )
        var candidate = name + suffix
        var number = 2
        while takenNames.contains(candidate.lowercased()) {
            candidate = "\(name) \(number)\(suffix)"
            number += 1
        }
        return folder.appending(candidate)
    }
}

/// The library sits one level inside Documents because iOS keeps Documents/Inbox for files sent by other apps and
/// doesn't let the app write there. This way people can still have a folder called Inbox.
let noteLibraryURL = URL.documentsDirectory.appendingPathComponent("Notes", isDirectory: true)

/// Moves an item to the app's trash, which Files shows as Recently Deleted.
func moveItemToTrash(_ url: URL) throws {
    do {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    } catch {
        // The simulator moves the item and then reports an error, so check what happened to the item itself.
        guard !FileManager.default.fileExists(atPath: url.path) else {
            throw error
        }
    }
}

private func isNoteFile(_ url: URL) -> Bool {
    url.pathExtension.lowercased() == noteFileExtension
}

private func isOrderedBefore(_ first: String, _ second: String) -> Bool {
    first.localizedStandardCompare(second) == .orderedAscending
}
