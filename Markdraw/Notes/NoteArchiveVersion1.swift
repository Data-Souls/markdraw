import Foundation
import PencilKit

/// A note from before Markdown and sketches shared a page, when it was a list of separate blocks.
struct NoteArchiveVersion1: Decodable {
    static let version = 1

    private struct Document: Decodable {
        let id: UUID
        let title: String
        let createdAt: Date
        let updatedAt: Date
        let blocks: [Block]
    }

    private struct Block: Decodable {
        enum Kind: String, Decodable {
            case markdown
            case sketch
        }

        let type: Kind
        let source: String?
        let drawingData: Data?
    }

    private let document: Document

    /// The same note with its blocks one below the other on a page.
    func upgraded() throws -> NoteArchive {
        var builder = NotePageBuilder()
        for block in document.blocks {
            switch block.type {
            case .markdown:
                builder.append(markdown: block.source ?? "")
            case .sketch:
                do {
                    builder.append(try PKDrawing(data: block.drawingData ?? Data()))
                } catch {
                    throw NoteArchiveValidationError.invalidDrawingData
                }
            }
        }
        return NoteArchive(
            document: NoteDocument(
                id: document.id,
                title: document.title,
                createdAt: document.createdAt,
                updatedAt: document.updatedAt,
                page: builder.page
            )
        )
    }
}
