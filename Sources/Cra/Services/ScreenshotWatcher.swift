import AppKit
import Observation

/// Puts the screenshots the system takes into the downloads list by themselves, as Arc's Library
/// button did (`ScreenshotFeed`). Spotlight finds them by macOS's screen-capture mark, live, in the
/// home folder and the screenshot folder (Screenshot ▸ Options ▸ Save to). Cra reads no folder to
/// list them, so a launch asks macOS for nothing (#757).
@MainActor
final class ScreenshotWatcher {
    static let shared = ScreenshotWatcher()

    private var query: LibraryFileQuery?
    private var folderQuery: LibraryFileQuery?
    private var folderFiles: [ScreenshotFeed.Shot] = []
    private weak var store: SidebarStore?
    private var shots: [ScreenshotFeed.Shot] = []
    private var captures: [ScreenshotFeed.Shot] = []
    private var captureScan: Task<Void, Never>?
    private var refresh: ScheduledWork?
    private var scheduler: Scheduler = LiveScheduler.shared

    func start(store: SidebarStore, scheduler: Scheduler = LiveScheduler.shared) {
        guard self.store == nil else { return }
        self.store = store
        self.scheduler = scheduler
        DownloadHistory.shared.hideMedia = { [weak store] path in
            guard let store, !store.settings.mediaHidden.contains(path) else { return }
            store.settings.mediaHidden.append(path)
        }
        observeChanges(of: { [weak store] in
            Pair(folders: store?.settings.mediaFolders ?? [], hidden: store?.settings.mediaHidden ?? [])
        }) { [weak self] pair in
            self?.settingsChanged(folders: pair.folders)
        }
        observeChanges(of: { [weak store] in
            store?.settings.showLibraryCaptures == true ? CaptureLibrary.shared.revision : nil
        }) { [weak self] revision in
            self?.scanCaptures(enabled: revision != nil)
        }
        observeChanges(of: { [weak store] in
            guard let store, store.settings.mediaLibraryEnabled else { return [URL]() }
            return store.settings.mediaFolders.filter { $0 == .documents || $0 == .desktop }.compactMap(MediaScanner.url)
        }) { [weak self] folders in
            self?.watchMediaFolders(folders)
        }
        // The list's day moves on: what aged out leaves it.
        refresh = scheduler.every(15 * 60) { [weak self] in self?.publish() }
    }

    private struct Pair: Equatable {
        var folders: [MediaLibrary.Folder]
        var hidden: [String]
    }

    private func settingsChanged(folders: [MediaLibrary.Folder]) {
        DownloadHistory.shared.showsDownloadsInTray = folders.contains(.downloads)
        if ScreenshotFeed.enabled(folders: folders) {
            if query == nil { restartQuery() } else { publish() }
        } else {
            stopQuery()
            publish()
        }
    }

    /// Spotlight leaves out what macOS doesn't let Cra read, without asking: screenshots on the
    /// Desktop (where the system saves them unless Screenshot ▸ Options says otherwise) stay hidden
    /// until Cra may read the Desktop. Opening the Library is when Cra reads the screenshot folder,
    /// once a launch, so macOS asks that the first time (as Arc's Library did, Show Media's question
    /// in Arc 1.172.1) and never at launch (#757). Granted, the screenshots there join the list.
    private var askedThisLaunch = false

