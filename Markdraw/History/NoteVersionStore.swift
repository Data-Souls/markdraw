import Foundation

/// Earlier versions of the notes, each of them a complete note file.
///
/// They have a place of their own, so Files only shows the notes themselves. Every note has a folder there that is named
/// after its identity, because that stays the same when the note is renamed or moved.
struct NoteVersionStore: Sendable {
    let rootURL: URL

    private var fileManager: FileManager {
        .default
    }

    // MARK: - Versions

    /// The versions of a note that are still there, oldest first.
    func versions(ofNote noteID: UUID) throws -> [NoteVersion] {
        let url = listURL(ofNote: noteID)
        guard fileManager.fileExists(atPath: url.path) else {
            return []
        }
        let data = try Data(contentsOf: url)
        do {
            return try PropertyListDecoder().decode([NoteVersion].self, from: data)
        } catch {
            return try recoveredVersions(ofNote: noteID)
        }
    }

    func document(of versionID: NoteVersion.ID, ofNote noteID: UUID) throws -> NoteDocument {
        try loadNoteArchive(from: url(for: versionID, ofNote: noteID)).document
    }

    /// Keeps a note the way it is. Returns nil if there is no need for that, because the page is empty or looks the same as
    /// in the latest version. A snapshot is always taken.
    @discardableResult
    func keep(
        _ document: NoteDocument,
        as kind: NoteVersion.Kind,
        named name: String = "",
        at path: LibraryPath,
        now: Date = Date()
    ) throws -> NoteVersion? {
        if kind != .snapshot {
            let latest = try versions(ofNote: document.id).last
            let latestDocument = latest.flatMap { try? self.document(of: $0.id, ofNote: document.id) }
            guard document.page != .empty, latestDocument?.hasSameContent(as: document) != true else {
                return nil
            }
        }

        let data = try encodeNoteArchive(NoteArchive(document: document))
        let version = NoteVersion(
            of: document,
            kind: kind,
            name: name,
            date: kind == .snapshot ? now : document.updatedAt,
            byteCount: data.count
        )
        try fileManager.createDirectory(at: folderURL(ofNote: document.id), withIntermediateDirectories: true)
        try data.write(to: url(for: version.id, ofNote: document.id), options: .atomic)
        try updateVersions(ofNote: document.id) { versions in
            versions = thinnedVersions(versions + [version], now: now)
        }

        var places = loadPlaces()
        places[document.id.uuidString] = NotePlace(path: path.string)
        try savePlaces(places)
        return version
    }

    /// Gives a version another name. This makes it a snapshot, because whatever has a name should stay.
    func rename(_ versionID: NoteVersion.ID, ofNote noteID: UUID, to name: String) throws {
        try updateVersions(ofNote: noteID) { versions in
            for index in versions.indices where versions[index].id == versionID {
                versions[index].kind = .snapshot
                versions[index].name = name
            }
        }
    }

    func delete(_ versionID: NoteVersion.ID, ofNote noteID: UUID) throws {
        try updateVersions(ofNote: noteID) { versions in
            versions.removeAll { $0.id == versionID }
        }
    }

    /// Changes the list of versions and removes the files that aren't on it anymore. The list comes first, so that none of
    /// its files is missing if the app is interrupted.
    private func updateVersions(ofNote noteID: UUID, _ change: (inout [NoteVersion]) -> Void) throws {
        let oldVersions = try versions(ofNote: noteID)
        var versions = oldVersions
        change(&versions)
        guard versions != oldVersions else {
            return
        }
        try write(versions, to: listURL(ofNote: noteID))
        let remainingIDs = Set(versions.map(\.id))
        for version in oldVersions where !remainingIDs.contains(version.id) {
            try? fileManager.removeItem(at: url(for: version.id, ofNote: noteID))
        }
    }

    /// Makes a new list for one that can't be read. Nobody knows which of the versions were snapshots then, so all of them
    /// stay from now on.
    private func recoveredVersions(ofNote noteID: UUID) throws -> [NoteVersion] {
        let urls = try fileManager.contentsOfDirectory(at: folderURL(ofNote: noteID), includingPropertiesForKeys: nil)
        let versions = urls.compactMap { url -> NoteVersion? in
            guard let id = UUID(uuidString: noteName(ofFile: url.lastPathComponent)),
                  let data = try? Data(contentsOf: url),
                  let document = try? decodeNoteArchive(data).document
            else {
                return nil
            }
            return NoteVersion(of: document, id: id, kind: .snapshot, date: document.updatedAt, byteCount: data.count)
        }
        return versions.sorted { $0.date < $1.date }
    }

