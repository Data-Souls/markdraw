# Apple Pencil Physical Acceptance Matrix

Use this entire matrix on a physical M-series iPad before declaring Markdraw’s Apple Pencil support complete. The Simulator is useful for Markdown, ink placement, archive, and generic PencilKit checks, but it is not valid evidence for any physical-acceptance row below.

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
- Scribble depends on a supported iPad, Pencil, iPadOS version, language, and settings. This Markdraw build provides an editable note title and editable Markdown text, so Scribble rows are required whenever that capability gate is supported; they cannot be marked N/A for lack of an app text surface.

## Compatibility and setup

| Test | Capability gate | Pass | Fail | N/A | Evidence and notes |
| --- | --- | :---: | :---: | :---: | --- |
| Pencil pairs or connects without repeated disconnects | Always | ☐ | ☐ | ☐ | |
| iPad reports the Pencil and its battery status | Always | ☐ | ☐ | ☐ | |
| Markdraw installs, launches to the note page, and remains foreground-stable | Always | ☐ | ☐ | ☐ | |
| A fresh installation shows an empty page titled “Untitled Note” with the Pen selected | Always | ☐ | ☐ | ☐ | |
| The first Pencil contact on the page produces a stroke without extra setup inside the app | Basic Pencil input | ☐ | ☐ | ☐ | |
| Disconnecting and reconnecting the Pencil restores drawing without relaunching Markdraw | Basic Pencil input | ☐ | ☐ | ☐ | |
| Portrait and both landscape orientations preserve the note title, the text, the selected tool, and the ink in its place next to the text | Always | ☐ | ☐ | ☐ | |

## Text and ink on one page

| Test | Capability gate | Pass | Fail | N/A | Evidence and notes |
| --- | --- | :---: | :---: | :---: | --- |
| Editing the note title and the text updates the note without dropping focus or Pencil text input | Always | ☐ | ☐ | ☐ | |
| Headings, emphasis, strong text, strikethrough, links, inline and fenced code, lists, task lists, block quotes, tables, and thematic breaks look formatted while they are typed | Always | ☐ | ☐ | ☐ | |
| Moving the caret from line to line shows and hides formatting characters without moving any text or ink | Always | ☐ | ☐ | ☐ | |
| Raw HTML appears literally and an image appears as its alternative text and address without being fetched | Always | ☐ | ☐ | ☐ | |
| Tapping a checkbox with a finger checks and unchecks its task; Open Link in the text’s menu opens a link | Always | ☐ | ☐ | ☐ | |
| With the Pen selected and only the Pencil drawing, a finger places the caret and types, and the Pencil draws right after that without a tool change | Basic Pencil input | ☐ | ☐ | ☐ | |
| Ink can be drawn over text, in both margins, between lines, and below the text | Basic Pencil input | ☐ | ☐ | ☐ | |
| Adding, deleting, and wrapping lines above ink moves the ink along with its text, and a line that is dragged to another place takes its ink along; ink further up stays where it is | Basic Pencil input | ☐ | ☐ | ☐ | |
| A sketch next to several lines stays in one piece while text above and below it changes | Basic Pencil input | ☐ | ☐ | ☐ | |
| Undo and redo take back text and ink changes in the order in which they were made | Basic Pencil input | ☐ | ☐ | ☐ | |
| Tapping below a drawing at the end of a note continues the text below the drawing | Always | ☐ | ☐ | ☐ | |
| After changing the title, the text, and the ink, waiting for Autosaved, terminating, and relaunching restores the complete page | Always | ☐ | ☐ | ☐ | |
| Editing and immediately backgrounding before the debounce interval still restores the latest page after relaunch | Always | ☐ | ☐ | ☐ | |
| The Save action immediately persists the latest title, text, and ink | Always | ☐ | ☐ | ☐ | |

## Library, folders, and note files

| Test | Capability gate | Pass | Fail | N/A | Evidence and notes |
| --- | --- | :---: | :---: | :---: | --- |
| Notes from versions with separate blocks open with their title, all text, and all sketches in the original order, and no sketch covers text | Always | ☐ | ☐ | ☐ | |
| Notes and nested folders created in the sidebar appear under On My iPad > Markdraw > Notes in the Files app | Always | ☐ | ☐ | ☐ | |
| Switching between two notes immediately after drawing or typing keeps the latest content of both | Always | ☐ | ☐ | ☐ | |
| Changing a title with the keyboard and with Scribble renames the note in the sidebar without dropping focus | Always | ☐ | ☐ | ☐ | |
| Renaming or moving the open note, or a folder around it, keeps the note open and later edits in the same file | Always | ☐ | ☐ | ☐ | |
| Notes renamed, added, or removed in Files are up to date after returning to Markdraw | Always | ☐ | ☐ | ☐ | |
| A deleted note or folder can be recovered from Recently Deleted in Files | Always | ☐ | ☐ | ☐ | |
| The sidebar opens and closes in portrait, in landscape, and in a narrow window without losing the open note | Always | ☐ | ☐ | ☐ | |

