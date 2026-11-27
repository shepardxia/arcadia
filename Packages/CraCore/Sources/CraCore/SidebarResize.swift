import Foundation

/// One drag of the sidebar's edge, as Arc 1.17x runs it (issue #287;
/// `WindowLayoutController.handleSidebarResizePanGestureRecognizer:` and `SidebarResizeState`,
/// measured live on an offline Arc, 9 Nov 2026):
///
/// - The width is the start width plus the drag, rounded, so the edge stays under the pointer;
///   held inside `SidebarWidth` (164–500 pt).
/// - Under 82 pt the sidebar hides, there and then; dragged back over 82 while still held, it
///   comes back at 164.
/// - Arc 1.174 arms the 228 pt snap outside its 14 pt band. Moving slowly across the
///   target engages it. Leaving after holding the snap for half a second gives another tick.
public struct SidebarResize: Equatable {
    public static let hideBelow: Double = 82
    /// Four 47 pt tiles, three gaps and two side insets of 8 pt.
    public static let snapWidth: Double = 228
    public static let snapReach: Double = 14
    public static let snapMaxSpeed: Double = 50

    public enum Outcome: Equatable {
        case width(Double)
        case hidden
    }

    public let startWidth: Double
    public let startedDocked: Bool
    private var canSnap = false
    private var snapTime: TimeInterval?
    public private(set) var haptic = false

    public init(startWidth: Double, startedDocked: Bool = true) {
        self.startWidth = startWidth
        self.startedDocked = startedDocked
    }

    /// The last live frame and the release use different thresholds. At exactly 82 pt the
    /// live sidebar is still 164 pt wide. Only a drag begun docked can switch the window to hidden.
    public func collapsesOnRelease(translation: Double) -> Bool {
        startedDocked && (startWidth + translation).rounded() <= Self.hideBelow
    }

    public mutating func update(translation: Double, speed: Double,
                                now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Outcome {
        haptic = false
        let proposed = (startWidth + translation).rounded()
        let width = proposed < Self.hideBelow ? 0 : SidebarWidth.clamped(proposed)
        let distance = Self.snapWidth - width
        if abs(distance) >= Self.snapReach {
            canSnap = true
            if let snapTime { haptic = now - snapTime > 0.5 }
            snapTime = nil
        } else if canSnap {
            if snapTime != nil { return .width(Self.snapWidth) }
            if abs(speed) < Self.snapMaxSpeed && (distance < 0) != (speed < 0) {
                snapTime = now
                haptic = true
                return .width(Self.snapWidth)
            }
        }
        return width == 0 ? .hidden : .width(width)
    }

    /// The width a double click on the sidebar's edge gives it: Arc's default width, the one its drag
    /// snaps to (`SidebarResizeState.canSnapToDefaultWidth`). #819's Arc recording: from about 160
    /// and from about 332 pt, a double click puts the edge at 227–228 pt at once (#819).
    public static let doubleClickWidth: Double = snapWidth

    /// True while the width is held at `snapWidth` (Arc plays a haptic tick when it takes hold).
    public var isSnapped: Bool { snapTime != nil }
}
