import AppKit

/// Undocked DevTools windows forward closes from the red traffic-light button and direct `close()`
/// to `performClose:`, even though AppKit's `_close:` calls `-[NSWindow close]` directly.
@main
enum DevToolsWindowChromeTests {
    private static var checks = 0

    @MainActor
    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        redCloseButtonForwardsToPerformCloseAfterCloseReturns()
        directCloseIsIdempotent()
        orderOutDoesNotPerformClose()
        dockDetachesCloseObserver()
        repeatedUndockDockUndockDoesNotDuplicate()
        safeReentryInsidePerformClose()
        plainWindowCloseDoesNotRecurse()
        titleBarInsetMatchesWindow()
        print("DevTools window chrome: \(checks) checks passed")
    }

    /// Mirrors CraDevToolsHostWindow: borderless, `isReleasedWhenClosed = false`, overrides `performClose:`.
    private final class HostWindow: NSWindow {
        var performCloseCount = 0
        var onPerformClose: (() -> Void)?

        override func performClose(_ sender: Any?) {
            performCloseCount += 1
            onPerformClose?()
        }
    }

    @MainActor
    private static func makeWindows() -> (parent: NSWindow, host: HostWindow) {
        let parent = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 1000, height: 700),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let host = HostWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                              styleMask: .borderless, backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        return (parent, host)
    }

    /// Runs what the windows left on the main queue, however slow the Mac: a fixed 0.05 s was too short once on GitHub's
    /// runner. The queue is first in, first out, so when a block added now has run, a close forwarded before it has too.
    /// The second round and the last 0.05 s catch a close forwarded by the first one (a recursion).
    @MainActor
    private static func pump() {
        for _ in 0..<2 {
            DispatchQueue.main.async { CFRunLoopStop(CFRunLoopGetMain()) }
            expect(CFRunLoopRunInMode(.defaultMode, 10, false) == .stopped, "the main queue runs within 10 s")
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    // promise: #3061
    @MainActor
    private static func redCloseButtonForwardsToPerformCloseAfterCloseReturns() {
        let (parent, host) = makeWindows()
        DevToolsWindowChrome.undock(host, over: parent, pageURL: "https://example.com")
        guard let button = host.standardWindowButton(.closeButton) else {
            expect(false, "undocked window has a close button")
            return
        }
        expect(!button.isHidden, "red close button is visible when undocked")
        button.performClick(nil)
        expect(host.performCloseCount == 0, "red close button bypasses synchronous performClose: until close() unwinds")
        pump()
        expect(host.performCloseCount == 1, "red close button forwards to performClose: once, got \(host.performCloseCount)")
        expect(!host.isVisible, "host window is no longer visible")
    }

    @MainActor
    private static func directCloseIsIdempotent() {
        let (parent, host) = makeWindows()
        DevToolsWindowChrome.undock(host, over: parent, pageURL: "https://example.com")
        host.close()
        host.close()
        pump()
        expect(host.performCloseCount == 1, "repeated close() forwards to performClose: only once, got \(host.performCloseCount)")
    }

    // promise: #3061
    @MainActor
    private static func orderOutDoesNotPerformClose() {
        let (parent, host) = makeWindows()
        DevToolsWindowChrome.undock(host, over: parent, pageURL: "https://example.com")
        host.orderOut(nil)
        pump()
        expect(host.performCloseCount == 0, "orderOut(nil) (tab switch / re-dock) must not close DevTools")
        DevToolsWindowChrome.dock(host)
    }

    @MainActor
    private static func dockDetachesCloseObserver() {
        let (parent, host) = makeWindows()
        DevToolsWindowChrome.undock(host, over: parent, pageURL: "https://example.com")
        DevToolsWindowChrome.dock(host)
        host.close()
        pump()
        expect(host.performCloseCount == 0, "dock(_:) detaches the close observer")
    }

    @MainActor
    private static func repeatedUndockDockUndockDoesNotDuplicate() {
        let (parent, host) = makeWindows()
        DevToolsWindowChrome.undock(host, over: parent, pageURL: "https://example.com")
        DevToolsWindowChrome.dock(host)
        DevToolsWindowChrome.undock(host, over: parent, pageURL: "https://example.com")
        host.standardWindowButton(.closeButton)?.performClick(nil)
        pump()
        expect(host.performCloseCount == 1, "repeated undock/dock/undock forwards once, got \(host.performCloseCount)")
    }

    @MainActor
    private static func safeReentryInsidePerformClose() {
        let (parent, host) = makeWindows()
        // Simulates bridge.mm devToolsClosed: calling [_devToolsHost close].
        host.onPerformClose = { host.close() }
        DevToolsWindowChrome.undock(host, over: parent, pageURL: "https://example.com")
        host.close()
        pump()
        expect(host.performCloseCount == 1, "closing host inside performClose: must not recurse, got \(host.performCloseCount)")
    }

    @MainActor
    private static func plainWindowCloseDoesNotRecurse() {
        let (parent, _) = makeWindows()
        let plain = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                             styleMask: .borderless, backing: .buffered, defer: false)
        plain.isReleasedWhenClosed = false
        DevToolsWindowChrome.undock(plain, over: parent, pageURL: "https://example.com")
        plain.close()
        pump()
        expect(!plain.isVisible, "closing a plain NSWindow does not recurse or crash")
    }

    @MainActor
    private static func titleBarInsetMatchesWindow() {
        let docked = DevToolsWindowChrome.titleBarInsetScript(for: nil)
        expect(docked.contains("s.textContent='';"), "docked script clears title bar inset")
        let (parent, host) = makeWindows()
        DevToolsWindowChrome.undock(host, over: parent, pageURL: "https://example.com")
        let undocked = DevToolsWindowChrome.titleBarInsetScript(for: host)
        expect(undocked.contains("margin-top:"), "undocked script sets title bar inset")
        DevToolsWindowChrome.dock(host)
    }

    private static func expect(_ condition: Bool, _ message: String) {
        checks += 1
        guard condition else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(1)
        }
    }
}
