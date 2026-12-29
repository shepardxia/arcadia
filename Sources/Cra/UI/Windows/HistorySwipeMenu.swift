import AppKit

/// From Chromium's history arrow to the same menu as holding Back or Forward (#2773).
/// Only one gesture can own the trackpad. Keep the page a weak reference, including while
/// Page.getNavigationHistory is in flight: lifting before the reply is an ordinary swipe.
@MainActor
final class HistorySwipeMenu {
    private typealias L = BackForwardMenu.Layout
    static let cancel = NSSelectorFromString("cancelHistorySwipe")
    static let removeArrow = NSSelectorFromString("removeHistoryOverlay")
    private(set) static var current: HistorySwipeMenu?
    private(set) weak var swiper: NSObject?
    private weak var page: NSView?
    private weak var main: MainWindowController?
    private let tab: UUID
    private let url: String
    private let direction: BackForwardMenu.Direction
    private let inverted: Bool

    private var hold = HeldHistorySwipe.Hold()
    private var timer: Timer?
    private var position = CGPoint.zero
    private var origin = CGPoint.zero
    private var selection: HeldHistorySwipe?
    private var menu: BackForwardMenuView?
    private var bounds = CGRect.zero
    private var target = CGPoint.zero
    private var motion = HeldHistorySwipe.Motion(origin: .zero)
    private var link: CADisplayLink?
    private var lastFrame: CFTimeInterval = 0
    var isTracking: Bool { menu != nil }

    static func begin(over page: NSView, swiper: NSObject, direction: BackForwardMenu.Direction) {
        current?.finish(pick: false)
        guard let app = NSApp.delegate as? AppDelegate else { return }
        for main in app.mainWindows {
            guard let tab = main.browsers.visibleTabID(ofPageView: page),
                  let runtime = main.browsers.runtime(for: tab) else { continue }
            let browser = runtime.browser
            // Back with no page behind it can mean "close this tab". That stays Chromium's.
            guard main.sidebarPeek == nil, !main.backForwardMenu.isOpen,
                  direction == .back ? browser.canGoBack : browser.canGoForward else { return }
            // A navigation can leave a zero-sized renderer inside the page. Anchor to the
            // pane's WebContents view, which also survives choosing a cached history entry.
            guard let content = runtime.pageViews.last, !content.visibleRect.isEmpty else { return }
            current = HistorySwipeMenu(swiper: swiper, page: content, main: main, tab: tab,
                                       url: browser.currentURL, direction: direction)
            return
        }
    }

    private init(swiper: NSObject, page: NSView, main: MainWindowController, tab: UUID,
                 url: String, direction: BackForwardMenu.Direction) {
        self.swiper = swiper
        self.page = page
        self.main = main
        self.tab = tab
        self.url = url
        self.direction = direction
        if let event = NSApp.currentEvent, event.type == .scrollWheel {
            inverted = event.isDirectionInvertedFromDevice
        } else {
            inverted = true
        }
    }

    private var stillOnPage: Bool {
        guard Self.current === self, let main, let page, page.window?.isVisible == true, !page.visibleRect.isEmpty, main.sidebarPeek == nil,
              main.browsers.visibleTabID(ofPageView: page) == tab else { return false }
        return main.browsers.runtime(for: tab)?.browser.currentURL == url
    }