## History

| Test | Capability gate | Pass | Fail | N/A | Evidence and notes |
| --- | --- | :---: | :---: | :---: | --- |
| After typing and drawing for a few minutes, the history has a version for each of these minutes, and dragging the timeline shows the text and the ink of each in the right place | Basic Pencil input | ☐ | ☐ | ☐ | |
| Blue bars mark new text and ink, and red bars mark where text or ink is gone; ink that only moved along with its text has no mark | Basic Pencil input | ☐ | ☐ | ☐ | |
| Opening the history closes the on-screen keyboard and the tool picker, and Done brings the tool picker back if it was open | Basic Pencil input | ☐ | ☐ | ☐ | |
| In the history, the Pencil scrolls the page, picks versions from the list, and drags the timeline, but draws nothing | Basic Pencil input | ☐ | ☐ | ☐ | |
| A snapshot with a name keeps the title, the text, and the ink of that moment, and is still there after a relaunch | Always | ☐ | ☐ | ☐ | |
| After erasing the drawing or deleting most of the text, the history has the version from right before that | Always | ☐ | ☐ | ☐ | |
| Restore brings back the title, the text, and editable ink at the same place of the page; undo takes back what happened to the page, and the history has the version from before restoring | Basic Pencil input | ☐ | ☐ | ☐ | |
| Open as New Note adds a note with the title, the text, and the ink of the version, and leaves the open one unchanged | Always | ☐ | ☐ | ☐ | |
| A note that is renamed or moved in Files still has its history; a copy of a note doesn’t have that of the original | Always | ☐ | ☐ | ☐ | |

## Drawing behavior

| Test | Capability gate | Pass | Fail | N/A | Evidence and notes |
| --- | --- | :---: | :---: | :---: | --- |
| Slow lines, fast lines, dots, curves, and closed shapes render continuously, over text as well as next to it | Basic Pencil input | ☐ | ☐ | ☐ | |
| On a new note, the Pencil draws on all of the page that can be seen, down to its lower edge, in a small window as well | Basic Pencil input | ☐ | ☐ | ☐ | |
| The system tool picker opens after the first stroke on a page and goes away when a finger taps into the text; once closed with More tools, it stays closed until it is opened again or another note opens | Basic Pencil input | ☐ | ☐ | ☐ | |
| In a small window, the tool picker is attached to the lower edge, and all buttons of the bar can be reached above it | Basic Pencil input | ☐ | ☐ | ☐ | |
| Drawing while the on-screen keyboard is open closes the keyboard after the stroke, and nothing on the page moves | Basic Pencil input | ☐ | ☐ | ☐ | |
| Pen, marker, eraser, and system tool-picker changes affect the next stroke without mutating prior strokes | Basic Pencil input | ☐ | ☐ | ☐ | |
| The lasso selects and moves ink, even if the on-screen keyboard was open; moved ink then follows the text at its new place, and undo puts it back without leaving a selection behind | Basic Pencil input | ☐ | ☐ | ☐ | |
| With a hardware keyboard, typing after a stroke goes on at the caret, and Delete removes ink that is selected with the lasso | Basic Pencil input | ☐ | ☐ | ☐ | |
| Rapid tool changes do not drop, duplicate, or join strokes | Basic Pencil input | ☐ | ☐ | ☐ | |
| Undo and redo preserve stroke order across at least 20 mixed actions | Basic Pencil input | ☐ | ☐ | ☐ | |
| Strokes and erasures that were undone stay away when drawing goes on, and the new strokes can be seen right away | Basic Pencil input | ☐ | ☐ | ☐ | |
| Erase Drawing requires confirmation, leaves the text alone, and can be undone | Basic Pencil input | ☐ | ☐ | ☐ | |
| Pan and zoom do not create accidental ink, and text and ink stay aligned and sharp at every zoom level | Basic Pencil input | ☐ | ☐ | ☐ | |

## Note and drawing file workflows

Retain every exported artifact with the test evidence. Use a note with several paragraphs and ink in at least two places so Replace and Add outcomes are unambiguous.

