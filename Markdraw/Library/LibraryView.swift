import SwiftUI

struct LibraryView: View {
    @ObservedObject var workspace: NoteWorkspace

    let diagnostics: RuntimeDiagnostics

    @State private var compactColumn = NavigationSplitViewColumn.detail

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $compactColumn) {
            LibrarySidebar(workspace: workspace)
        } detail: {
            if let note = workspace.openNote {
                NotePageView(
                    session: note.session,
                    folderName: note.path.parent.displayName,
                    diagnostics: diagnostics,
                    onAddNote: { document in
                        Task {
                            await workspace.addNote(document)
                        }
                    }
                )
                .id(note.id)
            } else {
                noOpenNote
            }
        }
        .onChange(of: workspace.openNote?.id, initial: true) { _, openNoteID in
            compactColumn = openNoteID == nil ? .sidebar : .detail
        }
        .onOpenURL { url in
            Task {
                await workspace.openFile(at: url)
            }
        }
        .alert(
            workspace.problem?.title ?? "",
            isPresented: problemIsPresented,
            presenting: workspace.problem
        ) { _ in
            Button("OK") {}
        } message: { problem in
            Text(problem.message)
        }
    }

    private var noOpenNote: some View {
        ContentUnavailableView {
            Label("No note open", systemImage: "note.text")
        } description: {
            Text("Pick a note from the sidebar, or start a new one.")
        } actions: {
            Button("New Note") {
                Task {
                    await workspace.addNote()
                }
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var problemIsPresented: Binding<Bool> {
        Binding(
            get: { workspace.problem != nil },
            set: { isPresented in
                if !isPresented {
                    workspace.problem = nil
                }
            }
        )
    }
}

extension LibraryPath {
    /// The folder's name, or what the library itself is called.
    var displayName: String {
        self == .root ? "Notes" : name
    }
}
