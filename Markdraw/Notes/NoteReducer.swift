import Foundation
import PencilKit

enum NoteAction: Equatable, Sendable {
    case rename(title: String, updatedAt: Date)
    case updatePage(NotePage, updatedAt: Date)
    /// Adds a drawing below everything on the page.
    case appendDrawing(Data, updatedAt: Date)
    /// Adds another page below everything on this one.
    case appendPage(NotePage, updatedAt: Date)
    case replace(document: NoteDocument, updatedAt: Date)
}

func reduceNote(
    _ document: NoteDocument,
    action: NoteAction
) throws -> NoteDocument {
    switch action {
    case let .rename(title, updatedAt):
        return replacingNote(document, title: title, updatedAt: updatedAt)
    case let .updatePage(page, updatedAt):
        return replacingNote(document, updatedAt: updatedAt, page: page)
    case let .appendDrawing(drawingData, updatedAt):
        var builder = try NotePageBuilder(document.page)
        builder.append(try PKDrawing(data: drawingData))
        return replacingNote(document, updatedAt: updatedAt, page: builder.page)
    case let .appendPage(page, updatedAt):
        var builder = try NotePageBuilder(document.page)
        try builder.append(page)
        return replacingNote(document, updatedAt: updatedAt, page: builder.page)
    case let .replace(replacement, updatedAt):
        try validateNoteDocument(replacement)
        return replacingNote(
            document,
            title: replacement.title,
            updatedAt: updatedAt,
            page: replacement.page
        )
    }
}

private func replacingNote(
    _ document: NoteDocument,
    title: String? = nil,
    updatedAt: Date,
    page: NotePage? = nil
) -> NoteDocument {
    NoteDocument(
        id: document.id,
        title: title ?? document.title,
        createdAt: document.createdAt,
        updatedAt: max(document.updatedAt, updatedAt),
        page: page ?? document.page
    )
}
