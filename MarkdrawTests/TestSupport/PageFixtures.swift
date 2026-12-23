import PencilKit
import XCTest

@testable import Markdraw

/// Markdown with every kind of formatting that a page knows.
let sampleMarkdown = """
    # Trip plan 🗺️

    Some **bold**, *italic*, ***both***, ~~gone~~, `code` and a [link](https://example.com).
    A second line of the same paragraph, which is long enough to go on in another line on the page, \
    whatever the font is, because it keeps going and going.

    ## Packing ##

    - [x] Passport
    - [ ] **Warm** socks
      - for the *hut*
    * Charger

    1. Take the ferry
    2. Walk to the hut
       and sleep there

    > Bring cash.
    > > No cards!
    >
    > - Not even there

    ```swift
    let ferry = "9:00"

    \tprint(ferry)
    ```

        indented code

    | Item | Cost | Paid |
    | :--- | ---: | :---: |
    | Ferry | 12 | **yes** |
    | Hut for two nights | 140 | |

    ---

    Underlined
    heading
    =======

    <div>HTML</div>

    ###### Grüße, 日本 & <br> <https://example.org>
    """

/// A note that was saved by the last version of the app in which notes consisted of blocks. It has three pieces of text and
/// three sketches, of which the second one is empty and the third one is wider than a page.
var version1NoteURL: URL {
    get throws {
        try XCTUnwrap(
            Bundle(for: DiagnosticCapture.self).url(forResource: "Version 1 note", withExtension: "markdrawnote")
        )
    }
}

/// A line of ink from one corner to the other. Strokes with different seeds are different strokes.
func makeStroke(in rect: CGRect, seed: UInt32) -> PKStroke {
    let points = (0...10).map { step in
        let progress = Double(step) / 10
        return PKStrokePoint(
            location: CGPoint(x: rect.minX + rect.width * progress, y: rect.minY + rect.height * progress),
            timeOffset: progress,
            size: CGSize(width: 2, height: 2),
            opacity: 1,
            force: 1,
            azimuth: 0,
            altitude: .pi / 2
        )
    }
    return PKStroke(
        ink: PKInk(.pen, color: .black),
        path: PKStrokePath(controlPoints: points, creationDate: Date(timeIntervalSince1970: 1)),
        randomSeed: seed
    )
}

/// Where the lines would be if all of them were plain text with characters that are 10 points wide.
func makePageLayout(for text: String) -> PageLayout {
    var start = 0
    let paragraphs = text.components(separatedBy: "\n")
    let lines = paragraphs.enumerated().map { index, paragraph in
        let length = paragraph.utf16.count
        let isLast = index == paragraphs.count - 1
        defer { start += length + 1 }
        return PageLine(
            start: start,
            length: length + (isLast ? 0 : 1),
            top: PageMetrics.textTop + Double(index) * PageMetrics.lineHeight,
            height: PageMetrics.lineHeight,
            textMinX: PageMetrics.textLeft,
            textMaxX: PageMetrics.textLeft + Double(length) * 10
        )
    }
    return PageLayout(lines: lines, textLength: text.utf16.count)
}

/// A session that keeps its note in memory.
@MainActor
func makePageSession(_ page: NotePage = .empty, diagnostics: DiagnosticsSink = .disabled) -> NoteSession {
    NoteSession(
        dependencies: NoteSessionDependencies(
            diagnostics: diagnostics,
            now: Date.init,
            sleep: { _ in throw CancellationError() },
            bootstrap: { _ in
                NoteSessionBootstrap(
                    result: NoteLoadResult(
                        archive: NoteArchive(document: makeStarterNote(title: "Trip", page: page)),
                        origin: .existing
                    ),
                    save: { _, _ in .written }
                )
            }
        )
    )
}
