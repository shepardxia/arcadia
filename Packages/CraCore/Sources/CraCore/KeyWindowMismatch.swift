import Foundation

/// The app's key window that says it isn't key (#2585).
///
/// When Cra goes behind and comes forward again at once, AppKit can end up with `NSApp.keyWindow` naming a window whose
/// own `isKeyWindow` is false (macOS 26.6, 24 Dec 2026). Keys and clicks still go to it, so nothing puts it right: a
/// click makes no window key that is key already. The page in it was never told that its window is key, and Chromium
/// refuses full screen to a page whose window isn't ("not granted"): F and the player's button did nothing.
public enum KeyWindowMismatch {
    /// Whether the window that gets a key or a click is told that it is key first.
    public static func tellsWindow(appActive: Bool, isAppsKeyWindow: Bool, saysItIsKey: Bool) -> Bool {
        appActive && isAppsKeyWindow && !saysItIsKey
    }
}

/// A window told it is key before Cra is the app in front (#3060).
///
/// A Little Window takes the keyboard without bringing Cra forward (a non-activating panel). On the click that brings Cra
/// forward, AppKit tells it "you are key" while the app isn't active yet, and at that moment the window itself still
/// answers that it isn't. Chromium asks it right then and doesn't believe the news. AppKit often tells it once more when
/// the app is active, but not always: then the page got every key and drew no text cursor, as if nobody typed in it.
public struct EarlyKeyNews: Equatable, Sendable {
    /// Told while it said it wasn't key, and not since.
    public private(set) var waits = false
    public init() {}

    /// The window was told that it is key.
    public mutating func told(saysItIsKey: Bool) { waits = !saysItIsKey }

    /// It lost the keyboard.
    public mutating func lostKey() { waits = false }

    /// Cra is in front, or a key or click is on its way: whether the window is told once more, now that it says it is key.
    public mutating func tellsAgain(appActive: Bool, saysItIsKey: Bool) -> Bool {
        guard waits, appActive, saysItIsKey else { return false }
        waits = false
        return true
    }
}
