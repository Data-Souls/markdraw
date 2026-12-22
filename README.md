# Markdraw

Markdraw is a native iPad proof of concept for local, autosaved notes kept in folders. A note has an editable title and an ordered sequence of Markdown and sketch blocks. A new installation starts with an “Untitled Note” that has one empty Markdown block and one empty sketch block.

Markdown blocks can switch independently between source editing and a native GitHub-Flavored Markdown preview. Sketch blocks show read-only 4:3 thumbnails and open a full-screen PencilKit workspace for Apple Pencil drawing. Blocks can be added, moved up or down, and deleted with confirmation.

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
- Ordered Markdown and sketch blocks
- Per-block move-up, move-down, and delete actions
- Independent Edit and Preview modes for every Markdown block
- Read-only sketch previews that open the drawing workspace full-screen
- Note-level Save, Import, and Export actions
- Command-S support for an immediate note save

Markdown previews support headings, paragraphs, emphasis, strong text, strikethrough, links and autolinks, inline and fenced code, ordered and unordered lists, task lists, block quotes, tables, thematic breaks, and soft and hard line breaks. Task-list checkboxes are presentation-only and are changed by editing the Markdown source. Raw HTML is displayed literally. Images are represented by accessible alt-text and source-link placeholders; Markdraw does not fetch remote images.

Preview selection is interface state rather than document data, so Markdown blocks are in Edit mode whenever a note opens.

## Sketch workspace

Opening a sketch presents the existing PencilKit workspace full-screen. It includes:

- Pen, marker, eraser, and the system PencilKit tool picker
- Pencil-only or any-input drawing policy
- Pan and zoom
- Session-scoped undo and redo
- Clear with confirmation
- Explicit sketch Save
- Editable `.markdraw` import and export
- Transparent PNG export
- Apple Pencil hover, double-tap, squeeze, and input diagnostics where supported

Completed strokes and programmatic drawing changes, including undo, redo, clear, and import, update the sketch block and enter the note autosave flow. Tapping Done returns to the same note and retains the drawing. Reopening the sketch starts a new drawing undo history while preserving its current PencilKit data.

Inside the sketch editor, importing a valid `.markdraw` file replaces the selected sketch and participates in that editing session’s undo history. Export shares both `Markdraw.markdraw`, which retains editable PencilKit strokes, and `Markdraw.png`, which is a transparent raster rendering. PNG is export-only and cannot be imported as editable drawing data.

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

Every title, Markdown, block-order, and sketch change schedules an atomic autosave after a 500 ms debounce. Saves are serialized and revision-checked so an older snapshot cannot overwrite a newer one, and they never overlap with a rename, a move, or a delete. The note is saved immediately from the Save action, Command-S, accepted note imports, sketch Save, before another note opens, and whenever the scene leaves the active state. If a note cannot be saved, it stays open with its changes and Markdraw reports the reason.

Deleting asks for confirmation and then moves the file or folder to the system trash. **Recently Deleted** in the Files app can put it back where it was.

Earlier versions kept a single note at `Application Support/Markdraw/Current.markdrawnote`. The first launch with a library moves that note into it. If it is unreadable, Markdraw keeps it as a timestamped `Current.recovered-…markdrawnote` backup in the same place, creates a fresh starter note, and reports the recovery filename in the interface. If there is no such note but a valid legacy `Current.markdraw` drawing exists, Markdraw places that drawing in the starter sketch block and leaves the legacy file untouched.

Note archives are validated before use. The current schema version, unique block identifiers, and each sketch’s native PencilKit data must be valid. A failed note or drawing import reports an error without applying the imported content.

Markdraw registers two editable file formats:

