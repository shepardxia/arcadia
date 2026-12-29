import AppKit
import CraEngine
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
    static let noticeDuration: TimeInterval = 3
    private(set) var entries: [Entry]

    /// Quick Look thumbnails by path, made on demand.
    private(set) var thumbnails: [String: NSImage] = [:]
    /// The pictures' paths, the oldest first. More than the list ever shows at once (200 downloads, the screenshots and the
    /// Downloads folder's files): with fewer kept, a full list would let go of a picture it is showing and ask again.
    @ObservationIgnored private var thumbnailOrder: [String] = []
    private static let thumbnailLimit = 600

    @ObservationIgnored private let file = JSONStore<[Entry]>("downloads.json")
    @ObservationIgnored private var loading: [String: (id: UUID, request: QLThumbnailGenerator.Request)] = [:]


    let clock: Scheduler

    init(clock: Scheduler) {
        self.clock = clock
        entries = file.load(or: { [] })
    }

    private(set) var live: [Live] = []

    /// Screenshots the system took lately, listed with the downloads in the hover list (ScreenshotWatcher).
    private(set) var screenshots: [Entry] = []
    var folder: [Entry] = []
    @ObservationIgnored private var hiddenThisRun: Set<String> = []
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

    /// When a download last stopped running (finished, failed or cancelled), for the bin and an update's restart (#2909).
    @ObservationIgnored private(set) var lastEnded: Date?
    @ObservationIgnored private var bins: [UUID: () -> Void] = [:]
    @ObservationIgnored private var binCheck: ScheduledWork?
    @ObservationIgnored private var waitingOnPause: UInt32?

    @ObservationIgnored private var whereFroms: [String: [String]] = [:]

    private func removeMedia(_ entry: Entry) {
        screenshots.removeAll { $0.id == entry.id }
        libraryFiles.removeAll { $0.id == entry.id }
        if mediaBadge?.id == entry.id { clearMediaBadge() }
    }

    private func discardThumbnail(for path: String) {
        if let pending = loading.removeValue(forKey: path) { QLThumbnailGenerator.shared.cancel(pending.request) }
        thumbnails.removeValue(forKey: path)
    }
}

extension DownloadHistory {
    static let shared = DownloadHistory(clock: LiveScheduler.shared)

    typealias Entry = DownloadList.Entry

    typealias Live = DownloadList.Live

    typealias Listed = DownloadList.Listed

    /// Arc lists the four newest downloads, oldest at the top (#1747).
    static let listLimit = DownloadsTrayPlacement.rows

    /// The hover list: newest downloads, oldest first: files still on disk, and running, failed
    /// or cancelled ones. An incognito window's lists only its own, a normal window's none of them (#899).
    func recent(incognito: Bool = false) -> [Listed] {
        let files = hiddenThisRun.isEmpty ? folder : folder.filter { !hiddenThisRun.contains($0.path) }
        return DownloadList.tray(entries: showsDownloadsInTray ? entries : [], live: showsDownloadsInTray ? live : [],
                                 screenshots: screenshots + libraryFiles, folder: showsDownloadsInTray ? files : [],
                                 limit: Self.listLimit, incognito: incognito) {
            FileManager.default.fileExists(atPath: $0)
        }
    }

    /// Library ▸ Downloads: every download, newest first, running ones included (#245).
    func library(query: String, incognito: Bool = false) -> [Listed] {
        DownloadList.library(entries: entries, live: live, query: query, incognito: incognito) { FileManager.default.fileExists(atPath: $0) }
    }

    /// Running or paused: quitting would cancel it.
    var hasRunningDownloads: Bool { live.contains(where: \.running) }

    /// An incognito window's: they end with its session, so putting the browser away for an open app cancels them (#2334).
    var hasRunningIncognitoDownloads: Bool { live.contains { $0.incognito && $0.running } }

    /// The ring on the Library button: the running downloads' progress together (#272).
    func progress(incognito: Bool = false) -> Double? { DownloadList.progress(live.filter { $0.incognito == incognito }) }