| Test | Capability gate | Pass | Fail | N/A | Evidence and notes |
| --- | --- | :---: | :---: | :---: | --- |
| Note export creates one title-derived `.markdrawnote` containing the complete page | Always | ☐ | ☐ | ☐ | |
| Importing that `.markdrawnote` with Replace restores its title, text, and editable ink | Always | ☐ | ☐ | ☐ | |
| Importing that `.markdrawnote` to the end of the page keeps the current title and puts the imported text and ink below everything else | Always | ☐ | ☐ | ☐ | |
| Importing that `.markdrawnote` as a new note, or opening it from another app, adds a note and leaves the current one unchanged | Always | ☐ | ☐ | ☐ | |
| Opening or importing a valid standalone `.markdraw` adds editable ink below everything else on the page | Always | ☐ | ☐ | ☐ | |
| Undo takes back an import into the current page | Always | ☐ | ☐ | ☐ | |
| Export Drawing shares both an editable `Markdraw.markdraw` and a transparent `Markdraw.png` with complete drawing bounds | Always | ☐ | ☐ | ☐ | |
| Reimporting the exported `.markdraw` preserves the editable stroke count and, up to the width of the page, the size | Always | ☐ | ☐ | ☐ | |
| Invalid or unsupported note and drawing files report failure without changing the current note | Always | ☐ | ☐ | ☐ | |

## Pencil telemetry and gestures

Use the diagnostics panel, a screen recording, and a Console stream filtered to subsystem `com.gustavoalmeida.markdraw` together. Match the public diagnostic run ID in the log to the test run record. For changing values, capture the neutral state and both extremes. Enable `--log-pencil-samples` only for a focused sample-level reproduction, keep coordinates private in exported logs, and return the flag to disabled after capture.

While the system tool picker is open, PencilKit has its own answers to double taps and squeezes. iPadOS 26 tells both PencilKit and the app about a double tap, while iPadOS 27 leaves PencilKit out as soon as the app asks for a gesture. The page therefore gives PencilKit 50 milliseconds to change the tool after a double tap and otherwise does that itself. It doesn’t ask for squeezes then, or for double taps that are set to show colors, ink attributes, or the tool palette, so that PencilKit gets those. Only while the diagnostics panel is open, the app asks for all of them to count and log them, and PencilKit may not answer them during that time. The panel also shows what is set for both gestures. The history has no tools, so the page ignores both gestures while it is open.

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
| Each double tap that is set to switch tools produces exactly one diagnostic event and switches the tool exactly once, both with the tool picker open and with it closed | Double tap | ☐ | ☐ | ☐ | |
| A double tap that is set to show the color palette opens the tool picker, or its colors if it is open and the diagnostics panel is closed | Double tap | ☐ | ☐ | ☐ | |
| Double tap does not trigger from ordinary drawing motion | Double tap | ☐ | ☐ | ☐ | |
| While the history is open, a double tap neither opens the tool picker nor changes the tool; it works again after Done | Double tap | ☐ | ☐ | ☐ | |
| With the tool picker closed, each squeeze produces exactly one diagnostic event and the expected tool action | Squeeze | ☐ | ☐ | ☐ | |
| With the tool picker open and the diagnostics panel closed, a squeeze that is set to show the tool palette opens it at the Pencil’s tip | Squeeze | ☐ | ☐ | ☐ | |
| Squeeze cancellation does not leave a menu, tool, or event counter in an inconsistent state | Squeeze | ☐ | ☐ | ☐ | |
| While the history is open, a squeeze neither opens the tool picker nor changes the tool; it works again after Done | Squeeze | ☐ | ☐ | ☐ | |
| Supported squeeze or interaction feedback produces one clear haptic without duplication | Pencil haptics | ☐ | ☐ | ☐ | |

## Palm rejection and input policy

Run these tests with **Draw with any input** both disabled and enabled. Rest the palm naturally rather than hovering the hand above the display.

| Test | Capability gate | Pass | Fail | N/A | Evidence and notes |
| --- | --- | :---: | :---: | :---: | --- |
| Resting and moving the palm while drawing does not create marks | Basic Pencil input | ☐ | ☐ | ☐ | |
| Palm contact does not interrupt a continuous Pencil stroke | Basic Pencil input | ☐ | ☐ | ☐ | |
| With any input disabled, a finger scrolls and places the caret but does not ink | Always | ☐ | ☐ | ☐ | |
| With any input enabled, a finger can ink, the Text tool types, and diagnostics identify fingers separately from Pencil input | Always | ☐ | ☐ | ☐ | |
| Alternating finger and Pencil input does not merge strokes or leave the wrong tool active | Always | ☐ | ☐ | ☐ | |
| Two-finger pan or zoom remains usable while the Pencil is available | Always | ☐ | ☐ | ☐ | |

## Scribble and accessibility

