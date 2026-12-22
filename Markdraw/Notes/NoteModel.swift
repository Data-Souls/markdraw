import Foundation
import PencilKit

struct NoteArchive: Codable, Equatable, Sendable {
    static let currentVersion = 1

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
    let blocks: [NoteBlock]

    init(
        id: UUID,
        title: String,
        createdAt: Date,
        updatedAt: Date,
        blocks: [NoteBlock]
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = max(createdAt, updatedAt)
        self.blocks = blocks
    }
}

enum NoteBlock: Codable, Equatable, Identifiable, Sendable {
    case markdown(id: UUID, source: String)
    case sketch(id: UUID, drawingData: Data)

    var id: UUID {
        switch self {
        case let .markdown(id, _), let .sketch(id, _):
            id
        }
    }

    var markdownSource: String? {
        guard case let .markdown(_, source) = self else {
            return nil
        }
        return source
    }

    var drawingData: Data? {
        guard case let .sketch(_, drawingData) = self else {
            return nil
        }
        return drawingData
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case id
        case source
        case drawingData
    }

    private enum BlockType: String, Codable {
        case markdown
        case sketch
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(BlockType.self, forKey: .type)
        let id = try container.decode(UUID.self, forKey: .id)

        switch type {
        case .markdown:
            self = .markdown(
                id: id,
                source: try container.decode(String.self, forKey: .source)
            )
        case .sketch:
            self = .sketch(
                id: id,
                drawingData: try container.decode(Data.self, forKey: .drawingData)
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        switch self {
        case let .markdown(id, source):
            try container.encode(BlockType.markdown, forKey: .type)
            try container.encode(id, forKey: .id)
            try container.encode(source, forKey: .source)
        case let .sketch(id, drawingData):
            try container.encode(BlockType.sketch, forKey: .type)
            try container.encode(id, forKey: .id)
            try container.encode(drawingData, forKey: .drawingData)
        }
    }
}

func makeStarterNote(
    title: String = "Untitled Note",
    now: Date = Date(),
    noteID: UUID = UUID(),
    markdownBlockID: UUID = UUID(),
    sketchBlockID: UUID = UUID(),
    sketchDrawingData: Data = PKDrawing().dataRepresentation()
) -> NoteDocument {
    NoteDocument(
        id: noteID,
        title: title,
        createdAt: now,
        updatedAt: now,
        blocks: [
            .markdown(id: markdownBlockID, source: ""),
            .sketch(id: sketchBlockID, drawingData: sketchDrawingData),
        ]
    )
}

func makeStarterNoteArchive(
    now: Date = Date(),
    noteID: UUID = UUID(),
    markdownBlockID: UUID = UUID(),
    sketchBlockID: UUID = UUID(),
    sketchDrawingData: Data = PKDrawing().dataRepresentation()
) -> NoteArchive {
    NoteArchive(
        document: makeStarterNote(
            now: now,
            noteID: noteID,
            markdownBlockID: markdownBlockID,
            sketchBlockID: sketchBlockID,
            sketchDrawingData: sketchDrawingData
        )
    )
}
