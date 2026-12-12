import AppKit
import CraCEF
import Observation
import QuickLookThumbnailing

/// Finished downloads, newest last, for the list Arc shows when you hover the Library
/// button (its downloads tray) and on Library ▸ Downloads. Kept in downloads.json; files deleted
/// since drop out. Downloads still running, and ones that failed or were cancelled, are listed
/// in both too (`live`, not saved): Arc shows progress and failures there, not in a toast. Which
/// rows each list shows is `DownloadList` (CraCore).
@MainActor
@Observable
final class DownloadHistory {
    static let shared = DownloadHistory()

    typealias Entry = DownloadList.Entry
    typealias Live = DownloadList.Live
    typealias Listed = DownloadList.Listed

    /// Arc 1.170 listed every recent download it still had on disk (four, oldest at the
    /// top); how many it shows at most was not observed.
    static let listLimit = 5
    static let noticeDuration: TimeInterval = 3

    private(set) var entries: [Entry]
    /// Quick Look thumbnails by path, made on demand.
    private(set) var thumbnails: [String: NSImage] = [:]
    @ObservationIgnored private let file = JSONStore<[Entry]>("downloads.json")
    @ObservationIgnored private var loading: [String: (id: UUID, request: QLThumbnailGenerator.Request)] = [:]

    private init() {
        entries = file.load(or: { [] })
    }

    private(set) var live: [Live] = []
    /// Screenshots the system took lately, listed with the downloads in the hover list (ScreenshotWatcher).
    private(set) var screenshots: [Entry] = []
    private(set) var libraryFiles: [Entry] = []
    var showsDownloadsInTray = true
    private(set) var mediaBadge: Entry?
    @ObservationIgnored private var badgeReadThrough = Date()
    @ObservationIgnored private var badgeExpiry: ScheduledWork?

    func updateMedia(screenshots: [Entry], libraryFiles: [Entry], clock: Scheduler) {
        if self.screenshots != screenshots { self.screenshots = screenshots }
        if self.libraryFiles != libraryFiles { self.libraryFiles = libraryFiles }
        let files = screenshots + libraryFiles
        if let mediaBadge, !files.contains(mediaBadge) { clearMediaBadge() }
        guard let newest = files.max(by: { $0.date < $1.date }), newest.date > badgeReadThrough else { return }
        let remaining = Self.noticeDuration - max(0, clock.now.timeIntervalSince(newest.date))
        guard remaining > 0 else { return }
        clearMediaBadge()
        badgeReadThrough = newest.date
        mediaBadge = newest
        badgeExpiry = clock.after(remaining) { [weak self] in self?.clearMediaBadge() }
    }

    /// Opening the Library or expanding the flyout marks the current files seen in every window.
    func readMedia(through date: Date = Date()) {
        badgeReadThrough = max(badgeReadThrough, date)
        clearMediaBadge()
    }

    private func clearMediaBadge() {
        badgeExpiry?.cancel()
        badgeExpiry = nil
        mediaBadge = nil
    }
    /// Hide from Arc on a screenshot: it stays off the list and Library ▸ Media.
    @ObservationIgnored var hideMedia: (String) -> Void = { _ in }
    /// When a download last stopped running (finished, failed or cancelled), for the bin.
    @ObservationIgnored private(set) var lastEnded: Date?

    /// The hover list: newest downloads, oldest first: files still on disk, and running, failed
    /// or cancelled ones.
    var recent: [Listed] {
        DownloadList.tray(entries: showsDownloadsInTray ? entries : [], live: showsDownloadsInTray ? live : [], screenshots: screenshots + libraryFiles, limit: Self.listLimit) {
            FileManager.default.fileExists(atPath: $0)
        }
    }

    /// Library ▸ Downloads: every download, newest first, running ones included (#245).
    func library(query: String) -> [Listed] {
        DownloadList.library(entries: entries, live: live, query: query) { FileManager.default.fileExists(atPath: $0) }
    }

    /// Running or paused: quitting would cancel it.
    var hasRunningDownloads: Bool { live.contains(where: \.running) }

    /// The ring on the Library button: the running downloads' progress together (#272).
    var progress: Double? { DownloadList.progress(live) }

