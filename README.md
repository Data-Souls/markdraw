# Markdraw

Markdraw is a native iPad proof of concept for local, autosaved notes kept in folders. A note is a single page on which Markdown and Apple Pencil ink live together: you type the text, draw over it or next to it, and the ink stays with the text it belongs to. A new installation starts with an empty “Untitled Note”.

Markdown is formatted while you type it, so there is no separate preview, and PencilKit draws right on the page, so there is no separate sketch editor.

The app supports iPadOS 18 and later. It does not impose an Apple Silicon runtime gate, but the physical acceptance target is an M-series iPad with a compatible Apple Pencil. The repository development baseline is Xcode 27.3 with the iPadOS 27.3 platform and the iPadOS 26.5 simulator runtime.

## Library

The sidebar lists every note in its folder, and folders can hold other folders. It provides:

- New Note (Command-N), which adds a note next to the open one
- New Folder (Shift-Command-N)
- Rename, Move To, and Delete on every folder and note, by touching and holding it
- New Note and New Folder inside a folder, from the same menu
- Pull to refresh

A note’s title and its file name follow each other. Changing the title renames the file, and renaming the file, in the sidebar or in the Files app, changes the title. When a name is already taken in the same folder, the newer item gets a number, so nothing is ever replaced.

Markdraw reopens the note that was open last. Search, tags, sorting options, and drag and drop are not part of this version.

## Note page

The note page provides:

- An editable note title
- GitHub-Flavored Markdown that looks formatted and stays editable
- Drawing over, next to, and below the text
- One undo history for text and ink
- A history of earlier versions and snapshots, which goes back to any of them
- Pan, and zoom of up to 400 %
- Save, Import, Export Note, Export Drawing, and Erase Drawing
- Command-S to save immediately, Command-Z to undo, and Shift-Command-Z to redo

The page always has the same width and text size, and the text doesn’t follow the system’s text size. Ink is only in the right place for as long as the text is laid out the same way. In a narrow window the whole page is scaled down to fit, and zooming in makes everything larger.

### Text

Headings, emphasis, strong text, strikethrough, links and autolinks, inline and fenced code, ordered and unordered lists, task lists, block quotes, tables, and thematic breaks are formatted as you type them. The characters at the start of a line that make up its formatting, such as a heading’s number signs, only show while the caret is on that line. The ones within a line, such as the asterisks around a word, are always there but dimmed. Neither of them ever moves the text, which would leave the ink around it behind.

- Tapping a task’s checkbox checks or unchecks it in the Markdown source.
- Tapping below the text continues at its end. If there is a drawing in between, the text continues below the drawing.
- **Open Link** is in the menu for the caret or the selection in a link.
- Raw HTML is displayed literally. An image is displayed as its alternative text and its address; Markdraw does not fetch remote images.

### Drawing

The bar at the bottom of the page has these tools:

- **Text** types, and turns handwriting on the lines of text into text with Scribble
- **Pen**, **Marker**, and **Eraser** draw and erase
- **More tools** opens and closes the system PencilKit tool picker, with more pens, colors, the lasso, and the ruler
- **Draw with any input** lets fingers, a mouse, and a trackpad draw, and not only the Pencil
- **Undo** and **Redo**

The tool picker opens by itself when something has been drawn, and leaves its place to the keyboard when text is edited. Once it is closed with **More tools**, drawing leaves it closed until it is opened again or another note opens. Pen, Marker, and Eraser are the ones from the tool picker, with the color and the width that were last chosen there. While the tool picker is open, the bar leaves them out.

While only the Pencil draws, fingers keep scrolling the page and placing the caret, so writing and drawing need no switch in between. When any input draws, typing needs the Text tool, and two fingers scroll. Double-tap and squeeze do what is chosen for them in the iPad’s Apple Pencil settings, and a ring shows where a hovering Pencil would touch the page. Pencil Diagnostics in the note’s menu shows what the Pencil reports, where supported.

Every stroke belongs to a line of text: the one it is drawn on, or the one of the handwriting or sketch right next to it, or else the one at its height. When the text above that line gets longer or shorter, or the line is dragged to another place, the ink moves along with it. Ink above all text stays where it is, and ink below all text moves with the text’s end.