    /// After each bin's own flight and 30 s, all windows wait on the same downloads. A paused
    /// one holds them until its next report, not a five-second check in every window.
    func whenBinCanHide(window: UUID, hide: @escaping () -> Void) {
        bins[window] = hide
        if waitingOnPause == nil, binCheck == nil { checkBins() }
    }

    func cancelBin(window: UUID) {
        bins[window] = nil
        if bins.isEmpty {
            binCheck?.cancel()
            binCheck = nil
            waitingOnPause = nil
        }
    }

    private func checkBins() {
        binCheck = nil
        waitingOnPause = live.first(where: \.paused)?.id
        guard waitingOnPause == nil else { return }
        let now = clock.now
        let delay = DownloadList.holdsBin(live, now: now) ? 5 : lastEnded.map { 30 - now.timeIntervalSince($0) } ?? 0
        if delay > 0 {
            binCheck = clock.after(delay) { [weak self] in self?.checkBins() }
        } else {
            let ready = bins.values
            bins.removeAll()
            for hide in ready { hide() }
        }
    }

    /// Chromium's report on a download: running ones update their row, a finished one leaves for
    /// `add(path:)`, a failed or cancelled one stays listed for this session.
    /// A held one (`hold`, #3051) has stopped running too, until it is kept.
    func report(id: UInt32, name: String, path: String, received: Int64, total: Int64, percent: Int,
                complete: Bool, cancelled: Bool, failed: Bool, paused: Bool = false, hold: DownloadHold? = nil,
                incognito: Bool = false, url: String = "", profile: String? = nil, now: Date = Date()) {
        defer {
            if paused && !complete && !cancelled && !failed {
                if let binCheck {
                    binCheck.cancel()
                    self.binCheck = nil
                    waitingOnPause = id
                }
            } else if waitingOnPause == id { checkBins() }
        }
        if complete {
            if live.contains(where: { $0.id == id }) { lastEnded = now }
            live.removeAll { $0.id == id }
            return
        }
        if failed || cancelled || hold != nil, live.first(where: { $0.id == id })?.running ?? true { lastEnded = now }
        var l = live.first { $0.id == id } ?? Live(id: id, name: name, path: path, started: now, received: received, total: total,
                                                    percent: percent, updated: now)
        l.incognito = incognito
        if l.profile == nil { l.profile = profile }
        if !url.isEmpty { l.url = url }
        if !incognito, let source = DownloadList.sourceHost(for: url) { l.sourceHost = source }
        if let host = URL(string: url)?.host, !host.isEmpty { l.host = host }
        if l.sampleAt == .distantPast {
            (l.sampleBytes, l.sampleAt) = (received, now)
        } else if let speed = DownloadRow.speed(fromBytes: l.sampleBytes, at: l.sampleAt, toBytes: received, at: now) {
            // Steadied, so the time left counts down rather than jumping with each sample (#898).
            l.bytesPerSecond = DownloadRow.smoothed(l.bytesPerSecond, speed)
            (l.sampleBytes, l.sampleAt) = (received, now)
        }
        l.updated = now
        // Paused, resumed or kept: the wait for bytes starts again.
        if received != l.received || hold != l.hold || (paused && !failed && !cancelled) != l.paused { l.moved = now }
        l.name = name
        if !path.isEmpty { l.path = path }
        l.received = received
        l.total = total
        l.percent = percent
        l.failed = failed
        l.cancelled = cancelled
        l.paused = paused && !failed && !cancelled
        l.hold = failed || cancelled ? nil : hold
        // A paused or held download has no speed; it starts measuring again when it resumes.
        if l.paused || l.hold != nil { (l.bytesPerSecond, l.sampleAt) = (nil, .distantPast) }
        if let i = live.firstIndex(where: { $0.id == id }) { live[i] = l } else { live.append(l) }
    }

