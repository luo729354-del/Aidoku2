import UIKit

// The home and full-screen reader controllers each own one of these.
// No window-wide recognizer: the same touch cannot close two presentations.
@MainActor
final class OfflineEdgeBack: NSObject, UIGestureRecognizerDelegate {
    private let enabled: () -> Bool
    private let back: () -> Void

    init(on view: UIView, enabled: @escaping () -> Bool, back: @escaping () -> Void) {
        self.enabled = enabled
        self.back = back
        super.init()
        for side in [UIRectEdge.left, UIRectEdge.right] {
            let edge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handle(_:)))
            edge.edges = side
            edge.delegate = self
            view.addGestureRecognizer(edge)
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard enabled(), touch.type == .direct else { return false }
        var target = touch.view
        while let current = target {
            if current is UIControl { return false }
            if let scroll = current as? UIScrollView,
               scroll.isZooming || scroll.zoomScale > scroll.minimumZoomScale + 0.01 { return false }
            if current === gestureRecognizer.view { break }
            target = current.superview
        }
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard enabled(), let edge = gestureRecognizer as? UIScreenEdgePanGestureRecognizer,
              edge.numberOfTouches == 1 else { return false }
        let speed = edge.velocity(in: edge.view)
        let delta = edge.translation(in: edge.view)
        let motion = speed == .zero ? delta : speed
        let inward = edge.edges == .left ? motion.x : -motion.x
        return inward > abs(motion.y) * 1.3
    }

    // Give an inward edge swipe priority over page turns. Touches away from
    // the edge and vertical drags remain with the original scroll view.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        guard enabled(), let scroll = otherGestureRecognizer.view as? UIScrollView,
              let host = gestureRecognizer.view, scroll.isDescendant(of: host) else { return false }
        return otherGestureRecognizer === scroll.panGestureRecognizer
    }

    @objc private func handle(_ edge: UIScreenEdgePanGestureRecognizer) {
        guard edge.state == .ended, enabled() else { return }
        let delta = edge.translation(in: edge.view)
        let inward = edge.edges == .left ? delta.x : -delta.x
        guard inward >= 60, inward > abs(delta.y) * 1.3 else { return }
        back()
    }
}