Export Drawing shares both `Markdraw.markdraw`, which retains editable PencilKit strokes, and `Markdraw.png`, which is a transparent raster rendering. PNG is export-only and cannot be imported as editable drawing data.

### History

**History** shows the title, the text, and the ink the way they were at another time. Drag the timeline below the page, go from version to version with its arrows or the arrow keys, or choose a version from the list. Blue bars in the margin mark what is new compared with the version before, and red bars mark where something is gone.

- Markdraw keeps versions by itself: how the note was at the end of every minute in which it was changed, and how it was before a change that removes most of the text or the ink.
- **Take Snapshot**, in the note’s menu and in the history, keeps the note the way it is now, with a name or without one. **Keep as Snapshot** does that with an earlier version.
- **Restore** brings an earlier version back. The note as it was until then becomes a version as well, so nothing is lost, and Undo takes back what happened to the page.
- **Open as New Note** makes another note out of a version and leaves the open one alone.

The older versions get, the fewer of them stay: one for every minute of the last hour, for every ten minutes of the last day, for every hour of the last week, for every day of the last 30 days, and for every week before that. The ones from before a big change, an import, or a restore stay for 30 days. The versions of one note can take up 30 MB before they get further apart than that. Snapshots don’t count towards it and stay until you delete them.

## Persistence, recovery, and file workflows

Every note is a file, a versioned binary property-list archive, and every folder is a real folder. There is no separate index:

```text
Documents/Notes/
  Groceries.markdrawnote
  Work/
    Roadmap.markdrawnote
    Clients/
      Kickoff.markdrawnote
```

The Files app shows the same folders under **On My iPad > Markdraw > Notes**. Changes made there appear when Markdraw becomes active again or the sidebar is refreshed. Markdraw does not coordinate file access with other apps, so avoid renaming or moving the open note in Files while editing it.

Every change to the title, the text, or the ink schedules an atomic autosave after a 500 ms debounce. Saves are serialized and revision-checked so an older revision cannot overwrite a newer one, and they never overlap with a rename, a move, or a delete. The note is saved immediately from the Save action, Command-S, accepted note imports, before another note opens, and whenever the scene leaves the active state. If a note cannot be saved, it stays open with its changes and Markdraw reports the reason.

Deleting asks for confirmation and then moves the file or folder to the system trash. **Recently Deleted** in the Files app can put it back where it was.

Every version in the history is a complete note archive. They are not among the notes in the Files app, but in a place of their own, with a folder for every note:

```text
Application Support/Markdraw/Versions/
  Places.plist
  <note ID>/
    Versions.plist
    <version ID>.markdrawnote
```

Versions stay with their note when it is renamed or moved, in Markdraw or in Files. A copy of a note starts with a history of its own. The versions of a deleted note stay for 30 days, for as long as Recently Deleted can bring the note back. An exported note does not contain its history. If a version cannot be kept, changes to the note are still saved, but restoring a version or replacing the note with an imported one reports an error and leaves the note as it is.

Earlier versions of Markdraw kept a single note at `Application Support/Markdraw/Current.markdrawnote`. The first launch with a library moves that note into it. If it is unreadable, Markdraw keeps it as a timestamped `Current.recovered-…markdrawnote` backup in the same place, creates a fresh starter note, and reports the recovery filename in the interface. If there is no such note but a valid legacy `Current.markdraw` drawing exists, Markdraw places that drawing on the starter note’s page and leaves the legacy file untouched.

Note archives are validated before use. The schema version must be a known one, and the native PencilKit data must be valid. A failed note or drawing import reports an error without applying the imported content.

Notes used to be a list of separate Markdown and sketch blocks. Such a note, which has schema version 1, opens as one page with its blocks below each other, in the same order and with enough blank lines for each sketch. Opening it leaves its file alone; the first change saves it with schema version 2, which earlier versions of Markdraw can’t open.

Markdraw registers two editable file formats:

- `.markdrawnote` contains the entire note, including Markdown source and native PencilKit data. Export uses a sanitized form of the note title as the filename. Opening one of the library’s own notes, such as from the Files app, opens it in place. Opening any other one adds it to the library as a new note. Import on the note page asks whether to add it as a new note, add its page to the end of the current one, or replace the current note. Adding it to the current page retains the current title.
- `.markdraw` contains one native PencilKit drawing. Opening one, or importing it on the note page, adds it to the end of the open note’s page. With no note open, it becomes a new note.

Undo takes back whatever an import did to the page.

## Markdown dependency

Markdown parsing uses [swift-markdown](https://github.com/swiftlang/swift-markdown), pinned exactly to version `0.8.0` in `project.yml`:

```yaml
packages:
  SwiftMarkdown:
    url: https://github.com/swiftlang/swift-markdown.git
    exactVersion: 0.8.0
```

`project.yml` is the project source of truth. XcodeGen adds the package product named `Markdown` to the app target; do not edit generated files to change dependencies.

## Prerequisites

- macOS capable of running Xcode 27.3
- Full Xcode 27.3, not only the Command Line Tools
- iPadOS 27.3 platform and iPadOS 26.5 simulator runtime installed through Xcode
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)
- An Apple Account in Xcode for physical-device signing
- A compatible M-series iPad and Apple Pencil for the [physical acceptance matrix](docs/apple-pencil-test-matrix.md)

Select Xcode, complete its first-launch setup, and install XcodeGen:

```sh
sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer
sudo xcodebuild -runFirstLaunch
brew install xcodegen
```

Install the iPadOS 26.5 runtime from **Xcode > Settings > Components** if it is not already present. Then run the repository check:

```sh
./scripts/check-environment.sh
```

The check verifies Xcode 27.3, first-launch components, the iOS 27.3 SDK, the iOS 26.5 Simulator runtime, an available iPad Pro 13-inch (M5) simulator running iOS 26.5, and XcodeGen. Signing and a paired physical iPad are checked separately because they are required only for physical testing:

```sh
./scripts/check-environment.sh --require-device
```

Pass `--verbose` to either check when a probe fails. Verbose mode prints only failing probe diagnostics, masks user paths, email addresses, device identifiers, signing fingerprints, and common credential fields, and limits the amount of captured output. Unknown arguments are rejected. The equivalent Make target for the Simulator check is:

```sh
make check-verbose
```

## Generate, build, and test

The Makefile exposes the standard workflow:

```sh
make check
make check-verbose
make generate
make build
make test
make logs
make logs-history
make open
```

`make build` and `make test` regenerate `Markdraw.xcodeproj` and target the pinned iPad Pro 13-inch (M5) simulator on iOS 26.5. Each test run prints its artifact path and writes a timestamped, ignored result bundle under `DerivedData/TestResults/`. Xcode collects expanded diagnostics only for failing tests. Both `Markdraw.xcodeproj/` and `Markdraw/Info.plist` are ignored XcodeGen outputs; make changes in `project.yml` and regenerate them. The equivalent direct commands are:

```sh
xcodegen generate
mkdir -p DerivedData/TestResults
result_bundle="DerivedData/TestResults/Markdraw-$(date +%Y%m%d-%H%M%S).xcresult"

xcodebuild \
  -project Markdraw.xcodeproj \
  -scheme Markdraw \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5),OS=26.5' \
  build

xcodebuild \
  -project Markdraw.xcodeproj \
  -scheme Markdraw \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5),OS=26.5' \
  -resultBundlePath "$result_bundle" \
  -collect-test-diagnostics on-failure \
  test
```

If the destination is missing, install the iOS 26.5 runtime and add the named simulator in Xcode. Confirm available destinations with:

```sh
xcrun simctl list devices available
```

The test suite covers note reducers, archive validation and persistence, library folder and file operations, switching, renaming, moving, and deleting notes, autosave revision ordering, migration and recovery, Markdown formatting and layout, ink that follows its text, the shared undo history, structured diagnostics, PencilKit integration, drawing persistence, keeping, comparing, thinning out, and restoring versions, and the primary library, note-page, and history UI flows. UI tests use a new, temporary library for every launch. The bundle identifier is `com.gustavoalmeida.markdraw`.

## Logging and test diagnostics

