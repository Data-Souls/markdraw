import Combine
import Foundation

struct NoteWorkspaceStorage {
    let library: NoteLibrary
    let versions: NoteVersionStore
    let legacyNoteURL: URL
    /// Remembers which note was open.
    let defaults: UserDefaults

    static var live: NoteWorkspaceStorage {
        NoteWorkspaceStorage(
            library: NoteLibrary(rootURL: noteLibraryURL),
            versions: NoteVersionStore(rootURL: noteVersionsURL),
            legacyNoteURL: legacyNoteStorageURL,
            defaults: .standard
        )
    }

    /// A new, empty place for every launch, so UI tests start from the same state and never touch real notes.
    static func uiTesting() -> NoteWorkspaceStorage {
        let directory = URL.temporaryDirectory
            .appendingPathComponent("UITesting-\(UUID().uuidString)", isDirectory: true)
        let suiteName = "UITesting"
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
        return NoteWorkspaceStorage(
            library: NoteLibrary(
                rootURL: directory.appendingPathComponent("Notes", isDirectory: true),
                // The trash only takes items from Documents.
                moveToTrash: { try FileManager.default.removeItem(at: $0) }
            ),
            versions: NoteVersionStore(rootURL: directory.appendingPathComponent("Versions", isDirectory: true)),
            legacyNoteURL: directory.appendingPathComponent("Current.markdrawnote"),
            defaults: UserDefaults(suiteName: suiteName) ?? .standard
        )
    }
}

/// The note on screen and the file it is saved to.
struct OpenNote: Identifiable {
    let id: UUID
    let session: NoteSession
    fileprivate(set) var path: LibraryPath

    fileprivate let writer: NoteArchiveWriter
    /// The note as it is in the file.
    fileprivate var savedDocument: NoteDocument
    /// The title that the file name was last made from.
    fileprivate var fileTitle: String
}

struct LibraryProblem: Error, Equatable {
    let title: String
    let message: String
}

/// The library and the note that is open from it.
@MainActor
final class NoteWorkspace: ObservableObject {
    @Published private(set) var contents = LibraryFolder(path: .root, folders: [], notes: [])
    @Published private(set) var openNote: OpenNote?
    /// The highlighted row. It changes as soon as a note is tapped, and a narrow window clears it on the way back to the
    /// list, so it isn't always the open note.
    @Published private(set) var selection: LibraryPath?
    @Published var expandedFolders = Set<LibraryPath>()
    @Published var problem: LibraryProblem?

    private let library: NoteLibrary
    private let versionStore: NoteVersionStore
    private let defaults: UserDefaults
    private let diagnostics: DiagnosticsSink
    private let now: @Sendable () -> Date
    private var lastWork: Task<Void, Never>?

    init(
        storage: NoteWorkspaceStorage,
        diagnostics: DiagnosticsSink = .disabled,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        library = storage.library
        versionStore = storage.versions
        defaults = storage.defaults
        self.diagnostics = diagnostics
        self.now = now

        var adoptedNote: (path: LibraryPath, origin: NoteLoadOrigin)?
        do {
            adoptedNote = try library.adoptLegacyNote(
                at: storage.legacyNoteURL,
                diagnostics: diagnostics
            )
            if adoptedNote != nil {
                reportChange(.adoptNote)
            }
        } catch {
            report(error, during: .adoptNote)
        }

        do {
            contents = try library.contents()
            reportContents()
        } catch {
            report(error, during: .list)
        }

        let lastOpenPath = adoptedNote?.path
            ?? defaults.string(forKey: lastOpenNoteKey).map(LibraryPath.init(string:))
        for note in notesToReopen(in: contents, lastOpenPath: lastOpenPath) {
            do {
                let archive = try loadNote(at: note.path, from: library, versionStore: versionStore)
                let origin = note.path == adoptedNote?.path ? adoptedNote?.origin : nil
                present(NoteLoadResult(archive: archive, origin: origin ?? .existing), at: note.path)
                break
            } catch {
                reportFailure(error, during: .open)
            }
        }
        Task {
            await removeVersionsOfDeletedNotes()
        }
    }

