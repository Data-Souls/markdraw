import PencilKit
import XCTest

@testable import Markdraw

final class NoteVersionTests: XCTestCase {
    /// Noon on a Wednesday.
    private let now = Date(timeIntervalSince1970: 1_798_027_200)
    private let minute = 60.0
    private let hour = 3_600.0
    private let day = 24 * 3_600.0

    // MARK: - Words

    func testWordsAreCountedWithoutTheirFormatting() {
        XCTAssertEqual(countWords(in: ""), 0)
        XCTAssertEqual(countWords(in: "# Trip plan\n\n---\n\n> Bring **cash**, 2 × please"), 6)
        XCTAssertEqual(countWords(in: "- [ ] Milk\n- [ ] Bread"), 2)
        XCTAssertEqual(countWords(in: "- [x] Milk\n- [X] Bread"), 2)
        XCTAssertEqual(countWords(in: "Solve for x"), 3)
    }

    func testWordsAreCountedInLanguagesWithoutSpaces() {
        for text in textsWithoutSpaces {
            XCTAssertGreaterThan(countWords(in: text), 15, text)
            XCTAssertGreaterThan(countWords(in: text + text), countWords(in: text), text)
        }
    }

    // MARK: - Keeping versions

    func testOnlyTheLastVersionOfAMinuteIsKept() {
        let note = makeNote("One", at: now)

        XCTAssertNil(reasonToKeep(note, before: makeNote("One two", at: now + 59)))
        XCTAssertEqual(reasonToKeep(note, before: makeNote("One two", at: now + 60)), .automatic)
        XCTAssertEqual(reasonToKeep(makeNote("One", at: now + 59), before: makeNote("Two", at: now + 60)), .automatic)
    }

    func testAnEmptyPageIsNotKept() {
        XCTAssertNil(reasonToKeep(makeNote("", at: now), before: makeNote("Something", at: now + 3_600)))
    }

    func testTheVersionBeforeABigChangeIsKeptEvenInTheSameMinute() {
        let text = (1...20).map { "Line number \($0)" }.joined(separator: "\n")
        let note = makeNote(text, at: now)

        XCTAssertEqual(reasonToKeep(note, before: makeNote("", at: now + 1)), .beforeBigChange)
        XCTAssertEqual(reasonToKeep(note, before: makeNote("Something else instead", at: now + 1)), .beforeBigChange)
        XCTAssertNil(reasonToKeep(note, before: makeNote(text + "\nMore", at: now + 1)))
        XCTAssertNil(reasonToKeep(note, before: makeNote(String(text.dropLast(60)), at: now + 1)))
    }

    func testSmallChangesInSeveralPlacesAreNotABigChange() {
        let tasks = (1...20).map { "- [ ] Item \($0)" }
        let page = NotePage(markdown: tasks.joined(separator: "\n"))
        let ticked = NotePage(markdown: page.markdown.replacingOccurrences(of: "[ ]", with: "[x]"))
        let reordered = NotePage(markdown: tasks.reversed().joined(separator: "\n"))

        XCTAssertFalse(isBigChange(from: page, to: ticked))
        XCTAssertFalse(isBigChange(from: page, to: reordered))
    }

    func testAParagraphWithoutSpacesIsMoreThanOneWord() {
        for text in textsWithoutSpaces {
            let page = NotePage(markdown: text)

            XCTAssertFalse(isBigChange(from: page, to: NotePage(markdown: text + "1")), text)
            XCTAssertFalse(isBigChange(from: page, to: NotePage(markdown: String(text.dropLast(5)))), text)
            XCTAssertTrue(isBigChange(from: page, to: NotePage(markdown: String(text.prefix(5)))), text)
        }
    }

    func testLosingAFewWordsIsNotABigChange() {
        XCTAssertFalse(isBigChange(from: NotePage(markdown: "Buy milk"), to: .empty))
    }

