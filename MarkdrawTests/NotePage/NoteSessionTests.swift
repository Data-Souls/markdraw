import Synchronization
import XCTest

@testable import Markdraw

@MainActor
final class NoteSessionTests: XCTestCase {
    func testUITestingUsesStarterNoteAndDisablesPersistence() async {
        let capture = DiagnosticCapture()
        defer { capture.attach(to: self) }
        let dependencies = NoteSessionDependencies(
            isUITesting: true,
            diagnostics: capture.sink,
            now: { Date(timeIntervalSince1970: 100) },
            sleep: { _ in },
            bootstrap: { _ in
                throw TestSessionError.unexpectedBootstrap
            }
        )

        let session = NoteSession(dependencies: dependencies)
        let outcome = await session.saveNow(message: "Saved in UI test")

        XCTAssertEqual(outcome, .persistenceBypassed)
        XCTAssertEqual(session.document.title, "Untitled Note")
        XCTAssertEqual(session.statusMessage, "Saved in UI test")
        XCTAssertEqual(capture.events.map(\.code), [.noteLoaded, .persistenceDisabled])
    }

    func testBootstrapFailureFallsBackAndReportsPersistenceUnavailable() {
        let capture = DiagnosticCapture()
        defer { capture.attach(to: self) }
        let session = NoteSession(
            dependencies: makeDependencies(capture: capture) { _ in
                throw TestSessionError.loadFailed
            }
        )

        XCTAssertEqual(session.document.title, "Untitled Note")
        XCTAssertTrue(session.statusMessage?.contains("Local autosave is unavailable") == true)
        XCTAssertEqual(capture.events.map(\.code), [.noteLoadFailed, .persistenceDisabled])
        XCTAssertTrue(capture.events.first?.error?.type.contains("TestSessionError") == true)
    }

    func testManualSaveReportsWrittenDisposition() async {
        let capture = DiagnosticCapture()
        defer { capture.attach(to: self) }
        let saves = SaveCapture()
        let session = NoteSession(
            dependencies: makeDependencies(capture: capture) { diagnostics in
                makeBootstrap(diagnostics: diagnostics) { archive, revision in
                    await saves.record(archive: archive, revision: revision)
                    return .written
                }
            }
        )

        let outcome = await session.saveNow()

        let revisions = await saves.revisions
        XCTAssertEqual(outcome, .saved(.written))
        XCTAssertEqual(session.statusMessage, "Note saved")
        XCTAssertEqual(revisions, [0])
        XCTAssertEqual(capture.events.map(\.code), [.noteLoaded, .saveStarted, .saveFinished])
        XCTAssertEqual(capture.events.last?.publicFields["disposition"], "written")
        XCTAssertEqual(capture.events.last?.publicFields["trigger"], "manual")
    }

    func testAutosaveRunsAfterManualSleeperAdvances() async {
        let capture = DiagnosticCapture()
        defer { capture.attach(to: self) }
        let sleeper = ManualTestSleeper()
        let saves = SaveCapture()
        let session = NoteSession(
            dependencies: makeDependencies(
                capture: capture,
                sleep: { _ in await sleeper.wait() }
            ) { diagnostics in
                makeBootstrap(diagnostics: diagnostics) { archive, revision in
                    await saves.record(archive: archive, revision: revision)
                    return .written
                }
            }
        )

        session.rename("Changed")
        await waitForWaiter(in: sleeper)
        let revisionsBeforeAdvance = await saves.revisions
        XCTAssertEqual(revisionsBeforeAdvance, [])

        await sleeper.resumeAll()
        await waitForSave(in: saves)

        let revisionsAfterAdvance = await saves.revisions
        XCTAssertEqual(revisionsAfterAdvance, [1])
        XCTAssertEqual(session.statusMessage, "Autosaved")
        XCTAssertTrue(capture.events.map(\.code).contains(.autosaveScheduled))
        XCTAssertTrue(capture.events.map(\.code).contains(.saveFinished))
        XCTAssertEqual(
            capture.events.last(where: { $0.code == .saveFinished })?.publicFields["trigger"],
            "autosave"
        )
    }

