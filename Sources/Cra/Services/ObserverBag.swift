import Foundation
import os

/// Notification observers that go with their owner. `addObserver(forName:)` keeps its block until the token is removed,
/// so a window that dropped the token left its blocks behind when it closed: every app switch and key-window change then
/// ran one more dead block for each window ever opened.
final class ObserverBag {
    private var tokens: [(center: NotificationCenter, token: NSObjectProtocol)] = []

    /// Bags alive, each its browser window's or Little Window's: more than the open windows is a closed one something
    /// still holds, with its views and models (`cra://debug?windowsHeld=`).
    static var alive: Int { count.withLock { $0 } }
    private static let count = OSAllocatedUnfairLock(initialState: 0)

    private let ofWindow: Bool

    /// `ofWindow`: a window's, counted in `alive`. Not so for what lives as long as Cra does.
    init(ofWindow: Bool = true) {
        self.ofWindow = ofWindow
        if ofWindow { Self.count.withLock { $0 += 1 } }
    }

    func observe(_ name: Notification.Name, object: Any? = nil, center: NotificationCenter = .default,
                 queue: OperationQueue? = .main, using block: @escaping @Sendable (Notification) -> Void) {
        tokens.append((center, center.addObserver(forName: name, object: object, queue: queue, using: block)))
    }

    func removeAll() {
        for entry in tokens { entry.center.removeObserver(entry.token) }
        tokens = []
    }

    deinit {
        removeAll()
        if ofWindow { Self.count.withLock { $0 -= 1 } }
    }
}
