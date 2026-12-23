import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct NotePageView: View {
    @ObservedObject var session: NoteSession
    @StateObject private var page: PageController

    let folderName: String
    let diagnostics: RuntimeDiagnostics
    let onAddNote: (NoteDocument) -> Void

    @State private var pendingNoteImport: PendingNoteImport?
    @State private var showsNoteImporter = false
    @State private var showsImportChoice = false
    @State private var showsClearConfirmation = false
    @State private var showsPencilDiagnostics = false
    @State private var shareURLs: [URL] = []
    @State private var showsShareSheet = false

    init(
        session: NoteSession,
        folderName: String,
        diagnostics: RuntimeDiagnostics,
        onAddNote: @escaping (NoteDocument) -> Void
    ) {
        self.session = session
        self.folderName = folderName
        self.diagnostics = diagnostics
        self.onAddNote = onAddNote
        _page = StateObject(wrappedValue: PageController(session: session, diagnostics: diagnostics))
    }

    var body: some View {
        NavigationStack {
            pageWithDiagnostics
                .background(Color(uiColor: .systemGroupedBackground))
                .navigationTitle(folderName)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { noteToolbar }
                .confirmationDialog(
                    "Erase everything drawn on this page?",
                    isPresented: $showsClearConfirmation,
                    titleVisibility: .visible
                ) {
                    Button("Erase drawing", role: .destructive) {
                        page.clearInk()
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("The text stays. You can bring the drawing back with Undo.")
                }
                .confirmationDialog(
                    "Import note",
                    isPresented: $showsImportChoice,
                    titleVisibility: .visible
                ) {
                    Button("Add as new note") {
                        addPendingImport()
                    }
                    Button("Add to the end of this page") {
                        applyPendingImport(replacing: false)
                    }
                    Button("Replace current note", role: .destructive) {
                        applyPendingImport(replacing: true)
                    }
                    Button("Cancel", role: .cancel) {
                        pendingNoteImport = nil
                    }
                } message: {
                    Text("Add it to your library as a new note, put its page below this one, or replace this note.")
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
        }
    }

    /// The diagnostics are next to the page, or below it when there isn't enough space. This isn't an inspector, because the
    /// split view around the page has no button to show the sidebar when there is one.
    private var pageWithDiagnostics: some View {
        GeometryReader { geometry in
            let isWide = geometry.size.width >= 720
            let layout = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            let diagnosticsWidth: CGFloat = 300
            let pageWidth = geometry.size.width - (isWide && showsPencilDiagnostics ? diagnosticsWidth : 0)
            layout {
                PageSurface(controller: page)
                    .overlay(alignment: .bottom) {
                        PageToolBar(controller: page, pageWidth: pageWidth)
                    }
                    .onChange(of: showsPencilDiagnostics) {
                        page.telemetry.isShown = showsPencilDiagnostics
                    }
                if showsPencilDiagnostics {
                    Divider()
                    LivePencilDiagnostics(telemetry: page.telemetry, tools: page.tools)
                        .frame(
                            width: isWide ? diagnosticsWidth : nil,
                            height: isWide ? nil : min(280, geometry.size.height * 0.42)
                        )
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var noteToolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            VStack(spacing: 0) {
                Text(folderName)
                    .font(.headline)
                if let statusMessage = session.statusMessage {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Status: \(statusMessage)")
                }
            }
            .lineLimit(1)
        }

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

                Button(action: exportInk) {
                    Label("Export Drawing", systemImage: "scribble")
                }
                .disabled(!page.hasInk)
                .accessibilityIdentifier("note.export.drawing")

                Divider()

                Toggle(isOn: $showsPencilDiagnostics) {
                    Label("Pencil Diagnostics", systemImage: "waveform.path.ecg")
                }
                .accessibilityIdentifier("note.pencil-diagnostics")

                Button(role: .destructive) {
                    showsClearConfirmation = true
                } label: {
                    Label("Erase Drawing", systemImage: "trash")
                }
                .disabled(!page.hasInk)
                .accessibilityIdentifier("note.clear")
            } label: {
                Label("Note actions", systemImage: "ellipsis.circle")
            }
            .accessibilityIdentifier("note.actions")
        }
    }

    private func exportNote() {
        do {
            let archive = session.archive
            let exportURL = try performDiagnosticFileTransfer(
                direction: .exportFile,
                kind: "note",
                startFields: noteTransferFields(archive),
                failureFields: ["stage": "write"],
                diagnostics: diagnostics.sink
            ) {
                let directory = try exportDirectory(named: "NoteExports")
                let exportURL = try exportNoteArchive(archive, to: directory)
                let byteCount = try Data(contentsOf: exportURL).count
                var fields = noteTransferFields(archive)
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

    private func exportInk() {
        do {
            let export = try exportDrawing(
                page.drawing,
                to: exportDirectory(named: "SketchExports"),
                diagnostics: diagnostics.sink
            )
            shareURLs = [export.pencilKit, export.png]
            showsShareSheet = true
            session.report("Drawing export ready")
        } catch {
            session.report("Export failed: \(error.localizedDescription)")
        }
    }

    private func importDocument(from url: URL) {
        do {
            let fileImport = try NoteFileImport(readingFrom: url, diagnostics: diagnostics.sink)
            switch fileImport.file {
            case let .drawing(drawingData):
                try session.appendDrawing(drawingData)
                session.report("Drawing added to this page")
                diagnostics.sink.emit(fileImport.completedEvent(action: "append-drawing"))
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
        self.pendingNoteImport = nil

        do {
            if replacing {
                try session.replace(with: pendingNoteImport.document)
            } else {
                try session.append(pendingNoteImport.document)
            }
        } catch {
            session.report("Import failed: \(error.localizedDescription)")
            return
        }
        diagnostics.sink.emit(
            pendingNoteImport.fileImport.completedEvent(
                action: replacing ? "replace-note" : "append-page"
            )
        )
        Task {
            await session.saveNow(
                message: replacing ? "Imported note saved" : "Imported page added",
                trigger: .noteImport
            )
        }
    }
}

private struct PageSurface: UIViewRepresentable {
    let controller: PageController

    func makeUIView(context: Context) -> PageCanvasView {
        controller.canvas
    }

    func updateUIView(_ canvas: PageCanvasView, context: Context) {}
}

/// Only this part of the page is drawn again for every sample that comes from the Pencil.
private struct LivePencilDiagnostics: View {
    @ObservedObject var telemetry: PencilTelemetry
    @ObservedObject var tools: PageToolbox

    var body: some View {
        PencilDiagnosticsPanel(diagnostics: telemetry.state)
            // The tool picker floats above the last rows, which are the ones about the Pencil's gestures.
            .contentMargins(.bottom, tools.isToolPickerVisible ? 140 : 0, for: .scrollContent)
    }
}

private struct PendingNoteImport {
    let document: NoteDocument
    let fileImport: NoteFileImport
}

private func exportDirectory(named name: String, fileManager: FileManager = .default) throws -> URL {
    let cachesDirectory = try fileManager.url(
        for: .cachesDirectory,
        in: .userDomainMask,
        appropriateFor: nil,
        create: true
    )
    return cachesDirectory
        .appendingPathComponent("Markdraw", isDirectory: true)
        .appendingPathComponent(name, isDirectory: true)
}

private func noteTransferFields(_ archive: NoteArchive) -> [String: String] {
    var fields = notePageFields(archive.document.page)
    fields["kind"] = "note"
    return fields
}
