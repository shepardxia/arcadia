import AppKit
import ObjectiveC

/// Chromium's two-finger history swipe over a page, and a Magic Mouse's (HistorySwiper, through
/// ChromeRenderWidgetHostViewMacDelegate). It starts only when the page's own history can move
/// (`canNavigateInDirection:onWindow:`) and then moves the page itself
/// (`navigateInDirection:onWindow:`); Cra's Back never hears of it. So on a tab a link opened,
/// where Back closes the tab and shows the one it came from (#273), the swipe did nothing
/// (GitHub #370). Arc's Chromium asks the app when the page can't go back
/// (WebContentsUIDelegate::CanExternallyNavigate, then WillExternallyNavigate); here the same two
/// methods ask the tab's window then, and BackToReferrer.swipeBack decides; over a Little Window's
/// page, LittleWindowBack does and the window closes (#495). On an ordinary page only a pause
/// with two fingers still down hands the gesture to the existing history menu (#2773).
@MainActor
enum ChromiumHistorySwipe {
    private typealias CanIMP = @convention(c) (AnyObject, Selector, Int32, NSWindow?) -> Bool
    private typealias GoIMP = @convention(c) (AnyObject, Selector, Int32, NSWindow?) -> Void
    private typealias ViewIMP = @convention(c) (AnyObject, Selector) -> NSView?

    /// history_swiper::NavigationDirection's kBackwards (kForwards is 1).
    private static let backwards: Int32 = 0
    private static let canSel = NSSelectorFromString("canNavigateInDirection:onWindow:")
    private static let goSel = NSSelectorFromString("navigateInDirection:onWindow:")
    private static let viewSel = NSSelectorFromString("viewThatWantsHistoryOverlay")

    /// After Chromium is loaded (the delegate class is in its framework).
    static func install() {
        guard let cls = NSClassFromString("ChromeRenderWidgetHostViewMacDelegate"),
              let can = class_getInstanceMethod(cls, canSel), let go = class_getInstanceMethod(cls, goSel),
              class_getInstanceMethod(cls, viewSel) != nil else {
            CraLog.note("history swipe: Chromium's swipe delegate not found, a swipe back can't close a link's tab")
            return
        }
        let canSel = canSel, goSel = goSel, backwards = backwards
        let originalCan = unsafeBitCast(method_getImplementation(can), to: CanIMP.self)
        let originalGo = unsafeBitCast(method_getImplementation(go), to: GoIMP.self)
        let canBlock: @convention(block) (AnyObject, Int32, NSWindow?) -> Bool = { delegate, direction, window in
            if MainActor.assumeIsolated({ belongsToFloatingSidebar(delegate) }) { return false }
            if originalCan(delegate, canSel, direction, window) { return true }
            guard direction == backwards else { return false }
            return MainActor.assumeIsolated { closeToReferrer(delegate) != nil }
        }
        let goBlock: @convention(block) (AnyObject, Int32, NSWindow?) -> Void = { delegate, direction, window in
            if MainActor.assumeIsolated({ belongsToFloatingSidebar(delegate) }) { return }
            guard direction == backwards, !originalCan(delegate, canSel, direction, window),
                  let close = MainActor.assumeIsolated({ closeToReferrer(delegate) }) else {
                return originalGo(delegate, goSel, direction, window)
            }
            // After the swipe's own handling of this event: the tab's page goes with it.
            DispatchQueue.main.async { close() }
        }
        method_setImplementation(can, imp_implementationWithBlock(canBlock))
        method_setImplementation(go, imp_implementationWithBlock(goBlock))
        installHold()
    }

