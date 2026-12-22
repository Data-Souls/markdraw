import Foundation
import PencilKit
import SwiftUI
import UniformTypeIdentifiers

struct NotePageView: View {
    @ObservedObject var session: NoteSession

    let folderName: String
    let diagnostics: RuntimeDiagnostics
    let onAddNote: (NoteDocument) -> Void

    @State private var previewBlockIDs = Set<UUID>()
    @State private var pendingDeletion: PendingBlockDeletion?
    @State private var presentedSketch: PresentedSketch?
    @State private var pendingNoteImport: PendingNoteImport?
    @State private var showsNoteImporter = false
    @State private var showsImportChoice = false
    @State private var shareURLs: [URL] = []
    @State private var showsShareSheet = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 18) {
                    noteHeader

                    ForEach(session.document.blocks) { block in
                        noteBlock(block)
                    }

                    if session.document.blocks.isEmpty {
                        ContentUnavailableView(
                            "No blocks",
                            systemImage: "doc.badge.plus",
                            description: Text("Add Markdown or a sketch to continue this note.")
                        )
                        .padding(.vertical, 40)
                    }

                    addBlockControls
                }
                .frame(maxWidth: 920)
                .padding(20)
                .frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(folderName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { noteToolbar }
            .confirmationDialog(
                "Delete this block?",
                isPresented: deletionIsPresented,
                titleVisibility: .visible
            ) {
                Button("Delete block", role: .destructive) {
                    if let pendingDeletion {
                        previewBlockIDs.remove(pendingDeletion.id)
                        session.deleteBlock(id: pendingDeletion.id)
                    }
                    pendingDeletion = nil
                }
                Button("Cancel", role: .cancel) {
                    pendingDeletion = nil
                }
            } message: {
                Text("This removes the block from the autosaved note.")
            }
            .confirmationDialog(
                "Import note",
                isPresented: $showsImportChoice,
                titleVisibility: .visible
            ) {
                Button("Add as new note") {
                    addPendingImport()
                }
                Button("Append imported blocks") {
                    applyPendingImport(replacing: false)
                }
                Button("Replace current note", role: .destructive) {
                    applyPendingImport(replacing: true)
                }
                Button("Cancel", role: .cancel) {
                    pendingNoteImport = nil
                }
            } message: {
                Text("Add it to your library as a new note, append its blocks to this note, or replace this note.")
            }
            .fileImporter(
                isPresented: $showsNoteImporter,
                allowedContentTypes: [.markdrawNote, .markdrawDrawing]
            ) { result in
                switch result {
                case let .success(url):
                    importDocument(from: url)
                case let .failure(error):
                    session.report("Import failed: \(error.localizedDescription)")
                    diagnostics.sink.emit(
                        DiagnosticEvent(
                            .importFailed,
                            publicFields: ["stage": "selection"],
                            error: DiagnosticErrorSnapshot(error)
                        )
                    )
                }
            }
            .sheet(isPresented: $showsShareSheet) {
                ShareSheet(activityItems: shareURLs)
            }
            .fullScreenCover(item: $presentedSketch) { sketch in
                SketchEditorHost(
                    initialDrawingData: sketch.drawingData,
                    diagnostics: diagnostics,
                    onDrawingChange: { drawingData in
                        updateSketch(sketch.id, drawingData: drawingData)
                    },
                    onSave: { drawingData in
                        try session.updateSketch(id: sketch.id, drawingData: drawingData)
                        Task {
                            await session.saveNow(message: "Sketch saved", trigger: .sketch)
                        }
                    },
                    onDone: {
                        presentedSketch = nil
                    }
                )
            }
        }
    }

    private var noteHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Untitled Note", text: titleBinding)
                .font(.largeTitle.bold())
                .textFieldStyle(.plain)
                .accessibilityIdentifier("note.title")
                .accessibilityLabel("Note title")

            if let statusMessage = session.statusMessage {
                Label(statusMessage, systemImage: "checkmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Status: \(statusMessage)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }

    @ViewBuilder
    private func noteBlock(_ block: NoteBlock) -> some View {
        let index = session.document.blocks.firstIndex(where: { $0.id == block.id }) ?? 0

        switch block {
        case let .markdown(id, source):
            MarkdownNoteBlockView(
                id: id,
                source: markdownBinding(id: id, fallback: source),
                showsPreview: previewBinding(id: id),
                controls: blockControls(for: block, at: index)
            )
        case let .sketch(id, drawingData):
            SketchNoteBlockView(
                id: id,
                drawingData: drawingData,
                diagnostics: diagnostics.sink,
                onEdit: {
                    presentedSketch = PresentedSketch(id: id, drawingData: drawingData)
                },
                controls: blockControls(for: block, at: index)
            )
        }
    }

    private func blockControls(for block: NoteBlock, at index: Int) -> BlockControls {
        BlockControls(
            canMoveUp: index > 0,
            canMoveDown: index < session.document.blocks.count - 1,
            moveUp: {
                session.moveBlock(id: block.id, direction: .up)
            },
            moveDown: {
                session.moveBlock(id: block.id, direction: .down)
            },
            delete: {
                pendingDeletion = PendingBlockDeletion(id: block.id)
            }
        )
    }

    private var addBlockControls: some View {
        HStack(spacing: 12) {
            Button {
                session.addMarkdown()
            } label: {
                Label("Add Markdown", systemImage: "text.badge.plus")
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("note.add.markdown")

            Button {
                session.addSketch()
            } label: {
                Label("Add Sketch", systemImage: "pencil.and.scribble")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("note.add.sketch")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
    }

    @ToolbarContentBuilder
    private var noteToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                Task {
                    await session.saveNow()
                }
            } label: {
                Label("Save", systemImage: "square.and.arrow.down")
            }
            .keyboardShortcut("s", modifiers: .command)
            .accessibilityIdentifier("note.save")

            Menu {
                Button {
                    showsNoteImporter = true
                } label: {
                    Label("Import", systemImage: "doc.badge.arrow.up")
                }
                .accessibilityIdentifier("note.import")

                Button(action: exportNote) {
                    Label("Export Note", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("note.export")
            } label: {
                Label("Note actions", systemImage: "ellipsis.circle")
            }
            .accessibilityIdentifier("note.actions")
        }
    }

    private var titleBinding: Binding<String> {
        Binding(
            get: { session.document.title },
            set: { title in
                session.rename(title)
            }
        )
    }

    private func markdownBinding(id: UUID, fallback: String) -> Binding<String> {
        Binding(
            get: {
                session.document.blocks.first(where: { $0.id == id })?.markdownSource
                    ?? fallback
            },
            set: { source in
                session.updateMarkdown(id: id, source: source)
            }
        )
    }

    private func previewBinding(id: UUID) -> Binding<Bool> {
        Binding(
            get: { previewBlockIDs.contains(id) },
            set: { showsPreview in
                if showsPreview {
                    previewBlockIDs.insert(id)
                } else {
                    previewBlockIDs.remove(id)
                }
            }
        )
    }

    private var deletionIsPresented: Binding<Bool> {
        Binding(
            get: { pendingDeletion != nil },
            set: { isPresented in
                if !isPresented {
                    pendingDeletion = nil
                }
            }
        )
    }

    private func updateSketch(_ id: UUID, drawingData: Data) {
        do {
            try session.updateSketch(id: id, drawingData: drawingData)
        } catch {
            session.report("Sketch update failed: \(error.localizedDescription)")
        }
    }

    private func exportNote() {
        do {
            let archive = session.archive
            let exportURL = try performDiagnosticFileTransfer(
                direction: .exportFile,
                kind: "note",
                startFields: noteTransferFields(archive, kind: "note"),
                failureFields: ["stage": "write"],
                diagnostics: diagnostics.sink
            ) {
                let directory = try noteExportDirectory()
                let exportURL = try exportNoteArchive(archive, to: directory)
                let byteCount = try Data(contentsOf: exportURL).count
                var fields = noteTransferFields(archive, kind: "note")
                fields["byte_count"] = String(byteCount)
                return (exportURL, fields)
            }
            shareURLs = [exportURL]
            showsShareSheet = true
            session.report("Note export ready")
        } catch {
            session.report("Export failed: \(error.localizedDescription)")
        }
    }

    private func importDocument(from url: URL) {
        do {
            let fileImport = try NoteFileImport(readingFrom: url, diagnostics: diagnostics.sink)
            switch fileImport.file {
            case let .drawing(drawingData):
                try session.appendSketch(drawingData: drawingData)
                session.report("Drawing appended as a sketch block")
                diagnostics.sink.emit(fileImport.completedEvent(action: "append-sketch"))
            case let .note(document):
                pendingNoteImport = PendingNoteImport(document: document, fileImport: fileImport)
                showsImportChoice = true
            }
        } catch {
            session.report("Import failed: \(error.localizedDescription)")
        }
    }

    private func addPendingImport() {
        guard let pendingNoteImport else {
            return
        }

        onAddNote(pendingNoteImport.document)
        diagnostics.sink.emit(pendingNoteImport.fileImport.completedEvent(action: "add-note"))
        self.pendingNoteImport = nil
    }

    private func applyPendingImport(replacing: Bool) {
        guard let pendingNoteImport else {
            return
        }

        if replacing {
            previewBlockIDs.removeAll()
            session.replace(with: pendingNoteImport.document)
            session.report("Imported note replaced the current note")
        } else {
            session.append(pendingNoteImport.document)
            session.report("Imported blocks appended")
        }

        diagnostics.sink.emit(
            pendingNoteImport.fileImport.completedEvent(
                action: replacing ? "replace-note" : "append-blocks"
            )
        )

        self.pendingNoteImport = nil
        Task {
            await session.saveNow(
                message: replacing ? "Imported note saved" : "Appended blocks saved",
                trigger: .noteImport
            )
        }
    }
}

private struct MarkdownNoteBlockView: View {
    let id: UUID
    @Binding var source: String
    @Binding var showsPreview: Bool
    let controls: BlockControls

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            blockHeader

            if showsPreview {
                Group {
                    if source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        ContentUnavailableView(
                            "Nothing to preview",
                            systemImage: "text.page",
                            description: Text("Switch to Edit and enter Markdown source.")
                        )
                    } else {
                        MarkdownPreview(source: source)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 180, alignment: .topLeading)
                .accessibilityIdentifier("note.markdown.\(id.uuidString).preview")
            } else {
                TextEditor(text: $source)
                    .font(.system(.body, design: .monospaced))
                    .frame(minHeight: 220)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 10))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                    }
                    .accessibilityIdentifier("note.markdown.\(id.uuidString).editor")
                    .accessibilityLabel("Markdown source")
            }
        }
        .noteBlockCard()
    }

    private var blockHeader: some View {
        // On a narrow page, such as next to the sidebar on a small iPad, the picker gets a line of its own.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                blockTitle
                Spacer()
                modePicker
                    .frame(width: 180)
                BlockControlMenu(controls: controls)
            }

            VStack(spacing: 12) {
                HStack {
                    blockTitle
                    Spacer()
                    BlockControlMenu(controls: controls)
                }
                modePicker
            }
        }
    }

    private var blockTitle: some View {
        Label("Markdown", systemImage: "text.page")
            .font(.headline)
    }

    private var modePicker: some View {
        Picker("Markdown mode", selection: $showsPreview) {
            Text("Edit").tag(false)
            Text("Preview").tag(true)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("note.markdown.\(id.uuidString).mode")
    }
}