    /// Highlights a row right away and then opens its note.
    func select(_ path: LibraryPath?) {
        selection = path
        Task {
            await openSelection()
        }
    }

    func open(_ path: LibraryPath) async {
        selection = path
        await openSelection()
    }

    /// Adds a note next to the open one, or to `folder`, and opens it. Returns whether that worked.
    @discardableResult
    func addNote(
        _ document: NoteDocument = makeStarterNote(title: ""),
        to folder: LibraryPath? = nil
    ) async -> Bool {
        await perform(.addNote) { [self] in
            let folder = folder ?? openNote?.path.parent ?? .root
            let path = try await onDisk { try $0.addNote(document, to: folder) }
            reportChange(.addNote)
            await reload()
            try await show(path)
        }
    }

    func addFolder(named name: String, to parent: LibraryPath) async {
        await perform(.addFolder) { [self] in
            let path = try await onDisk { try $0.addFolder(named: name, to: parent) }
            reportChange(.addFolder)
            expandFolders(around: path)
            await reload()
        }
    }

    func rename(_ item: LibraryPath, to name: String) async {
        await perform(.rename) { [self] in
            let isOpenNote = item == openNote?.path
            let source = try await saveOpenNote(before: item)
            let destination = try await onDisk { try $0.rename(source, to: name) }
            reportChange(.rename)
            await follow(source, to: destination)
            if isOpenNote {
                retitleOpenNote(name)
            }
            await reload()
        }
    }

    func move(_ item: LibraryPath, to folder: LibraryPath) async {
        await perform(.move) { [self] in
            let isOpenNote = item == openNote?.path
            let source = try await saveOpenNote(before: item)
            let destination = try await onDisk { try $0.move(source, to: folder) }
            reportChange(.move)
            await follow(source, to: destination)
            if isOpenNote, let openNote {
                retitleOpenNote(openNote.session.document.title)
            }
            expandFolders(around: destination)
            await reload()
        }
    }

    func delete(_ item: LibraryPath) async {
        await perform(.delete) { [self] in
            // What is in the trash should be the latest version, but a full disk mustn't get in the way of deleting.
            let path = (try? await saveOpenNote(before: item)) ?? item
            try await onDisk { try $0.delete(path) }
            reportChange(.delete)
            try? await onDisk { [versionStore, now] _ in try versionStore.follow(path, to: nil, now: now()) }
            if let openNote, path.contains(openNote.path) {
                closeNote()
            }
            expandedFolders = expandedFolders.filter { !path.contains($0) }
            await reload()
        }
    }

    /// Catches up with changes made outside the app, such as in Files.
    func refresh() async {
        await perform(.list) { [self] in
            let isSaved = (try? await saveOpenNote()) != nil
            await reload()
            if isSaved, let openNote, !contents.allNotes.contains(where: { $0.path == openNote.path }) {
                closeNote()
            }
        }
    }

    /// Opens a file handed over by another app. The library's own notes open where they are, other notes are added to
    /// the library, and drawings join the open note.
    func openFile(at url: URL) async {
        if let path = library.path(for: url) {
            await open(path)
            return
        }

        do {
            let fileImport = try NoteFileImport(readingFrom: url, diagnostics: diagnostics)
            switch (fileImport.file, openNote?.session) {
            case let (.drawing(drawingData), session?):
                try session.appendDrawing(drawingData)
                session.report("Drawing added to this page")
                diagnostics.emit(fileImport.completedEvent(action: "append-drawing"))
            case let (.drawing(drawingData), nil):
                let note = try reduceNote(
                    makeStarterNote(title: ""),
                    action: .appendDrawing(drawingData, updatedAt: Date())
                )
                if await addNote(note) {
                    diagnostics.emit(fileImport.completedEvent(action: "add-note"))
                }
            case let (.note(document), _):
                if await addNote(document) {
                    diagnostics.emit(fileImport.completedEvent(action: "add-note"))
                }
            }
        } catch {
            problem = LibraryProblem(
                title: "The file couldn’t be imported",
                message: error.localizedDescription
            )
        }
    }