    func testErasingMostOfTheInkIsABigChange() {
        XCTAssertTrue(isBigChange(from: makePage(strokeCount: 20), to: makePage(strokeCount: 9)))
        XCTAssertTrue(isBigChange(from: makePage(strokeCount: 20), to: .empty))
        XCTAssertFalse(isBigChange(from: makePage(strokeCount: 20), to: makePage(strokeCount: 10)))
        XCTAssertFalse(isBigChange(from: makePage(strokeCount: 5), to: .empty))
        XCTAssertFalse(isBigChange(from: makePage(strokeCount: 5), to: makePage(strokeCount: 20)))
    }

    // MARK: - Making room

    func testVersionsGetFurtherApartAsTheyGetOlder() {
        XCTAssertEqual(countAfterThinning(every: minute, from: hour, to: 0), 60)
        XCTAssertEqual(countAfterThinning(every: minute, from: 13 * hour, to: 3 * hour), 60)
        XCTAssertEqual(countAfterThinning(every: 10 * minute, from: 3 * day, to: 2 * day), 24)
        XCTAssertEqual(countAfterThinning(every: hour, from: 20.5 * day, to: 10.5 * day), 10)
        // From one Monday to another.
        XCTAssertEqual(countAfterThinning(every: day, from: 373.5 * day, to: 37.5 * day), 48)
    }

    func testTheLastVersionOfEveryPeriodStays() {
        let versions = makeVersions(at: [-7_500, -7_260, -7_200.5, -7_200, -7_100, -120, -60])

        let thinned = thinnedVersions(versions, now: now, timeZone: .gmt)

        XCTAssertEqual(thinned.map { $0.date.timeIntervalSince(now) }, [-7_200.5, -7_100, -120, -60])
    }

    func testThinningAgainAndAgainLeavesTheLastVersionOfEveryPeriod() {
        let all = (0..<6_000).map { makeVersion(at: now + Double($0) * 7 * minute) }
        var versions: [NoteVersion] = []
        for version in all {
            versions = thinnedVersions(versions + [version], now: version.date, timeZone: .gmt)
        }

        let end = now + 5_999 * 7 * minute
        for (length, ages) in [(10 * minute, hour...day), (hour, day...7 * day), (day, 7 * day...30 * day)] {
            let lastVersions = Dictionary(
                all.map { (Int($0.date.timeIntervalSinceReferenceDate / length), $0) },
                uniquingKeysWith: { $1 }
            ).values.filter { ages.contains(end.timeIntervalSince($0.date)) }
            let keptVersions = versions.filter { ages.contains(end.timeIntervalSince($0.date)) }

            XCTAssertGreaterThan(lastVersions.count, 20)
            XCTAssertTrue(lastVersions.allSatisfy(keptVersions.contains))
            // The period that is only partly in this range may have one more.
            XCTAssertLessThanOrEqual(keptVersions.count, lastVersions.count + 1)
        }
    }

    func testADayEndsAtMidnightWhereTheUserIs() throws {
        let tokyo = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        // 14:00 and 16:00 in Greenwich, which are 23:00 and 1:00 in Tokyo.
        let versions = makeVersions(at: [2 * hour - 10 * day, 4 * hour - 10 * day])

        XCTAssertEqual(thinnedVersions(versions, now: now, timeZone: .gmt).count, 1)
        XCTAssertEqual(thinnedVersions(versions, now: now, timeZone: tokyo).count, 2)
    }

    func testSnapshotsAlwaysStay() {
        let versions = (0..<10).map {
            makeVersion(at: now - 1_000 * day + Double($0), kind: .snapshot, byteCount: 10_000_000)
        }

        XCTAssertEqual(thinnedVersions(versions, now: now, timeZone: .gmt, byteLimit: 1), versions)
    }

