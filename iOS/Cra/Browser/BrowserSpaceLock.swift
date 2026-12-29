import CraCore
import UIKit

/// The Mac's locked spaces on the phone (Discussion #929, not in Arc Search): `MobileSpaceLock` decides, this puts it on
/// screen. While a space is locked its tabs show Unlock in place of their pages, and their pages are out of the window.
extension BrowserViewController {
    var spaceLock: MobileSpaceLock { store.spaceLock }

    /// The tab on screen, as the store has it.
    private var shownTab: MobileTab? { shownPage.flatMap { page in store.tabs.first { $0.id == page.tabID } } }

    /// Unlock stands in place of the page on screen.
    var shownPageIsLocked: Bool { shownTab.map(spaceLock.hides) ?? false }

    /// The Mac's space `page`'s tab came from, which a tab opened from it takes on.
    func space(of page: WebPage) -> UUID? { store.tabs.first { $0.id == page.tabID }?.space }

    /// The Mac's sidebar as last read, without what its locked spaces hide.
    var visibleMac: SidebarDocument? {
        guard case .spaces(let document) = SyncedSidebar.sheet.opening else { return nil }
        return spaceLock.visible(document)
    }

    // MARK: When it locks

    /// `-CraSpaceLockSpeed <n>`: the lock's clock runs n times as fast, so a UI test needn't wait out the 15 minutes.
    private static let lockSpeed = LaunchOptions.value("CraSpaceLockSpeed").flatMap(Double.init) ?? 1
    private static let launchedAt = Date()
    private var lockNow: Date {
        Self.lockSpeed == 1 ? Date() : Self.launchedAt.addingTimeInterval(Date().timeIntervalSince(Self.launchedAt) * Self.lockSpeed)
    }

    /// The Spaces sheet's space, or the one the page on screen came from; the search and the tab switcher are neither.
    private var placeOnScreen: MobileSpaceLock.Place {
        if let space = spacesModel?.selected { return .space(space) }
        guard !isSearching, switcher == nil, let space = shownTab?.space else { return .elsewhere }
        return .space(space)
    }

    /// Something else came on screen: another space locks the open one, anywhere else starts its 15 minutes.
    func noteSpaceOnScreen() {
        changeSpaceLock { $0.go(to: placeOnScreen, at: lockNow) }
    }

    func changeSpaceLock(_ change: (inout MobileSpaceLock) -> Void) {
        let before = spaceLock.locked
        change(&store.spaceLock)
        spaceLockTimer?.invalidate()
        spaceLockTimer = spaceLock.nextLock.map { due in
            Timer.scheduledTimer(withTimeInterval: max(0.05, due.timeIntervalSince(lockNow) / Self.lockSpeed), repeats: false) { [weak self] _ in
                guard let self else { return }
                changeSpaceLock { $0.lockAway(at: self.lockNow) }
            }
        }
        if spaceLock.locked != before { spaceLockChanged() }
    }

    func unlockSpace(_ id: UUID) {
        SpaceUnlock.ask(spaceName(id).map { L10n.tr("Unlock “\($0)”") } ?? L10n.tr("Unlock")) { [weak self] in
            guard let self else { return }
            changeSpaceLock { $0.unlock(id, at: self.lockNow) }
            noteSpaceOnScreen()
        }
    }

    /// The Unlock of the page on screen; false when it isn't locked.
    @discardableResult
    func unlockShownPage() -> Bool {
        guard shownPageIsLocked, let space = shownTab?.space else { return false }
        unlockSpace(space)
        return true
    }

    private func spaceName(_ id: UUID) -> String? { SyncedSidebar.mac?.document.spaces.first { $0.id == id }?.title }

    /// The Mac's sidebar is looked at again while Cra is open, once the phone shows anything of a space.
    func followMac(lookNow: Bool) {
        guard SyncedSidebar.mac != nil || !spaceLock.withLock.isEmpty || (store.tabs + store.archived).contains(where: { $0.space != nil }) else { return }
        SyncedSidebar.follow(lookNow: lookNow)
    }

    // MARK: What it hides

    /// A space locked or opened: everything on screen that lists its tabs is drawn again.
    private func spaceLockChanged() {
        if shownPageIsLocked { closeWhatShowsThePage() }
        if let id = tabArchivedBySwipe, let tab = store.archived.first(where: { $0.id == id }), spaceLock.hides(tab) {
            tabArchivedBySwipe = nil
            tabArchivedBySwipePicture = nil
        }
        // An export's text, or a page's address, goes with the lock.
        dismissSheet { $0 is UIActivityViewController }
        for page in store.loadedPages {
            page.isLocked = store.tabs.first { $0.id == page.tabID }.map(spaceLock.hides) ?? false
        }
        updateLockedPage()
        if let switcher {
            for tab in store.rowTabs where tab.space != nil { switcher.refresh(card(for: tab)) }
        }
        refreshTabStack(animated: false)
        if isSearching { refreshSearchRows() }
        spacesModel?.refresh()
        archiveModel?.tabs = store.listed.archived
        refreshMenu()
    }