Markdraw writes privacy-safe Apple Unified Logging events under subsystem `com.gustavoalmeida.markdraw`. The fixed categories are `lifecycle`, `note`, `persistence`, `file-transfer`, `canvas`, and `pencil`. Debug transitions, normal operations, important lifecycle or persistence outcomes, caught failures, and invariant failures use progressively stronger unified-log levels. Markdraw does not write a custom log file, send telemetry, or provide an in-app log export.

Every launch has a public diagnostic run ID so one interaction can be followed across categories. The app generates an ID by default. UI tests pass a stable ID based on the test name, and a manual launch can pass `--diagnostic-run-id VALUE`. Error type, domain, and code are public diagnostic fields; localized error text remains private. Note titles, Markdown source, drawing bytes, names of files, folders, and snapshots, absolute URLs, and raw note identifiers are never public log fields.

With the pinned Simulator booted, stream current events or inspect recent history with:

```sh
make logs
make logs-history
make logs-history LOG_HISTORY=30m
```

`make logs` includes debug events until interrupted. `make logs-history` defaults to the previous hour. Xcode shows the same events in its debug console, and Console can stream a paired iPad after filtering for the subsystem. Unified Logging retention is controlled by the operating system, so capture the relevant interval during physical-device acceptance instead of relying on indefinite history.

Per-sample Pencil logging is intentionally disabled in the generated Run scheme. Enable the `--log-pencil-samples` argument in **Product > Scheme > Edit Scheme > Run > Arguments** only for a focused reproduction. Normal runs emit interaction summaries without coordinates; opt-in sample events are high volume and keep coordinates private. The flag does not make Simulator input valid evidence for physical Apple Pencil delivery.

Inspect a test result bundle and export its retained failure attachments with:

```sh
xcrun xcresulttool get test-results summary \
  --path DerivedData/TestResults/Markdraw-YYYYMMDD-HHMMSS.xcresult

xcrun xcresulttool export attachments \
  --path DerivedData/TestResults/Markdraw-YYYYMMDD-HHMMSS.xcresult \
  --output-path /tmp/markdraw-test-attachments \
  --only-failures

xcrun xcresulttool export diagnostics \
  --path DerivedData/TestResults/Markdraw-YYYYMMDD-HHMMSS.xcresult \
  --output-path /tmp/markdraw-test-diagnostics
```

Diagnostic-aware tests retain redacted structured event traces and persistence manifests when they fail. UI tests group actions into named activities and retain a screenshot, the application hierarchy, and their diagnostic run ID on failure. These artifacts stay inside the `.xcresult` bundle until explicitly exported and are ready for later CI artifact collection without choosing a CI provider now.

## Architecture

Markdraw keeps serializable note state functional and isolates framework-owned reference types at the UI and persistence boundaries:

- `MarkdrawApp` creates a `NoteWorkspace`, presents `LibraryView`, saves the open note when the scene leaves the active state, and refreshes the library when it returns.
- `NoteLibrary` is a value that maps `LibraryPath` locations to files below one root folder and performs every folder and note operation on them. `LibraryFolder` and `LibraryNote` describe what is on disk.
- `NoteWorkspace` holds the library contents and the open note. It runs saves and library changes one at a time, so a save always goes to the file’s current location.
- `LibrarySidebar` shows the folders and notes, and `LibraryView` pairs it with `NotePageView`.
- `DiagnosticEvent` values pass through a pure descriptor mapping before a closure-backed `DiagnosticsSink` writes to fixed Apple `Logger` categories. Tests inject isolated sinks without reading the operating system log store.
- `NoteDocument`, `NotePage`, `NoteAction`, and `reduceNote` define the value model and pure note transitions. A page is its Markdown source plus a `NoteInk`, which is the PencilKit drawing and an `InkAnchor` for each of its strokes.
- `NoteSession` coordinates reducer actions and the 500 ms autosave debounce. `NoteArchiveWriter` serializes atomic archive writes and rejects stale revisions.
- `NotePageBuilder` puts pages together from text and drawings, for imports and for `NoteArchiveVersion1`, which reads notes that consist of blocks.
- `MarkdownOutline` uses swift-markdown to describe what each line of the source is, without changing the source. `PageStyler` turns that into fonts, colors, and paragraph metrics, and `pageDecorations` into the shapes behind the text, such as checkboxes and code backgrounds.
- `PageCanvasView` is a `PKCanvasView` with a sheet below its ink. The sheet holds the title, a `PageTextView` based on TextKit 2, and the decorations. The canvas scrolls and zooms all of them together, and has the text view draw only the text around the window, which keeps long notes fast.
- `PageController` runs the page. After every change it formats and lays out the text, lets `PageInk` move the strokes along with their lines, records one step in `PageHistory`, and hands the page to the `NoteSession`.
- `PageToolbox` decides which tool is selected, whether a touch draws, types, or scrolls, and when the system’s tool picker is open. `PageToolBar` shows it.
- `NoteVersionStore` keeps versions of the notes on disk. Before `NoteWorkspace` saves a change, `reasonToKeep` decides whether the note in the file should stay as a version, and `thinnedVersions` which of the older ones are still needed.
- `VersionBrowser` goes through the versions of the open note and reads the selected one. `PageChanges` compares it with the version before, `PagePreview` shows it on a `PageCanvasView` that can’t be edited, and `VersionHistoryView` puts the page, the timeline, and the list together.
- `PencilTelemetry` converts Pencil, touch, and pointer input into `StylusSample` values. Pure normalization and brush-dynamics functions remain independent of direct `UITouch` access.
- `PencilDiagnosticsPanel` exposes the latest input source, pressure, orientation data, hover state, and how often double-tap and squeeze were used and what is set for them, when the operating system provides them.

The implementation favors functions and value types. Observable objects and UIKit adapters remain limited to session lifecycle, PencilKit, and system presentation responsibilities.

## Personal-team signing and device pairing

A free Personal Team is sufficient to run Markdraw on your own iPad. Signing remains local to each developer: `project.yml` intentionally does not set `DEVELOPMENT_TEAM`. Free provisioning is temporary, so the app may need to be rebuilt and signed again after the profile expires.

1. In **Xcode > Settings > Accounts**, add an Apple Account and select its Personal Team.
2. Connect the unlocked iPad by USB, accept **Trust This Computer** on both devices, and leave it connected for the first pairing.
3. On the iPad, enable **Settings > Privacy & Security > Developer Mode**, restart when prompted, and confirm Developer Mode after restart.
4. In **Xcode > Window > Devices and Simulators**, wait until the iPad is paired and device-support preparation completes.
5. Open the Markdraw target’s **Signing & Capabilities** and choose the Personal Team; automatic signing is enabled. If the bundle identifier belongs to another team, set a unique `PRODUCT_BUNDLE_IDENTIFIER` in `project.yml`, regenerate the project, and select the team again.
6. Select the paired iPad as the run destination and run the `Markdraw` scheme.

Repeat the device build whenever the provisioning profile expires. TestFlight and App Store distribution are outside this POC.

## Simulator and physical acceptance

The Simulator is the fast feedback environment for note editing, Markdown formatting, ink that follows its text, archive workflows, the history, layout, accessibility labels, and generic PencilKit strokes. **Draw with any input** is on there from the start, so a mouse or trackpad draws as soon as a drawing tool is selected. Use it to exercise drawing state, pan and zoom, tools, undo and redo, erase confirmation, and synthetic pointer input before physical-device acceptance.

The Simulator does not emulate Apple Pencil hardware or prove that iPadOS delivers real Pencil telemetry and gestures. Complete the [Apple Pencil physical acceptance matrix](docs/apple-pencil-test-matrix.md) on a compatible M-series iPad for:

- Pressure, tilt, azimuth, and barrel roll where supported
- Hover previews
- Double tap, squeeze, and Pencil haptics where supported
- Palm rejection and Pencil-versus-finger drawing policy
- Scribble in the note title and the text
- Writing with the Pencil and typing in turn, without switching tools
- Note and drawing file workflows
- Latency, thermal behavior, and prolonged drawing stability

Require each Pencil feature only when the recorded iPad, Apple Pencil generation, iPadOS version, and settings support it. Record unsupported features as N/A with capability evidence; Simulator results are never physical Apple Pencil acceptance evidence.