    /// Chromium's report on a download: running ones update their row, a finished one leaves for
    /// `add(path:)`, a failed or cancelled one stays listed for this session.
    func report(id: UInt32, name: String, path: String, received: Int64, total: Int64, percent: Int,
                complete: Bool, cancelled: Bool, failed: Bool, paused: Bool = false, sourceHost: String? = nil, profile: String? = nil, now: Date = Date()) {
        if complete {
            if live.contains(where: { $0.id == id }) { lastEnded = now }
            live.removeAll { $0.id == id }
            return
        }
        if (failed || cancelled), live.first(where: { $0.id == id })?.running ?? true { lastEnded = now }
        var l = live.first { $0.id == id } ?? Live(id: id, name: name, path: path, started: now, received: received, total: total,
                                                    percent: percent, updated: now)
        if l.profile == nil { l.profile = profile }
        if l.sampleAt == .distantPast {
            (l.sampleBytes, l.sampleAt) = (received, now)
        } else if let speed = DownloadRow.speed(fromBytes: l.sampleBytes, at: l.sampleAt, toBytes: received, at: now) {
            l.bytesPerSecond = speed
            (l.sampleBytes, l.sampleAt) = (received, now)
        }
        l.updated = now
        // Paused or resumed: the wait for bytes starts again.
        if received != l.received || (paused && !failed && !cancelled) != l.paused { l.moved = now }
        if let sourceHost { l.sourceHost = sourceHost }
        l.name = name
        if !path.isEmpty { l.path = path }
        l.received = received
        l.total = total
        l.percent = percent
        l.failed = failed
        l.cancelled = cancelled
        l.paused = paused && !failed && !cancelled
        // A paused download has no speed; it starts measuring again when it resumes.
        if l.paused { (l.bytesPerSecond, l.sampleAt) = (nil, .distantPast) }
        if let i = live.firstIndex(where: { $0.id == id }) { live[i] = l } else { live.append(l) }
    }

    // MARK: Acting on a row (#272)

    /// Pauses, resumes or cancels a download still in progress; Chromium's next report shows it.
    func control(_ id: UInt32, _ action: CraDownloadControl) {
        guard CraCEFRuntime.controlDownload(id, action: action) else {
            CraLog.note("download control: no download in progress by that id")
            return
        }
        CraLog.note("download control: \(["pause", "resume", "cancel"][action.rawValue])")
    }

    /// Arc's Hide from Arc: the row leaves both lists, the file stays where it is.
    func hide(_ row: Listed) {
        switch row {
        case .finished(let e) where isScreenshot(e) || libraryFiles.contains(e):
            removeMedia(e)
            hideMedia(e.path)
        case .finished(let e):
            entries.removeAll { $0.id == e.id }
            file.save(entries)
        case .live(let l):
            live.removeAll { $0.id == l.id }
        }
    }

    /// Arc's Move to Trash: the file goes to the Bin, the row with it.
    func moveToTrash(_ e: Entry) {
        NSWorkspace.shared.recycle([URL(fileURLWithPath: e.path)]) { [weak self] _, error in
            guard error == nil else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.isScreenshot(e) || self.libraryFiles.contains(e) { self.removeMedia(e) } else { self.hide(.finished(e)) }
                }
            }
        }
    }

    private func removeMedia(_ entry: Entry) {
        screenshots.removeAll { $0.id == entry.id }
        libraryFiles.removeAll { $0.id == entry.id }
        if mediaBadge?.id == entry.id { clearMediaBadge() }
    }

    /// A row the screenshot feed put there, not a download.
    func isScreenshot(_ e: Entry) -> Bool { screenshots.contains { $0.id == e.id } }

    @discardableResult
    func add(path: String, profile: String? = nil, sourceHost: String? = nil) -> Entry {
        let entry = Entry(id: UUID(), path: path, date: Date(), profile: profile, sourceHost: sourceHost)
        discardThumbnail(for: path)
        entries.append(entry)
        if entries.count > 200 { entries.removeFirst(entries.count - 200) }
        file.save(entries)
        return entry
    }

    /// A renamed (or reverted) file keeps its place in the list.
    func move(from old: String, to new: String, id: UUID? = nil) {
        guard let i = entries.lastIndex(where: { $0.path == old && (id == nil || $0.id == id) }) else { return }
        guard old != new else { return }
        discardThumbnail(for: old)
        discardThumbnail(for: new)
        entries[i].path = new
        file.save(entries)
    }

    func thumbnail(for path: String) -> NSImage? {
        if let image = thumbnails[path] { return image }
        loadThumbnail(path)
        return nil
    }

    private func discardThumbnail(for path: String) {
        if let pending = loading.removeValue(forKey: path) { QLThumbnailGenerator.shared.cancel(pending.request) }
        thumbnails.removeValue(forKey: path)
    }

    private func loadThumbnail(_ path: String) {
        guard loading[path] == nil else { return }
        let request = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: path), size: CGSize(width: 40, height: 40),
                                                   scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
        let id = UUID()
        loading[path] = (id, request)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] thumbnail, _ in
            let image = thumbnail?.nsImage
            DispatchQueue.main.async {
                guard let self, self.loading[path]?.id == id else { return }
                self.loading.removeValue(forKey: path)
                self.thumbnails[path] = image ?? NSWorkspace.shared.icon(forFile: path)
            }
        }
    }
}
