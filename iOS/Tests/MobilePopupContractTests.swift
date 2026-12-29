import Foundation

// The production WKUIDelegate method is compiled below against value-only platform stand-ins.
// The assertions check its returned navigation owner and original request, not view rendering.
final class WKWebViewConfiguration {}
enum UIApplication { static let didReceiveMemoryWarningNotification = Notification.Name("memory-warning") }
final class UIImage {
    init() {}
    init?(contentsOfFile: String) {
        guard FileManager.default.fileExists(atPath: contentsOfFile) else { return nil }
    }
    let encoding = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
    var pauseWrite = false
    var resumed = false
    func jpegData(compressionQuality: Double) -> UIImage? {
        if !pauseWrite { pause() }
        return self
    }
    func pause() {
        encoding.signal()
        resumed = resume.wait(timeout: .now() + 5) == .success
    }
    /// A capture that came back black (ImageSampling.swift): never one here.
    var looksBlank: Bool { false }
    var isBlurred = false
    func blurredBeyondReading() -> UIImage? {
        let result = UIImage()
        result.isBlurred = true
        return result
    }
}
extension FileHandle {
    func write(contentsOf image: UIImage) throws {
        try write(contentsOf: Data([42]))
        if image.pauseWrite { image.pause() }
        try write(contentsOf: Data([43]))
    }
}
extension TabStore {
    static func waitForFiles() { encoding.sync {} }
}
final class WKBackForwardListItem {}
final class WKBackForwardList { var currentItem: WKBackForwardListItem? }
// What TabStore reads of a page to keep its place (#656): its back and forward list, address, state and scroll.
// How far the page is scrolled, which TabStore keeps with its place (#656).
struct UIEdgeInsets { var top: CGFloat = 0 }
final class UIScrollView {
    var contentOffset = CGPoint(x: 0, y: 0)
    var adjustedContentInset = UIEdgeInsets()
}
final class WKWebView {
    let backForwardList = WKBackForwardList()
    let scrollView = UIScrollView()
    var url: URL?
    var interactionState: Any?
}
final class WKWindowFeatures {}
struct WKNavigationAction { let request: URLRequest }
protocol WebPageDelegate: AnyObject {
    func webPage(_ page: WebPage, openInNewTab url: URL)
    func webPage(_ page: WebPage, createPopupWith configuration: WKWebViewConfiguration, request: URLRequest) -> WKWebView?
}
final class WebPage {
    let tabID: UUID
    // PRODUCTION_OPENER
    let webView = WKWebView()
    weak var delegate: WebPageDelegate?
    /// The address a list's pop-up rule names (CraCore's MobilePopups decides in the app).
    var stoppedPopup: URL?
    func stopsPopup(at url: URL?) -> Bool { url != nil && url == stoppedPopup }
    init(tab: MobileTab = MobileTab(url: "about:blank", lastActive: .distantPast),
         configuration: WKWebViewConfiguration? = nil, opener: WebPage? = nil) {
        tabID = tab.id
        self.opener = opener
    }
    // PRODUCTION_POPUP_CALLBACK
}
final class PopupOwner: WebPageDelegate {
    let view = WKWebView()
    var request: URLRequest?
    var configuration: WKWebViewConfiguration?
    func webPage(_ page: WebPage, openInNewTab url: URL) {}
    func webPage(_ page: WebPage, createPopupWith configuration: WKWebViewConfiguration, request: URLRequest) -> WKWebView? {
        self.configuration = configuration
        self.request = request
        return view
    }
}
@main struct MobilePopupContractTests {
    static var checks = 0
    static func main() {
        let page = WebPage(), owner = PopupOwner(), configuration = WKWebViewConfiguration()
        page.delegate = owner
        var request = URLRequest(url: URL(string: "https://synthetic.example/checkout")!)
        request.httpMethod = "POST"
        request.httpBody = Data("order=synthetic-123&quantity=2".utf8)
        let popup = page.webView(WKWebView(), createWebViewWith: configuration,
                                for: WKNavigationAction(request: request), windowFeatures: WKWindowFeatures())
        check(popup === owner.view, "a target-blank POST must return its new WebKit navigation owner instead of cancelling it")
        check(owner.configuration === configuration, "a popup keeps WebKit's supplied related configuration")
        check(owner.request?.httpMethod == "POST" && owner.request?.httpBody == request.httpBody,
              "the popup ownership path keeps the complete POST request")
        owner.request = nil
        page.stoppedPopup = request.url
        check(page.webView(WKWebView(), createWebViewWith: configuration,
                           for: WKNavigationAction(request: request), windowFeatures: WKWindowFeatures()) == nil && owner.request == nil,
              "a tab a pop-up rule names is refused before any tab is made (#2989)")
        page.stoppedPopup = nil
        page.delegate = nil
        check(page.webView(WKWebView(), createWebViewWith: configuration,
                           for: WKNavigationAction(request: request), windowFeatures: WKWindowFeatures()) == nil,
              "an unowned page cannot open a popup")
        storeOwnership()
        try! archivedFiles()
        try! picturesInMemory()
        print("Mobile popup ownership: \(checks) checks passed")
    }
    static func archivedFiles() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("cra-archive-\(UUID())")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
        func tab(_ age: Double) -> MobileTab {
            MobileTab(url: "https://example.org/\(age)", lastActive: now.addingTimeInterval(-age))
        }
        let space = UUID(), open = tab(0)
        var added = tab(50_000), oldest = tab(200_000)
        added.space = space
        oldest.space = space
        var archive = (0..<500).map { tab(100_000 + Double($0)) }
        archive[499].space = space
        var seed = MobileTabsDocument(tabs: [open, added, oldest], selected: open.id, archived: archive)
        seed.lockedSpaces = [space]
        try JSONEncoder().encode(seed).write(to: folder.appendingPathComponent("tabs.json"))
        let store = TabStore(directory: folder, now: { now })
        func files(_ id: UUID) -> [URL] {
            [folder.appendingPathComponent("Snapshots/\(id).jpg"), folder.appendingPathComponent("PageHistory/\(id).json")]
        }
        let lost = archive.last!.id
        for (index, url) in [open.id, added.id, oldest.id, lost].flatMap(files).enumerated() {
            try Data([UInt8(index)]).write(to: url)
        }
        let evicted = files(lost) + files(oldest.id)
        let original = try evicted.map { try Data(contentsOf: $0) }
        let interrupted = files(lost)[0].appendingPathExtension("tmp")
        try Data([2]).write(to: interrupted)
        let oldPage = store.page(for: added)
        let openPage = store.page(for: open)
        let capture = UIImage()
        store.setSnapshot(capture, for: store.page(for: oldest))
        check(capture.encoding.wait(timeout: .now() + 5) == .success, "the oldest incoming tab has a capture in progress")
        weak var superseded: UIImage?
        do {
            let queued = UIImage()
            queued.resume.signal()
            store.setSnapshot(queued, for: openPage)
            superseded = queued
        }
        let latest = UIImage()
        latest.resume.signal()
        store.setSnapshot(latest, for: openPage)
        check(superseded == nil, "a cancelled capture releases its image while queued")
        weak var picture = store.snapshot(lost)
        check(picture?.isBlurred == true, "a locked tab in the archive has a blurred preview")
        store.archiveStale(after: .after(.twelveHours))
        store.removeArchived([lost])
        check(picture == nil, "eviction drops the cached blurred preview")
        check(store.snapshot(lost) == nil && store.snapshot(oldest.id) == nil, "a pending eviction cannot reveal a locked preview")
        let file = folder.appendingPathComponent("tabs.json")
        let saved = folder.appendingPathComponent("previous.json")
        try fm.moveItem(at: file, to: saved)
        try fm.createDirectory(at: file, withIntermediateDirectories: false)
        try Data([3]).write(to: file.appendingPathComponent("busy"))
        store.saveNow()
        check(fm.fileExists(atPath: file.appendingPathComponent("busy").path), "the document replacement failed")
        capture.resume.signal()
        TabStore.waitForFiles()
        check(capture.resumed, "the failed save returned while the encoder was blocked")
        check(zip(evicted, original).allSatisfy { (try? Data(contentsOf: $0.0)) == $0.1 },
              "a failed save preserves both pairs of files")
        try fm.removeItem(at: file)
        try fm.moveItem(at: saved, to: file)
        let prior = TabStore(directory: folder)
        check(prior.tabs == seed.tabs && prior.selected == open && prior.archived == archive, "a failed write leaves the old session readable")

