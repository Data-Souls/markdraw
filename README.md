# Markdraw

Markdraw is a native iPad proof of concept for one local, autosaved note. A note has an editable title and an ordered sequence of Markdown and sketch blocks. A new installation starts with an “Untitled Note,” one empty Markdown block, and one empty sketch block.

Markdown blocks can switch independently between source editing and a native GitHub-Flavored Markdown preview. Sketch blocks show read-only 4:3 thumbnails and open a full-screen PencilKit workspace for Apple Pencil drawing. Blocks can be added, moved up or down, and deleted with confirmation.

The app supports iPadOS 18 and later. It does not impose an Apple Silicon runtime gate, but the physical acceptance target is an M-series iPad with a compatible Apple Pencil. The repository development baseline is Xcode 26.6 with the iPadOS 26.5 platform and simulator runtime.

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

Preview selection is interface state rather than document data, so Markdown blocks reopen in Edit mode after the app launches or a note is imported.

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

The active note is a versioned binary property-list archive stored at:

```text
Application Support/Markdraw/Current.markdrawnote
```

Every title, Markdown, block-order, and sketch change schedules an atomic autosave after a 500 ms debounce. Saves are serialized and revision-checked so an older snapshot cannot overwrite a newer one. The note is saved immediately from the Save action, Command-S, accepted note imports, sketch Save, and whenever the scene leaves the active state.

If `Current.markdrawnote` is unreadable, Markdraw moves it to a timestamped `Current.recovered-…markdrawnote` backup, creates a fresh starter note, and reports the recovery filename in the interface. If no note archive exists but a valid legacy `Current.markdraw` drawing does, Markdraw places that drawing in the starter sketch block and leaves the legacy file untouched.

Note archives are validated before use. The current schema version, unique block identifiers, and each sketch’s native PencilKit data must be valid. A failed note or drawing import reports an error without applying the imported content.

Markdraw registers two editable file formats:

- `.markdrawnote` contains the entire note, including Markdown source and native PencilKit data. Export uses a sanitized form of the note title as the filename. Import always asks whether to replace the current note or append the imported blocks. Append retains the current title and regenerates block identifiers.
- `.markdraw` contains one native PencilKit drawing. Opening or importing one from the note page appends it as a new sketch block. Importing one inside the sketch editor replaces that selected sketch.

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

- macOS capable of running Xcode 26.6
- Full Xcode 26.6, not only the Command Line Tools
- iPadOS 26.5 platform and simulator runtime installed through Xcode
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

The check verifies Xcode 26.6, first-launch components, the iOS 26.5 SDK and Simulator runtime, an available iPad Pro 13-inch (M5) simulator running iOS 26.5, and XcodeGen. Signing and a paired device are checked separately because they are required only for physical testing:

```sh
./scripts/check-environment.sh --require-device
```

## Generate, build, and test

The Makefile exposes the standard workflow:

```sh
make check
make generate
make build
make test
make open
```

`make build` and `make test` regenerate `Markdraw.xcodeproj` and target the pinned iPad Pro 13-inch (M5) simulator on iOS 26.5. Both `Markdraw.xcodeproj/` and `Markdraw/Info.plist` are ignored XcodeGen outputs; make changes in `project.yml` and regenerate them. The equivalent direct commands are:

```sh
xcodegen generate

xcodebuild \
  -project Markdraw.xcodeproj \
  -scheme Markdraw \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5),OS=26.5' \
  build

xcodebuild \
  -project Markdraw.xcodeproj \
  -scheme Markdraw \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5),OS=26.5' \
  test
```

If the destination is missing, install the iOS 26.5 runtime and add the named simulator in Xcode. Confirm available destinations with:

```sh
xcrun simctl list devices available
```

The retained 40-test POC suite covers note reducers, archive validation and persistence, autosave revision ordering, migration and recovery, Markdown presentation, PencilKit integration, drawing persistence, and the primary note-page UI flows. The bundle identifier is `com.gustavoalmeida.markdraw`.

## Architecture

Markdraw keeps serializable note state functional and isolates framework-owned reference types at the UI and persistence boundaries:

- `MarkdrawApp` creates a `NoteSession`, presents `NotePageView`, and flushes the note when the scene leaves the active state.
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
