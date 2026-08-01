import Foundation

enum NoteMoveDirection: Equatable, Sendable {
    case up
    case down
}

enum NoteAction: Equatable, Sendable {
    case rename(title: String, updatedAt: Date)
    case updateMarkdown(id: UUID, source: String, updatedAt: Date)
    case updateSketch(id: UUID, drawingData: Data, updatedAt: Date)
    case addMarkdown(id: UUID, source: String, updatedAt: Date)
    case addSketch(id: UUID, drawingData: Data, updatedAt: Date)
    case deleteBlock(id: UUID, updatedAt: Date)
    case moveBlock(id: UUID, direction: NoteMoveDirection, updatedAt: Date)
    case replace(document: NoteDocument, updatedAt: Date)
    case append(document: NoteDocument, regeneratedBlockIDs: [UUID], updatedAt: Date)
}

enum NoteUpdateError: Error, Equatable, Sendable {
    case blockNotFound(UUID)
    case blockTypeMismatch(UUID)
    case duplicateBlockIdentifier(UUID)
    case invalidRegeneratedIdentifierCount(expected: Int, received: Int)
}

func reduceNote(
    _ document: NoteDocument,
    action: NoteAction
) throws -> NoteDocument {
    switch action {
    case let .rename(title, updatedAt):
        return replacingNote(document, title: title, updatedAt: updatedAt)
    case let .updateMarkdown(id, source, updatedAt):
        let index = try blockIndex(id, in: document)
        guard document.blocks[index].markdownSource != nil else {
            throw NoteUpdateError.blockTypeMismatch(id)
        }
        var blocks = document.blocks
        blocks[index] = .markdown(id: id, source: source)
        return replacingNote(document, updatedAt: updatedAt, blocks: blocks)
    case let .updateSketch(id, drawingData, updatedAt):
        let index = try blockIndex(id, in: document)
        guard document.blocks[index].drawingData != nil else {
            throw NoteUpdateError.blockTypeMismatch(id)
        }
        var blocks = document.blocks
        blocks[index] = .sketch(id: id, drawingData: drawingData)
        return replacingNote(document, updatedAt: updatedAt, blocks: blocks)
    case let .addMarkdown(id, source, updatedAt):
        return try appendingBlock(
            .markdown(id: id, source: source),
            to: document,
            updatedAt: updatedAt
        )
    case let .addSketch(id, drawingData, updatedAt):
        return try appendingBlock(
            .sketch(id: id, drawingData: drawingData),
            to: document,
            updatedAt: updatedAt
        )
    case let .deleteBlock(id, updatedAt):
        let index = try blockIndex(id, in: document)
        var blocks = document.blocks
        blocks.remove(at: index)
        return replacingNote(document, updatedAt: updatedAt, blocks: blocks)
    case let .moveBlock(id, direction, updatedAt):
        let sourceIndex = try blockIndex(id, in: document)
        let destinationIndex = direction == .up ? sourceIndex - 1 : sourceIndex + 1
        guard document.blocks.indices.contains(destinationIndex) else {
            return document
        }
        var blocks = document.blocks
        blocks.swapAt(sourceIndex, destinationIndex)
        return replacingNote(document, updatedAt: updatedAt, blocks: blocks)
    case let .replace(replacement, updatedAt):
        try validateNoteDocument(replacement)
        return NoteDocument(
            id: document.id,
            title: replacement.title,
            createdAt: document.createdAt,
            updatedAt: max(document.updatedAt, updatedAt),
            blocks: replacement.blocks
        )
    case let .append(appendedDocument, regeneratedBlockIDs, updatedAt):
        try validateNoteDocument(appendedDocument)
        guard regeneratedBlockIDs.count == appendedDocument.blocks.count else {
            throw NoteUpdateError.invalidRegeneratedIdentifierCount(
                expected: appendedDocument.blocks.count,
                received: regeneratedBlockIDs.count
            )
        }
        try validateRegeneratedIdentifiers(regeneratedBlockIDs, against: document.blocks)
        let appendedBlocks = zip(appendedDocument.blocks, regeneratedBlockIDs).map {
            replacingBlockIdentifier($0.0, with: $0.1)
        }
        return replacingNote(
            document,
            updatedAt: updatedAt,
            blocks: document.blocks + appendedBlocks
        )
    }
}

private func blockIndex(_ id: UUID, in document: NoteDocument) throws -> Int {
    guard let index = document.blocks.firstIndex(where: { $0.id == id }) else {
        throw NoteUpdateError.blockNotFound(id)
    }
    return index
}

private func appendingBlock(
    _ block: NoteBlock,
    to document: NoteDocument,
    updatedAt: Date
) throws -> NoteDocument {
    guard !document.blocks.contains(where: { $0.id == block.id }) else {
        throw NoteUpdateError.duplicateBlockIdentifier(block.id)
    }
    return replacingNote(
        document,
        updatedAt: updatedAt,
        blocks: document.blocks + [block]
    )
}

private func validateRegeneratedIdentifiers(
    _ identifiers: [UUID],
    against existingBlocks: [NoteBlock]
) throws {
    var seen = Set(existingBlocks.map(\.id))
    for id in identifiers {
        guard seen.insert(id).inserted else {
            throw NoteUpdateError.duplicateBlockIdentifier(id)
        }
    }
}

private func replacingBlockIdentifier(_ block: NoteBlock, with id: UUID) -> NoteBlock {
    switch block {
    case let .markdown(_, source):
        .markdown(id: id, source: source)
    case let .sketch(_, drawingData):
        .sketch(id: id, drawingData: drawingData)
    }
}

private func replacingNote(
    _ document: NoteDocument,
    title: String? = nil,
    updatedAt: Date,
    blocks: [NoteBlock]? = nil
) -> NoteDocument {
    NoteDocument(
        id: document.id,
        title: title ?? document.title,
        createdAt: document.createdAt,
        updatedAt: max(document.updatedAt, updatedAt),
        blocks: blocks ?? document.blocks
    )
}