    /// Puts an imported note in place of the open one, which stays as a version. Returns whether that worked.
    func replaceOpenNote(with document: NoteDocument) async -> Bool {
        await perform(.replaceNote) { [self] in
            try await replaceOpenNote(with: document, keepingItAs: .beforeImport)
        }
    }

    // MARK: - Versions of the open note

    /// What is kept of the open note, oldest first. The note as it is now isn't a part of that.
    func versions() async throws(LibraryProblem) -> [NoteVersion] {
        try await attempt(.listVersions) { [self] in
            // A change that isn't saved yet may be about to make the note as it was before it a version.
            try await saveOpenNote()
            guard let noteID = openNote?.session.document.id else {
                return []
            }
            return try await onDisk { [versionStore] _ in try versionStore.versions(ofNote: noteID) }
        }
    }

    func document(of version: NoteVersion) async throws(LibraryProblem) -> NoteDocument {
        try await attempt(.openVersion) { [self] in
            try await loadDocument(of: version)
        }
    }

    /// Keeps the open note the way it is now, until someone deletes that version.
    func takeSnapshot(named name: String) async throws(LibraryProblem) {
        try await attempt(.takeSnapshot) { [self] in
            try await saveOpenNote()
            try await keepOpenNote(as: .snapshot, named: name)
            reportChange(.takeSnapshot)
        }
    }

    /// Puts an earlier version in place of the open note, which stays as a version as well.
    func restore(_ version: NoteVersion) async throws(LibraryProblem) {
        try await attempt(.restoreVersion) { [self] in
            let document = try await loadDocument(of: version)
            try await replaceOpenNote(with: document, keepingItAs: .beforeRestore)
            reportChange(.restoreVersion)
        }
    }

    /// Gives a version a name. It stays from then on, like a snapshot.
    func rename(_ version: NoteVersion, to name: String) async throws(LibraryProblem) {
        try await attempt(.renameVersion) { [self] in
            let noteID = try requireOpenNote().session.document.id
            try await onDisk { [versionStore] _ in try versionStore.rename(version.id, ofNote: noteID, to: name) }
            reportChange(.renameVersion)
        }
    }

    func delete(_ version: NoteVersion) async throws(LibraryProblem) {
        try await attempt(.deleteVersion) { [self] in
            let noteID = try requireOpenNote().session.document.id
            try await onDisk { [versionStore] _ in try versionStore.delete(version.id, ofNote: noteID) }
            reportChange(.deleteVersion)
        }
    }

    private func openSelection() async {
        await perform(.open) { [self] in
            // When several notes are picked in a row, as with the arrow keys, only the last one has to open.
            guard let path = selection, path != openNote?.path else {
                return
            }
            do {
                try await show(path)
            } catch {
                if selection == path {
                    selection = openNote?.path
                }
                throw error
            }
        }
    }

    // MARK: - Steps inside `perform`

    /// Replaces the note on screen with the one at `path`.
    private func show(_ path: LibraryPath) async throws {
        let archive = try await onDisk { [versionStore] library in
            try loadNote(at: path, from: library, versionStore: versionStore)
        }
        try await saveOpenNote()
        present(NoteLoadResult(archive: archive, origin: .existing), at: path)
    }

