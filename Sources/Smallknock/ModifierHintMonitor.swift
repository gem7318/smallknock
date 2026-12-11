import AppKit

/// A nonactivating pop-up cannot rely on local modifier events. Reading the modifier state while
/// a question surface is visible also works from another app, without a keyboard event tap.
@MainActor
final class ModifierHintMonitor {
    private let store: AskStore
    private var timer: Timer?
    private var lastControlHeld = false

    init(store: AskStore) {
        self.store = store
    }

    func sync() {
        guard store.isListOpen || !store.panelAsks.isEmpty else {
            timer?.invalidate()
            timer = nil
            lastControlHeld = false
            store.revealHeld = false
            return
        }
        guard timer == nil else { return }
        sample(force: true)
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
        timer.tolerance = 0.025
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func sample(force: Bool = false) {
        let held = NSEvent.modifierFlags.contains(.control)
        guard force || held != lastControlHeld else { return }
        lastControlHeld = held
        store.revealHeld = held
    }
}
