import Foundation

/// Cra's windows that have the keyboard only because Cra came forward for a link clicked in another app (#3025).
///
/// The browser window that app covers stays behind it (LittleWindowRaise, #607), but AppKit gives it the keyboard on the
/// way, until the Little Window is up. That isn't the user back in it: a video another app's window sent to Picture in
/// Picture went home to a tab still covered, and stayed there. So the video stays out until this has ended, and comes
/// home then only to a window that still has the keyboard: the link opened in it, none came, or it was clicked.
public struct KeyForLink: Equatable, Sendable {
    private enum Step: Equatable, Sendable {
        case none
        /// Cra is coming forward for a link. AppKit may hand out the keyboard before the windows are back in their place.
        case comingForward
        /// Cra is in front, these windows back behind the other app.
        case behind(Set<Int>)
    }

    private var step = Step.none

    public init() {}

    /// Cra begins to come forward, with the flags of AppKit's activation event (LittleWindowRaise.comesForwardForLink).
    public mutating func comingForward(activationFlags: Int) {
        step = LittleWindowRaise.comesForwardForLink(activationFlags: activationFlags) ? .comingForward : .none
    }

    /// Cra has come forward, with `windows` put back behind the other app: none when the user picked one of them, in
    /// Mission Control or Stage Manager's strip, or Cra came forward for something else.
    public mutating func cameForward(putBehind windows: [Int]) {
        step = windows.isEmpty ? .none : .behind(Set(windows))
    }

    /// The Little Window is up, the link opened in the browser window, none came, or Cra went behind again.
    public mutating func ended() { step = .none }

    /// Whether `window`, given the keyboard now, has it only because Cra came forward.
    public func holds(_ window: Int) -> Bool {
        switch step {
        case .none: false
        case .comingForward: true
        case .behind(let windows): windows.contains(window)
        }
    }
}