    private func present(_ result: NoteLoadResult, at path: LibraryPath) {
        let id = UUID()
        let save: NoteArchiveSaveOperation = { [weak self] archive, revision in
            guard let self else {
                throw CancellationError()
            }
            return try await self.save(archive, revision: revision, for: id)
        }
        let session = NoteSession(
            dependencies: .live(diagnostics: diagnostics, now: now) { _ in
                NoteSessionBootstrap(result: result, save: save)
            }
        )
        openNote = OpenNote(
            id: id,
            session: session,
            path: path,
            writer: NoteArchiveWriter(
                destinationURL: library.url(for: path),
                savedRevision: session.revision,
                diagnostics: diagnostics
            ),
            savedDocument: result.archive.document,
            fileTitle: result.archive.document.title
        )
        selection = path
        expandFolders(around: path)
        defaults.set(path.string, forKey: lastOpenNoteKey)
    }

    private func closeNote() {
        if selection == openNote?.path {
            selection = nil
        }
        openNote = nil
        defaults.removeObject(forKey: lastOpenNoteKey)
    }

    /// Writes a revision of the open note, then renames its file if the title is different.
    private func write(
        _ archive: NoteArchive,
        revision: UInt64,
        for note: OpenNote
    ) async throws -> NoteArchiveSaveDisposition {
        await keepVersion(of: note, before: archive.document)
        let disposition = try await note.writer.save(archive, revision: revision)
        if case .skippedStale = disposition {
            return disposition
        }
        openNote?.savedDocument = archive.document

        let title = archive.document.title
        if title != note.fileTitle {
            let path = try await onDisk { try $0.rename(note.path, to: title) }
            openNote?.fileTitle = title
            await follow(note.path, to: path)
            await reload()
        }
        return disposition
    }

    /// Writes everything the open note holds, including what was typed while an earlier revision was being written.
    private func saveOpenNote() async throws {
        while let note = openNote {
            let revision = note.session.revision
            _ = try await write(note.session.archive, revision: revision, for: note)
            if note.session.revision == revision {
                return
            }
        }
    }

    /// Keeps the note that is in the file as a version if the change that is about to be saved makes that necessary. This
    /// must never get in the way of saving the change, so a failure is only logged.
    private func keepVersion(of note: OpenNote, before document: NoteDocument) async {
        do {
            let version = try await onDisk { [versionStore, now, savedDocument = note.savedDocument, path = note.path] _ in
                try reasonToKeep(savedDocument, before: document).flatMap {
                    try versionStore.keep(savedDocument, as: $0, at: path, now: now())
                }
            }
            if version != nil {
                reportChange(.keepVersion)
            }
        } catch {
            reportFailure(error, during: .keepVersion)
        }
    }

    /// Keeps the note as a version the way it was last saved.
    private func keepOpenNote(as kind: NoteVersion.Kind, named name: String = "") async throws {
        let note = try requireOpenNote()
        try await onDisk { [versionStore, now, savedDocument = note.savedDocument, path = note.path] _ in
            _ = try versionStore.keep(savedDocument, as: kind, named: name, at: path, now: now())
        }
    }

    /// Puts another title and page in place of those of the open note. If the note can't be kept the way it was, it stays.
    private func replaceOpenNote(with document: NoteDocument, keepingItAs kind: NoteVersion.Kind) async throws {
        try await saveOpenNote()
        let session = try requireOpenNote().session
        guard !session.document.hasSameContent(as: document) else {
            return
        }
        try await keepOpenNote(as: kind)
        try session.replace(with: document)
        try await saveOpenNote()
    }

    private func loadDocument(of version: NoteVersion) async throws -> NoteDocument {
        let noteID = try requireOpenNote().session.document.id
        return try await onDisk { [versionStore] _ in try versionStore.document(of: version.id, ofNote: noteID) }
    }

    private func requireOpenNote() throws -> OpenNote {
        guard let openNote else {
            throw CancellationError()
        }
        return openNote
    }

    /// Saves the open note if it is `item` or inside it. Returns where the item is afterwards, because saving a new
    /// title renames the file.
    private func saveOpenNote(before item: LibraryPath) async throws -> LibraryPath {
        guard let path = openNote?.path, item.contains(path) else {
            return item
        }
        try await saveOpenNote()
        return item == path ? openNote?.path ?? item : item
    }