    func libraryOpened() {
        guard !askedThisLaunch, let store, ScreenshotFeed.enabled(folders: store.settings.mediaFolders),
              let folder = Self.screenshotFolder else { return }
        askedThisLaunch = true
        Task.detached(priority: .utility) {
            let readable = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) != nil
            await MainActor.run {
                CraLog.note("screenshot folder readable: \(readable)")
                if readable { ScreenshotWatcher.shared.restartQuery() }
            }
        }
    }

    /// The screenshot folder, the Desktop unless Screenshot ▸ Options says otherwise.
    static var screenshotFolder: URL? { MediaScanner.url(.screenshots) }

    private func restartQuery() {
        guard let store, ScreenshotFeed.enabled(folders: store.settings.mediaFolders) else { return }
        stopQuery()
        var scopes: [Any] = [NSMetadataQueryUserHomeScope]
        if let folder = Self.screenshotFolder, !folder.path.hasPrefix(NSHomeDirectory() + "/") { scopes.append(folder) }
        query = LibraryFileQuery(scopes: scopes, matching: NSPredicate(format: "kMDItemIsScreenCapture == 1"),
                                 accepts: { _, _ in true }) { [weak self] files in
            self?.shots = files
            self?.publish()
        }
    }

    private func stopQuery() {
        query?.stop()
        query = nil
        shots = []
    }

    private func watchMediaFolders(_ folders: [URL]) {
        folderQuery?.stop()
        folderQuery = nil
        folderFiles = []
        publish()
        guard !folders.isEmpty else { return }
        let directories = Set(folders.map { $0.standardizedFileURL.path })
        let media = NSPredicate(format: "kMDItemContentTypeTree == 'public.image' OR kMDItemContentTypeTree == 'public.movie'")
        folderQuery = LibraryFileQuery(scopes: folders, matching: media, accepts: { item, url in
            // A screenshot in Desktop follows the Screenshots switch. Only the files the Media grid
            // would show belong here, even though Spotlight also searches nested directories.
            directories.contains(url.deletingLastPathComponent().standardizedFileURL.path)
                && MediaLibrary.isMedia(url.path) && (item.value(forAttribute: "kMDItemIsScreenCapture") as? Bool) != true
        }) { [weak self] files in
            self?.folderFiles = files
            self?.publish()
        }
    }

    /// Saved captures live in the app's own folder and are available before Show Media is enabled.
    private func scanCaptures(enabled: Bool) {
        captureScan?.cancel()
        guard enabled else { captures = []; publish(); return }
        let directory = CaptureLibrary.directory
        captureScan = Task {
            let files = await Task.detached(priority: .utility) {
                let keys: Set<URLResourceKey> = [.creationDateKey, .isRegularFileKey]
                let urls = (try? FileManager.default.contentsOfDirectory(at: directory,
                    includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])) ?? []
                return urls.compactMap { url -> ScreenshotFeed.Shot? in
                    guard MediaLibrary.isMedia(url.path), let values = try? url.resourceValues(forKeys: keys),
                          values.isRegularFile == true, let date = values.creationDate else { return nil }
                    return .init(path: url.path, date: date)
                }
            }.value
            guard !Task.isCancelled else { return }
            captures = files
            publish()
        }
    }

    private func publish() {
        guard let store else { return }
        let history = DownloadHistory.shared
        let hidden = Set(store.settings.mediaHidden)
        let entries = ScreenshotFeed.entries(shots, enabled: ScreenshotFeed.enabled(folders: store.settings.mediaFolders),
                                             hidden: hidden, downloads: history.entries, now: scheduler.now)
        let media = folderFiles + (store.settings.showLibraryCaptures ? captures : [])
        let saved = ScreenshotFeed.entries(media, enabled: true, hidden: hidden,
                                           downloads: history.entries + entries, now: scheduler.now)
        if entries != history.screenshots { CraLog.note("screenshots in the downloads list: \(entries.count)") }
        history.updateMedia(screenshots: entries, libraryFiles: saved, clock: scheduler)
    }

    /// For the `downloads-tray-screenshots` scenario: a picture as the system's screenshot tool saves
    /// one (the `com.apple.metadata:kMDItemIsScreenCapture` mark), where Spotlight indexes it. A name
    /// starting with "-" deletes that picture instead.
    static func writeFakeScreenshot(named name: String) {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        if name.hasPrefix("-") {
            try? FileManager.default.removeItem(at: pictures.appendingPathComponent(String(name.dropFirst())))
            return
        }
        let url = pictures.appendingPathComponent((name as NSString).lastPathComponent)
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        guard let png = image?.representation(using: .png, properties: [:]), (try? png.write(to: url)) != nil,
              let mark = try? PropertyListSerialization.data(fromPropertyList: true, format: .binary, options: 0) else {
            CraLog.note("fake screenshot: could not write \(url.path)")
            return
        }
        _ = mark.withUnsafeBytes { setxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", $0.baseAddress, mark.count, 0, 0) }
        CraLog.note("fake screenshot: \(url.lastPathComponent)")
    }
}

/// A live Spotlight result set shared by the screenshot feed and the enabled external media folders.
@MainActor
private final class LibraryFileQuery {
    private let query = NSMetadataQuery()
    private var observers: [NSObjectProtocol] = []

    init(scopes: [Any], matching predicate: NSPredicate, accepts: @escaping (NSMetadataItem, URL) -> Bool,
         changed: @escaping ([ScreenshotFeed.Shot]) -> Void) {
        let since = Date().addingTimeInterval(-ScreenshotFeed.window)
        query.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            predicate, NSPredicate(format: "kMDItemFSCreationDate >= %@", since as NSDate)
        ])
        query.searchScopes = scopes
        query.notificationBatchingInterval = 0.3
        for name in [Notification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryDidUpdate] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: query, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.query.isStopped else { return }
                    self.query.disableUpdates()
                    defer { self.query.enableUpdates() }
                    let files = self.query.results.compactMap { result -> ScreenshotFeed.Shot? in
                        guard let item = result as? NSMetadataItem,
                              let path = item.value(forAttribute: NSMetadataItemPathKey) as? String,
                              accepts(item, URL(fileURLWithPath: path)) else { return nil }
                        let date = item.value(forAttribute: "kMDItemFSCreationDate") as? Date
                            ?? item.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date ?? .distantPast
                        return .init(path: path, date: date)
                    }
                    changed(files)
                }
            })
        }
        query.start()
    }

    func stop() {
        query.stop()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
    }
}
