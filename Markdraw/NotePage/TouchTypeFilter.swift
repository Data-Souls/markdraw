import UIKit

/// Makes a view's gestures ignore some types of touches, such as the Pencil's.
///
/// UIKit adds gestures to a text view while it is in use, so every one of them has to go through `add(_:)`.
@MainActor
final class TouchTypeFilter {
    private struct Gesture {
        weak var recognizer: UIGestureRecognizer?
        let allowedTypes: [NSNumber]
    }

    private var gestures: [Gesture] = []

    var ignoredTypes: Set<UITouch.TouchType> = [] {
        didSet {
            guard ignoredTypes != oldValue else {
                return
            }
            gestures.removeAll { $0.recognizer == nil }
            gestures.forEach(apply)
        }
    }

    func add(_ recognizer: UIGestureRecognizer) {
        if let gesture = gestures.first(where: { $0.recognizer === recognizer }) {
            apply(to: gesture)
            return
        }
        let gesture = Gesture(recognizer: recognizer, allowedTypes: recognizer.allowedTouchTypes)
        gestures.append(gesture)
        apply(to: gesture)
    }

    private func apply(to gesture: Gesture) {
        let ignored = ignoredTypes.map { NSNumber(value: $0.rawValue) }
        gesture.recognizer?.allowedTouchTypes = gesture.allowedTypes.filter { !ignored.contains($0) }
    }
}
