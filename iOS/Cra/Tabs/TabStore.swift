import CraCore
import UIKit
import WebKit

/// The iPhone app's tabs: `tabs.json` in the data folder (`MobileTabsDocument` decides what
/// changes), the live web views, and each tab's last picture.
final class TabStore {
    private(set) var document: MobileTabsDocument
    private let fileURL: URL
    private let files: PageFiles
    private var pages: [UUID: WebPage] = [:]
    private var openers = MobilePopupOpeners()
    private var snapshots: [UUID: UIImage] = [:]
    /// Locked tabs' pictures, blurred, while they are locked.
    private var blurred: [UUID: UIImage] = [:]
    /// Which of `snapshots` may go, being on disk too.
    private var pictures = MobileTabPictures()
    private var memoryWarning: NSObjectProtocol?
    /// The Mac's locked spaces: which of the tabs are hidden now. Which spaces have a lock is saved with the tabs.
    var spaceLock: MobileSpaceLock {
        didSet {
            if spaceLock.locked != oldValue.locked { blurred = [:] }
            guard document.lockedSpaces != spaceLock.withLock else { return }
            document.lockedSpaces = spaceLock.withLock
            scheduleSave()
        }
    }
    private var saveScheduled = false
    private var captures: [UUID: Capture] = [:]
    private var pendingEvictions: Set<UUID> = []
    private static let encoding = DispatchQueue(label: "cra.tab-snapshots", qos: .utility)
    private static let decoding = DispatchQueue(label: "cra.tab-pictures", qos: .userInitiated)
    private let now: () -> Date