private struct SketchNoteBlockView: View {
    let id: UUID
    let drawingData: Data
    let diagnostics: DiagnosticsSink
    let onEdit: () -> Void
    let controls: BlockControls

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Sketch", systemImage: "pencil.and.scribble")
                    .font(.headline)
                Spacer()
                BlockControlMenu(controls: controls)
            }

            Button(action: onEdit) {
                SketchBlockPreview(drawingData: drawingData, diagnostics: diagnostics)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("note.sketch.\(id.uuidString).preview")

            Button(action: onEdit) {
                Label("Edit Drawing", systemImage: "arrow.up.left.and.arrow.down.right")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("note.sketch.\(id.uuidString).edit")
        }
        .noteBlockCard()
    }
}

private struct BlockControls {
    let canMoveUp: Bool
    let canMoveDown: Bool
    let moveUp: () -> Void
    let moveDown: () -> Void
    let delete: () -> Void
}

private struct BlockControlMenu: View {
    let controls: BlockControls

    var body: some View {
        Menu {
            Button(action: controls.moveUp) {
                Label("Move Up", systemImage: "arrow.up")
            }
            .disabled(!controls.canMoveUp)

            Button(action: controls.moveDown) {
                Label("Move Down", systemImage: "arrow.down")
            }
            .disabled(!controls.canMoveDown)

            Divider()

            Button(role: .destructive, action: controls.delete) {
                Label("Delete Block", systemImage: "trash")
            }
        } label: {
            Label("Block actions", systemImage: "ellipsis.circle")
        }
        .accessibilityLabel("Block actions")
    }
}

private struct PendingBlockDeletion: Identifiable {
    let id: UUID
}

private struct PresentedSketch: Identifiable {
    let id: UUID
    let drawingData: Data
}

private struct PendingNoteImport {
    let document: NoteDocument
    let fileImport: NoteFileImport
}

private extension View {
    func noteBlockCard() -> some View {
        padding(16)
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 16)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.secondary.opacity(0.12), lineWidth: 1)
            }
    }
}

private func noteExportDirectory(fileManager: FileManager = .default) throws -> URL {
    let cachesDirectory = try fileManager.url(
        for: .cachesDirectory,
        in: .userDomainMask,
        appropriateFor: nil,
        create: true
    )
    return cachesDirectory
        .appendingPathComponent("Markdraw", isDirectory: true)
        .appendingPathComponent("NoteExports", isDirectory: true)
}

private func noteTransferFields(
    _ archive: NoteArchive,
    kind: String
) -> [String: String] {
    [
        "block_count": String(archive.document.blocks.count),
        "kind": kind,
        "sketch_count": String(archive.document.blocks.lazy.compactMap(\.drawingData).count),
    ]
}
