import Foundation

/// What closing a browser window in macOS full screen does first. The window closes at once: AppKit takes its Space away and
/// brings back the full-screen window it was opened from (#2813).
/// On macOS 27 a window closed there once left its Space behind, black and empty, named "Fullscreen" in Mission Control
/// (GitHub #1238), so it left full screen first, which put the user on the desktop. What kept the Space was the floating
/// sidebar's windows, only hidden as the browser window closed (#1927); they close with it now, or are drawn in it.
/// A window still on its way into full screen on macOS 27 does wait until it is in, leaves and closes then: AppKit raises
/// when asked for the way out sooner (FullScreenEntry.holdsToggle, crash-close-entering-full-screen).
public enum FullScreenWindowClose: Equatable, Sendable {
    /// Close now.
    case close
    /// Leave full screen, and close once out (or once the wait ends).
    case leaveFullScreenFirst
    /// Already leaving full screen to close: the close comes then.
    case waitForExit

    /// The first macOS where Cra gives a window its full-screen style before AppKit has finished the entry.
    public static let firstStyledWhileEntering = 27

    public init(fullScreen: Bool, leavingToClose: Bool, entering: Bool = false, macOSMajor: Int, alwaysLeaveFirst: Bool = false) {
        if leavingToClose {
            self = .waitForExit
        } else if fullScreen, alwaysLeaveFirst || entering && macOSMajor >= Self.firstStyledWhileEntering {
            self = .leaveFullScreenFirst
        } else {
            self = .close
        }
    }

    /// The longest a window waits to be out of full screen before it closes anyway (AppKit's way out takes under a
    /// second), so a way out that never ends can't keep a window open that was asked to close.
    public static let longestWait: TimeInterval = 3
}