    /// Chrome dropped the download from its own list (an extension took it over, #1382): its row goes, a finished
    /// file stays (`DownloadList.removedByChrome`).
    func removedByChrome(id: UInt32, now: Date = Date()) {
        if live.first(where: { $0.id == id })?.running == true { lastEnded = now }
        live = DownloadList.removedByChrome(id, from: live)
        if waitingOnPause == id { checkBins() }
    }

    // MARK: Acting on a row (#272)

    /// Pauses, resumes or cancels a download still in progress; Chromium's next report shows it.
    func control(_ id: UInt32, _ action: CraDownloadControl) {
        guard CraEngineRuntime.controlDownload(id, action: action) else {
            CraLog.note("download control: no download in progress by that id")
            return
        }
        CraLog.note("download control: \(["pause", "resume", "cancel", "keep", "discard"][action.rawValue])")
    }

    /// Keep or Discard on a held download's row (#3051), only for the reason the row showed: once a dangerous file is
    /// kept it may still be held as insecure, and that is another question.
    func answer(_ shown: Live, _ answer: DownloadHold.Answer) {
        guard let hold = shown.hold, live.first(where: { $0.id == shown.id })?.hold == hold else { return }
        control(shown.id, answer == .keep ? .keep : .discard)
    }

    /// Posted with the hidden row (`object`), for the bin over each window's Library button (#1172).
    static let hidRow = Notification.Name("CraDownloadRowHidden")

    /// Arc's Hide from Arc: the row leaves both lists, the file stays where it is.
    func hide(_ row: Listed) {
        defer { NotificationCenter.default.post(name: Self.hidRow, object: row) }
        switch row {
        case .finished(let e) where isScreenshot(e) || libraryFiles.contains(e):
            removeMedia(e)
            hideMedia(e.path)
        case .finished(let e):
            forget(e)
            // Its file stays where it was: in Downloads, the folder's rows would list it again.
            switch DownloadsFolderFeed.hiding(e, downloadsFolder: DownloadsFolder.current.path) {
            case .rowOnly: break
            case .path: hideMedia(e.path)
            case .pathThisRun: hiddenThisRun.insert(e.path)
            }
        case .live(let l):
            live.removeAll { $0.id == l.id }
            if waitingOnPause == l.id { checkBins() }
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

    private func forget(_ e: Entry) {
        entries.removeAll { $0.id == e.id }
        file.save(DownloadList.saved(entries))
    }

    /// A row the screenshot feed put there, not a download.
    func isScreenshot(_ e: Entry) -> Bool { screenshots.contains { $0.id == e.id } }

    /// A row the Downloads folder put there (DownloadsFolderWatcher), not one of Cra's downloads.
    func isFolderFile(_ e: Entry) -> Bool { folder.contains { $0.id == e.id } }

    @discardableResult
    /// An incognito download is listed for this session only, in incognito windows, and never saved (#899).
    func add(path: String, profile: String? = nil, incognito: Bool = false, sourceHost: String? = nil) -> Entry {
        let entry = Entry(id: UUID(), path: path, date: Date(), profile: profile, sourceHost: incognito ? nil : sourceHost, incognito: incognito)
        discardThumbnail(for: path)
        entries.append(entry)
        if entries.count > 200 { entries.removeFirst(entries.count - 200) }
        whereFroms[path] = nil
        file.save(DownloadList.saved(entries))
        return entry
    }

    /// A renamed (or reverted) file keeps its place in the list.
    func move(from old: String, to new: String, id: UUID? = nil) {
        guard let i = entries.lastIndex(where: { $0.path == old && (id == nil || $0.id == id) }) else { return }
        guard old != new else { return }
        discardThumbnail(for: old)
        discardThumbnail(for: new)
        entries[i].path = new
        thumbnails[new] = thumbnails.removeValue(forKey: old)
        if let k = thumbnailOrder.firstIndex(of: old) { thumbnailOrder[k] = new }
        file.save(DownloadList.saved(entries))
    }

    /// Where a file came from, as Chromium leaves it on the file (kMDItemWhereFroms: the download's address,
    /// then the page's), for Library ▸ Downloads' "Movie from pixabay.com" (#898). Read once per path.
    func whereFroms(for path: String) -> [String] {
        if let known = whereFroms[path] { return known }
        let read = Self.readWhereFroms(path)
        whereFroms[path] = read
        return read
    }

    nonisolated static func readWhereFroms(_ path: String) -> [String] {
        let name = "com.apple.metadata:kMDItemWhereFroms"
        let size = getxattr(path, name, nil, 0, 0, 0)
        guard size > 0, size < 64 * 1024 else { return [] }
        var data = Data(count: size)
        let got = data.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, size, 0, 0) }
        guard got == size else { return [] }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String] ?? []
    }

    func thumbnail(for path: String) -> NSImage? {
        if let image = thumbnails[path] { return image }
        loadThumbnail(path)
        return nil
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
                self.thumbnailOrder.append(path)
                while self.thumbnailOrder.count > Self.thumbnailLimit { self.thumbnails[self.thumbnailOrder.removeFirst()] = nil }
            }
        }
    }
}

