#if os(iOS)
import SwiftUI
import UIKit

/// A finger across a row, or two on a trackpad. Up and down stays with the list.
struct Across: UIGestureRecognizerRepresentable {
    let id: String
    let desk: Desk

    final class Judge: NSObject, UIGestureRecognizerDelegate {
        var last: CGFloat = 0
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let speed = (gesture as? UIPanGestureRecognizer)?.velocity(in: gesture.view) else { return false }
            return abs(speed.x) > abs(speed.y) * 1.2
        }
        // The list waits for this to say it isn't a swipe, which it does at once.
        func gestureRecognizer(_: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView && other is UIPanGestureRecognizer
        }
    }
    func makeCoordinator(converter _: CoordinateSpaceConverter) -> Judge { Judge() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.allowedScrollTypesMask = .continuous
        pan.maximumNumberOfTouches = 1
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let x = pan.translation(in: pan.view?.window).x
        let by = x - context.coordinator.last
        switch pan.state {
        case .began:
            context.coordinator.last = x
            if !desk.swipeBegan(on: id) { pan.state = .cancelled }
        case .changed:
            context.coordinator.last = x
            // A finger is on the row itself; a trackpad isn't.
            desk.swipeMoved(by: pan.numberOfTouches > 0 ? by : Desk.calm(by))
        case .ended: desk.swipeEnded()
        case .cancelled, .failed: desk.swipeEnded(cancelled: true)
        default: break
        }
    }
}

/// The page with a keyboard: every key, listed when ⌘ is held down.
public struct Keyed: UIViewControllerRepresentable {
    let desk: Desk
    let page: SmewView
    public init(desk: Desk, page: SmewView) { (self.desk, self.page) = (desk, page) }
    public func makeUIViewController(context _: Context) -> UIViewController { KeyedController(desk, page) }
    public func updateUIViewController(_ controller: UIViewController, context _: Context) {
        // Read here so that this runs whenever something opens or closes.
        _ = (desk.store.draft?.step, desk.store.letter?.row.id, desk.sheet)
        (controller as? KeyedController)?.takeKeys()
    }
}

private final class KeyedController: UIHostingController<SmewView> {
    private let desk: Desk
    init(_ desk: Desk, _ page: SmewView) {
        self.desk = desk
        super.init(rootView: page)
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { nil }

    override var canBecomeFirstResponder: Bool { true }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        view.backgroundColor = UIColor(Plumage.background)
        becomeFirstResponder()
        // A text field takes the keys while it's typed in, and gives them back.
        for name in [UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification, UIApplication.didBecomeActiveNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(takeKeys), name: name, object: nil)
        }
    }
    @objc func takeKeys() {
        // A text field that fades away holds on to the keys, so they're taken from it.
        DispatchQueue.main.async { [weak self] in
            if let self, !self.isFirstResponder, !self.desk.writes || !self.typing { self.becomeFirstResponder() }
        }
    }
    private var typing: Bool { desk.writes && (view.window?.typing ?? false) }

    private static let named = [UIKeyCommand.inputDownArrow: "down", UIKeyCommand.inputUpArrow: "up", UIKeyCommand.inputEscape: "escape",
                                UIKeyCommand.inputPageDown: "pagedown", UIKeyCommand.inputPageUp: "pageup", "\r": "return", " ": "space"]
    private static let titles = ["j": "Next", "k": "Previous", "\r": "Open", "w": "Why It's Here", "s": "Seen", "d": "Delete", "l": "Let Go of What's Done or Quiet",
                                 "u": "Undo", "n": "New Email", "a": "All Mail, or Answer", "r": "Check for Mail", "m": "Menu", "f": "Font and Size, or Forward", "?": "Keys and Swipes"]

    override var keyCommands: [UIKeyCommand]? {
        var keys: [(String, UIKeyModifierFlags)] = [(UIKeyCommand.inputEscape, []), (".", .command), ("\r", .command)]
        if !typing {
            keys += [("z", .command)]
            keys += (["j", "k", "\r", "w", "s", "d", "l", "u", "n", "a", "r", "m", "f", "?", "1", "2", "3", "q", " "]
                + [UIKeyCommand.inputDownArrow, UIKeyCommand.inputUpArrow, UIKeyCommand.inputPageDown, UIKeyCommand.inputPageUp]).map { ($0, []) }
        }
        return keys.map { input, held in
            let key = UIKeyCommand(input: input, modifierFlags: held, action: #selector(pressed))
            key.wantsPriorityOverSystemBehavior = true
            if held.isEmpty, let title = Self.titles[input] { key.discoverabilityTitle = title }
            if input == "\r", held == .command { key.discoverabilityTitle = "Send" }
            return key
        }
    }
    @objc private func pressed(_ key: UIKeyCommand) {
        guard let input = key.input else { return }
        // Not every keyboard for an iPad has Escape.
        if input == "." { _ = desk.key("escape"); return }
        _ = desk.key(Self.named[input] ?? input, command: key.modifierFlags.contains(.command), typing: typing)
    }
}

private extension UIView {
    /// Whether a text field in here has the keys.
    var typing: Bool { isFirstResponder && self is UITextInput || subviews.contains { $0.typing } }
}
#endif
