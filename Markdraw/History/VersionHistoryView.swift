import SwiftUI

/// Shows how the open note was at any time, and brings that back.
struct VersionHistoryView: View {
    /// The height on the page at the top of the window, where this starts.
    let visibleTop: CGFloat
    /// Gets the height at the top of the window when a version was restored, so that the page can go on from there.
    let onRestore: (CGFloat) -> Void
    let onAddNote: (NoteDocument) -> Void

    @StateObject private var browser: VersionBrowser
    @StateObject private var preview = PagePreview()
    @State private var isScrubbing = false
    @State private var naming: VersionNaming?
    @State private var enteredName = ""
    @State private var pendingDeletion: NoteVersion?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    init(
        workspace: NoteWorkspace,
        visibleTop: CGFloat,
        onRestore: @escaping (CGFloat) -> Void,
        onAddNote: @escaping (NoteDocument) -> Void
    ) {
        self.visibleTop = visibleTop
        self.onRestore = onRestore
        self.onAddNote = onAddNote
        _browser = StateObject(wrappedValue: VersionBrowser(workspace: workspace))
    }

    var body: some View {
        NavigationStack {
            pageWithVersions
                // The keyboard is only there for the name of a snapshot, and nothing here has to make way for it.
                .ignoresSafeArea(.keyboard)
                .background(Color(uiColor: .systemGroupedBackground))
                .navigationTitle("History")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { historyToolbar }
                // The buttons leave no space for it in a narrow window.
                .toolbar(removing: horizontalSizeClass == .compact ? .title : nil)
        }
        .task {
            await browser.load()
        }
        .alert(naming?.title ?? "", isPresented: isPresented($naming), presenting: naming) { naming in
            TextField("Name (optional)", text: $enteredName)
                .accessibilityIdentifier("history.name")
            Button(naming.confirmation) {
                finish(naming)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Snapshots stay until you delete them.")
        }
        .alert("Delete this version?", isPresented: isPresented($pendingDeletion), presenting: pendingDeletion) { version in
            Button("Delete", role: .destructive) {
                Task {
                    await browser.delete(version)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { version in
            Text("The version from \(versionTime(version, in: .middleOfSentence)) can’t be brought back afterwards.")
        }
        .alert(browser.problem?.title ?? "", isPresented: isPresented($browser.problem), presenting: browser.problem) { _ in
            Button("OK") {}
        } message: { problem in
            Text(problem.message)
        }
    }

    /// The versions are next to the page, or below it when there isn't enough space.
    private var pageWithVersions: some View {
        GeometryReader { geometry in
            let isWide = geometry.size.width >= 720
            let layout = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                page
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .bottom) {
                        VersionTimeline(browser: browser, isScrubbing: $isScrubbing)
                    }
                Divider()
                VersionList(browser: browser) { version in
                    actions(for: version)
                }
                .frame(
                    width: isWide ? 300 : nil,
                    height: isWide ? nil : min(280, geometry.size.height * 0.42)
                )
            }
        }
    }

    @ViewBuilder
    private var page: some View {
        switch browser.page?.content {
        case let .document(document, changes):
            VersionPageView(
                preview: preview,
                document: document,
                changes: changes,
                top: visibleTop,
                revealsChange: !isScrubbing
            )
        case let .problem(problem):
            ContentUnavailableView(
                problem.title,
                systemImage: "exclamationmark.triangle",
                description: Text(problem.message)
            )
        case nil:
            Color.clear
        }
    }

    @ToolbarContentBuilder
    private var historyToolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Done") {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("history.done")
        }

        ToolbarItemGroup(placement: .primaryAction) {
            if let selection = browser.selection, !browser.isNow(selection) {
                Menu {
                    actions(for: selection)
                } label: {
                    Label("Version actions", systemImage: "ellipsis.circle")
                }
                .accessibilityIdentifier("history.actions")

                Button("Restore") {
                    Task {
                        if await browser.restoreSelection() {
                            onRestore(preview.canvas.visibleTop)
                            dismiss()
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("history.restore")
            } else {
                Button("Take Snapshot") {
                    startNaming(.newSnapshot)
                }
                .disabled(browser.versions.isEmpty)
                .accessibilityIdentifier("history.snapshot")
            }
        }
    }

    @ViewBuilder
    private func actions(for version: NoteVersion) -> some View {
        Button {
            startNaming(.version(version))
        } label: {
            if version.kind == .snapshot {
                Label("Rename", systemImage: "pencil")
            } else {
                Label("Keep as Snapshot", systemImage: "camera")
            }
        }
        Button {
            Task {
                if let newNote = await browser.newNote(from: version) {
                    onAddNote(newNote)
                    dismiss()
                }
            }
        } label: {
            Label("Open as New Note", systemImage: "square.and.pencil")
        }
        Divider()
        Button(role: .destructive) {
            pendingDeletion = version
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    private func startNaming(_ naming: VersionNaming) {
        enteredName = naming.currentName
        self.naming = naming
    }

    private func finish(_ naming: VersionNaming) {
        let name = enteredName.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            switch naming {
            case .newSnapshot:
                await browser.takeSnapshot(named: name)
            case let .version(version):
                await browser.rename(version, to: name)
            }
        }
    }
}

/// A page as it was, which stays the same view while the versions on it change.
private struct VersionPageView: UIViewRepresentable {
    let preview: PagePreview
    let document: NoteDocument
    let changes: PageChanges
    let top: CGFloat
    let revealsChange: Bool

    func makeUIView(context: Context) -> PageCanvasView {
        preview.canvas
    }

    func updateUIView(_ canvas: PageCanvasView, context: Context) {
        preview.show(document, changes: changes, startingAt: top)
        if revealsChange {
            preview.revealChange()
        }
    }
}

/// Goes through time by dragging, or version by version.
private struct VersionTimeline: View {
    @ObservedObject var browser: VersionBrowser
    @Binding var isScrubbing: Bool

    var body: some View {
        VStack(spacing: 0) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .accessibilityIdentifier("history.time")

            HStack(spacing: 8) {
                PageToolButton(title: "Earlier version", systemImage: "chevron.left", width: 44) {
                    browser.select(at: browser.position - 1)
                }
                .disabled(browser.position == 0)
                .keyboardShortcut(.leftArrow, modifiers: [])
                .accessibilityIdentifier("history.earlier")

                Slider(value: position, in: 0...Double(max(browser.versions.count - 1, 1))) {
                    Text("Version")
                } onEditingChanged: { isEditing in
                    isScrubbing = isEditing
                }
                .disabled(browser.versions.count < 2)
                .accessibilityValue(title)
                .accessibilityAdjustableAction { direction in
                    browser.select(at: browser.position + (direction == .increment ? 1 : -1))
                }
                .accessibilityIdentifier("history.timeline")

                PageToolButton(title: "Later version", systemImage: "chevron.right", width: 44) {
                    browser.select(at: browser.position + 1)
                }
                .disabled(browser.position >= browser.versions.count - 1)
                .keyboardShortcut(.rightArrow, modifiers: [])
                .accessibilityIdentifier("history.later")
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .frame(maxWidth: 560)
        .modifier(FloatingBackground())
        .padding(16)
    }

    private var title: String {
        guard let selection = browser.selection else {
            return " "
        }
        if browser.isNow(selection) {
            return "Now"
        }
        return ([versionTime(selection)] + [selection.kind == .snapshot ? versionName(selection) : selection.kind.reason])
            .compactMap(\.self)
            .joined(separator: " · ")
    }

    /// All versions are the same distance apart, however much time is between them. Those of a single minute would be on top
    /// of each other otherwise.
    private var position: Binding<Double> {
        Binding(
            get: { Double(browser.position) },
            set: { browser.select(at: Int($0.rounded())) }
        )
    }
}

private struct VersionList<Actions: View>: View {
    @ObservedObject var browser: VersionBrowser
    @ViewBuilder let actions: (NoteVersion) -> Actions

    var body: some View {
        ScrollViewReader { proxy in
            List(selection: selection) {
                if let now = browser.versions.last {
                    VersionRow(title: "Now", details: [changes(in: now)].compactMap(\.self))
                        .id(now.id)
                        .tag(now.id)
                        .accessibilityIdentifier("history.now")
                }
                ForEach(versionsByDay(browser.versions.dropLast())) { day in
                    Section(dayTitle(day.start)) {
                        ForEach(day.versions) { version in
                            row(for: version)
                        }
                    }
                }
                Section {} footer: {
                    Text(
                        """
                        While you change this note, a version of it is kept every minute. The older they get, the fewer of \
                        them stay. Snapshots stay until you delete them.
                        """
                    )
                }
            }
            .listStyle(.sidebar)
            .onChange(of: browser.selectedID) { _, selectedID in
                if let selectedID {
                    withAnimation {
                        proxy.scrollTo(selectedID)
                    }
                }
            }
        }
    }

    private var selection: Binding<NoteVersion.ID?> {
        Binding(
            get: { browser.selectedID },
            set: { id in
                if let id {
                    browser.select(id)
                }
            }
        )
    }

    private func row(for version: NoteVersion) -> some View {
        let time = version.date.formatted(date: .omitted, time: .shortened)
        let isSnapshot = version.kind == .snapshot
        return VersionRow(
            title: isSnapshot ? versionName(version) : time,
            details: [isSnapshot ? time : version.kind.reason, changes(in: version)].compactMap(\.self),
            isSnapshot: isSnapshot
        )
        .tag(version.id)
        .contextMenu {
            actions(version)
        }
        .accessibilityIdentifier("history.version")
    }

    private func changes(in version: NoteVersion) -> String? {
        guard let index = browser.versions.firstIndex(of: version), index > 0 else {
            return nil
        }
        return changeSummary(from: browser.versions[index - 1], to: version)
    }
}

private struct VersionRow: View {
    let title: String
    let details: [String]
    var isSnapshot = false

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .monospacedDigit()
                ForEach(details, id: \.self) { detail in
                    // In the row that is selected, a secondary style would be too faint a blue to read.
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(Color(uiColor: .secondaryLabel))
                }
            }
            Spacer()
            if isSnapshot {
                Image(systemName: "camera")
                    .foregroundStyle(.tint)
                    .accessibilityLabel("Snapshot")
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A version that gets a name.
private enum VersionNaming {
    case newSnapshot
    case version(NoteVersion)

    var title: String {
        switch self {
        case .newSnapshot:
            "Take Snapshot"
        case let .version(version):
            version.kind == .snapshot ? "Rename Snapshot" : "Keep as Snapshot"
        }
    }

    var confirmation: String {
        switch self {
        case .newSnapshot:
            "Take Snapshot"
        case let .version(version):
            version.kind == .snapshot ? "Rename" : "Keep"
        }
    }

    var currentName: String {
        switch self {
        case .newSnapshot:
            ""
        case let .version(version):
            version.name
        }
    }
}

private extension NoteVersion.Kind {
    /// Why there is a version, unless that goes without saying.
    var reason: String? {
        switch self {
        case .snapshot, .automatic:
            nil
        case .beforeBigChange:
            "Before a big change"
        case .beforeImport:
            "Before an import"
        case .beforeRestore:
            "Before restoring"
        }
    }
}

private func versionName(_ version: NoteVersion) -> String {
    version.name.isEmpty ? "Snapshot" : version.name
}

/// The day and the time of a version, such as “Today at 9:41”.
private func versionTime(_ version: NoteVersion, in context: Formatter.Context = .standalone) -> String {
    let formatter = DateFormatter()
    formatter.dateStyle = .medium
    formatter.timeStyle = .short
    formatter.doesRelativeDateFormatting = true
    formatter.formattingContext = context
    return formatter.string(from: version.date)
}

/// The name of a day, such as “Today” or “Thursday, 17 December”.
private func dayTitle(_ day: Date, calendar: Calendar = .current) -> String {
    if calendar.isDateInToday(day) || calendar.isDateInYesterday(day) {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.doesRelativeDateFormatting = true
        return formatter.string(from: day)
    }
    let style = Date.FormatStyle.dateTime.weekday(.wide).day().month(.wide)
    return day.formatted(calendar.isDate(day, equalTo: Date(), toGranularity: .year) ? style : style.year())
}

private func isPresented<Value: Sendable>(_ value: Binding<Value?>) -> Binding<Bool> {
    Binding(
        get: { value.wrappedValue != nil },
        set: { isPresented in
            if !isPresented {
                value.wrappedValue = nil
            }
        }
    )
}
