import AppKit

extension AppDelegate {
    func observeNextMenu(choose title: String?) {
        let center = NotificationCenter.default
        var token: NSObjectProtocol?
        let stopObserving: @MainActor @Sendable () -> Void = {
            if let token { center.removeObserver(token) }
            token = nil
        }
        token = center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { note in
            guard let menu = note.object as? NSMenu else { return }
            MainActor.assumeIsolated { stopObserving() }
            let rows = menu.items.filter { !$0.isHidden && !$0.isSeparatorItem }.map(\.title)
            NSLog("Cra menu shown: %@", rows.joined(separator: "|"))
            RunLoop.main.perform(inModes: [.eventTracking, .default]) {
                menu.cancelTrackingWithoutAnimation()
                if let title, let item = menu.item(withTitle: title), item.isEnabled {
                    menu.performActionForItem(at: menu.index(of: item))
                }
            }
        }
    }
}