| Test | Capability gate | Pass | Fail | N/A | Evidence and notes |
| --- | --- | :---: | :---: | :---: | --- |
| Scribble enters and edits text in the note title | Scribble | ☐ | ☐ | ☐ | |
| With the Text tool, Scribble enters and edits text in every line of the note; the empty page below the text doesn’t take handwriting | Scribble | ☐ | ☐ | ☐ | |
| Scribble erase, select, insert, and join gestures modify only the focused text and leave no ink behind | Scribble | ☐ | ☐ | ☐ | |
| With a drawing tool, writing over text draws ink and does not start Scribble | Scribble | ☐ | ☐ | ☐ | |
| Text entered with Scribble is formatted like typed text and survives autosave and relaunch | Scribble | ☐ | ☐ | ☐ | |
| VoiceOver announces every folder and note in the sidebar by name and offers their actions | Always | ☐ | ☐ | ☐ | |
| VoiceOver announces the note title, the text, the drawing and its number of strokes, Save, Import, both exports, tools, input policy, undo, redo, and erase with meaningful labels | Always | ☐ | ☐ | ☐ | |
| VoiceOver announces the versions in the history with their time, name, and changes, goes through them with the timeline, and offers their actions | Always | ☐ | ☐ | ☐ | |
| VoiceOver focus reaches every control without trapping the user on the page | Always | ☐ | ☐ | ☐ | |
| Extra Extra Large accessibility text does not hide or overlap required controls in portrait or landscape, and zooming enlarges the page itself | Always | ☐ | ☐ | ☐ | |
| Increased Contrast and Differentiate Without Color leave selected tools, checkboxes, status, and diagnostics understandable | Always | ☐ | ☐ | ☐ | |
| Reduce Motion does not remove required save, import, or tool feedback | Always | ☐ | ☐ | ☐ | |
| Switch Control or Full Keyboard Access reaches every non-canvas command | Always | ☐ | ☐ | ☐ | |

## Latency, load, and prolonged use

Use a representative long note of several hundred lines with ink next to many of them. Record the approximate line and stroke counts, exported note and drawing sizes, initial and final battery percentage, and whether Low Power Mode was enabled.

| Test | Capability gate | Pass | Fail | N/A | Evidence and notes |
| --- | --- | :---: | :---: | :---: | --- |
| Rapid strokes for 60 seconds show no visible cursor-to-ink stalls, broken lines, or delayed batches | Always | ☐ | ☐ | ☐ | |
| A high-frame-rate recording shows ink consistently following the Pencil without periodic multi-frame freezes | Always | ☐ | ☐ | ☐ | |
| Pan and zoom remain responsive with dense saved ink loaded | Always | ☐ | ☐ | ☐ | |
| Undo and redo remain responsive after at least 500 strokes | Always | ☐ | ☐ | ☐ | |
| Typing and adding lines at the start of that note remain responsive while all of its ink moves along | Always | ☐ | ☐ | ☐ | |
| Dragging the timeline through the history of that note keeps up with the finger | Always | ☐ | ☐ | ☐ | |
| A 60-minute session of mixed typing and drawing completes without crash, data loss, runaway heat, or increasing input delay | Always | ☐ | ☐ | ☐ | |
| Backgrounding for 10 minutes during that session restores the same title, text, and editable ink | Always | ☐ | ☐ | ☐ | |
| Note export and both drawing export formats still succeed at the end of the prolonged session | Always | ☐ | ☐ | ☐ | |

## Evidence capture

Create one evidence set per iPad and Pencil combination:

- [ ] Completed matrix retained with the tested commit
- [ ] Capability source URLs or screenshots retained
- [ ] Diagnostics screenshot captured at rest
- [ ] Screen recording captured for pressure, tilt/azimuth, roll, hover, double tap, and squeeze where supported
- [ ] Screen recording captured for Scribble in the title and the text where supported
- [ ] Autosave and relaunch evidence includes the restored title, text, and ink
- [ ] Exported `.markdrawnote`, `.markdraw`, and PNG artifacts retained
- [ ] Replace, Add to the end, and standalone drawing import results retained
- [ ] Unified-log archive or Console export retained with its capture interval and diagnostic run ID
- [ ] Console excerpt retained for every crash, assertion, timeout fault, or unexpected event
- [ ] Verbose Pencil sample state recorded alongside every Pencil telemetry capture
- [ ] Failure reproduction steps include the active tool, zoom level, orientation, Draw with any input setting, and accessibility settings
- [ ] Files named with `YYYYMMDD-device-pencil-case-result`
- [ ] Every N/A result includes the precise unsupported capability or app-surface reason

## Acceptance

Physical Apple Pencil acceptance passes only when:

- Every supported capability row is marked Pass.
- Every N/A row has a documented hardware, operating-system, language, setting, or app-surface gate.
- No failure is dismissed because the same flow works in the Simulator.
- Autosave and background flush restore the complete page.
- Both ways of importing a note into the page, standalone drawing import, and both drawing export formats succeed.
- Ink stays with the text it belongs to through every kind of edit in the matrix.
- Evidence is attached for every Pencil-specific capability supported by the tested hardware.