/// Only this window's unpaused downloads need stall checks. The rows themselves belong to
/// DownloadHistory: a pause still counts for quit confirmation, the progress ring and the bin.
@MainActor
final class DownloadWatchdog {
    private let history: DownloadHistory
    private let ended: (DownloadList.Live, DownloadList.Ending, Int64) -> Void
    private(set) var ids: Set<UInt32> = []
    private var stuck: Set<UInt32> = []
    private var timer: ScheduledWork?
    private var tornDown = false

    init(history: DownloadHistory, ended: @escaping (DownloadList.Live, DownloadList.Ending, Int64) -> Void) {
        self.history = history
        self.ended = ended
    }

    func tearDown() {
        tornDown = true
        stop()
    }

    private func stop() {
        timer?.cancel()
        timer = nil
    }

    func adopt(_ downloads: [UInt32], from previous: DownloadWatchdog?) {
        guard !tornDown, !downloads.isEmpty else { return }
        previous?.ids.subtract(downloads)
        previous?.refresh()
        ids.formUnion(downloads)
        refresh()
    }

    func report(_ id: UInt32, active: Bool) {
        guard !tornDown else { return }
        ids.insert(id)
        // Progress can arrive many times a second; no need to search the list on every report.
        if active == (timer == nil) { refresh() }
    }

    private func watches(_ row: DownloadList.Live) -> Bool {
        row.running && !row.paused && ids.contains(row.id)
    }

    func refresh() {
        guard !tornDown, history.live.contains(where: watches) else { stop(); return }
        guard timer == nil else { return }
        // The run loop keeps a repeating timer even if the window disappears without teardown.
        var work: ScheduledWork?
        work = history.clock.every(2) { [weak self] in
            guard let self else { work?.cancel(); return }
            self.check()
        }
        timer = work
    }

    /// Once the tab is gone Chromium can go quiet while the download continues. Only the
    /// finished file counts: a missing file may still be "Unconfirmed <n>.crdownload" (#895).
    private func check() {
        let now = history.clock.now
        let fm = FileManager.default
        var watching = false
        for t in history.live where watches(t) {
            if now.timeIntervalSince(t.moved) >= DownloadList.stuckAfter, stuck.insert(t.id).inserted {
                CraLog.note("Download \(t.id) stuck for \(Int(DownloadList.stuckAfter)) s: \(t.path.isEmpty ? "no file name yet" : "has its file name"), \(t.received) of \(t.total) bytes")
            }
            if !t.path.isEmpty, now.timeIntervalSince(t.updated) > 5,
               let size = (try? fm.attributesOfItem(atPath: t.path))?[.size] as? Int64,
               let ending = DownloadList.quietEnding(total: t.total, partialBesideIt: fm.fileExists(atPath: t.path + ".crdownload"), size: size) {
                ended(t, ending, size)
            } else {
                watching = true
            }
        }
        if !watching { stop() }
    }
}
