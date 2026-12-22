import Foundation

let noteFileExtension = "markdrawnote"
let untitledNoteName = "Untitled Note"
let untitledFolderName = "New Folder"

/// Where a folder or note sits in the library, relative to its root.
///
/// The app's container moves between installs, so a URL can't be kept from one launch to the next.
struct LibraryPath: Hashable, Sendable {
    static let root = LibraryPath(components: [])

    let components: [String]

    init(components: [String]) {
        self.components = components
    }

    init(string: String) {
        components = string.split(separator: "/").map(String.init)
    }

    var string: String {
        components.joined(separator: "/")
    }

    var name: String {
        components.last ?? ""
    }

    var parent: LibraryPath {
        LibraryPath(components: Array(components.dropLast()))
    }

    func appending(_ name: String) -> LibraryPath {
        LibraryPath(components: components + [name])
    }

    /// Whether `other` is this item or sits anywhere inside it.
    func contains(_ other: LibraryPath) -> Bool {
        other.components.starts(with: components)
    }

    /// This path after the item at `source`, which may be a folder around it, became `destination`.
    func relocated(from source: LibraryPath, to destination: LibraryPath) -> LibraryPath {
        guard source.contains(self) else {
            return self
        }
        return LibraryPath(
            components: destination.components + components.dropFirst(source.components.count)
        )
    }
}

struct LibraryNote: Equatable, Identifiable, Sendable {
    let path: LibraryPath
    let modifiedAt: Date

    var id: LibraryPath {
        path
    }

    var name: String {
        noteName(ofFile: path.name)
    }
}

struct LibraryFolder: Equatable, Identifiable, Sendable {
    let path: LibraryPath
    let folders: [LibraryFolder]
    let notes: [LibraryNote]

    var id: LibraryPath {
        path
    }

    var name: String {
        path.name
    }

    /// Every folder below this one, each before the folders inside it.
    var allFolders: [LibraryFolder] {
        folders.flatMap { [$0] + $0.allFolders }
    }

    /// Every note in this folder and in the folders below it.
    var allNotes: [LibraryNote] {
        notes + folders.flatMap(\.allNotes)
    }
}

enum LibraryItem: Equatable, Identifiable, Sendable {
    case folder(LibraryFolder)
    case note(LibraryNote)

    var id: LibraryPath {
        path
    }

    var path: LibraryPath {
        switch self {
        case let .folder(folder):
            folder.path
        case let .note(note):
            note.path
        }
    }

    var name: String {
        switch self {
        case let .folder(folder):
            folder.name
        case let .note(note):
            note.name
        }
    }
}

/// The folders an item can move to: all except the one it is in and, for a folder, itself and anything inside it.
func moveDestinations(for path: LibraryPath, in root: LibraryFolder) -> [LibraryPath] {
    ([root] + root.allFolders)
        .map(\.path)
        .filter { $0 != path.parent && !path.contains($0) }
}

func noteName(ofFile fileName: String) -> String {
    (fileName as NSString).deletingPathExtension
}

/// Turns what someone typed into a name a file or folder can have.
func libraryName(for title: String, fallback: String) -> String {
    let replaced = title.map { character -> Character in
        // Files shows a colon as a slash, so neither can be part of a name.
        if character == "/" || character == ":" {
            return "-"
        }
        if character.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
            return " "
        }
        return character
    }
    // A leading dot would hide the file.
    var name = String(replaced.drop { $0 == "." || $0.isWhitespace })
    // File names stop at 255 bytes. This leaves room for a number and the extension.
    while name.utf8.count > 200 {
        name.removeLast()
    }
    name = name.trimmingCharacters(in: .whitespaces)
    return name.isEmpty ? fallback : name
}

/// The title to show for a note read from a file called `fileName`.
///
/// The file name wins, so renaming a note in the sidebar or in Files renames it everywhere. The stored title is kept
/// only when it leads to this same file name, because it can hold characters that a file name can't.
func noteTitle(stored: String, fileName: String) -> String {
    if libraryName(for: stored, fallback: untitledNoteName) == fileName {
        return stored
    }

    let isBlank = stored.allSatisfy(\.isWhitespace)
    let numberedPrefix = untitledNoteName + " "
    if isBlank, fileName.hasPrefix(numberedPrefix), Int(fileName.dropFirst(numberedPrefix.count)) != nil {
        return stored
    }

    return fileName
}
