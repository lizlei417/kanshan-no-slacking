import AppKit

/// Screen coordinates keep drag deltas stable as the panel itself moves.
final class Gestures {
    var single: (() -> Void)?, double: (() -> Void)?, dropped: (() -> Void)?
    var singleAt: ((CGPoint) -> Void)?
    var rapidTapAt: ((CGPoint, Int) -> Void)?
    var move: ((CGPoint) -> Void)?
    private var down = CGPoint.zero, origin = CGPoint.zero, downLocal = CGPoint.zero
    private var pending: Timer?
    private(set) var held = false
    private var dragging = false
    func cancelClick() { pending?.invalidate(); pending = nil }
    func press(at point: CGPoint, windowOrigin: CGPoint, localPoint: CGPoint? = nil) {
        cancelClick(); held = true; dragging = false
        down = point; origin = windowOrigin; downLocal = localPoint ?? .zero
    }
    func drag(to point: CGPoint) {
        guard held else { return }
        let dx = point.x - down.x, dy = point.y - down.y
        if hypot(dx, dy) > 4 { dragging = true }
        if dragging { move?(CGPoint(x: origin.x + dx, y: origin.y + dy)) }
    }
    func release(clickCount: Int) {
        guard held else { return }
        held = false
        if dragging { dragging = false; dropped?(); return }
        if clickCount == 2 { double?(); return }
        if clickCount >= 3 {
            rapidTapAt?(downLocal, clickCount)
            return
        }
        guard clickCount == 1 else { return }
        let capturedLocal = downLocal
        pending = Timer.scheduledTimer(withTimeInterval: NSEvent.doubleClickInterval, repeats: false) { [weak self] _ in
            self?.singleAt?(capturedLocal)
            self?.single?()
        }
    }
}
