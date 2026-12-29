import AppKit

/// How Chromium's DevTools window is dressed. The bridge hands it over as a borderless window
/// of its own in a corner of the screen; Cra hangs it on the window whose page it inspects, over
/// that page's area (a pane of the browser window, a Little Window, a Peek), or, when the
/// frontend's "Undock into separate window" is picked, lets it go as an ordinary window.
@MainActor
enum DevToolsWindowChrome {
    /// Strips the window to its content, ready to be a child window over a page's area.
    /// Not resizable: the edge zone outside a resizable window would take drags meant for the
    /// frontend's splitter (undocking makes it resizable again).
    static func dock(_ w: NSWindow) {
        frameKeepers.removeObject(forKey: w)
        w.styleMask.remove([.titled, .resizable])
        w.styleMask.insert(.fullSizeContentView)
        ChromiumWindowCorners.setSquare(true, for: w)
        ChromiumChildHover.setDocked(true, for: w)
        w.styleMask.remove([.closable, .miniaturizable])
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { w.standardWindowButton(type)?.isHidden = true }
        w.hasShadow = false
        w.isMovable = false
        w.isMovableByWindowBackground = false
        w.isOpaque = false
        w.backgroundColor = .clear
    }

    /// A normal titled window, like Chrome's undocked "DevTools - <address>", where the last one was left
    /// (DevToolsWindowFrame), the first a little off `parent`'s centre (the frontend draws under a real title bar;
    /// `dock` strips all of this again).
    static func undock(_ w: NSWindow, over parent: NSWindow, pageURL: String?) {
        w.styleMask.remove(.fullSizeContentView)
        w.styleMask.insert([.titled, .closable, .miniaturizable, .resizable])
        ChromiumWindowCorners.setSquare(false, for: w)
        ChromiumChildHover.setDocked(false, for: w)
        w.titlebarAppearsTransparent = false
        w.titleVisibility = .visible
        if let url = pageURL, !url.isEmpty {
            w.title = "DevTools - " + url.replacingOccurrences(of: "^[a-z]+://", with: "", options: .regularExpression)
        }
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { w.standardWindowButton(type)?.isHidden = false }
        w.hasShadow = true
        w.isMovable = true
        w.isOpaque = true
        w.backgroundColor = .windowBackgroundColor
        if let cv = w.contentView {
            cv.layer?.cornerRadius = 0
            cv.layer?.masksToBounds = false
        }
        w.setFrame(DevToolsWindowFrame.opening(saved: savedFrame, over: parent.frame, screens: NSScreen.screens.map(\.visibleFrame)), display: true)
        frameKeepers.setObject(FrameKeeper(w), forKey: w)
    }

    /// The undocked windows, each saving its frame as it is moved and resized. The engine makes a new window at every
    /// open, so the frame can't stay with the window.
    private static let frameKeepers = NSMapTable<NSWindow, FrameKeeper>.weakToStrongObjects()

    /// A test copy (CRA_DATA_DIR) keeps it in its own data folder: test copies share the app's defaults.
    private static let testFile = ProcessInfo.processInfo.environment["CRA_DATA_DIR"]
        .map { URL(fileURLWithPath: $0).appendingPathComponent(DevToolsWindowFrame.savedFile) }

    private static var savedFrame: NSRect? {
        let text = testFile.map { try? String(contentsOf: $0, encoding: .utf8) } ?? UserDefaults.standard.string(forKey: DevToolsWindowFrame.savedKey)
        return text.flatMap(DevToolsWindowFrame.frame)
    }

    private static func save(_ frame: NSRect) {
        let text = DevToolsWindowFrame.text(frame)
        guard let testFile else { return UserDefaults.standard.set(text, forKey: DevToolsWindowFrame.savedKey) }
        try? text.write(to: testFile, atomically: true, encoding: .utf8)
    }

    /// Saves its window's frame at every move and resize, not while it is in full screen or on its way in or out.
    /// Also forwards window closes (red traffic-light button, AX, AppleScript, direct `close()`) to `performClose:`.
    /// (Not an ObserverBag: those are counted as open browser windows, `cra://debug?windowsHeld=`.)
    @MainActor private final class FrameKeeper {
        private var fullScreen = false
        nonisolated(unsafe) private var tokens: [NSObjectProtocol] = []

        init(_ w: NSWindow) {
            func on(_ name: Notification.Name, _ run: @escaping @MainActor (FrameKeeper, NSWindow) -> Void) {
                tokens.append(NotificationCenter.default.addObserver(forName: name, object: w, queue: nil) { [weak self, weak w] _ in
                    MainActor.assumeIsolated { if let self, let w { run(self, w) } }
                })
            }
            for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
                on(name) { if !$0.fullScreen { DevToolsWindowChrome.save($1.frame) } }
            }
            on(NSWindow.willEnterFullScreenNotification) { keeper, _ in keeper.fullScreen = true }
            on(NSWindow.didExitFullScreenNotification) { keeper, _ in keeper.fullScreen = false }
            on(NSWindow.willCloseNotification) { _, window in
                DevToolsWindowChrome.frameKeepers.removeObject(forKey: window)
                // AppKit's _close: calls -[NSWindow close] directly, bypassing CraDevToolsHostWindow.performClose:.
                // Run after close() unwinds; when Chromium initiated the close, devToolsClosed: already cleared page = nil.
                DispatchQueue.main.async { [weak window] in window?.performClose(nil) }
            }
        }

        deinit { for token in tokens { NotificationCenter.default.removeObserver(token) } }
    }

    /// CEF's frame view kept a frameless window's content view at full window size, so an
    /// undocked window's title bar covered the top of the frontend. This script, run in the
    /// frontend, moves its layout down by the title bar's height instead (`w` nil, docked: by 0).
    static func titleBarInsetScript(for w: NSWindow?) -> String {
        let inset = w.map { max(0, $0.frame.height - $0.contentLayoutRect.height) } ?? 0
        let css = inset > 0 ? "body{margin-top:\(Int(inset))px!important;height:calc(100% - \(Int(inset))px)!important}" : ""
        return "(function(){var s=document.getElementById('cra-titlebar-inset');"
            + "if(!s){s=document.createElement('style');s.id='cra-titlebar-inset';document.head.appendChild(s);}"
            + "s.textContent='\(css)';})();"
    }
}