    // MARK: - Places of the notes

    /// Whether a note is only a copy of the one that has the versions, which is still in the library as well. Files copies
    /// the identity along with everything else.
    func isCopy(_ noteID: UUID, at path: LibraryPath, in library: NoteLibrary) throws -> Bool {
        guard let knownPath = loadPlaces()[noteID.uuidString]?.path.map(LibraryPath.init(string:)), knownPath != path else {
            return false
        }
        return try library.contents().allNotes.contains { $0.path == knownPath }
            && library.loadNote(at: knownPath).document.id == noteID
    }

    /// Follows a note, or all notes in a folder, to another place. Without a destination they were deleted.
    func follow(_ source: LibraryPath, to destination: LibraryPath?, now: Date = Date()) throws {
        try savePlaces(loadPlaces().mapValues { place in
            guard let path = place.path.map(LibraryPath.init(string:)), source.contains(path) else {
                return place
            }
            guard let destination else {
                return NotePlace(missingSince: now)
            }
            return NotePlace(path: path.relocated(from: source, to: destination).string)
        })
    }

    /// Removes the versions of notes that are gone for good, and returns how many notes that were. For 30 days a note can
    /// still come back from Recently Deleted.
    @discardableResult
    func removeVersionsOfDeletedNotes(from library: NoteLibrary, now: Date = Date()) throws -> Int {
        guard fileManager.fileExists(atPath: rootURL.path) else {
            return 0
        }
        let noteIDs = try fileManager.contentsOfDirectory(atPath: rootURL.path).filter { UUID(uuidString: $0) != nil }
        let notes = try library.contents().allNotes
        let paths = Set(notes.map(\.path.string))
        var places = loadPlaces()
        var goneIDs = Set<String>()
        for noteID in noteIDs {
            var place = places[noteID] ?? NotePlace()
            if let path = place.path, paths.contains(path) {
                place.missingSince = nil
            } else {
                let missingSince = place.missingSince ?? now
                place.missingSince = missingSince
                if now.timeIntervalSince(missingSince) > timeInTrash {
                    goneIDs.insert(noteID)
                }
            }
            places[noteID] = place
        }

        if !goneIDs.isEmpty {
            // Some of them may have been renamed or moved in Files and never opened since. Only the notes themselves can
            // tell. If one can't be read, this could be about its versions, and everything stays.
            for note in notes {
                let noteID = try library.loadNote(at: note.path).document.id.uuidString
                if goneIDs.remove(noteID) != nil {
                    places[noteID] = NotePlace(path: note.path.string)
                }
            }
            for noteID in goneIDs {
                try fileManager.removeItem(at: rootURL.appendingPathComponent(noteID, isDirectory: true))
                places[noteID] = nil
            }
        }
        try savePlaces(places)
        return goneIDs.count
    }

    /// Starts over if the file can't be read. A note's place is known again with the next version that is kept of it.
    private func loadPlaces() -> [String: NotePlace] {
        guard let data = try? Data(contentsOf: placesURL) else {
            return [:]
        }
        return (try? PropertyListDecoder().decode([String: NotePlace].self, from: data)) ?? [:]
    }

    private func savePlaces(_ places: [String: NotePlace]) throws {
        if places != loadPlaces() {
            try write(places, to: placesURL)
        }
    }

    // MARK: - Files

    private var placesURL: URL {
        rootURL.appendingPathComponent("Places.plist")
    }

    private func folderURL(ofNote noteID: UUID) -> URL {
        rootURL.appendingPathComponent(noteID.uuidString, isDirectory: true)
    }

    private func listURL(ofNote noteID: UUID) -> URL {
        folderURL(ofNote: noteID).appendingPathComponent("Versions.plist")
    }

    private func url(for versionID: NoteVersion.ID, ofNote noteID: UUID) -> URL {
        folderURL(ofNote: noteID).appendingPathComponent(versionID.uuidString).appendingPathExtension(noteFileExtension)
    }

    private func write(_ value: some Encodable, to url: URL) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}

let noteVersionsURL = URL.applicationSupportDirectory
    .appendingPathComponent("Markdraw", isDirectory: true)
    .appendingPathComponent("Versions", isDirectory: true)

/// How long Files keeps deleted items.
private let timeInTrash: TimeInterval = 30 * 24 * 60 * 60

/// Where a note is that has versions.
private struct NotePlace: Codable, Equatable {
    /// Its path in the library, or nil after it was deleted.
    var path: String?
    /// When it was first missing there.
    var missingSince: Date?
}