    /// Puts Unlock in place of the page on screen while its space is locked, and the page back once it is open. The page
    /// leaves the window: it can't be read, tapped, found in, or ask anything.
    func updateLockedPage() {
        guard let page = shownPage, let tab = shownTab else { return lockedPage.removeFromSuperview() }
        if spaceLock.hides(tab) {
            page.webView.findInteraction?.dismissFindNavigator()
            page.webView.endEditing(true)
            page.webView.removeFromSuperview()
            lockedPage.show(space: tab.space.flatMap(spaceName))
            lockedPage.unlock = { [weak self] in self?.unlockShownPage() }
            lockedPage.frame = pageContainer.bounds
            lockedPage.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            pageContainer.insertSubview(lockedPage, belowSubview: pageDim)
        } else {
            guard lockedPage.superview != nil else { return }
            lockedPage.removeFromSuperview()
            if !ridesInSwipeCard(page), page.webView.superview !== pageContainer {
                layoutPageView(page)
                pageContainer.insertSubview(page.webView, belowSubview: browseLoading?.superview === pageContainer ? browseLoading! : pageDim)
            }
            startContent(of: page, for: tab)
        }
        updateStatusBand()
        updateBrowseToggle()
        offerHandoff(for: page)
    }

    /// What lies over the page and shows something of it.
    private func closeWhatShowsThePage() {
        shownPage?.closeDialog()
        LinkMenuView.dropShown()
        closeReader()
        closeSummary()
        menuHost?.dismiss(animated: false)
        endPageSwipe()
        liftCover()
        dropBlockerNotices()
        if isSearching, editsShownTab { setSearching(false) }
        dismissSheet { $0 === siteSettingsSheet }
    }

    private func dismissSheet(_ matches: (UIViewController) -> Bool) {
        var next = presentedViewController
        while let sheet = next {
            if matches(sheet) { sheet.presentingViewController?.dismiss(animated: false); return }
            next = sheet.presentedViewController
        }
    }

    /// `tab`'s card in the tab switcher.
    func card(for tab: MobileTab) -> TabSwitcherView.Card {
        let locked = spaceLock.hides(tab)
        return TabSwitcherView.Card(tab: tab, favicon: locked ? nil : favicons.icon(for: tab.url), isLocked: locked)
    }

    /// The cards' pictures, a locked tab's blurred, and their bands.
    var cardPictures: TabSwitcherView.Pictures {
        TabSwitcherView.Pictures(now: { [store] in store.snapshot($0) }, load: { [store] in store.loadSnapshot($0, then: $1) },
                                 band: { [weak self] id in self.flatMap { me in me.store.tabs.first { $0.id == id }.flatMap(me.bandColour(for:)) } })
    }

    // MARK: The app switcher

    /// Whether a space with a lock, or a tab of one, is on screen: iOS's picture of the window is covered then.
    var showsSpaceWithLock: Bool {
        spaceLock.covers(spaces: [spacesModel?.selected, switcher == nil ? shownTab?.space : nil].compactMap { $0 },
                         row: switcher == nil ? [] : store.rowTabs, searching: isSearching)
    }

    /// Cra went to the background: every space locks. Before iOS takes its picture, which the cover is in.
    func lockSpacesForBackground() {
        coverPrivateScreen()
        changeSpaceLock { $0.leaveApp() }
        SyncedSidebar.stopFollowing()
    }
}

extension UIImage {
    /// The picture so blurred that nothing on the page can be read or told: a locked tab's card.
    func blurredBeyondReading() -> UIImage? {
        // Drawn tiny first: the blur is cheap, and the detail is gone rather than smeared.
        let small = CGSize(width: 24, height: max(1, (24 * size.height / max(1, size.width)).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let tiny = UIGraphicsImageRenderer(size: small, format: format).image { _ in draw(in: CGRect(origin: .zero, size: small)) }
        guard let input = CIImage(image: tiny) else { return nil }
        let scale = 8.0
        let blurred = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale)).clampedToExtent()
            .applyingGaussianBlur(sigma: 2 * scale)
        let rect = CGRect(x: 0, y: 0, width: small.width * scale, height: small.height * scale)
        guard let image = Self.blurContext.createCGImage(blurred, from: rect) else { return nil }
        // The size of the page's own picture, so the card lays it out the same.
        return UIImage(cgImage: image, scale: rect.width / max(1, size.width), orientation: .up)
    }

    private static let blurContext = CIContext()
}