    init(directory: URL, now: @escaping () -> Date = Date.init) {
        self.now = now
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("tabs.json")
        files = PageFiles(directory: directory)
        if let data = try? Data(contentsOf: fileURL), let loaded = try? JSONDecoder().decode(MobileTabsDocument.self, from: data) {
            document = loaded
        } else {
            document = MobileTabsDocument()
        }
        spaceLock = MobileSpaceLock(withLock: document.lockedSpaces)
        memoryWarning = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                                               object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            for id in self.pictures.memoryWarning() { self.snapshots[id] = nil }
        }
    }

    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Cra", isDirectory: true)
    }

    var tabs: [MobileTab] { document.tabs }
    var selected: MobileTab? { document.selectedTab }
    /// The tabs as the search, the Archive and Export Data list them: without a locked space's.
    var listed: MobileTabsDocument { document.visible(with: spaceLock) }

    // MARK: Changes

    @discardableResult
    func open(url: String, incognito: Bool = false, space: UUID? = nil) -> MobileTab {
        let tab = MobileTab(url: url, lastActive: now(), isIncognito: incognito, space: space)
        document.open(tab)
        changed()
        return tab
    }

    /// A tab at the end of the row that is not shown (a link saved from another app).
    func add(url: String, title: String) {
        document.add(MobileTab(url: url, title: title, lastActive: now()))
        changed()
    }

    /// "Open in Background Tab": a tab at the end of the row, not shown, an incognito one too
    /// (`MobileTabsDocument.addInBackground`).
    func addInBackground(url: String, incognito: Bool, space: UUID? = nil) -> MobileTab {
        let tab = MobileTab(url: url, lastActive: now(), isIncognito: incognito, space: space)
        document.addInBackground(tab)
        changed()
        return tab
    }

    /// The neighbouring tab a swipe along the bar brings in: shown, the row and the tab button's
    /// stack left as they were (`MobileTabsDocument.walk`).
    func walk(to id: UUID) {
        document.walk(to: id, now: now())
        changed()
    }

    /// A tab picked from the row: shown, and moved to the row's newest end (#647).
    func bringToFront(_ id: UUID) {
        document.bringToFront(id, now: now())
        changed()
    }

    /// The tab row's tabs, which the tab switcher shows: every open tab, incognito ones too.
    var rowTabs: [MobileTab] { document.rowTabs }

    /// Where a flick up on the tab button goes: the tab in front in the button.
    var previousTab: MobileTab? { buttonPreview.first }

    /// A flick up on the tab button to `id` (`MobileTabsDocument.flick(to:now:)`).
    func flick(to id: UUID) {
        document.flick(to: id, now: now())
        changed()
    }

    /// The two tabs the button's preview shows: those to the page's left in the switcher, but for locked ones.
    var buttonPreview: [MobileTab] { document.buttonPreview(with: spaceLock) }

    /// The tab `step` along the row from the page, where a swipe along the bar goes.
    func rowTab(beside step: Int) -> MobileTab? { document.rowTab(beside: step) }

    /// The card the tab row opens focused on: the one to the left of the page on screen.
    var switcherFocus: MobileTab? { document.switcherFocus }

    func close(_ id: UUID) {
        let wasSelected = document.selected == id
        let opener = openers[id]
        document.close(id, returningTo: opener)
        // Back on its opener, whose archive clock restarts as when it is picked.
        if wasSelected, let opener, document.selected == opener { document.select(opener, now: now()) }
        openers.closed(id)
        pages[id] = nil
        removeFiles([id])
        changed()
    }

    var archived: [MobileTab] { document.archived }

    /// Closes a tab into the archive, as throwing its card away does.
    /// `showingLeft`: the tab to its left in the row comes on screen, as closing it by a swipe back does.
    func archive(_ id: UUID, showingLeft: Bool = false) {
        let wasSelected = document.selected == id
        let opener = openers[id]
        document.archive(id, returningTo: opener, showingLeft: showingLeft)
        // Back on its opener, whose archive clock restarts as when it is picked.
        if wasSelected, let opener, document.selected == opener { document.select(opener, now: now()) }
        if let page = pages[id] { saveHistory(of: page) }
        openers.closed(id)
        pages[id] = nil
        discardSnapshots(id)
        changed()
    }

    /// The tab that would be on screen once `id` went to the archive: what a swipe back on its first page shows
    /// coming out of the tab button before it lets go.
    func tabShownAfterArchiving(_ id: UUID, showingLeft: Bool = false) -> MobileTab? {
        var after = document
        after.archive(id, returningTo: openers[id], showingLeft: showingLeft)
        return after.selectedTab
    }

    func restore(_ id: UUID) {
        document.restore(id, now: now())
        changed()
    }

    func removeArchived(_ ids: Set<UUID>) {
        document.removeArchived(ids)
        removeFiles(ids)
        changed()
    }

    func clearArchive() {
        removeArchived(Set(document.archived.map(\.id)))
    }

    private func discardSnapshots(_ id: UUID) {
        snapshots[id] = nil
        blurred[id] = nil
        pictures.forget(id)
    }

    private func removeFiles(_ ids: Set<UUID>) {
        let closed = ids.subtracting(pendingEvictions).subtracting(document.tabs.lazy.map(\.id))
        for id in closed { discardSnapshots(id) }
        for id in closed.subtracting(document.archived.lazy.map(\.id)) {
            captures.removeValue(forKey: id)?.cancel()
            files.remove(id)
        }
    }

    func update(_ id: UUID, url: String?, title: String?) {
        guard let index = document.tabs.firstIndex(where: { $0.id == id }) else { return }
        var tab = document.tabs[index]
        if let url, !url.isEmpty { tab.url = url }
        if let title { tab.title = title }
        guard tab != document.tabs[index] else { return }
        document.tabs[index] = tab
        scheduleSave()
    }

    /// The Mac's space the tab counts as from, whose lock hides it (`MobileSpaceLock.space(of:loadingFrom:)`).
    func setSpace(_ space: UUID?, of id: UUID) {
        guard let index = document.tabs.firstIndex(where: { $0.id == id }), document.tabs[index].space != space else { return }
        document.tabs[index].space = space
        scheduleSave()
    }

    /// Moves tabs nobody opened for `after` to the archive; their pages are let go.
    func archiveStale(after: AutoArchiveChoice) {
        let before = Set(document.tabs.map(\.id))
        // Until tabs.json is replaced, an evicted tab can still be open in the saved session.
        var evicted = Set<UUID>()
        guard document.archiveStale(after: after, now: now(), evicted: { evicted = $0 }) > 0 else { return }
        pendingEvictions.formUnion(evicted)
        for id in evicted {
            captures.removeValue(forKey: id)?.cancel()
            discardSnapshots(id)
        }
        for id in before.subtracting(document.tabs.map(\.id)) {
            if let page = pages[id] { saveHistory(of: page) }
            openers.closed(id)
            pages[id] = nil
            discardSnapshots(id)
        }
        changed()
    }

    private func changed() {
        scheduleSave()
    }

    // MARK: Pages

    /// Returns a retained related page without loading its URL: WebKit continues the original
    /// request in the returned view. Privacy belongs to the source, even if selection changed.
    func openPopup(configuration: WKWebViewConfiguration, request: URLRequest, from source: WebPage) -> WebPage? {
        guard pages[source.tabID] === source,
              let origin = document.tabs.first(where: { $0.id == source.tabID }) else { return nil }
        let tab = MobileTab(url: request.url?.absoluteString ?? "about:blank", lastActive: now(), isIncognito: origin.isIncognito,
                            space: origin.space)
        let page = WebPage(tab: tab, configuration: configuration, opener: source)
        pages[tab.id] = page
        openers.opened(tab.id, from: source.tabID)
        document.open(tab)
        changed()
        return page
    }

    /// The tab's web view, made on first use.
    func page(for tab: MobileTab) -> WebPage {
        if let page = pages[tab.id] { return page }
        let page = WebPage(tab: tab)
        pages[tab.id] = page
        return page
    }

    func existingPage(_ id: UUID) -> WebPage? { pages[id] }
    /// Every tab's page that is loaded now.
    var loadedPages: [WebPage] { Array(pages.values) }

    // MARK: Pictures

    /// A locked tab's is blurred, wherever it shows.
    func snapshot(_ id: UUID) -> UIImage? {
        guard let tab = document.tabs.first(where: { $0.id == id }) ?? document.archived.first(where: { $0.id == id }) else { return nil }
        guard spaceLock.hides(tab) else { return clearSnapshot(id) }
        if let image = blurred[id] { return image }
        blurred[id] = clearSnapshot(id)?.blurredBeyondReading()
        return blurred[id]
    }

    /// `snapshot(_:)` without the wait: a picture that isn't in memory is read, decoded and, for a locked tab, blurred
    /// off the main thread. Whether it comes back blurred is decided as it arrives: its space may lock on the way.
    func loadSnapshot(_ id: UUID, then: @escaping (UIImage?) -> Void) {
        guard let tab = document.tabs.first(where: { $0.id == id }) else { return then(nil) }
        let locked = spaceLock.hides(tab)
        if snapshots[id] != nil || (locked && blurred[id] != nil) { return then(snapshot(id)) }
        let file = files.snapshot(id)
        Self.decoding.async { [weak self] in
            let saved = Self.savedPicture(at: file)
            let image = locked ? saved?.blurredBeyondReading() : saved
            DispatchQueue.main.async {
                guard let self, let tab = self.document.tabs.first(where: { $0.id == id }) else { return then(nil) }
                // One taken meanwhile is newer than the file's.
                if self.snapshots[id] == nil, let image, self.spaceLock.hides(tab) == locked {
                    if locked { self.blurred[id] = image } else { self.keepSaved(image, for: id) }
                }
                then(self.snapshot(id))
            }
        }
    }

    private func clearSnapshot(_ id: UUID) -> UIImage? {
        if let image = snapshots[id] {
            pictures.used(id)
            return image
        }
        guard let image = Self.savedPicture(at: files.snapshot(id)) else { return nil }
        keepSaved(image, for: id)
        return image
    }

    /// The picture in `file`. One saved before captures were checked may be a black one: it is dropped rather than
    /// shown. Looking at it decodes it, too.
    private static func savedPicture(at file: URL) -> UIImage? {
        guard let image = UIImage(contentsOfFile: file.path), !image.looksBlank else { return nil }
        return image
    }

    private func keepSaved(_ image: UIImage, for id: UUID) {
        snapshots[id] = image
        for old in pictures.usedSaved(id) { snapshots[old] = nil }
    }

    @discardableResult
    func setSnapshot(_ image: UIImage, for page: WebPage) -> Bool {
        let id = page.tabID
        // Restoring a tab gives the same ID to a new page.
        guard pages[id] === page, let tab = document.tabs.first(where: { $0.id == id }) else { return false }
        snapshots[id] = image
        blurred[id] = nil
        pictures.forget(id)
        guard !tab.isIncognito else { return true }
        captures[id]?.cancel()
        let file = files.snapshot(id)
        let capture = Capture(image)
        captures[id] = capture
        Self.encoding.async { [weak self] in
            guard capture.save(to: file) else { return }
            DispatchQueue.main.async {
                // On disk now, so it may go from memory, unless a newer one took its place.
                guard let self, self.captures[id] === capture, let image = self.snapshots[id] else { return }
                self.keepSaved(image, for: id)
            }
        }
        return true
    }

    /// A close can unlink the scratch file during a write. The final rename and cancellation share a lock.
    private final class Capture {
        private let lock = NSLock()
        private var image: UIImage?

        init(_ image: UIImage) { self.image = image }

        func cancel() {
            lock.withLock { image = nil }
        }

        /// Whether the picture is in `file` now.
        func save(to file: URL) -> Bool {
            defer { cancel() }
            guard let frame = lock.withLock({ image }), let data = frame.jpegData(compressionQuality: 0.7),
                  lock.withLock({ image != nil }) else { return false }
            // The serial encoder stages one capture at a time, so even after a crash the tab owns this file.
            let temp = file.appendingPathExtension("tmp")
            guard FileManager.default.createFile(atPath: temp.path, contents: nil) else { return false }
            defer { unlink(temp.path) }
            guard let handle = try? FileHandle(forWritingTo: temp) else { return false }
            defer { try? handle.close() }
            guard lock.withLock({ image != nil }) else { return false }
            do { try handle.write(contentsOf: data) } catch { return false }
            return lock.withLock { image != nil && rename(temp.path, file.path) == 0 }
        }
    }

    private struct PageFiles {
        let snapshots: URL
        let histories: URL

        init(directory: URL) {
            snapshots = directory.appendingPathComponent("Snapshots", isDirectory: true)
            histories = directory.appendingPathComponent("PageHistory", isDirectory: true)
            for folder in [snapshots, histories] {
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
        }

        func snapshot(_ id: UUID) -> URL { snapshots.appendingPathComponent("\(id).jpg") }
        func history(_ id: UUID) -> URL { histories.appendingPathComponent("\(id).json") }

        func remove(_ id: UUID) {
            let picture = snapshot(id)
            unlink(picture.appendingPathExtension("tmp").path)
            unlink(picture.path)
            unlink(history(id).path)
        }
    }

    // MARK: Places in pages

    /// Keeps where `page` is, its scroll position and back and forward list, for when its tab's page is
    /// made again (#656). Never an incognito tab's.
    func saveHistory(of page: WebPage) {
        guard let tab = (document.tabs + document.archived).first(where: { $0.id == page.tabID }), !tab.isIncognito,
              page.webView.backForwardList.currentItem != nil, let url = page.webView.url?.absoluteString,
              let state = page.webView.interactionState as? Data,
              let data = try? JSONEncoder().encode(PageHistory(engine: .webKit, url: url, state: state,
                                                              scrollY: Self.scrollY(of: page.webView), savedAt: now())) else { return }
        try? data.write(to: files.history(page.tabID), options: .atomic)
    }

    /// How far down the page is scrolled, from its content's top.
    private static func scrollY(of webView: WKWebView) -> Double {
        let scroll = webView.scrollView
        return Double(max(0, scroll.contentOffset.y + scroll.adjustedContentInset.top))
    }

    /// Every page's place: the app is going to the background, where iOS may end it.
    func saveHistories() {
        for page in pages.values { saveHistory(of: page) }
    }

    /// The place to open `tab`'s new page at, when it was saved on the page the tab is on.
    func history(for tab: MobileTab) -> PageHistory? {
        guard !tab.isIncognito, let data = try? Data(contentsOf: files.history(tab.id)),
              let history = try? JSONDecoder().decode(PageHistory.self, from: data),
              history.restores(into: .webKit, at: tab.url) else { return nil }
        return history
    }

    // MARK: Saving

    private func scheduleSave() {
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.saveNow() }
    }

    func saveNow() {
        saveScheduled = false
        // Incognito tabs are never written down (`MobileTabsDocument.forDisk`).
        guard let data = try? JSONEncoder().encode(document.forDisk) else { return }
        do { try data.write(to: fileURL, options: .atomic) }
        catch { return }
        guard !pendingEvictions.isEmpty else { return }
        let evicted = pendingEvictions.subtracting(document.tabs.lazy.map(\.id))
            .subtracting(document.archived.lazy.map(\.id))
        pendingEvictions.removeAll()
        // Run one batch after any outstanding previews, without holding up the launch that trimmed the archive.
        Self.encoding.async { [files] in
            for id in evicted { files.remove(id) }
        }
    }
}