        let retry = UIImage()
        store.setSnapshot(retry, for: openPage)
        check(retry.encoding.wait(timeout: .now() + 5) == .success, "another capture started before the retry")
        store.saveNow()
        let reopened = TabStore(directory: folder)
        let expected = [added] + Array(archive.dropLast())
        check(reopened.tabs == [open] && reopened.selected == open && reopened.archived == expected,
              "the smaller session is already on disk while the encoder is blocked")
        retry.resume.signal()
        TabStore.waitForFiles()
        check(retry.resumed, "saving did not wait for a blocked encoder")
        check((try? Data(contentsOf: files(open.id)[0])) == Data([42, 43]), "a complete JPEG replaces the old picture")
        check(files(oldest.id).allSatisfy { !fm.fileExists(atPath: $0.path) }, "a successful retry releases the oldest incoming tab")
        check(!fm.fileExists(atPath: interrupted.path), "eviction removes a partial write from a previous run")
        check(files(lost).allSatisfy { !fm.fileExists(atPath: $0.path) }, "eviction removes both files for the oldest archived tab")
        check(files(added.id).allSatisfy { fm.fileExists(atPath: $0.path) }, "a tab still in the archive keeps its files")
        store.close(added.id)
        check(files(added.id).allSatisfy { fm.fileExists(atPath: $0.path) }, "a late close leaves archived files alone")
        check(reopened.snapshot(added.id)?.isBlurred == true && !reopened.listed.archived.contains(added),
              "a retained tab is locked when the session reopens")
        store.restore(added.id)
        let restored = store.page(for: added)
        check(restored !== oldPage && !store.setSnapshot(UIImage(), for: oldPage), "a late preview belongs to the old page")
        store.removeArchived([added.id])
        check(store.selected?.space == space && store.snapshot(added.id)?.isBlurred == true, "restoring the tab keeps its lock")
        check(files(added.id).allSatisfy { fm.fileExists(atPath: $0.path) }, "a stale archive removal preserves a restored tab")

