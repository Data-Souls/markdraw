import Foundation

struct NoteArchive: Codable, Equatable, Sendable {
    static let currentVersion = 2

    let version: Int
    let document: NoteDocument

    init(version: Int = NoteArchive.currentVersion, document: NoteDocument) {
        self.version = version
        self.document = document
    }
}

struct NoteDocument: Codable, Equatable, Sendable {
    let id: UUID
    let title: String
    let createdAt: Date
    let updatedAt: Date
    let page: NotePage

    init(
        id: UUID,
        title: String,
        createdAt: Date,
        updatedAt: Date,
        page: NotePage
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = max(createdAt, updatedAt)
        self.page = page
    }
}

/// One sheet that holds Markdown and ink together.
struct NotePage: Codable, Equatable, Sendable {
    static let empty = NotePage(markdown: "")

    let markdown: String
    /// Nil when nothing is drawn on the page.
    let ink: NoteInk?

    init(markdown: String, ink: NoteInk? = nil) {
        self.markdown = markdown
        self.ink = ink
    }
}

/// Everything drawn on a page, and what keeps it next to the right text.
struct NoteInk: Codable, Equatable, Sendable {
    /// PencilKit's own format, in the page's coordinates.
    let drawingData: Data
    /// One for each stroke, in the drawing's order.
    let anchors: [InkAnchor]
}

func makeStarterNote(
    title: String = "Untitled Note",
    now: Date = Date(),
    noteID: UUID = UUID(),
    page: NotePage = .empty
) -> NoteDocument {
    NoteDocument(
        id: noteID,
        title: title,
        createdAt: now,
        updatedAt: now,
        page: page
    )
}