    /// Keeps the open note, its versions and the expanded folders pointing at the right place after a rename or a move.
    private func follow(_ source: LibraryPath, to destination: LibraryPath) async {
        // The store also finds a note that it has lost sight of, only later.
        try? await onDisk { [versionStore, now] _ in try versionStore.follow(source, to: destination, now: now()) }
        expandedFolders = Set(expandedFolders.map { $0.relocated(from: source, to: destination) })
        guard let note = openNote, source.contains(note.path) else {
            return
        }

        let path = note.path.relocated(from: source, to: destination)
        openNote?.path = path
        if selection == note.path {
            selection = path
        }
        defaults.set(path.string, forKey: lastOpenNoteKey)
        await note.writer.relocate(to: library.url(for: path))
    }

    /// Titles the open note after its file, which has a different name than `title` if that one was taken.
    private func retitleOpenNote(_ title: String) {
        guard let note = openNote else {
            return
        }
        let title = noteTitle(stored: title, fileName: noteName(ofFile: note.path.name))
        openNote?.fileTitle = title
        if note.session.document.title != title {
            note.session.rename(title)
        }
    }

    private func reload() async {
        do {
            contents = try await onDisk { try $0.contents() }
            reportContents()
        } catch {
            report(error, during: .list)
        }
    }

    private func expandFolders(around path: LibraryPath) {
        var folder = path.parent
        while folder != .root {
            expandedFolders.insert(folder)
            folder = folder.parent
        }
    }

    // MARK: - Running work

    private func save(
        _ archive: NoteArchive,
        revision: UInt64,
        for id: OpenNote.ID
    ) async throws -> NoteArchiveSaveDisposition {
        try await inOrder { [self] in
            // A note is saved before it closes, so a save that arrives later has nothing to add. After a delete it would
            // even bring the file back.
            guard let openNote, openNote.id == id else {
                return .skippedDuplicate
            }
            return try await write(archive, revision: revision, for: openNote)
        }
    }

    /// Runs work in order and tells the person if it fails. Returns whether it worked.
    @discardableResult
    private func perform(
        _ action: LibraryAction,
        _ work: @escaping @MainActor () async throws -> Void
    ) async -> Bool {
        do {
            try await attempt(action, work)
            return true
        } catch {
            problem = error
            return false
        }
    }

    /// Runs work in order. The caller has to tell the person if it fails.
    private func attempt<Value: Sendable>(
        _ action: LibraryAction,
        _ work: @escaping @MainActor () async throws -> Value
    ) async throws(LibraryProblem) -> Value {
        do {
            return try await inOrder(work)
        } catch {
            reportFailure(error, during: action)
            throw LibraryProblem(title: action.failureTitle, message: error.localizedDescription)
        }
    }

    /// Runs one piece of work after another, so that a save never crosses paths with a rename, a move or a delete.
    ///
    /// Work must not call `saveNow` on a session: that save would wait for the work that is waiting for it.
    private func inOrder<Value: Sendable>(
        _ work: @escaping @MainActor () async throws -> Value
    ) async throws -> Value {
        let previousWork = lastWork
        let task = Task {
            await previousWork?.value
            return try await work()
        }
        lastWork = Task {
            _ = await task.result
        }
        return try await task.value
    }

    /// Reads and changes files away from the main actor.
    @concurrent
    private func onDisk<Value: Sendable>(
        _ work: @Sendable (NoteLibrary) throws -> Value
    ) async throws -> Value {
        try work(library)
    }

    /// Deleted notes can come back for some time, and so can their versions. After that they are in nobody's way anymore.
    private func removeVersionsOfDeletedNotes() async {
        do {
            let count = try await inOrder { [self] in
                try await onDisk { [versionStore, now] library in
                    try versionStore.removeVersionsOfDeletedNotes(from: library, now: now())
                }
            }
            if count > 0 {
                reportChange(.removeVersions)
            }
        } catch {
            reportFailure(error, during: .removeVersions)
        }
    }