    func testAVersionBeforeABigChangeStaysForAMonth() {
        for kind in [NoteVersion.Kind.beforeBigChange, .beforeImport, .beforeRestore] {
            let version = makeVersion(at: now, kind: kind)
            let next = makeVersion(at: now + 5)

            XCTAssertEqual(thinnedVersions([version, next], now: now + 29 * day, timeZone: .gmt), [version, next])
            XCTAssertEqual(thinnedVersions([version, next], now: now + 31 * day, timeZone: .gmt), [next])
        }
    }

    func testLargeVersionsBecomeFewerButGoBackAsFar() throws {
        let versions = (0..<60).map { makeVersion(at: now - hour + Double($0 + 1) * minute, byteCount: 2_000_000) }

        let thinned = thinnedVersions(versions, now: now, timeZone: .gmt, byteLimit: 30_000_000)

        XCTAssertLessThanOrEqual(thinned.count, 15)
        XCTAssertGreaterThan(thinned.count, 6)
        XCTAssertEqual(thinned.last, versions.last)
        XCTAssertLessThan(try XCTUnwrap(thinned.first).date, now - 50 * minute)
    }

    func testSnapshotsLeaveTheRoomForOtherVersionsAlone() {
        let snapshot = makeVersion(at: now - hour, kind: .snapshot, byteCount: 500_000_000)
        let versions = (0..<10).map { makeVersion(at: now - 10 * minute + Double($0) * minute, byteCount: 1_000_000) }

        XCTAssertEqual(thinnedVersions([snapshot] + versions, now: now, timeZone: .gmt), [snapshot] + versions)
    }

    func testEvenTheLargestNoteKeepsItsLatestVersion() {
        let versions = (0..<10).map { index in
            makeVersion(at: now + Double(index) * minute, kind: .beforeBigChange, byteCount: 500_000_000)
        }

        let thinned = thinnedVersions(versions, now: now + day, timeZone: .gmt)

        XCTAssertEqual(thinned.last, versions.last)
        XCTAssertLessThanOrEqual(thinned.count, 2)
    }

    // MARK: - Helpers

    /// A walk at the beach in Chinese, Japanese and Thai.
    private let textsWithoutSpaces = [
        "今天我们去了海边散步，天气非常好，阳光明媚，海风轻轻吹过来，孩子们在沙滩上玩得很开心，我们还一起吃了冰淇淋，然后坐公交车回家了。",
        "今日は海辺を散歩しました。天気がとてもよくて、子供たちは砂浜で楽しく遊んでいました。それからみんなでアイスクリームを食べて、バスで家に帰りました。",
        "วันนี้เราไปเดินเล่นที่ชายหาดอากาศดีมากเด็กๆเล่นทรายกันอย่างสนุกสนานแล้วเราก็กินไอศกรีมด้วยกันก่อนกลับบ้าน",
    ]

    private func countAfterThinning(every interval: TimeInterval, from start: TimeInterval, to end: TimeInterval) -> Int {
        let versions = makeVersions(at: Array(stride(from: interval / 2 - start, to: -end, by: interval)))
        return thinnedVersions(versions, now: now, timeZone: .gmt).count
    }

    private func makeVersions(at times: [TimeInterval]) -> [NoteVersion] {
        times.map { makeVersion(at: now + $0) }
    }

    private func makeVersion(
        at date: Date,
        kind: NoteVersion.Kind = .automatic,
        byteCount: Int = 1_000
    ) -> NoteVersion {
        NoteVersion(of: makeNote("Text", at: date), kind: kind, date: date, byteCount: byteCount)
    }

    private func makeNote(_ markdown: String, at date: Date) -> NoteDocument {
        makeStarterNote(title: "Plan", now: date, page: NotePage(markdown: markdown))
    }

    private func makePage(strokeCount: Int) -> NotePage {
        NotePage(
            markdown: "",
            ink: NoteInk(drawingData: Data(), anchors: Array(repeating: .page, count: strokeCount))
        )
    }
}
