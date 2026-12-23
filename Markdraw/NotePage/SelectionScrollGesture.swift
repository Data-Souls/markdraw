import UIKit

/// Scrolls the page while text is being selected at the top or the bottom of the window.
///
/// UIKit does this for text views that scroll by themselves, but not for one that is part of a page. This gesture belongs on
/// the text view and only watches the touch. It is never recognized, and it doesn't keep others from being recognized.
final class SelectionScrollGesture: UIGestureRecognizer {
    private weak var canvas: PageCanvasView?
    /// The text view's own gesture that selects something.
    private weak var selecting: UIGestureRecognizer?
    private var locationInWindow = CGPoint.zero
    private var displayLink: CADisplayLink?

    init(canvas: PageCanvasView) {
        self.canvas = canvas
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }

    /// Whether a touch is selecting text right now.
    var isSelecting: Bool {
        selecting.map(selects) ?? false
    }

    override func canPrevent(_ gesture: UIGestureRecognizer) -> Bool {
        false
    }

    override func canBePrevented(by gesture: UIGestureRecognizer) -> Bool {
        false
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches {
            if let gesture = touch.gestureRecognizers?.first(where: selects) {
                selecting = gesture
                locationInWindow = touch.location(in: nil)
                start()
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = .failed
    }

    override func reset() {
        displayLink?.invalidate()
        displayLink = nil
        selecting = nil
    }

    /// The text view only reports the new selection at the end, but its own gesture for it is active until then. Scrolling
    /// is a gesture of the page.
    private func selects(_ gesture: UIGestureRecognizer) -> Bool {
        gesture !== self && gesture.view === view && (gesture.state == .began || gesture.state == .changed)
    }

    private func start() {
        guard displayLink == nil else {
            return
        }
        let displayLink = CADisplayLink(target: self, selector: #selector(scroll))
        displayLink.add(to: .main, forMode: .common)
        self.displayLink = displayLink
    }

    @objc private func scroll(_ displayLink: CADisplayLink) {
        guard let canvas, !canvas.isDragging, !canvas.isZooming, let selecting, isSelecting else {
            return
        }
        let y = canvas.convert(locationInWindow, from: nil).y
        let speed = selectionScrollSpeed(at: y, between: canvas.bounds.minY, and: canvas.bounds.maxY)
        guard speed != 0 else {
            return
        }
        canvas.scroll(by: speed * (displayLink.targetTimestamp - displayLink.timestamp))
        // A touch that rests is over other text now, but the text view only looks for that when its gesture changes.
        selecting.state = .changed
    }
}

/// How fast the page scrolls down when text is selected at a height in the window, in points per second. It is negative
/// when the page scrolls up.
func selectionScrollSpeed(at y: Double, between top: Double, and bottom: Double) -> Double {
    let edge = 44.0
    let distance = if y > bottom - edge {
        y - (bottom - edge)
    } else {
        min(y - (top + edge), 0)
    }
    guard distance != 0 else {
        return 0
    }
    let speed = 100 + 900 * min(abs(distance) / edge, 1)
    return distance > 0 ? speed : -speed
}