        let partial = UIImage()
        partial.pauseWrite = true
        store.setSnapshot(partial, for: restored)
        check(partial.encoding.wait(timeout: .now() + 5) == .success, "the restored tab is writing its preview")
        let scratch = files(added.id)[0].appendingPathExtension("tmp")
        check((try? Data(contentsOf: scratch)) == Data([42]), "the JPEG is only partly written")
        store.archive(added.id)
        store.clearArchive()
        let removed = files(added.id) + [scratch]
        check(removed.allSatisfy { !fm.fileExists(atPath: $0.path) }, "clearing history unlinks even a partial preview")
        partial.resume.signal()
        TabStore.waitForFiles()
        check(partial.resumed, "clearing history did not wait for a blocked writer")
        check(removed.allSatisfy { !fm.fileExists(atPath: $0.path) }, "finishing the write cannot recreate deleted files")
        check(files(open.id).allSatisfy { fm.fileExists(atPath: $0.path) }, "clearing history preserves open pages")
    }

    /// Every tab's picture stayed in memory once shown, screen-sized. A few do, and never at the cost of one that is
    /// nowhere else, or of a locked tab's blur.
    static func picturesInMemory() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-pictures-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TabStore(directory: folder), space = UUID()
        let tabs = (0..<10).map { store.open(url: "https://example.org/\($0)", space: $0 == 0 ? space : nil) }
        for tab in tabs { try Data([1]).write(to: folder.appendingPathComponent("Snapshots/\(tab.id).jpg")) }
        final class Held { weak var image: UIImage?; init(_ image: UIImage?) { self.image = image } }
        func shown() -> [Held] { tabs.map { tab in autoreleasepool { Held(store.snapshot(tab.id)) } } }
        func warn() { autoreleasepool { NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil) } }
        /// `loadSnapshot`'s picture, with `meanwhile` done before it arrives.
        func loaded(_ id: UUID, meanwhile: () -> Void = {}) -> UIImage? {
            var arrived = false, picture: UIImage?
            store.loadSnapshot(id) { picture = $0; arrived = true }
            meanwhile()
            let end = Date().addingTimeInterval(5)
            while !arrived, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            check(arrived, "the picture arrives")
            return picture
        }

        let looked = shown()
        check(looked.map { $0.image != nil } == (0..<10).map { $0 >= 10 - MobileTabPictures.kept }, "only the last few pictures looked at stay in memory")
        check(loaded(tabs[1].id) != nil, "one that was let go is read again")
        warn()
        check(looked.allSatisfy { $0.image == nil }, "a memory warning lets every saved picture go")

        let hidden = store.open(url: "https://secret.example/", incognito: true), secret = UIImage(), unsaved = UIImage()
        store.setSnapshot(secret, for: store.page(for: hidden))
        store.setSnapshot(unsaved, for: store.page(for: tabs[2]))
        check(unsaved.encoding.wait(timeout: .now() + 5) == .success, "the capture is being written")
        _ = shown()
        warn()
        check(store.snapshot(hidden.id) === secret && store.snapshot(tabs[2].id) === unsaved, "pictures that are only in memory stay")
        unsaved.resume.signal()
        TabStore.waitForFiles()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        warn()
        check(store.snapshot(tabs[2].id) !== unsaved && store.snapshot(tabs[2].id) != nil, "once written it may go, and is read again")
        check(store.snapshot(hidden.id) === secret, "an incognito tab's never goes")

        warn()
        let locked = loaded(tabs[0].id) { store.spaceLock = MobileSpaceLock(withLock: [space]) }
        check(locked?.isBlurred == true, "a tab whose space locks while its picture loads gets it blurred")
        store.spaceLock = MobileSpaceLock()
        warn()
        store.spaceLock = MobileSpaceLock(withLock: [space])
        check(loaded(tabs[0].id)?.isBlurred == true, "a locked tab's picture is loaded blurred")
        store.spaceLock = MobileSpaceLock()
        warn()
        store.spaceLock = MobileSpaceLock(withLock: [space])
        let opened = loaded(tabs[0].id) { store.spaceLock = MobileSpaceLock() }
        check(opened?.isBlurred == false, "one whose space opens meanwhile gets it clear")
    }

    static func storeOwnership() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cra-popup-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TabStore(directory: directory, now: { Date(timeIntervalSinceReferenceDate: 42) })
        let space = UUID()
        let sourceTab = store.open(url: "https://source.example/", space: space)
        let source = store.page(for: sourceTab)
        let selectedPrivate = store.open(url: "https://private.example/", incognito: true)
        let request = URLRequest(url: URL(string: "https://source.example/popup")!)
        let popup = store.openPopup(configuration: WKWebViewConfiguration(), request: request, from: source)!
        check(store.selected?.id == popup.tabID && store.selected?.isIncognito == false,
              "a popup inherits its actual source, not a different selected private tab")
        check(store.selected?.space == space, "a popup is of the Mac's space its source came from, and locks with it (#929)")
        check(store.tabs.contains { $0.id == selectedPrivate.id }, "an unrelated private tab left stays open until it is closed")
        check(store.existingPage(popup.tabID) === popup && popup.opener === source,
              "the returned popup and its source remain the store's live pages")
        store.close(popup.tabID)
        check(store.selected?.id == sourceTab.id, "closing a popup returns to its still-open source")

        let privateTab = store.open(url: "https://secret.example/", incognito: true)
        let privateSource = store.page(for: privateTab)
        let child = store.openPopup(configuration: WKWebViewConfiguration(), request: request, from: privateSource)!
        check(store.selected?.isIncognito == true, "a private source creates a private popup")
        check(store.tabs.contains { $0.id == privateTab.id }, "a private popup keeps its opener available")
        let grandchild = store.openPopup(configuration: WKWebViewConfiguration(), request: request, from: child)!
        check([privateTab.id, child.tabID, grandchild.tabID].allSatisfy { id in store.tabs.contains { $0.id == id } },
              "nested private popups keep their live opener chain")
        store.saveNow()
        let restored = TabStore(directory: directory)
        check(restored.tabs.allSatisfy { !$0.isIncognito } && restored.archived.allSatisfy { !$0.isIncognito },
              "no private popup or retained opener is persisted")
        store.close(grandchild.tabID)
        check(store.selected?.id == child.tabID, "a nested popup closes back to its immediate source")
        store.close(child.tabID)
        check(store.selected?.id == privateTab.id, "the last private popup closes back to its private source")
        let lastChild = store.openPopup(configuration: WKWebViewConfiguration(), request: request, from: privateSource)!
        store.close(privateTab.id)
        store.close(lastChild.tabID)
        check(!store.tabs.contains { $0.id == privateTab.id }, "closing a child never recreates an explicitly closed opener")
        check(store.openPopup(configuration: WKWebViewConfiguration(), request: request, from: privateSource) == nil,
              "a closed source cannot create another popup")
        let nextPrivate = store.open(url: "https://secret.example/again", incognito: true)
        let nextPage = store.page(for: nextPrivate)
        _ = store.openPopup(configuration: WKWebViewConfiguration(), request: request, from: nextPage)
        store.walk(to: sourceTab.id)
        check(store.tabs.contains { $0.id == nextPrivate.id } && store.existingPage(nextPrivate.id) != nil,
              "a private chain left stays open, its pages live, as nothing of it can be made again from disk")
        check(store.archived.allSatisfy { !$0.isIncognito }, "leaving private tabs never archives them")
        let archivedSource = store.open(url: "https://secret.example/archive", incognito: true)
        let archivedPage = store.page(for: archivedSource)
        let archivedChild = store.openPopup(configuration: WKWebViewConfiguration(), request: request, from: archivedPage)!
        store.archive(archivedSource.id)
        store.archive(archivedChild.tabID)
        let gone: Set<UUID> = [archivedSource.id, archivedChild.tabID]
        check(!store.tabs.contains { gone.contains($0.id) } && store.archived.allSatisfy { !$0.isIncognito },
              "explicitly archiving a private opener and its popup leaves neither recoverable")
        check(store.existingPage(archivedSource.id) == nil && store.existingPage(archivedChild.tabID) == nil,
              "private archive removes both live-page store entries")
        openerLetsGo(store)
        nestedPopupReturnsPastClosedOpener()
    }

    static func nestedPopupReturnsPastClosedOpener() {
        enum Removal: CaseIterable { case close, archive, automatic }
        let request = URLRequest(url: URL(string: "https://checkout.example/payment")!)
        for removal in Removal.allCases {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-popup-\(UUID())")
            defer { try? FileManager.default.removeItem(at: folder) }
            var now = Date(timeIntervalSinceReferenceDate: 100_000)
            let store = TabStore(directory: folder, now: { now })
            let space = UUID()
            let tab = store.open(url: "https://shop.example/", space: space)
            let shop = store.page(for: tab)
            let other = store.addInBackground(url: "https://other.example/", incognito: false)
            let payment: WebPage
            let middleID: UUID
            weak var released: WebPage?
            do {
                let middle = store.openPopup(configuration: WKWebViewConfiguration(), request: request, from: shop)!
                payment = store.openPopup(configuration: WKWebViewConfiguration(), request: request, from: middle)!
                released = middle
                middleID = middle.tabID
                switch removal {
                case .close: store.close(middle.tabID)
                case .archive: store.archive(middle.tabID)
                case .automatic:
                    now.addTimeInterval(50_000)
                    for id in [tab.id, other.id, payment.tabID] { store.walk(to: id) }
                    store.archiveStale(after: .after(.twelveHours))
                }
            }
            check(released == nil && payment.opener == nil, "the middle page is released after \(removal)")
            check(store.selected?.space == space, "the nested popup keeps the shop's Space")
            if removal == .archive {
                store.restore(middleID)
                check(store.selected?.id == middleID, "the archived popup can be restored")
                store.walk(to: payment.tabID)
            }
            store.spaceLock = MobileSpaceLock(withLock: [space])
            let preview = store.tabShownAfterArchiving(payment.tabID, showingLeft: true)
            check(preview?.id == tab.id && preview?.space == space, "the swipe preview returns to the locked shop")
            if removal == .close {
                store.close(payment.tabID)
            } else {
                store.archive(payment.tabID, showingLeft: true)
            }
            check(store.selected?.id == tab.id && store.listed.tabs.map(\.id) == [other.id], "the shop stays hidden on return")
        }
    }

    /// Closing or archiving an opener tab lets its page go while its popup stays open, so the
    /// page doesn't keep running scripts or playing audio off screen. WebKit then gives the
    /// popup a null window.opener, as Safari does when the opener's tab closes.
    static func openerLetsGo(_ store: TabStore) {
        let request = URLRequest(url: URL(string: "https://source.example/popup")!)
        for archive in [false, true] {
            weak var released: WebPage?
            let popupID: UUID
            do {
                let tab = store.open(url: "https://source.example/\(archive)")
                let source = store.page(for: tab)
                released = source
                popupID = store.openPopup(configuration: WKWebViewConfiguration(), request: request, from: source)!.tabID
                if archive { store.archive(tab.id) } else { store.close(tab.id) }
            }
            check(store.existingPage(popupID) != nil, "the popup stays open after its opener's tab goes")
            check(released == nil, "\(archive ? "an archived" : "a closed") opener tab's page is let go while its popup is open")
            store.close(popupID)
        }
    }
    static func check(_ value: Bool, _ message: String) {
        checks += 1
        guard value else { print("FAIL: \(message)"); exit(1) }
    }
}
