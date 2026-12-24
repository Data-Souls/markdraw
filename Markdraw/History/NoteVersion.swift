import Foundation

/// What is known about an earlier version of a note without reading it.
struct NoteVersion: Codable, Equatable, Identifiable, Sendable {
    /// Why the version was kept.
    enum Kind: String, Codable, Sendable {
        /// Someone asked for it, so it stays until they delete it. The others become fewer as they get older.
        case snapshot
        /// It was the last one of its minute.
        case automatic
        /// The next change took away most of the text or the ink.
        case beforeBigChange = "before-big-change"
        /// An imported note took its place.
        case beforeImport = "before-import"
        /// An earlier version took its place.
        case beforeRestore = "before-restore"
    }

    let id: UUID
    var kind: Kind
    /// What someone has called a snapshot, which may be nothing.
    var name: String
    /// When the snapshot was taken. For the other kinds, when the note was last changed before it became something else.
    let date: Date
    let title: String
    let wordCount: Int
    let strokeCount: Int
    let byteCount: Int

    init(
        of document: NoteDocument,
        id: UUID = UUID(),
        kind: Kind,
        name: String = "",
        date: Date,
        byteCount: Int
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.date = date
        title = document.title
        wordCount = countWords(in: document.page.markdown)
        strokeCount = document.page.ink?.anchors.count ?? 0
        self.byteCount = byteCount
    }
}

/// Counts words the way people do, for whom the number signs of a heading and the box of a task aren't any.
func countWords(in text: String) -> Int {
    words(in: text).count
}

/// The system knows where words end, even in languages that are written without spaces.
private func words(in text: String) -> [Substring] {
    var words: [Substring] = []
    text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .substringNotRequired]) { _, range, _, _ in
        let word = text[range]
        let isInBrackets = text[..<range.lowerBound].last == "[" && text[range.upperBound...].first == "]"
        if !isInBrackets || word.lowercased() != "x" {
            words.append(word)
        }
    }
    return words
}

// MARK: - Keeping versions

/// Why a note should be kept the way it was before a change. Nil if nobody would miss it, because there will be a later
/// version from the same minute.
func reasonToKeep(_ document: NoteDocument, before changedDocument: NoteDocument) -> NoteVersion.Kind? {
    guard document.page != .empty else {
        return nil
    }
    if isBigChange(from: document.page, to: changedDocument.page) {
        return .beforeBigChange
    }
    return isSameMinute(document.updatedAt, changedDocument.updatedAt) ? nil : .automatic
}

/// Whether most of a page's text or ink is gone after a change.
func isBigChange(from page: NotePage, to newPage: NotePage) -> Bool {
    // Only what is missing counts, and not how far apart the changes are. Ticking off a whole list is a small change.
    var newWords: [Substring: Int] = [:]
    for word in words(in: newPage.markdown) {
        newWords[word, default: 0] += 1
    }
    var length = 0
    var missingLength = 0
    for word in words(in: page.markdown) {
        length += word.count
        if let count = newWords[word], count > 0 {
            newWords[word] = count - 1
        } else {
            missingLength += word.count
        }
    }

    let strokeCount = page.ink?.anchors.count ?? 0
    let missingStrokeCount = strokeCount - (newPage.ink?.anchors.count ?? 0)
    // A few words or strokes are quickly written again.
    return missingLength > max(length / 2, 40) || missingStrokeCount > max(strokeCount / 2, 5)
}

extension NoteDocument {
    /// Whether nobody could tell the two apart, whenever they were changed.
    func hasSameContent(as other: NoteDocument) -> Bool {
        title == other.title && page == other.page
    }
}

private func isSameMinute(_ first: Date, _ second: Date) -> Bool {
    (first.timeIntervalSinceReferenceDate / minute).rounded(.down)
        == (second.timeIntervalSinceReferenceDate / minute).rounded(.down)
}

// MARK: - Making room

private let minute = 60.0
private let hour = 60 * minute
private let day = 24 * hour

/// How long someone has to notice that a big change was a mistake.
private let timeForRegrets = 30 * day

/// Leaves out versions that are too close together for their age. Nobody needs last year minute by minute.
///
/// The last version of every period stays, because that is how the note was until the next one. If they take up too much
/// space, as those of a page full of ink do, the periods get longer. Then there are fewer versions, but they go back as far.
func thinnedVersions(
    _ versions: [NoteVersion],
    now: Date,
    timeZone: TimeZone = .current,
    byteLimit: Int = 30_000_000
) -> [NoteVersion] {
    var stretch = 1.0
    while true {
        let thinned = thinnedVersions(versions, now: now, timeZone: timeZone, stretch: stretch)
        let byteCount = thinned.filter { $0.kind != .snapshot }.reduce(0) { $0 + $1.byteCount }
        if byteCount <= byteLimit || stretch > 1_000 {
            return thinned
        }
        stretch *= 2
    }
}

private func thinnedVersions(
    _ versions: [NoteVersion],
    now: Date,
    timeZone: TimeZone,
    stretch: Double
) -> [NoteVersion] {
    var kept: [NoteVersion] = []
    var laterPeriod: VersionPeriod?
    for version in versions.reversed() {
        guard version.kind != .snapshot else {
            kept.append(version)
            continue
        }
        let age = now.timeIntervalSince(version.date)
        let period = VersionPeriod(containing: version.date, age: age, timeZone: timeZone, stretch: stretch)
        let mayBeMissed = version.kind != .automatic && age < timeForRegrets / stretch
        if period != laterPeriod || mayBeMissed {
            kept.append(version)
        }
        laterPeriod = period
    }
    return kept.reversed()
}

/// A stretch of time from which one version is enough.
private struct VersionPeriod: Equatable {
    private let length: TimeInterval
    private let index: Int

    init(containing date: Date, age: TimeInterval, timeZone: TimeZone, stretch: Double) {
        // Every period fits into the next longer one. That way the last version of a day hasn't been left out as one that
        // its hour could do without.
        let usualLength = switch age {
        case ..<hour: minute
        case ..<day: 10 * minute
        case ..<(7 * day): hour
        case ..<(30 * day): day
        default: 7 * day
        }
        length = usualLength * stretch
        // A day ends at midnight where the user is. The reference date was a Monday, so that is when a week starts.
        let localTime = date.timeIntervalSinceReferenceDate + Double(timeZone.secondsFromGMT(for: date))
        index = Int((localTime / length).rounded(.down))
    }
}
