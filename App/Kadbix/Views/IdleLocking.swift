// SPDX-License-Identifier: MPL-2.0
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Runs the idle lock of one window (`IdleLock`), and tells it what the user does there.
struct IdleLocking: ViewModifier {
    let session: VaultSession
    @State private var idle: IdleLock
    @State private var wasInBackground = false
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
    @State private var watcher = ActivityWatcher()
    #endif

    /// `idle`: the tests' own.
    init(session: VaultSession, idle: IdleLock? = nil) {
        self.session = session
        _idle = State(initialValue: idle ?? Self.lock(session))
    }

    /// The app's own: it locks the session's vault.
    static func lock(_ session: VaultSession) -> IdleLock { IdleLock { [weak session] in session?.lockWhenIdle() } }

    func body(content: Content) -> some View {
        content
            .task { await idle.run(clock: ContinuousClock()) }
            .onChange(of: session.unlock.opens) { idle.restart() }
            // The file picker runs outside the app, which sees no touch in it: opening it and leaving it count.
            .onChange(of: session.isPickingFile) { idle.activity() }
            // Coming back to the app is the user's doing; the end of a call or of a system alert may not be.
            .onChange(of: scenePhase) {
                if scenePhase == .background { wasInBackground = true }
                guard scenePhase == .active, wasInBackground else { return }
                wasInBackground = false
                idle.activity()
            }
            #if os(iOS)
            .background {
                WindowSceneReader { scene in watcher.watch(scene) { [idle] in idle.activity() } }
            }
            #endif
    }
}

#if os(iOS)
/// Hears what the user does in the windows of one scene: sheets and alerts are in them too.
@MainActor
final class ActivityWatcher: NSObject {
    private(set) weak var scene: UIWindowScene?
    private var observers: [any NSObjectProtocol] = []
    fileprivate private(set) var heard: @MainActor () -> Void = {}

    func watch(_ scene: UIWindowScene, heard: @escaping @MainActor () -> Void) {
        self.heard = heard
        guard scene !== self.scene else { return }
        self.scene = scene
        stop()
        scene.windows.forEach(watch)
        observe(UIWindow.didBecomeVisibleNotification) { [weak self] note in
            if let window = note.object as? UIWindow { self?.watch(window) }
        }
        // The system keyboard is outside the app, which sees no touch on it: the text it changes. Also dictation and AutoFill.
        for name in [UITextField.textDidChangeNotification, UITextView.textDidChangeNotification] {
            observe(name) { [weak self] note in self?.used(note.object) }
        }
        // VoiceOver and Switch Control take the gestures for themselves: the element they move to.
        observe(UIAccessibility.elementFocusedNotification) { [weak self] note in
            self?.used(note.userInfo?[UIAccessibility.focusedElementUserInfoKey])
        }
    }

    isolated deinit { stop() }

    private func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }

    /// Something was done to `element`, a view or an accessibility element: heard unless it is known to be in another scene, or
    /// in none.
    private func used(_ element: Any?) {
        var element = element
        while let inner = element as? UIAccessibilityElement { element = inner.accessibilityContainer }
        if let view = element as? UIView, view.window?.windowScene == nil || view.window?.windowScene !== scene { return }
        heard()
    }

    private func watch(_ window: UIWindow) {
        let known = (window.gestureRecognizers ?? []).contains { ($0 as? ActivityRecognizer)?.watcher === self }
        guard window.windowScene === scene, !known else { return }
        window.addGestureRecognizer(ActivityRecognizer(watcher: self))
        // The pointer goes to recognizers of its own kinds only: its wheel, then its moves.
        window.addGestureRecognizer(WheelRecognizer(watcher: self))
        window.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(pointerMoved)))
    }

    @objc func pointerMoved() { heard() }

    private func observe(_ name: Notification.Name, _ action: @escaping @MainActor (Notification) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { note in
            // UIKit posts these on the main thread.
            nonisolated(unsafe) let note = note
            MainActor.assumeIsolated { action(note) }
        })
    }
}

/// Sees the touches and the keys of its window, and takes none.
final class ActivityRecognizer: UIGestureRecognizer {
    private(set) weak var watcher: ActivityWatcher?

    init(watcher: ActivityWatcher) {
        self.watcher = watcher
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }

    override func shouldReceive(_ event: UIEvent) -> Bool {
        watcher?.heard()
        return false
    }
}

/// The same for the wheel, or two fingers on a trackpad: the system offers those to a pan that asks for them.
final class WheelRecognizer: UIPanGestureRecognizer {
    private weak var watcher: ActivityWatcher?

    init(watcher: ActivityWatcher) {
        self.watcher = watcher
        super.init(target: nil, action: nil)
        allowedScrollTypesMask = .all
        allowedTouchTypes = []
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }

    override func shouldReceive(_ event: UIEvent) -> Bool {
        watcher?.heard()
        return false
    }
}
#endif