- `.markdrawnote` contains the entire note, including Markdown source and native PencilKit data. Export uses a sanitized form of the note title as the filename. Opening one of the library’s own notes, such as from the Files app, opens it in place. Opening any other one adds it to the library as a new note. Import on the note page asks whether to add it as a new note, append its blocks, or replace the current note. Append retains the current title and regenerates block identifiers.
- `.markdraw` contains one native PencilKit drawing. Opening one, or importing it on the note page, appends it to the open note as a new sketch block. With no note open, it becomes a new note. Importing one inside the sketch editor replaces that selected sketch.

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

The test suite covers note reducers, archive validation and persistence, library folder and file operations, switching, renaming, moving, and deleting notes, autosave revision ordering, migration and recovery, Markdown presentation, structured diagnostics, PencilKit integration, drawing persistence, and the primary library and note-page UI flows. UI tests use a new, temporary library for every launch. The bundle identifier is `com.gustavoalmeida.markdraw`.

## Logging and test diagnostics

Markdraw writes privacy-safe Apple Unified Logging events under subsystem `com.gustavoalmeida.markdraw`. The fixed categories are `lifecycle`, `note`, `persistence`, `file-transfer`, `canvas`, and `pencil`. Debug transitions, normal operations, important lifecycle or persistence outcomes, caught failures, and invariant failures use progressively stronger unified-log levels. Markdraw does not write a custom log file, send telemetry, or provide an in-app log export.

Every launch has a public diagnostic run ID so one interaction can be followed across categories. The app generates an ID by default. UI tests pass a stable ID based on the test name, and a manual launch can pass `--diagnostic-run-id VALUE`. Error type, domain, and code are public diagnostic fields; localized error text remains private. Note titles, Markdown source, drawing bytes, file and folder names, absolute URLs, and raw note identifiers are never public log fields.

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
- `NoteDocument`, `NoteBlock`, `NoteAction`, and `reduceNote` define the value model and pure note transitions. Markdown preview selection remains transient SwiftUI state.
- `NoteSession` coordinates reducer actions and the 500 ms autosave debounce. `NoteArchiveWriter` serializes atomic archive writes and rejects stale revisions.
- `MarkdownPresentation` converts swift-markdown’s syntax tree into renderer-independent value types. `MarkdownPresentationView` renders those values with native SwiftUI views.
- `SketchBlockPreview` renders PencilKit thumbnails. `SketchEditorHost` presents `CanvasScreen` and connects drawing changes back to the selected note block.
- `PencilCanvas` bridges SwiftUI to `PKCanvasView`; `PencilCanvasController` owns the live canvas, drawing tools, and session undo history.
- Canvas telemetry converts Pencil, touch, and pointer input into `StylusSample` values. Pure normalization and brush-dynamics functions remain independent of direct `UITouch` access.
- `PencilDiagnosticsPanel` exposes the latest input source, pressure, orientation data, hover state, and double-tap and squeeze counts when the operating system provides them.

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

The Simulator is the fast feedback environment for note editing, Markdown preview, block operations, archive workflows, layout, accessibility labels, and generic PencilKit strokes. Turn on **Any input** in the sketch editor to draw with a mouse or trackpad. Use it to exercise drawing state, pan and zoom, tools, undo and redo, clear confirmation, and synthetic pointer input before physical-device acceptance.

The Simulator does not emulate Apple Pencil hardware or prove that iPadOS delivers real Pencil telemetry and gestures. Complete the [Apple Pencil physical acceptance matrix](docs/apple-pencil-test-matrix.md) on a compatible M-series iPad for:

- Pressure, tilt, azimuth, and barrel roll where supported
- Hover previews
- Double tap, squeeze, and Pencil haptics where supported
- Palm rejection and Pencil-versus-finger drawing policy
- Scribble in the note title and Markdown editors
- Full-screen sketch transitions and note/sketch file workflows
- Latency, thermal behavior, and prolonged drawing stability

Require each Pencil feature only when the recorded iPad, Apple Pencil generation, iPadOS version, and settings support it. Record unsupported features as N/A with capability evidence; Simulator results are never physical Apple Pencil acceptance evidence.
