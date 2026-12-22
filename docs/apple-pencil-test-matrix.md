# Apple Pencil Physical Acceptance Matrix

Use this entire matrix on a physical M-series iPad before declaring Markdraw’s Apple Pencil support complete. The Simulator is useful for note-page, Markdown, archive, and generic PencilKit checks, but it is not valid evidence for any physical-acceptance row below.

Labels in the **Capability gate** column determine whether a row applies to the recorded iPad and Apple Pencil combination. **Always** means run the row on every physical test combination.

For every test row, check exactly one result:

- **Pass** when the expected behavior is observed on supported hardware.
- **Fail** when the feature is supported by the recorded hardware but the expected behavior is not observed.
- **N/A** only when the capability inventory proves that the iPad, Pencil generation, iPadOS version, language, settings, or current Markdraw interface does not support the feature.

An absent event is not automatically N/A. Confirm hardware capability first using Apple’s current [Apple Pencil compatibility](https://support.apple.com/en-us/108937) and model specification pages.

## Test run record

- [ ] Tester name recorded:
- [ ] Date and local time recorded:
- [ ] Markdraw commit and build recorded:
- [ ] iPad marketing name and model number recorded:
- [ ] iPadOS version recorded:
- [ ] Apple Pencil generation recorded:
- [ ] Apple Pencil firmware recorded when visible:
- [ ] Scribble language and keyboard languages recorded:
- [ ] Connection mode recorded: USB / paired wireless
- [ ] Display refresh-rate mode recorded:
- [ ] Screen protector and case recorded:
- [ ] Accessibility settings that can affect input recorded:
- [ ] Diagnostic run ID recorded:
- [ ] Unified-log capture start and end time, including time zone, recorded:
- [ ] `--log-pencil-samples` state recorded: enabled / disabled
- [ ] Unified-log archive or exported log location recorded:
- [ ] Screen recording, screenshots, logs, exported files, and notes stored at:

## Capability gates

Complete this inventory before running the matrix. Check exactly one box in each row and link the source used to decide N/A.

| Capability | Supported | Not supported / N/A | Capability evidence |
| --- | :---: | :---: | --- |
| Basic Pencil input | ☐ | ☐ | |
| Pressure | ☐ | ☐ | |
| Tilt and azimuth | ☐ | ☐ | |
| Barrel roll | ☐ | ☐ | |
| Hover | ☐ | ☐ | |
| Double tap | ☐ | ☐ | |
| Squeeze | ☐ | ☐ | |
| Pencil haptics | ☐ | ☐ | |
| Scribble | ☐ | ☐ | |

Useful gates:

- Pressure is N/A for an Apple Pencil model whose specification does not include pressure sensitivity.
- Barrel roll, squeeze, and Pencil haptics require hardware that explicitly advertises those capabilities.
- Hover depends on the iPad and Pencil pairing, not only on the Pencil generation.
- Double tap applies only when the Pencil model advertises it and the action is enabled in iPad settings.
- Scribble depends on a supported iPad, Pencil, iPadOS version, language, and settings. This Markdraw build provides an editable note title and editable Markdown blocks, so Scribble rows are required whenever that capability gate is supported; they cannot be marked N/A for lack of an app text surface.

## Compatibility and setup

| Test | Capability gate | Pass | Fail | N/A | Evidence and notes |
| --- | --- | :---: | :---: | :---: | --- |
| Pencil pairs or connects without repeated disconnects | Always | ☐ | ☐ | ☐ | |
| iPad reports the Pencil and its battery status | Always | ☐ | ☐ | ☐ | |
| Markdraw installs, launches to the note page, and remains foreground-stable | Always | ☐ | ☐ | ☐ | |
| A fresh installation shows “Untitled Note” with one Markdown block followed by one sketch block | Always | ☐ | ☐ | ☐ | |
| The first Pencil contact in the full-screen sketch editor produces a stroke without extra setup inside the app | Basic Pencil input | ☐ | ☐ | ☐ | |
| Disconnecting and reconnecting the Pencil restores drawing without relaunching Markdraw | Basic Pencil input | ☐ | ☐ | ☐ | |
| Portrait and both landscape orientations preserve the note title, block order, Markdown source, selected drawing tool, and sketch content | Always | ☐ | ☐ | ☐ | |

## Note, Markdown, and block behavior

| Test | Capability gate | Pass | Fail | N/A | Evidence and notes |
| --- | --- | :---: | :---: | :---: | --- |
| Editing the note title and Markdown source updates the visible note without dropping focus or Pencil text input | Always | ☐ | ☐ | ☐ | |
| Each Markdown block switches independently between Edit and Preview without changing its source | Always | ☐ | ☐ | ☐ | |
| Preview renders headings, emphasis, strong text, strikethrough, links, inline and fenced code, lists, task lists, block quotes, tables, thematic breaks, and line breaks legibly | Always | ☐ | ☐ | ☐ | |
| Raw HTML appears literally and image syntax produces an alt-text/source placeholder without fetching a remote image | Always | ☐ | ☐ | ☐ | |
| Add Markdown and Add Sketch append the requested block after the current ordered content | Always | ☐ | ☐ | ☐ | |
| Move Up and Move Down reorder only the selected block and are unavailable at their respective boundaries | Always | ☐ | ☐ | ☐ | |
| Delete requires confirmation; Cancel preserves the block and Delete removes only the selected block | Always | ☐ | ☐ | ☐ | |
| After changing the title, Markdown, block order, and a sketch, waiting for Autosaved, terminating, and relaunching restores the complete ordered note | Always | ☐ | ☐ | ☐ | |
| Editing and immediately backgrounding before the debounce interval still restores the latest note after relaunch | Always | ☐ | ☐ | ☐ | |
| The note-level Save action immediately persists the latest title, Markdown, block order, and sketch content | Always | ☐ | ☐ | ☐ | |
| Relaunched and imported Markdown blocks open in Edit mode while retaining their source | Always | ☐ | ☐ | ☐ | |

## Library, folders, and note files

| Test | Capability gate | Pass | Fail | N/A | Evidence and notes |
| --- | --- | :---: | :---: | :---: | --- |
| Updating from the single-note version opens the earlier note with its title, Markdown, block order, and sketches | Always | ☐ | ☐ | ☐ | |
| Notes and nested folders created in the sidebar appear under On My iPad > Markdraw > Notes in the Files app | Always | ☐ | ☐ | ☐ | |
| Switching between two notes immediately after drawing or typing keeps the latest content of both | Always | ☐ | ☐ | ☐ | |
| Changing a title with the keyboard and with Scribble renames the note in the sidebar without dropping focus | Always | ☐ | ☐ | ☐ | |
| Renaming or moving the open note, or a folder around it, keeps the note open and later edits in the same file | Always | ☐ | ☐ | ☐ | |
| Notes renamed, added, or removed in Files are up to date after returning to Markdraw | Always | ☐ | ☐ | ☐ | |
| A deleted note or folder can be recovered from Recently Deleted in Files | Always | ☐ | ☐ | ☐ | |
| The sidebar opens and closes in portrait, in landscape, and in a narrow window without losing the open note | Always | ☐ | ☐ | ☐ | |

## Full-screen sketch transitions and drawing behavior

| Test | Capability gate | Pass | Fail | N/A | Evidence and notes |
| --- | --- | :---: | :---: | :---: | --- |
| An empty sketch shows its prompt and opens the full-screen sketch editor from both the preview and Edit Drawing control | Always | ☐ | ☐ | ☐ | |
| Tapping Done returns to the same note, block position, title, and Markdown content | Always | ☐ | ☐ | ☐ | |
| A completed stroke updates the sketch preview after returning to the note page | Basic Pencil input | ☐ | ☐ | ☐ | |
| Reopening a sketch retains its drawing but starts with no undo action from the previous editor session | Always | ☐ | ☐ | ☐ | |
| Slow lines, fast lines, dots, curves, and closed shapes render continuously | Basic Pencil input | ☐ | ☐ | ☐ | |
| Pen, marker, eraser, and system tool-picker changes affect the next stroke without mutating prior strokes | Basic Pencil input | ☐ | ☐ | ☐ | |
| Rapid tool changes do not drop, duplicate, or join strokes | Basic Pencil input | ☐ | ☐ | ☐ | |
| Undo and redo preserve stroke order across at least 20 mixed actions in one editor session | Basic Pencil input | ☐ | ☐ | ☐ | |
| Clear requires confirmation, updates the note, and can be undone in the same editor session | Basic Pencil input | ☐ | ☐ | ☐ | |
| Pan and zoom do not create accidental ink or move existing strokes | Basic Pencil input | ☐ | ☐ | ☐ | |
| Sketch Save immediately persists the current drawing and reports success | Always | ☐ | ☐ | ☐ | |

## Note and sketch file workflows

Retain every exported artifact with the test evidence. Use a note containing at least two Markdown blocks and two non-empty sketches so Replace and Append outcomes are unambiguous.

| Test | Capability gate | Pass | Fail | N/A | Evidence and notes |
| --- | --- | :---: | :---: | :---: | --- |
| Note export creates one title-derived `.markdrawnote` containing the complete ordered note | Always | ☐ | ☐ | ☐ | |
| Importing that `.markdrawnote` with Replace restores its title, Markdown, block order, and editable sketches | Always | ☐ | ☐ | ☐ | |
| Importing that `.markdrawnote` with Append keeps the current title and appends every imported block in order | Always | ☐ | ☐ | ☐ | |
| Importing that `.markdrawnote` as a new note, or opening it from another app, adds a note and leaves the current one unchanged | Always | ☐ | ☐ | ☐ | |
| Opening a valid standalone `.markdraw` from the note page appends one editable sketch block without replacing the note | Always | ☐ | ☐ | ☐ | |
| Importing a valid `.markdraw` inside the sketch editor replaces only that sketch and Undo restores the previous sketch in the same session | Always | ☐ | ☐ | ☐ | |
| Sketch export shares both an editable `Markdraw.markdraw` and a transparent `Markdraw.png` with complete drawing bounds | Always | ☐ | ☐ | ☐ | |
| Reimporting the exported `.markdraw` preserves editable stroke count and bounds | Always | ☐ | ☐ | ☐ | |
| Invalid or unsupported note and drawing files report failure without changing the current note | Always | ☐ | ☐ | ☐ | |

## Pencil telemetry and gestures

Use the diagnostics panel, a screen recording, and a Console stream filtered to subsystem `com.gustavoalmeida.markdraw` together. Match the public diagnostic run ID in the log to the test run record. For changing values, capture the neutral state and both extremes. Enable `--log-pencil-samples` only for a focused sample-level reproduction, keep coordinates private in exported logs, and return the flag to disabled after capture.

| Test | Capability gate | Pass | Fail | N/A | Evidence and notes |
| --- | --- | :---: | :---: | :---: | --- |
| Pencil contact is identified as Pencil rather than finger input | Basic Pencil input | ☐ | ☐ | ☐ | |
| Light, medium, and firm strokes produce monotonic pressure values and visibly distinct output where the active tool supports pressure | Pressure | ☐ | ☐ | ☐ | |
| A constant-pressure stroke does not show implausible pressure spikes or zero-value gaps | Pressure | ☐ | ☐ | ☐ | |
| Moving from upright to shallow angles changes altitude or tilt continuously | Tilt and azimuth | ☐ | ☐ | ☐ | |
| Rotating the Pencil around the contact point changes azimuth consistently | Tilt and azimuth | ☐ | ☐ | ☐ | |
| Rotating the barrel changes roll continuously and the enabled tool responds as designed | Barrel roll | ☐ | ☐ | ☐ | |
| Approaching without contact produces hover updates and leaving hover clears the preview state | Hover | ☐ | ☐ | ☐ | |
| Hover location and orientation remain aligned with the eventual contact point | Hover | ☐ | ☐ | ☐ | |
| Each configured double tap produces exactly one diagnostic event and the expected tool action | Double tap | ☐ | ☐ | ☐ | |
| Double tap does not trigger from ordinary drawing motion | Double tap | ☐ | ☐ | ☐ | |
| Each squeeze produces exactly one diagnostic event and the expected tool action | Squeeze | ☐ | ☐ | ☐ | |
| Squeeze cancellation does not leave a menu, tool, or event counter in an inconsistent state | Squeeze | ☐ | ☐ | ☐ | |
| Supported squeeze or interaction feedback produces one clear haptic without duplication | Pencil haptics | ☐ | ☐ | ☐ | |

## Palm rejection and input policy

Run these tests with the sketch editor’s **Any input** setting both disabled and enabled. Rest the palm naturally rather than hovering the hand above the display.

| Test | Capability gate | Pass | Fail | N/A | Evidence and notes |
| --- | --- | :---: | :---: | :---: | --- |
| Resting and moving the palm while drawing does not create marks | Basic Pencil input | ☐ | ☐ | ☐ | |
| Palm contact does not interrupt a continuous Pencil stroke | Basic Pencil input | ☐ | ☐ | ☐ | |
| With Any input disabled, a finger pans or interacts as designed but does not ink | Always | ☐ | ☐ | ☐ | |
| With Any input enabled, a finger can ink and diagnostics identify it separately from Pencil input | Always | ☐ | ☐ | ☐ | |
| Alternating finger and Pencil input does not merge strokes or leave the wrong tool active | Always | ☐ | ☐ | ☐ | |
| Two-finger pan or zoom remains usable while the Pencil is available | Always | ☐ | ☐ | ☐ | |

## Scribble and accessibility

| Test | Capability gate | Pass | Fail | N/A | Evidence and notes |
| --- | --- | :---: | :---: | :---: | --- |
| Scribble enters and edits text in the note title | Scribble | ☐ | ☐ | ☐ | |
| Scribble enters and edits Markdown source in every existing and newly added Markdown block | Scribble | ☐ | ☐ | ☐ | |
| Scribble erase, select, insert, and join gestures modify only the focused text surface and do not activate adjacent block or sketch controls | Scribble | ☐ | ☐ | ☐ | |
| Text entered with Scribble is included in Markdown Preview and survives autosave and relaunch | Scribble | ☐ | ☐ | ☐ | |
| VoiceOver announces every folder and note in the sidebar by name and offers their actions | Always | ☐ | ☐ | ☐ | |
| VoiceOver announces the note title, Markdown mode, block actions, add controls, Save, Import, Export, sketch previews, canvas, tools, input policy, undo, redo, and clear with meaningful labels | Always | ☐ | ☐ | ☐ | |
| VoiceOver focus reaches every note and sketch control without trapping the user on the canvas | Always | ☐ | ☐ | ☐ | |
| Extra Extra Large accessibility text does not hide or overlap required controls in portrait or landscape | Always | ☐ | ☐ | ☐ | |
| Increased Contrast and Differentiate Without Color leave selected tools, Markdown modes, status, and diagnostics understandable | Always | ☐ | ☐ | ☐ | |
| Reduce Motion does not remove required save, import, mode, or drawing-state feedback | Always | ☐ | ☐ | ☐ | |
| Switch Control or Full Keyboard Access reaches every non-canvas command | Always | ☐ | ☐ | ☐ | |

## Latency, load, and prolonged use

Use a representative dense note with multiple Markdown and sketch blocks. Record the approximate block and stroke counts, exported note and sketch sizes, initial and final battery percentage, and whether Low Power Mode was enabled.

| Test | Capability gate | Pass | Fail | N/A | Evidence and notes |
| --- | --- | :---: | :---: | :---: | --- |
| Rapid strokes for 60 seconds show no visible cursor-to-ink stalls, broken lines, or delayed batches | Always | ☐ | ☐ | ☐ | |
| A high-frame-rate recording shows ink consistently following the Pencil without periodic multi-frame freezes | Always | ☐ | ☐ | ☐ | |
| Pan and zoom remain responsive with a dense saved sketch loaded | Always | ☐ | ☐ | ☐ | |
| Undo and redo remain responsive after at least 500 strokes in one editor session | Always | ☐ | ☐ | ☐ | |
| The note page scrolls and renders sketch previews responsively with multiple dense sketches | Always | ☐ | ☐ | ☐ | |
| A 60-minute mixed Markdown and drawing session completes without crash, data loss, runaway heat, or increasing input delay | Always | ☐ | ☐ | ☐ | |
| Backgrounding for 10 minutes during that session restores the same title, ordered blocks, Markdown, and editable sketches | Always | ☐ | ☐ | ☐ | |
| Note export and both sketch export formats still succeed at the end of the prolonged session | Always | ☐ | ☐ | ☐ | |

## Evidence capture

Create one evidence set per iPad and Pencil combination:

- [ ] Completed matrix retained with the tested commit
- [ ] Capability source URLs or screenshots retained
- [ ] Diagnostics screenshot captured at rest
- [ ] Screen recording captured for pressure, tilt/azimuth, roll, hover, double tap, and squeeze where supported
- [ ] Screen recording captured for Scribble in the title and Markdown editor where supported
- [ ] Autosave and relaunch evidence includes the restored title, block order, Markdown, and sketch preview
- [ ] Exported `.markdrawnote`, `.markdraw`, and PNG artifacts retained
- [ ] Replace, Append, standalone drawing import, and full-screen sketch transition results retained
- [ ] Unified-log archive or Console export retained with its capture interval and diagnostic run ID
- [ ] Console excerpt retained for every crash, assertion, timeout fault, or unexpected event
- [ ] Verbose Pencil sample state recorded alongside every Pencil telemetry capture
- [ ] Failure reproduction steps include the active block and tool, orientation, Any input setting, and accessibility settings
- [ ] Files named with `YYYYMMDD-device-pencil-case-result`
- [ ] Every N/A result includes the precise unsupported capability or app-surface reason

## Acceptance

Physical Apple Pencil acceptance passes only when:

- Every supported capability row is marked Pass.
- Every N/A row has a documented hardware, operating-system, language, setting, or app-surface gate.
- No failure is dismissed because the same flow works in the Simulator.
- Autosave and background flush restore the complete ordered note.
- Note Replace and Append imports, standalone sketch import, and both sketch export formats succeed.
- Full-screen sketch dismissal and reopening retain the drawing with session-scoped undo history.
- Evidence is attached for every Pencil-specific capability supported by the tested hardware.
