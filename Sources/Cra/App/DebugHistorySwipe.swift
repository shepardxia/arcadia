import AppKit
import ObjectiveC

/// Scenario input for #2773. Feed two contacts through Chromium's own HistorySwiper, with
/// the delegate of the actual page. There is no public constructor for a trackpad touch.
@MainActor
enum DebugHistorySwipe {
    private static var gesture: NSObject?
    private static var sign: CGFloat = 1

    static func send(_ step: String, in root: NSView) -> String {
        guard ProcessInfo.processInfo.environment["CRA_TEST_BACKGROUND"] == "1" else { return "test only" }
        if step == "visible" {
            guard let parent = root.window,
                  let menu = parent.childWindows?.compactMap({ ($0 as? SidebarCreationMenuWindow)?.menuView as? BackForwardMenuView }).first,
                  let frame = menu.menuScreenFrame, let screen = menu.window?.screen, let selected = menu.selected,
                  screen.visibleFrame.contains(frame), parent.convertToScreen(root.convert(root.visibleRect, to: nil)).contains(frame),
                  let button = menu.subviews.compactMap({ $0 as? NSButton }).first(where: { $0.tag == selected }),
                  !button.isHidden, menu.bounds.contains(button.frame) else { return "offscreen" }
            return "visible row \(button.tag)"
        }
        if step == "back" || step == "forward" {
            guard let page = EmbeddedPages.renderView(in: root),
                  let ivar = class_getInstanceVariable(type(of: page), "_responderDelegate"),
                  let delegate = object_getIvar(page, ivar),
                  let cls = NSClassFromString("HistorySwiper"),
                  let raw = class_createInstance(cls, 0) as? NSObject,
                  let swiper = raw.perform(NSSelectorFromString("initWithDelegate:"), with: delegate)?.takeUnretainedValue() as? NSObject
            else { return "no swiper" }
            gesture = swiper
            sign = step == "back" ? 1 : -1
            _ = swiper.perform(#selector(NSResponder.touchesBegan(with:)), with: Sample())
            let wheel = Sample()
            wheel.step = .began
            _ = swiper.perform(NSSelectorFromString("handleScrollWheelEvent:"), with: wheel)
            // The test page has no horizontal scroll. Supply the two renderer acknowledgements.
            swiper.setValue(true, forKey: "firstScrollUnconsumed")
            swiper.setValue(true, forKey: "overscrollTriggeredByRenderer")
            wheel.step = .changed
            wheel.dx = sign * 64
            _ = swiper.perform(#selector(NSResponder.touchesMoved(with:)), with: wheel)
            _ = swiper.perform(NSSelectorFromString("handleScrollWheelEvent:"), with: wheel)
        }
        guard let swiper = gesture else { return "idle" }
        if step == "wheel" {
            typealias Consumes = @convention(c) (AnyObject, Selector, NSEvent) -> Bool
            let selector = NSSelectorFromString("shouldConsumeWheelEvent:")
            guard let method = class_getInstanceMethod(type(of: swiper), selector) else { return "no wheel" }
            let consumes = unsafeBitCast(method_getImplementation(method), to: Consumes.self)
            let scroll = Sample()
            scroll.dy = 0.07
            return consumes(swiper, selector, scroll) ? "consumed" : "page"
        }
        let event = Sample()
        // Movement relative to the hold, in normalized trackpad coordinates.
        let axes = step.split(separator: ",")
        event.dx = sign * 100 + (axes.count == 2 ? CGFloat(Double(axes[0]) ?? 0) * 500 : 0)
        event.dy = CGFloat(Double(axes.last ?? "0") ?? 0)
        if step == "lift" || step == "oneUp" || step == "cancel" {
            event.step = step == "cancel" ? .cancelled : .ended
            event.single = step == "oneUp"
            let end = step == "cancel" ? #selector(NSResponder.touchesCancelled(with:)) : #selector(NSResponder.touchesEnded(with:))
            _ = swiper.perform(end, with: event)
            gesture = nil
        } else {
            _ = swiper.perform(#selector(NSResponder.touchesMoved(with:)), with: event)
        }
        return HistorySwipeMenu.current == nil ? "idle" : "tracking"
    }

    private final class Sample: NSEvent {
        var dx: CGFloat = 0
        var dy: CGFloat = 0
        var step: NSEvent.Phase = .changed
        var single = false
        override var type: NSEvent.EventType { .scrollWheel }
        override var phase: NSEvent.Phase { step }
        override var momentumPhase: NSEvent.Phase { [] }
        override var scrollingDeltaX: CGFloat { dx }
        override var scrollingDeltaY: CGFloat { dy * 500 }
        override var isDirectionInvertedFromDevice: Bool { true }
        override func touches(matching phases: NSTouch.Phase, in view: NSView?) -> Set<NSTouch> {
            let phase: NSTouch.Phase = step == .ended ? .ended : step == .cancelled ? .cancelled : .moved
            guard phases.contains(phase) else { return [] }
            return Set((single ? [0.45] : [0.45, 0.55]).map { x in
                let t = Finger()
                t.point = CGPoint(x: x + dx / 500, y: 0.5 + dy)
                t.step = phase
                return t
            })
        }
    }

    private final class Finger: NSTouch, @unchecked Sendable {
        var point = CGPoint.zero
        var step: NSTouch.Phase = .moved
        override var normalizedPosition: NSPoint { point }
        override var phase: NSTouch.Phase { step }
    }
}
