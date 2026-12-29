import AppKit

/// Remembers the page responder hidden by ⌘H or display sleep so unhiding / wake restores keyboard focus only when
/// nothing else took focus in the meantime. Keyed by the real AppKit window so an in-window Peek shares its parent
/// window's responder record.
@MainActor
final class HiddenPageFocusMemory {
    static let shared = HiddenPageFocusMemory()

    private final class WindowState {
        var generation = 0
        var entry: Entry?
        var keyObserver: NSObjectProtocol?
        var becomingKey = false

        deinit {
            if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
        }
    }

    private struct Entry {
        weak var responder: NSView?
        weak var pageRoot: NSView?
        weak var fallbackResponder: NSResponder?
        let generation: Int
    }

    private let states = NSMapTable<NSWindow, WindowState>(keyOptions: .weakMemory, valueOptions: .strongMemory)
    private var isApplying = false

    private func state(for window: NSWindow) -> WindowState {
        if let existing = states.object(forKey: window) { return existing }
        let created = WindowState()
        states.setObject(created, forKey: window)
        return created
    }

    /// Marks any user press or external responder change inside `window` as invalidating a pending focus restore.
    func noteFocusMutation(in window: NSWindow?) {
        guard !isApplying, let window, let state = states.object(forKey: window) else { return }
        if state.becomingKey { return }
        clearEntry(in: state)
        state.generation &+= 1
    }

    /// Runs `body` while `window.becomeKey()` executes so AppKit's internal fallback responder sync does not cancel a
    /// deferred wake restore before `didBecomeKeyNotification` runs.
    func duringBecomeKey(in window: NSWindow, _ body: () -> Void) {
        guard let state = states.object(forKey: window), state.entry != nil else { body(); return }
        let was = state.becomingKey
        state.becomingKey = true
        defer { state.becomingKey = was }
        body()
    }

    /// Hides `pageRoot`, capturing its first responder if one inside `pageRoot` currently holds focus.
    /// Does nothing if `pageRoot` is already hidden so overlapping ⌘H and display sleep keep the original record.
    /// When hiding another sibling pane/view in the same window whose previous hide advanced AppKit's key-view loop,
    /// keeps the original entry and only advances `fallbackResponder`.
    func hidePageView(_ pageRoot: NSView) {
        guard !pageRoot.isHidden else { return }
        let window = pageRoot.window
        if let window, let ws = states.object(forKey: window), var existing = ws.entry,
           existing.generation == ws.generation,
           existing.pageRoot?.isHidden == true,
           window.firstResponder === existing.fallbackResponder {
            isApplying = true
            pageRoot.isHidden = true
            isApplying = false
            existing.fallbackResponder = window.firstResponder
            ws.entry = existing
            return
        }
        let savedResponder: NSView?
        if let window, let current = window.firstResponder as? NSView, current.isDescendant(of: pageRoot) {
            // An AppKit field editor detaches when its text field hides; save its owning control instead.
            if let editor = current as? NSTextView, editor.isFieldEditor,
               let owner = editor.delegate as? NSView, owner.isDescendant(of: pageRoot) {
                savedResponder = owner
            } else {
                savedResponder = current
            }
        } else {
            savedResponder = nil
        }
        isApplying = true
        pageRoot.isHidden = true
        isApplying = false
        guard let window, let savedResponder else { return }
        let ws = state(for: window)
        ws.generation &+= 1
        ws.entry = Entry(responder: savedResponder, pageRoot: pageRoot,
                         fallbackResponder: window.firstResponder, generation: ws.generation)
        if ws.keyObserver == nil {
            ws.keyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification, object: window, queue: nil
            ) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    guard let self, let window else { return }
                    self.tryRestore(in: window, pageRoot: nil)
                }
            }
        }
    }

    /// Pulses a hidden container once so Chromium registers `WasHidden()` on popups that bypassed `startsHidden`,
    /// without dropping focus or invalidating any pending focus record.
    func pulseHiddenView(_ pageRoot: NSView) {
        guard pageRoot.isHidden else { return }
        let window = pageRoot.window
        let hadSavedEntry = window.flatMap { states.object(forKey: $0)?.entry } != nil
        if !hadSavedEntry, let window, let current = window.firstResponder as? NSView, current.isDescendant(of: pageRoot) {
            isApplying = true
            pageRoot.isHidden = false
            isApplying = false
            hidePageView(pageRoot)
            return
        }
        isApplying = true
        pageRoot.isHidden = false
        pageRoot.isHidden = true
        isApplying = false
        if let window, let ws = states.object(forKey: window), var entry = ws.entry,
           entry.generation == ws.generation {
            entry.fallbackResponder = window.firstResponder
            ws.entry = entry
        }
    }

    /// Shows `pageRoot`, restoring the remembered responder immediately if its window is already key, or leaving the
    /// one-shot record armed until that same window naturally becomes key.
    func showPageView(_ pageRoot: NSView) {
        isApplying = true
        pageRoot.isHidden = false
        isApplying = false
        guard let window = pageRoot.window else { return }
        tryRestore(in: window, pageRoot: pageRoot)
    }

    /// Discards any pending focus restore tied to `pageRoot` (tab switch, move, replacement, park, close).
    func invalidate(pageRoot: NSView) {
        let enumerator = states.keyEnumerator()
        while let key = enumerator.nextObject() as? NSWindow {
            guard let ws = states.object(forKey: key), let entry = ws.entry else { continue }
            if entry.pageRoot === pageRoot || entry.pageRoot == nil {
                clearEntry(in: ws)
                ws.generation &+= 1
            }
        }
    }

    /// Discards any pending focus restore for `window`.
    func invalidate(window: NSWindow?) {
        guard let window, let ws = states.object(forKey: window) else { return }
        clearEntry(in: ws)
        ws.generation &+= 1
    }

    private func tryRestore(in window: NSWindow, pageRoot: NSView?) {
        guard let ws = states.object(forKey: window), let entry = ws.entry else { return }
        guard entry.generation == ws.generation,
              let root = entry.pageRoot,
              pageRoot == nil || root === pageRoot,
              root.window === window,
              let target = entry.responder,
              target.isDescendant(of: root) else {
            if pageRoot == nil || entry.pageRoot === pageRoot || entry.pageRoot == nil {
                clearEntry(in: ws)
            }
            return
        }
        // Key-before-wake: window became key while the page is still hidden; keep the entry pending until showPageView.
        guard !root.isHiddenOrHasHiddenAncestor else { return }
        guard window.isKeyWindow else { return }
        // Require the responder to still be the fallback AppKit installed when hiding.
        guard window.firstResponder === entry.fallbackResponder else {
            clearEntry(in: ws)
            return
        }
        clearEntry(in: ws)
        isApplying = true
        _ = window.makeFirstResponder(target)
        isApplying = false
    }

    private func clearEntry(in state: WindowState) {
        state.entry = nil
        if let observer = state.keyObserver {
            NotificationCenter.default.removeObserver(observer)
            state.keyObserver = nil
        }
    }
}
