import SwiftUI
import UIKit

// Observe touches without cancelling buttons, scrolling, or pinch gestures.
struct InteractionMonitor:UIViewRepresentable {
    var activity:(Bool)->Void
    func makeUIView(context:Context)->TouchObserverView { let view=TouchObserverView();view.activity=activity;return view }
    func updateUIView(_ view:TouchObserverView,context:Context) { view.activity=activity }
    static func dismantleUIView(_ view:TouchObserverView,coordinator:()) { view.removeObserver() }
}
final class TouchObserverView:UIView,UIGestureRecognizerDelegate {
    var activity:((Bool)->Void)?
    private weak var observedWindow:UIWindow?
    private var recognizer:PassiveTouches?
    override func didMoveToWindow() {
        super.didMoveToWindow();removeObserver()
        guard let window else { return }
        let recognizer=PassiveTouches();recognizer.activity={ [weak self] active in self?.activity?(active) }
        recognizer.cancelsTouchesInView=false;recognizer.delaysTouchesBegan=false;recognizer.delaysTouchesEnded=false
        recognizer.delegate=self;window.addGestureRecognizer(recognizer);self.recognizer=recognizer;observedWindow=window
    }
    func removeObserver() { if let recognizer { observedWindow?.removeGestureRecognizer(recognizer) };recognizer=nil;observedWindow=nil }
    func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldRecognizeSimultaneouslyWith otherGestureRecognizer:UIGestureRecognizer)->Bool { true }
}
private final class PassiveTouches:UIGestureRecognizer {
    var activity:((Bool)->Void)?
    private var active=Set<UITouch>()
    override func touchesBegan(_ touches:Set<UITouch>,with event:UIEvent) { active.formUnion(touches);activity?(true);state = state == .possible ? .began : .changed }
    override func touchesMoved(_ touches:Set<UITouch>,with event:UIEvent) { activity?(true);state = .changed }
    override func touchesEnded(_ touches:Set<UITouch>,with event:UIEvent) { active.subtract(touches);activity?(!active.isEmpty);state = active.isEmpty ? .ended : .changed }
    override func touchesCancelled(_ touches:Set<UITouch>,with event:UIEvent) { active.subtract(touches);activity?(!active.isEmpty);if active.isEmpty { state = .cancelled } }
    override func reset() { if !active.isEmpty { activity?(false) };active.removeAll();super.reset() }
}