    /// Only HistorySwiper's trackpad path shows this arrow. Chromium still decides whether
    /// the page consumed the scroll and whether lifting now would navigate. Leave its short
    /// swipe (including Back to a referrer) alone until the menu actually has rows to show.
    private static func installHold() {
        typealias Show = @convention(c) (AnyObject, Selector, Int32) -> Void
        typealias Process = @convention(c) (AnyObject, Selector, NSEvent) -> Bool
        typealias Ready = @convention(c) (AnyObject, Selector) -> Bool
        let show = NSSelectorFromString("showHistoryOverlay:")
        let process = NSSelectorFromString("processTouchEventForHistorySwiping:")
        let progress = NSSelectorFromString("updateProgressBar")
        let delegate = NSSelectorFromString("delegate")
        guard let cls = NSClassFromString("HistorySwiper"),
              let arrow = class_getInstanceMethod(cls, show), let touch = class_getInstanceMethod(cls, process),
              let bar = class_getInstanceMethod(cls, progress), class_getInstanceMethod(cls, HistorySwipeMenu.cancel) != nil,
              class_getInstanceMethod(cls, HistorySwipeMenu.removeArrow) != nil,
              class_getInstanceMethod(cls, delegate) != nil else {
            CraLog.note("history swipe: Chromium's HistorySwiper has changed, holding a swipe doesn't open the history")
            return
        }
        let originalShow = unsafeBitCast(method_getImplementation(arrow), to: Show.self)
        let originalProcess = unsafeBitCast(method_getImplementation(touch), to: Process.self)
        let ready = unsafeBitCast(method_getImplementation(bar), to: Ready.self)
        let showBlock: @convention(block) (NSObject, Int32) -> Void = { swiper, direction in
            originalShow(swiper, show, direction)
            MainActor.assumeIsolated {
                guard let owner = swiper.perform(delegate)?.takeUnretainedValue(),
                      let page = historyView(of: owner) else { return }
                HistorySwipeMenu.begin(over: page, swiper: swiper, direction: direction == backwards ? .back : .forward)
            }
        }
        let processBlock: @convention(block) (NSObject, NSEvent) -> Bool = { swiper, event in
            MainActor.assumeIsolated {
                guard let swipe = HistorySwipeMenu.current, swipe.swiper === swiper else {
                    return originalProcess(swiper, process, event)
                }
                let touches = event.touches(matching: .any, in: nil)
                // AppKit can report the two lifts separately. The first ends the gesture.
                let lifted = touches.contains { $0.phase == .ended }
                let interrupted = touches.count > 2 || touches.contains { $0.phase == .cancelled || $0.phase == .began }
                if lifted || interrupted || touches.count != 2 {
                    swipe.finish(pick: lifted && !interrupted)
                    return originalProcess(swiper, process, event)
                }
                let center = touches.reduce(CGPoint.zero) { point, touch in
                    CGPoint(x: point.x + touch.normalizedPosition.x / 2, y: point.y + touch.normalizedPosition.y / 2)
                }
                if swipe.isTracking {
                    swipe.move(to: center)
                    return true
                }
                let consumed = originalProcess(swiper, process, event)
                swipe.observe(center, ready: consumed && ready(swiper, progress))
                return consumed
            }
        }
        method_setImplementation(arrow, imp_implementationWithBlock(showBlock))
        method_setImplementation(touch, imp_implementationWithBlock(processBlock))
    }

    /// A floating sidebar drawn in CraWindow shares the page's window-server hit region.
    /// Chromium can ask its history delegate even though the sidebar took the wheel samples.
    private static func belongsToFloatingSidebar(_ delegate: AnyObject) -> Bool {
        guard FloatingSidebarController.inWindow, let app = NSApp.delegate as? AppDelegate,
              let main = app.mainWindows.first(where: { $0.floatingSidebar?.isShown == true && $0.pointerOverSidebar() }),
              let view = historyView(of: delegate) else { return false }
        return main.browsers.visibleTabID(ofPageView: view) != nil
    }

    private static func historyView(of delegate: AnyObject) -> NSView? {
        guard let method = class_getInstanceMethod(type(of: delegate), viewSel) else { return nil }
        return unsafeBitCast(method_getImplementation(method), to: ViewIMP.self)(delegate, viewSel)
    }

    /// The swipe back's close on the tab whose page `delegate` serves, when that page has nothing
    /// behind it, or the Little Window's whose page it is; nil for a page that isn't a tab on
    /// screen or a Little Window (DevTools, an extension's popup), or one Back doesn't close.
    private static func closeToReferrer(_ delegate: AnyObject) -> (() -> Void)? {
        guard let view = historyView(of: delegate), let app = NSApp.delegate as? AppDelegate else { return nil }
        for main in app.mainWindows {
            if let id = main.browsers.visibleTabID(ofPageView: view) { return main.swipeBackClose(id) }
        }
        // A Little Window's page closes the window (#495).
        for little in app.littleWindows {
            if let close = little.swipeBackClose(pageView: view) { return close }
        }
        return nil
    }

    /// `cra://debug?swipeBack=`: asks the page's swipe delegate what Chromium's swipe asks before
    /// it starts (`can`), and with `perform` calls what it calls at the end, as a real swipe back
    /// over the page in `root` would. "no page" or "no delegate" when there's nothing to ask.
    static func debugSwipeBack(in root: NSView, perform: Bool) -> String {
        guard let page = EmbeddedPages.renderView(in: root) else { return "no page" }
        guard let ivar = class_getInstanceVariable(type(of: page), "_responderDelegate"),
              let raw = object_getIvar(page, ivar) else { return "no delegate" }
        let delegate = raw as AnyObject
        guard let can = class_getInstanceMethod(type(of: delegate), canSel),
              let go = class_getInstanceMethod(type(of: delegate), goSel) else { return "no delegate" }
        let answer = unsafeBitCast(method_getImplementation(can), to: CanIMP.self)(delegate, canSel, backwards, page.window)
        if perform, answer { unsafeBitCast(method_getImplementation(go), to: GoIMP.self)(delegate, goSel, backwards, page.window) }
        return "can=\(answer ? 1 : 0)"
    }
}