    // MARK: - Reporting

    private func reportContents() {
        diagnostics.emit(
            DiagnosticEvent(
                .libraryLoaded,
                publicFields: [
                    "folder_count": String(contents.allFolders.count),
                    "note_count": String(contents.allNotes.count),
                ]
            )
        )
    }

    private func reportChange(_ action: LibraryAction) {
        diagnostics.emit(
            DiagnosticEvent(.libraryChanged, publicFields: ["action": action.rawValue])
        )
    }

    /// Tells the person about a failure, too.
    private func report(_ error: any Error, during action: LibraryAction) {
        problem = LibraryProblem(title: action.failureTitle, message: error.localizedDescription)
        reportFailure(error, during: action)
    }

    private func reportFailure(_ error: any Error, during action: LibraryAction) {
        diagnostics.emit(
            DiagnosticEvent(
                .libraryActionFailed,
                publicFields: ["action": action.rawValue],
                error: DiagnosticErrorSnapshot(error)
            )
        )
    }
}

/// The notes to try at launch, best first: the one that was open last, then the most recently changed.
func notesToReopen(in contents: LibraryFolder, lastOpenPath: LibraryPath?) -> [LibraryNote] {
    let notes = contents.allNotes.sorted { $0.modifiedAt > $1.modifiedAt }
    return notes.filter { $0.path == lastOpenPath } + notes.filter { $0.path != lastOpenPath }
}

/// Reads a note that is about to be opened. If it is a copy of another note, it becomes one of its own, because both would
/// have the same versions otherwise.
private func loadNote(
    at path: LibraryPath,
    from library: NoteLibrary,
    versionStore: NoteVersionStore
) throws -> NoteArchive {
    let archive = try library.loadNote(at: path)
    let document = archive.document
    guard (try? versionStore.isCopy(document.id, at: path, in: library)) == true else {
        return archive
    }
    let ownArchive = NoteArchive(
        document: NoteDocument(
            id: UUID(),
            title: document.title,
            createdAt: document.createdAt,
            updatedAt: document.updatedAt,
            page: document.page
        )
    )
    // If this fails, the identity still gets into the file with the first change.
    try? saveNoteArchive(ownArchive, to: library.url(for: path))
    return ownArchive
}

private let lastOpenNoteKey = "library.last-open-note"

private enum LibraryAction: String {
    case addFolder = "add-folder"
    case addNote = "add-note"
    case adoptNote = "adopt-note"
    case delete
    case deleteVersion = "delete-version"
    case keepVersion = "keep-version"
    case list
    case listVersions = "list-versions"
    case move
    case open
    case openVersion = "open-version"
    case removeVersions = "remove-versions"
    case rename
    case renameVersion = "rename-version"
    case replaceNote = "replace-note"
    case restoreVersion = "restore-version"
    case takeSnapshot = "take-snapshot"

    var failureTitle: String {
        switch self {
        case .addFolder:
            "The folder couldn’t be created"
        case .addNote:
            "The note couldn’t be added"
        case .adoptNote:
            "Your earlier note couldn’t be moved into the library"
        case .delete:
            "The item couldn’t be deleted"
        case .deleteVersion:
            "The version couldn’t be deleted"
        case .keepVersion:
            "The earlier version couldn’t be kept"
        case .list:
            "Your notes couldn’t be listed"
        case .listVersions:
            "The history couldn’t be read"
        case .move:
            "The item couldn’t be moved"
        case .open:
            "The note couldn’t be opened"
        case .openVersion:
            "The version couldn’t be opened"
        case .removeVersions:
            "The versions of deleted notes couldn’t be removed"
        case .rename:
            "The item couldn’t be renamed"
        case .renameVersion:
            "The version couldn’t be renamed"
        case .replaceNote:
            "The note couldn’t be replaced"
        case .restoreVersion:
            "The version couldn’t be restored"
        case .takeSnapshot:
            "The snapshot couldn’t be taken"
        }
    }
}
