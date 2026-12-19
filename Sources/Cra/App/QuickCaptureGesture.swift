import AppKit
import CraEngine

/// Arbitrate the ⇧⌘ press before Chromium can start dragging a link or a selection.
/// A click goes back through the application queue with its original event pair.
@MainActor
final class QuickCaptureGesture {
    private var down: NSEvent?
    private var start = CGPoint.zero
    private var begin: ((CaptureDrag) -> Void)?
    private var drag: CaptureDrag?
    private var replay: NSEvent?
    private var monitor: Any?
    private var deactivate: NSObjectProtocol?

    func install(in app: AppDelegate) {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown]) { [weak self, weak app] event in
            guard let self, let app else { return event }
            return handle(event, in: app)
        }
        deactivate = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                                            object: NSApp, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.clear(cancel: true) }
        }
    }

    private func clear(cancel: Bool = false) {
        if cancel { drag?.cancel() }
        down = nil
        begin = nil
        drag = nil
    }

    private func handle(_ event: NSEvent, in app: AppDelegate) -> NSEvent? {
        if event.type == .keyDown {
            if down != nil, event.keyCode == 53 { clear(cancel: true); return nil }
            return event
        }
        guard let window = event.window else { return event }
        let point = window.convertPoint(toScreen: event.locationInWindow)
        switch event.type {
        case .leftMouseDown:
            clear(cancel: true)
            if let replay, replay.windowNumber == event.windowNumber, replay.timestamp == event.timestamp {
                self.replay = nil
                return event
            }
            let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
            guard modifiers == [.command, .shift], !app.store.settings.dragToCaptureDisabled,
                  let target = app.quickCaptureTarget(for: event) else { return event }
            start = point
            begin = target
            down = event
            return nil
        case .leftMouseDragged:
            guard down != nil else { return event }
            if let drag { drag.move(to: point, released: false) }
            else if ContentCapture.isDrag(from: start, to: point) {
                let drag = CaptureDrag(start: start, end: point)
                self.drag = drag
                begin?(drag)
            }
            return nil
        case .leftMouseUp:
            guard let down else { return event }
            if let drag { drag.move(to: point, released: true) }
            else {
                replay = down
                NSApp.postEvent(event, atStart: true)
                NSApp.postEvent(down, atStart: true)
            }
            clear()
            return nil
        default: return event
        }
    }
}

extension AppDelegate {
    fileprivate func quickCaptureTarget(for event: NSEvent) -> ((CaptureDrag) -> Void)? {
        guard let window = event.window, let root = window.contentView,
              let hit = root.hitTest(root.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow)
        else { return nil }
        func hitIsInPage(_ browser: CraBrowser) -> Bool {
            let page = browser.hostWindow.flatMap { EmbeddedPages.pageViews(of: $0)?.last } ?? browser.containerView
            return hit === page || hit.isDescendant(of: page)
        }
        for little in littleWindows where little.canCapturePage {
            guard let browser = little.browser, hitIsInPage(browser) else { continue }
            return { [weak little, weak browser] drag in
                guard let little, let browser, little.browser === browser else { return }
                little.captureDestination?.capturePage(in: little, drag: drag)
            }
        }
        for main in mainWindows {
            guard let tab = main.pageTab(under: event), let rt = main.browsers.runtime(for: tab),
                  hitIsInPage(rt.browser) else { continue }
            return { [weak main, weak rt] drag in
                guard let main, let rt, main.window?.isVisible == true, main.browsers.visibleTabIDs.contains(tab),
                      main.browsers.runtime(for: tab) === rt else { return }
                main.focusPaneNow(tab)
                main.capturePage(drag: drag)
            }
        }
        return nil
    }
}
