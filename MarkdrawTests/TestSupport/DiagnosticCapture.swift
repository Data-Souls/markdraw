import Synchronization
import XCTest

@testable import Markdraw

final class DiagnosticCapture: Sendable {
    private let state = Mutex(DiagnosticCaptureState())

    var sink: DiagnosticsSink {
        DiagnosticsSink { [self] event in
            let continuations = state.withLock { state in
                state.events.append(event)
                return state.waiters.removeValue(forKey: event.code) ?? []
            }
            continuations.forEach { $0.resume() }
        }
    }

    var events: [DiagnosticEvent] {
        state.withLock { $0.events }
    }

    func wait(for code: DiagnosticCode) async {
        if events.contains(where: { $0.code == code }) {
            return
        }

        await withCheckedContinuation { continuation in
            var shouldResume = false
            state.withLock { state in
                if state.events.contains(where: { $0.code == code }) {
                    shouldResume = true
                } else {
                    state.waiters[code, default: []].append(continuation)
                }
            }
            if shouldResume {
                continuation.resume()
            }
        }
    }

    func attach(to testCase: XCTestCase, name: String = "Markdraw diagnostic events") {
        let attachment = XCTAttachment(string: diagnosticTrace(events))
        attachment.name = name
        attachment.lifetime = .deleteOnSuccess
        testCase.add(attachment)
    }
}

private struct DiagnosticCaptureState {
    var events: [DiagnosticEvent] = []
    var waiters: [DiagnosticCode: [CheckedContinuation<Void, Never>]] = [:]
}

func diagnosticTrace(_ events: [DiagnosticEvent]) -> String {
    events.map { event in
        let descriptor = diagnosticDescriptor(for: event)
        let privateMarker = descriptor.privateSummary.isEmpty ? "" : " private=<redacted>"
        let hashMarker = descriptor.privateHashSummary.isEmpty ? "" : " hashes=<redacted>"
        return "[\(descriptor.level.rawValue)] \(descriptor.category.rawValue) \(descriptor.code) \(descriptor.publicSummary)\(privateMarker)\(hashMarker)"
    }.joined(separator: "\n")
}

func attachPersistenceManifest(
    for directory: URL,
    to testCase: XCTestCase,
    fileManager: FileManager = .default
) {
    let attachment = XCTAttachment(
        string: persistenceManifest(for: directory, fileManager: fileManager)
    )
    attachment.name = "Redacted persistence manifest"
    attachment.lifetime = .deleteOnSuccess
    testCase.add(attachment)
}

func persistenceManifest(
    for directory: URL,
    fileManager: FileManager = .default
) -> String {
    do {
        let urls = try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        let entries = try urls.map { url in
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
            return (
                kind: values.isDirectory == true ? "directory" : persistenceKind(url.pathExtension),
                byteCount: values.fileSize ?? 0
            )
        }.sorted { left, right in
            if left.kind == right.kind {
                return left.byteCount < right.byteCount
            }
            return left.kind < right.kind
        }

        if entries.isEmpty {
            return "entry_count=0"
        }

        return (["entry_count=\(entries.count)"] + entries.enumerated().map { index, entry in
            "entry_\(index + 1) kind=\(entry.kind) byte_count=\(entry.byteCount)"
        }).joined(separator: "\n")
    } catch {
        let snapshot = DiagnosticErrorSnapshot(error)
        return "manifest_error_type=\(snapshot.type) domain=\(snapshot.domain) code=\(snapshot.code)"
    }
}

private func persistenceKind(_ pathExtension: String) -> String {
    switch pathExtension.lowercased() {
    case "markdrawnote":
        "note-archive"
    case "markdraw":
        "drawing-archive"
    case "png":
        "png"
    default:
        "other"
    }
}
