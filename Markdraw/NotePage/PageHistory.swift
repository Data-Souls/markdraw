import Foundation

/// The steps that can be undone and redone. Text and ink share them, so that undoing always takes back the latest change.
struct PageHistory<State> {
    enum Change: Equatable {
        /// Typing and deleting. Many of these in a row become one step.
        case typing(TextEdit, startsLine: Bool)
        case other
    }

    private struct Typing {
        let edit: TextEdit
        let time: TimeInterval
    }

    private var past: [State] = []
    private var future: [State] = []
    private var typing: Typing?
    private let limit: Int

    init(limit: Int = 200) {
        self.limit = limit
    }

    var canUndo: Bool {
        !past.isEmpty
    }

    var canRedo: Bool {
        !future.isEmpty
    }

    /// Adds a step that leads back to `previous`, which is how everything was before the change.
    mutating func record(_ change: Change, from previous: State, at time: TimeInterval) {
        let isContinued = continuesTyping(change, at: time)
        if case let .typing(edit, _) = change {
            typing = Typing(edit: edit, time: time)
        } else {
            typing = nil
        }
        future.removeAll()
        guard !isContinued else {
            return
        }
        past.append(previous)
        if past.count > limit {
            past.removeFirst(past.count - limit)
        }
    }

    /// Makes the next change a step of its own.
    mutating func endTyping() {
        typing = nil
    }

    mutating func undo(from current: State) -> State? {
        typing = nil
        guard let state = past.popLast() else {
            return nil
        }
        future.append(current)
        return state
    }

    mutating func redo(from current: State) -> State? {
        typing = nil
        guard let state = future.popLast() else {
            return nil
        }
        past.append(current)
        return state
    }

    private func continuesTyping(_ change: Change, at time: TimeInterval) -> Bool {
        guard let typing, case let .typing(edit, startsLine) = change, !startsLine else {
            return false
        }
        let last = typing.edit
        return time - typing.time < 1.5
            && edit.location + edit.oldLength == last.location + last.newLength
            && (edit.newLength == 0) == (last.newLength == 0)
    }
}

/// Lets the system's undo buttons, gestures and shortcuts use the page's own history.
///
/// UIKit and PencilKit keep registering their own steps with it. Those would only undo their half of the page, so they are
/// dropped.
final class PageUndoManager: UndoManager {
    @MainActor
    protocol Handler: AnyObject {
        var canUndoPageChange: Bool { get }
        var canRedoPageChange: Bool { get }
        func undoPageChange()
        func redoPageChange()
    }

    @MainActor weak var handler: (any Handler)?

    override init() {
        super.init()
        super.disableUndoRegistration()
    }

    override var isUndoRegistrationEnabled: Bool {
        false
    }

    override func enableUndoRegistration() {}

    override func disableUndoRegistration() {}

    override func registerUndo(withTarget target: Any, selector: Selector, object anObject: Any?) {}

    /// Has the system's undo buttons look again at whether there is something to undo.
    func stepsDidChange() {
        NotificationCenter.default.post(name: .NSUndoManagerCheckpoint, object: self)
        NotificationCenter.default.post(name: .NSUndoManagerDidCloseUndoGroup, object: self)
    }

    override var canUndo: Bool {
        MainActor.assumeIsolated { handler?.canUndoPageChange ?? false }
    }

    override var canRedo: Bool {
        MainActor.assumeIsolated { handler?.canRedoPageChange ?? false }
    }

    override func undo() {
        MainActor.assumeIsolated { handler?.undoPageChange() }
    }

    override func redo() {
        MainActor.assumeIsolated { handler?.redoPageChange() }
    }
}
