import Foundation

/// Pages shown in Cra's windows while Cra is hidden (⌘H, Hide Cra) (#1912).
///
/// Chrome stops a window's page when the app is hidden: it draws nothing and its document is hidden, as a background
/// tab's is. Chrome does that through its own window's views, which Cra's pages never join (they sit in Cra's windows),
/// and Chromium's occlusion checker leaves a hidden app's windows to those views. So a page Cra showed kept drawing at
/// the display's full rate behind ⌘H, with `document.visibilityState` "visible": about 130 frames a second on a
/// ProMotion MacBook, and 144 on a reporter's 144 Hz display where Chrome drew none, with the GPU and the page's process
/// as busy as when it was on screen. A window covered by another one already stopped drawing (the checker), and so did a background tab.
public enum AppHiddenPages {
    /// Whether an online display query reports all displays asleep, at least one awake, or no trustworthy reading.
    /// CoreGraphics omits sleeping displays from `CGGetActiveDisplayList`, so callers pass `CGGetOnlineDisplayList` flags.
    public enum DisplaySleepState: Equatable, Sendable {
        case asleep
        case awake
        case unknown
    }

    public enum DisplaySleepEvent: Equatable, Sendable {
        case initial(DisplaySleepState)
        case didSleep
        case didWake
        case recheck(DisplaySleepState, settled: Bool)
    }

    /// Whether a page shown in a window has its view hidden while Cra is hidden or every online display is asleep.
    /// ⌘H leaves a video in its own full-screen Space alone because hiding Cra takes that Space away with it; display
    /// sleep leaves the Space open, so it hides that page too. On macOS 27+, Cra starts Chromium with
    /// `MacOcclusionForceShutoff`, removing Chromium's display-sleep occlusion listener, and launching while displays are
    /// already asleep emits no transition either.
    public static func viewHidden(appHidden: Bool, displaysAsleep: Bool = false, inOwnSpace: Bool) -> Bool {
        displaysAsleep || (appHidden && !inOwnSpace)
    }

    /// Classifies online displays' sleep flags. An empty list is `.unknown` so a transient query gap neither hides a
    /// fresh launch nor clears an already-latched display-sleep state without positive wake evidence.
    public static func displaySleepState(_ onlineDisplayAsleepFlags: [Bool]) -> DisplaySleepState {
        guard !onlineDisplayAsleepFlags.isEmpty else { return .unknown }
        return onlineDisplayAsleepFlags.allSatisfy { $0 } ? .asleep : .awake
    }

    /// Pure state transition for latched display sleep.
    /// - `.initial`: hide only when online displays are confirmed asleep.
    /// - `.didSleep`: latch immediately because macOS 27.0.1 delivers `screensDidSleepNotification` before CoreGraphics
    ///   flips `CGDisplayIsAsleep` from 0 to 1; a settled recheck clears it if an online display stays awake.
    /// - `.didWake`: clear immediately.
    /// - `.recheck`: one-way recovery — clear only after the settle window when an online display is confirmed `.awake`.
    public static func nextDisplaySleep(current: Bool, event: DisplaySleepEvent) -> Bool {
        switch event {
        case .initial(let state): state == .asleep
        case .didSleep: true
        case .didWake: false
        case .recheck(let state, let settled): settled && state == .awake ? false : current
        }
    }
}
