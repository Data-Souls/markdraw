import SwiftUI

struct LibrarySidebar: View {
    @ObservedObject var workspace: NoteWorkspace

    @State private var naming: LibraryNaming?
    @State private var enteredName = ""
    @State private var pendingDeletion: LibraryItem?

    var body: some View {
        List(selection: selection) {
            LibraryRows(
                workspace: workspace,
                folder: workspace.contents,
                onName: startNaming,
                onDelete: { pendingDeletion = $0 }
            )
        }
        .listStyle(.sidebar)
        .overlay {
            if workspace.contents.folders.isEmpty, workspace.contents.notes.isEmpty {
                ContentUnavailableView("No notes", systemImage: "note.text")
            }
        }
        .navigationTitle(LibraryPath.root.displayName)
        .toolbar { sidebarToolbar }
        .refreshable {
            await workspace.refresh()
        }
        .alert(
            naming?.title ?? "",
            isPresented: namingIsPresented,
            presenting: naming
        ) { naming in
            TextField(naming.placeholder, text: $enteredName)
                .accessibilityIdentifier("library.name")
            Button(naming.confirmation) {
                finish(naming)
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert(
            "Delete “\(pendingDeletion?.name ?? "")”?",
            isPresented: deletionIsPresented,
            presenting: pendingDeletion
        ) { item in
            Button("Delete", role: .destructive) {
                Task {
                    await workspace.delete(item.path)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text(deletionMessage(for: item))
        }
    }

    @ToolbarContentBuilder
    private var sidebarToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                startNaming(.newFolder(in: .root))
            } label: {
                Label("New Folder", systemImage: "folder.badge.plus")
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .accessibilityIdentifier("library.add.folder")

            Button {
                Task {
                    await workspace.addNote()
                }
            } label: {
                Label("New Note", systemImage: "square.and.pencil")
            }
            .keyboardShortcut("n", modifiers: .command)
            .accessibilityIdentifier("library.add.note")
        }
    }

    private var selection: Binding<LibraryPath?> {
        Binding(
            get: { workspace.selection },
            set: { workspace.select($0) }
        )
    }

    private var namingIsPresented: Binding<Bool> {
        Binding(
            get: { naming != nil },
            set: { isPresented in
                if !isPresented {
                    naming = nil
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

    private func startNaming(_ naming: LibraryNaming) {
        enteredName = naming.currentName
        self.naming = naming
    }

    private func finish(_ naming: LibraryNaming) {
        let name = enteredName.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            switch naming {
            case let .newFolder(parent):
                await workspace.addFolder(named: name, to: parent)
            case let .rename(item):
                await workspace.rename(item.path, to: name)
            }
        }
    }
}

/// The rows for what is directly in a folder. Each folder in it repeats this for its own contents.
private struct LibraryRows: View {
    @ObservedObject var workspace: NoteWorkspace

    let folder: LibraryFolder
    let onName: (LibraryNaming) -> Void
    let onDelete: (LibraryItem) -> Void

    var body: some View {
        ForEach(folder.folders) { folder in
            DisclosureGroup(isExpanded: isExpanded(folder)) {
                LibraryRows(
                    workspace: workspace,
                    folder: folder,
                    onName: onName,
                    onDelete: onDelete
                )
            } label: {
                folderLabel(folder)
            }
        }

        ForEach(folder.notes) { note in
            Label(note.name, systemImage: "note.text")
                .lineLimit(1)
                // Otherwise the symbol is an element of its own, which VoiceOver calls “Notes” on every row.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(note.name)
                .accessibilityIdentifier("library.note.\(note.path.string)")
                .contextMenu { itemActions(.note(note)) }
        }
    }

    private func folderLabel(_ folder: LibraryFolder) -> some View {
        Button {
            withAnimation {
                isExpanded(folder).wrappedValue.toggle()
            }
        } label: {
            Label(folder.name, systemImage: "folder")
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .selectionDisabled()
        .contextMenu {
            Button {
                Task {
                    await workspace.addNote(to: folder.path)
                }
            } label: {
                Label("New Note", systemImage: "square.and.pencil")
            }
            Button {
                onName(.newFolder(in: folder.path))
            } label: {
                Label("New Folder", systemImage: "folder.badge.plus")
            }
            Divider()
            itemActions(.folder(folder))
        }
        .accessibilityIdentifier("library.folder.\(folder.path.string)")
    }

    @ViewBuilder
    private func itemActions(_ item: LibraryItem) -> some View {
        let destinations = moveDestinations(for: item.path, in: workspace.contents)

        Button {
            onName(.rename(item))
        } label: {
            Label("Rename", systemImage: "pencil")
        }
        Menu {
            ForEach(destinations, id: \.self) { destination in
                Button {
                    Task {
                        await workspace.move(item.path, to: destination)
                    }
                } label: {
                    Label(
                        destination == .root
                            ? destination.displayName
                            : destination.components.joined(separator: " / "),
                        systemImage: "folder"
                    )
                }
            }
        } label: {
            Label("Move To", systemImage: "folder")
        }
        .disabled(destinations.isEmpty)
        Divider()
        Button(role: .destructive) {
            onDelete(item)
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    private func isExpanded(_ folder: LibraryFolder) -> Binding<Bool> {
        Binding(
            get: { workspace.expandedFolders.contains(folder.path) },
            set: { isExpanded in
                if isExpanded {
                    workspace.expandedFolders.insert(folder.path)
                } else {
                    workspace.expandedFolders.remove(folder.path)
                }
            }
        )
    }
}

/// What a name is being asked for.
private enum LibraryNaming {
    case newFolder(in: LibraryPath)
    case rename(LibraryItem)

    var title: String {
        switch self {
        case .newFolder(.root):
            "New Folder"
        case let .newFolder(parent):
            "New Folder in “\(parent.name)”"
        case let .rename(item):
            "Rename “\(item.name)”"
        }
    }

    var currentName: String {
        switch self {
        case .newFolder:
            ""
        case let .rename(item):
            item.name
        }
    }

    var placeholder: String {
        switch self {
        case .newFolder, .rename(.folder):
            untitledFolderName
        case .rename(.note):
            untitledNoteName
        }
    }

    var confirmation: String {
        switch self {
        case .newFolder:
            "Create"
        case .rename:
            "Rename"
        }
    }
}

private func deletionMessage(for item: LibraryItem) -> String {
    let recovery = "You can get it back from Recently Deleted in the Files app."
    switch item {
    case let .folder(folder) where !folder.allNotes.isEmpty:
        let count = folder.allNotes.count
        return "This also deletes the \(count == 1 ? "note" : "\(count) notes") inside it. \(recovery)"
    case .folder:
        return "This folder has no notes in it."
    case .note:
        return recovery
    }
}