    func observe(_ point: CGPoint, ready: Bool) {
        position = point
        let now = ProcessInfo.processInfo.systemUptime
        let previous = hold.deadline
        _ = hold.update(at: now, position: point, ready: ready)
        guard hold.deadline != previous else { return }
        timer?.invalidate()
        guard let deadline = hold.deadline else { return }
        let timer = Timer(fire: Date(timeIntervalSinceNow: deadline - now), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.held() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func held() {
        guard stillOnPage, let main, let page, !main.backForwardMenu.isOpen,
              hold.hasElapsed(at: ProcessInfo.processInfo.systemUptime) else { return }
        main.showBackForwardMenu(tab: tab, direction: direction, anchor: page, swipe: self)
    }

    func present(_ menu: BackForwardMenuView) {
        guard stillOnPage, let page, let parent = page.window, let main, let swiper,
              !main.backForwardMenu.isOpen, hold.hasElapsed(at: ProcessInfo.processInfo.systemUptime) else { return }
        let selection = HeldHistorySwipe(direction: direction, rows: menu.rowCount, inverted: inverted, startY: position.y)
        guard let row = selection.selected else { return }
        // Hide only the arrow. Chromium must keep consuming wheel events while the fingers
        // move up and down, otherwise the page scrolls behind the menu.
        swiper.perform(Self.removeArrow)
        self.menu = menu
        origin = position
        self.selection = selection
        bounds = parent.convertToScreen(page.convert(page.visibleRect, to: nil))
        let screen = parent.screen?.visibleFrame ?? bounds
        let (frame, track) = selection.layout(page: bounds, screen: screen)
        motion = .init(origin: frame.origin)
        target = frame.origin
        highlight(row, in: menu, frame: frame)
        main.backForwardMenu.present(menu, frame: frame, from: page, systemShadow: false, trackingFrame: track) { [weak self] open in
            if !open { self?.finish(pick: false) }
        }
    }

    func move(to point: CGPoint) {
        guard let menu, var selection, let window = menu.window, stillOnPage else { finish(pick: false); return }
        let travel = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        if selection.cancels(travel: travel) { finish(pick: false); return }
        selection.travel = travel
        self.selection = selection
        let row = selection.selected
        let animate = !ReduceMotion.isOn && row != nil
        if animate {
            target = selection.layout(page: bounds, screen: window.screen?.visibleFrame ?? bounds).menu.origin
        } else {
            stopMotion()
        }
        // Pick and tick immediately. Coalesce touch samples before compositing the next frame.
        highlight(row, in: menu, frame: CGRect(origin: motion.origin, size: menu.frame.size))
        guard animate, link == nil, motion.origin != target else { return }
        let link = menu.displayLink(target: self, selector: #selector(step))
        if let hz = window.screen?.maximumFramesPerSecond, hz > 60 {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: Float(hz), preferred: Float(hz))
        }
        lastFrame = CACurrentMediaTime()
        self.link = link
        link.add(to: .main, forMode: .common)
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let menu, let window = menu.window, let layer = window.contentView?.layer,
              Self.current === self, !ReduceMotion.isOn else { stopMotion(); return }
        motion.advance(towards: target, by: link.targetTimestamp - lastFrame)
        lastFrame = link.targetTimestamp

        // Move the entire menu as one layer, retaining fractional points even at 1×.
        let base = window.convertToScreen(menu.frame).origin
        let point = motion.origin
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayerTransform = CATransform3DMakeTranslation(point.x - base.x, point.y - base.y, 0)
        highlight(menu.selected, in: menu, frame: CGRect(origin: point, size: menu.frame.size))
        CATransaction.commit()
        if point == target { stopMotion() }
    }

    private func stopMotion() {
        link?.invalidate()
        link = nil
        motion = .init(origin: motion.origin)
    }

    private func highlight(_ row: Int?, in menu: BackForwardMenuView, frame: CGRect) {
        if row != nil, row != menu.selected {
            NSHapticFeedbackManager.defaultPerformer.perform(menu.selected == nil ? .generic : .alignment, performanceTime: .now)
        }
        let edge = direction == .back ? L.margin : frame.width - L.margin
        guard let selection else { return }
        let visible = selection.visibleRows(height: frame.height, selected: row ?? menu.selected ?? 0)
        // Keep the highlight still while each row snaps underneath it.
        let center = row.map { L.rowRect($0 - visible.lowerBound).midY } ?? frame.maxY - bounds.midY
        let anchor = center + (link == nil ? 0 : frame.minY - target.y)
        menu.trackSwipe(row: row, origin: CGPoint(x: edge, y: anchor), visible: visible)
    }

    func finish(pick: Bool) {
        guard Self.current === self else { return }
        let choose = pick && stillOnPage
        Self.current = nil
        stopMotion()
        timer?.invalidate()
        // Disarm Chromium's one-step navigation before it handles the same lift.
        if isTracking { swiper?.perform(Self.cancel) }
        guard let menu, let main, main.backForwardMenu.content === menu else { return }
        if choose { menu.releaseSwipe() } else { main.backForwardMenu.close() }
    }
}
