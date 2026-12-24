import Combine
import Foundation

/// Goes back and forth through the versions of the open note.
@MainActor
final class VersionBrowser: ObservableObject {
    /// Oldest first. The last one is the note as it is now, which isn't kept anywhere yet. Empty until they have been read.
    @Published private(set) var versions: [NoteVersion] = []
    @Published private(set) var selectedID: NoteVersion.ID?
    /// What can be seen. It follows the selection as soon as that version has been read.
    @Published private(set) var page: VersionPage?
    @Published var problem: LibraryProblem?

    private let workspace: NoteWorkspace
    private let nowID = UUID()
    /// The versions that were read last. The next one is often compared with one of them.
    private var documents: [NoteVersion.ID: NoteDocument] = [:]
    private var reading: Task<Void, Never>?

    init(workspace: NoteWorkspace) {
        self.workspace = workspace
    }

    // MARK: - Moving through time

    var selection: NoteVersion? {
        versions.first { $0.id == selectedID }
    }

    /// The place of the selection among the versions.
    var position: Int {
        versions.firstIndex { $0.id == selectedID } ?? 0
    }

    /// Whether this is the note as it is now.
    func isNow(_ version: NoteVersion) -> Bool {
        version.id == nowID
    }

    /// Reads what there is, and starts with the note as it is now.
    func load() async {
        await attempt(readVersions)
    }

    func select(_ id: NoteVersion.ID) {
        guard id != selectedID else {
            return
        }
        selectedID = id
        readSelection()
    }

    func select(at position: Int) {
        if versions.indices.contains(position) {
            select(versions[position].id)
        }
    }

    // MARK: - Using versions

    /// Makes a note of its own out of a version. Returns nil if the version can't be read.
    func newNote(from version: NoteVersion) async -> NoteDocument? {
        var newNote: NoteDocument?
        await attempt { () throws(LibraryProblem) in
            let document = try await document(of: version)
            newNote = makeStarterNote(title: document.title, page: document.page)
        }
        return newNote
    }

    /// Puts the selected version in place of the open note. Returns whether that worked.
    func restoreSelection() async -> Bool {
        guard let selection, !isNow(selection) else {
            return false
        }
        return await attempt { () throws(LibraryProblem) in
            try await workspace.restore(selection)
        }
    }

    func takeSnapshot(named name: String) async {
        await attempt { () throws(LibraryProblem) in
            try await workspace.takeSnapshot(named: name)
            try await readVersions()
        }
    }

    func rename(_ version: NoteVersion, to name: String) async {
        await attempt { () throws(LibraryProblem) in
            try await workspace.rename(version, to: name)
            try await readVersions()
        }
    }

    func delete(_ version: NoteVersion) async {
        await attempt { () throws(LibraryProblem) in
            try await workspace.delete(version)
            try await readVersions()
        }
    }

    // MARK: - Reading

    private func readVersions() async throws(LibraryProblem) {
        let keptVersions = try await workspace.versions()
        guard let document = workspace.openNote?.session.document else {
            return
        }
        documents[nowID] = document
        let oldPosition = position
        versions = keptVersions
            + [NoteVersion(of: document, id: nowID, kind: .automatic, date: document.updatedAt, byteCount: 0)]
        if selection == nil {
            // The version after one that was deleted takes its place.
            selectedID = selectedID == nil ? nowID : versions[min(oldPosition, versions.count - 1)].id
        }
        readSelection()
    }

    /// Reads one version after another until the page shows the one that is selected by then. While someone drags the
    /// timeline, that leaves out the versions that would only have made the page fall behind.
    private func readSelection() {
        guard reading == nil else {
            return
        }
        reading = Task {
            while let selection, page?.id != selection.id || page?.earlierID != version(before: selection)?.id {
                page = await readPage(of: selection, after: version(before: selection))
            }
            reading = nil
        }
    }

    private func version(before version: NoteVersion) -> NoteVersion? {
        versions.firstIndex(of: version).flatMap { $0 > 0 ? versions[$0 - 1] : nil }
    }

    private func readPage(of version: NoteVersion, after earlierVersion: NoteVersion?) async -> VersionPage {
        let content: VersionPage.Content
        do throws(LibraryProblem) {
            let document = try await document(of: version)
            var changes = PageChanges()
            if let earlierVersion, let earlierDocument = try? await self.document(of: earlierVersion) {
                changes = await pageChanges(from: earlierDocument, to: document)
            }
            content = .document(document, changes)
        } catch {
            content = .problem(error)
        }
        documents = documents.filter { [nowID, version.id, earlierVersion?.id].contains($0.key) }
        return VersionPage(id: version.id, earlierID: earlierVersion?.id, content: content)
    }

    private func document(of version: NoteVersion) async throws(LibraryProblem) -> NoteDocument {
        if let document = documents[version.id] {
            return document
        }
        let document = try await workspace.document(of: version)
        documents[version.id] = document
        return document
    }

    @discardableResult
    private func attempt(_ work: () async throws(LibraryProblem) -> Void) async -> Bool {
        do {
            try await work()
            return true
        } catch {
            problem = error
            return false
        }
    }
}

/// A version that has been read.
struct VersionPage: Equatable, Identifiable {
    enum Content: Equatable {
        case document(NoteDocument, PageChanges)
        case problem(LibraryProblem)
    }

    let id: NoteVersion.ID
    /// The version that its changes are compared with.
    let earlierID: NoteVersion.ID?
    let content: Content
}

@concurrent
private func pageChanges(from earlierDocument: NoteDocument, to document: NoteDocument) async -> PageChanges {
    PageChanges(from: earlierDocument, to: document)
}

// MARK: - Descriptions

/// The versions of a day, latest first.
struct VersionDay: Identifiable, Equatable {
    let start: Date
    var versions: [NoteVersion]

    /// A day can come twice, when someone has set the clock back.
    var id: NoteVersion.ID? {
        versions.first?.id
    }
}

func versionsByDay(_ versions: some BidirectionalCollection<NoteVersion>, calendar: Calendar = .current) -> [VersionDay] {
    versions.reversed().reduce(into: []) { days, version in
        let start = calendar.startOfDay(for: version.date)
        if days.last?.start == start {
            days[days.count - 1].versions.append(version)
        } else {
            days.append(VersionDay(start: start, versions: [version]))
        }
    }
}

/// How much more or less there is than in the version before. Nil if that is the same, although the words may be others.
func changeSummary(from earlierVersion: NoteVersion, to version: NoteVersion) -> String? {
    let changes = [
        (version.wordCount - earlierVersion.wordCount, "word"),
        (version.strokeCount - earlierVersion.strokeCount, "stroke"),
    ]
    let title = version.title == earlierVersion.title ? [] : ["New title"]
    let descriptions = title + changes.filter { $0.0 != 0 }.map { count, unit in
        "\(count.formatted(.number.sign(strategy: .always()))) \(unit)\(abs(count) == 1 ? "" : "s")"
    }
    return descriptions.isEmpty ? nil : descriptions.joined(separator: ", ")
}