    func testReschedulingAutosaveCancelsTheOlderRevision() async {
        let capture = DiagnosticCapture()
        defer { capture.attach(to: self) }
        let sleeper = ManualTestSleeper()
        let saves = SaveCapture()
        let session = NoteSession(
            dependencies: makeDependencies(
                capture: capture,
                sleep: { _ in await sleeper.wait() }
            ) { diagnostics in
                makeBootstrap(diagnostics: diagnostics) { archive, revision in
                    await saves.record(archive: archive, revision: revision)
                    return .written
                }
            }
        )

        session.rename("First")
        await waitForWaiter(in: sleeper)
        session.rename("Second")
        await waitForWaiterCount(2, in: sleeper)
        await sleeper.resumeAll()
        await waitForSave(in: saves)

        let revisions = await saves.revisions
        XCTAssertEqual(revisions, [2])
        XCTAssertEqual(capture.events.filter { $0.code == .autosaveCancelled }.count, 1)
        XCTAssertEqual(
            capture.events.first(where: { $0.code == .autosaveCancelled })?.publicFields["reason"],
            "rescheduled"
        )
    }

    func testAutosaveFailureReportsErrorAndRetainsDocument() async {
        let capture = DiagnosticCapture()
        defer { capture.attach(to: self) }
        let sleeper = ManualTestSleeper()
        let session = NoteSession(
            dependencies: makeDependencies(
                capture: capture,
                sleep: { _ in await sleeper.wait() }
            ) { diagnostics in
                makeBootstrap(diagnostics: diagnostics) { _, _ in
                    throw TestSessionError.saveFailed
                }
            }
        )

        session.rename("Retained")
        await waitForWaiter(in: sleeper)
        await sleeper.resumeAll()
        await waitForEvent(.saveFailed, in: capture)

        XCTAssertEqual(session.document.title, "Retained")
        XCTAssertTrue(session.statusMessage?.contains("Autosave failed") == true)
        XCTAssertEqual(
            capture.events.last(where: { $0.code == .saveFailed })?.publicFields["trigger"],
            "autosave"
        )
        XCTAssertEqual(
            capture.events.last(where: { $0.code == .saveFailed })?.publicFields["duration_ms"],
            "0"
        )
    }

    func testRescheduleWhileSaveIsInFlightDoesNotOrphanNewAutosave() async {
        let capture = DiagnosticCapture()
        defer { capture.attach(to: self) }
        let sleeper = ManualTestSleeper()
        let gate = InFlightSaveGate()
        let session = NoteSession(
            dependencies: makeDependencies(
                capture: capture,
                sleep: { _ in await sleeper.wait() }
            ) { diagnostics in
                makeBootstrap(diagnostics: diagnostics) { archive, revision in
                    try await gate.save(archive: archive, revision: revision)
                }
            }
        )

        session.rename("First")
        await waitForWaiter(in: sleeper)
        await sleeper.resumeAll()
        await gate.waitUntilFirstSaveStarts()

        session.rename("Second")
        await waitForWaiter(in: sleeper)
        await gate.failFirstSave()
        await sleeper.resumeAll()
        await capture.wait(for: .saveFinished)

        let revisions = await gate.revisions
        XCTAssertEqual(revisions, [1, 2])
        XCTAssertFalse(capture.events.map(\.code).contains(.saveFailed))
        XCTAssertEqual(session.statusMessage, "Autosaved")
    }

    func testReducerFailureAndNoopProduceDistinctEvents() {
        let capture = DiagnosticCapture()
        defer { capture.attach(to: self) }
        let sleeper = ManualTestSleeper()
        let session = NoteSession(
            dependencies: makeDependencies(
                capture: capture,
                sleep: { _ in await sleeper.wait() }
            ) { diagnostics in
                makeBootstrap(diagnostics: diagnostics) { _, _ in .written }
            }
        )

        session.moveBlock(id: session.document.blocks[0].id, direction: .up)
        session.deleteBlock(id: UUID())

        XCTAssertTrue(capture.events.map(\.code).contains(.noteMutationNoop))
        XCTAssertTrue(capture.events.map(\.code).contains(.noteMutationFailed))
        XCTAssertTrue(session.statusMessage?.contains("Update failed") == true)
    }

    func testSaveReportsStaleDispositionWithoutTreatingItAsFailure() async {
        let capture = DiagnosticCapture()
        defer { capture.attach(to: self) }
        let session = NoteSession(
            dependencies: makeDependencies(capture: capture) { diagnostics in
                makeBootstrap(diagnostics: diagnostics) { _, _ in
                    .skippedStale(latestSeenRevision: 4)
                }
            }
        )

        let outcome = await session.saveNow(trigger: .background)

        XCTAssertEqual(outcome, .saved(.skippedStale(latestSeenRevision: 4)))
        XCTAssertEqual(session.statusMessage, "Note saved")
        XCTAssertEqual(capture.events.last?.code, .saveFinished)
        XCTAssertEqual(capture.events.last?.publicFields["disposition"], "skipped-stale")
        XCTAssertEqual(capture.events.last?.publicFields["trigger"], "background")
    }

