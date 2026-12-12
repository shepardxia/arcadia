import CoreGraphics
import Foundation

/// Mouse-wheel navigation over the sidebar. A shifted notch pages immediately. An unmodified sideways
/// wheel accumulates a short flick, as in Arc's PageSwipeController (#93).
public struct WheelSpaceSwitch: Sendable {
    /// An unmodified sideways wheel must travel more than one line to switch.
    public static let distance: CGFloat = 1
    /// A longer gap between wheel events forgets what had added up (Arc's constant: 0.05 s;
    /// two notches 35 ms apart switch, 65 ms apart never).
    public static let pause: TimeInterval = 0.05
    /// After a switch the wheel does nothing for this long (Arc: one switch for a 0.245 s burst,
    /// two for 0.254 s).
    public static let cooldown: TimeInterval = 0.25

    public private(set) var cumulativeDistance: CGFloat = 0
    public private(set) var lastEventTime: TimeInterval = -.infinity
    public private(set) var lastTriggerTime: TimeInterval = -.infinity

    public init() {}

    /// AppKit can report Shift–wheel on the horizontal axis, while some drivers keep the vertical delta.
    public static func pagingDelta(x: CGFloat, y: CGFloat, shifted: Bool) -> CGFloat {
        if abs(x) > abs(y) { return x }
        return shifted ? y : 0
    }

    /// Feeds one wheel event of `dx` lines at `time`. Returns the page step it makes: +1 toward
    /// the next space, −1 toward the previous one, 0 none. `inverted` is the event's
    /// `isDirectionInvertedFromDevice` (natural scrolling, on by default in macOS), which flips
    /// `dx` back to the wheel's own direction. Like Arc 1.171 the direction is the sign of the
    /// total XOR `inverted`: a negative `dx` from a device that isn't inverted goes to the next
    /// space, so the same wheel turn pages the same way whatever the scroll direction setting
    /// (issue #93).
    public mutating func step(dx: CGFloat, inverted: Bool, at time: TimeInterval, shifted: Bool = false) -> Int {
        // Arc returns before noting the time, so the cooldown's events count for nothing.
        guard dx != 0, time - lastTriggerTime > Self.cooldown else { return 0 }
        if shifted || time - lastEventTime > Self.pause { cumulativeDistance = 0 }
        lastEventTime = time
        cumulativeDistance += dx
        guard shifted || abs(cumulativeDistance) > Self.distance else { return 0 }
        let step = (cumulativeDistance < 0) != inverted ? 1 : -1
        cumulativeDistance = 0
        lastTriggerTime = time
        return step
    }

    /// Where a wheel step goes, the Library being the page before the first space as in a swipe.
    public enum Target: Equatable, Sendable {
        case space(Int)
        case openLibrary
        case closeLibrary
    }

    /// The page `step` leads to from space `index` of `count`, or from the Library when
    /// `inLibrary`; nil at either end (Arc doesn't wrap). `libraryAllowed` is false where a swipe
    /// can't bring the Library in either (a hidden or floating sidebar).
    public static func target(step: Int, index: Int, count: Int, inLibrary: Bool, libraryAllowed: Bool) -> Target? {
        if inLibrary { return step > 0 ? .closeLibrary : nil }
        let next = index + step
        if next < 0 { return libraryAllowed && step < 0 ? .openLibrary : nil }
        return next < count && step != 0 ? .space(next) : nil
    }

    /// Spaces ▸ Previous/Next Space (⌥⌘←/→): the wheel's page, so the first space's previous is the Library and Next
    /// Space takes it out, as a swipe and the mouse buttons do (#707). Where the wheel stops they wrap, as the keys
    /// always did: from the last space to the first, and from the first to the last where no Library can come in.
    /// Nothing comes before the Library.
    public static func menuTarget(step: Int, index: Int, count: Int, inLibrary: Bool, libraryAllowed: Bool) -> Target? {
        if let page = target(step: step, index: index, count: count, inLibrary: inLibrary, libraryAllowed: libraryAllowed) { return page }
        guard !inLibrary, count > 1, step != 0 else { return nil }
        return .space(((index + step) % count + count) % count)
    }
}