    func testManualSaveFailureReportsDurationAndOutcome() async {
        let capture = DiagnosticCapture()
        defer { capture.attach(to: self) }
        let dates = Mutex([
            Date(timeIntervalSince1970: 100),
            Date(timeIntervalSince1970: 100.25),
        ])
        let session = NoteSession(
            dependencies: makeDependencies(
                capture: capture,
                now: {
                    dates.withLock { values in
                        values.removeFirst()
                    }
                }
            ) { diagnostics in
                makeBootstrap(diagnostics: diagnostics) { _, _ in
                    throw TestSessionError.saveFailed
                }
            }
        )

        let outcome = await session.saveNow()

        XCTAssertEqual(outcome, .failed)
        XCTAssertEqual(capture.events.map(\.code), [.noteLoaded, .saveStarted, .saveFailed])
        XCTAssertEqual(capture.events.last?.publicFields["duration_ms"], "250")
        XCTAssertEqual(capture.events.last?.publicFields["trigger"], "manual")
    }
}

private actor ManualTestSleeper {
    private var continuations: [CheckedContinuation<Void, Never>] = []

    var waiterCount: Int {
        continuations.count
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            continuations.append(continuation)
        }
    }

    func resumeAll() {
        let pending = continuations
        continuations.removeAll()
        pending.forEach { $0.resume() }
    }
}

private actor SaveCapture {
    private(set) var revisions: [UInt64] = []

    func record(archive: NoteArchive, revision: UInt64) {
        revisions.append(revision)
    }
}

private actor InFlightSaveGate {
    private(set) var revisions: [UInt64] = []
    private var didStartFirstSave = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var firstSaveContinuation: CheckedContinuation<
        NoteArchiveSaveDisposition,
        any Error
    >?

    func save(
        archive _: NoteArchive,
        revision: UInt64
    ) async throws -> NoteArchiveSaveDisposition {
        revisions.append(revision)
        guard revision == 1 else {
            return .written
        }

        didStartFirstSave = true
        let waiters = startWaiters
        startWaiters.removeAll()
        waiters.forEach { $0.resume() }
        return try await withCheckedThrowingContinuation { continuation in
            firstSaveContinuation = continuation
        }
    }

    func waitUntilFirstSaveStarts() async {
        if didStartFirstSave {
            return
        }
        await withCheckedContinuation { continuation in
            startWaiters.append(continuation)
        }
    }

    func failFirstSave() {
        firstSaveContinuation?.resume(throwing: TestSessionError.saveFailed)
        firstSaveContinuation = nil
    }
}

private enum TestSessionError: LocalizedError {
    case loadFailed
    case saveFailed
    case unexpectedBootstrap

    var errorDescription: String? {
        switch self {
        case .loadFailed:
            "Test load failed"
        case .saveFailed:
            "Test save failed"
        case .unexpectedBootstrap:
            "UI testing unexpectedly bootstrapped persistence"
        }
    }
}

private func makeDependencies(
    capture: DiagnosticCapture,
    now: @escaping @Sendable () -> Date = { Date(timeIntervalSince1970: 100) },
    sleep: @escaping @Sendable (Duration) async throws -> Void = { _ in },
    bootstrap: @escaping @Sendable (DiagnosticsSink) throws -> NoteSessionBootstrap
) -> NoteSessionDependencies {
    NoteSessionDependencies(
        isUITesting: false,
        diagnostics: capture.sink,
        now: now,
        sleep: sleep,
        bootstrap: bootstrap
    )
}

private func makeBootstrap(
    diagnostics _: DiagnosticsSink,
    save: @escaping NoteArchiveSaveOperation
) -> NoteSessionBootstrap {
    let archive = makeStarterNoteArchive(now: Date(timeIntervalSince1970: 100))
    return NoteSessionBootstrap(
        result: NoteLoadResult(archive: archive, origin: .created),
        save: save
    )
}

private func waitForWaiter(in sleeper: ManualTestSleeper) async {
    await waitForWaiterCount(1, in: sleeper)
}

private func waitForWaiterCount(_ count: Int, in sleeper: ManualTestSleeper) async {
    for _ in 0..<1_000 {
        if await sleeper.waiterCount >= count {
            return
        }
        await Task.yield()
    }
    XCTFail("Expected \(count) suspended autosave task(s)")
}

private func waitForSave(in saves: SaveCapture) async {
    for _ in 0..<1_000 {
        let revisions = await saves.revisions
        if !revisions.isEmpty {
            return
        }
        await Task.yield()
    }
    XCTFail("Expected an archive save")
}

private func waitForEvent(_ code: DiagnosticCode, in capture: DiagnosticCapture) async {
    await capture.wait(for: code)
}
