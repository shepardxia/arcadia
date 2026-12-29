import CoreServices
import CraEngine
import Foundation
import Observation

/// Abstraction over recursive directory watching so L2 tests inject a deterministic fake without touching FSEvents.
@MainActor
protocol FileSystemWatching: AnyObject {
    @discardableResult
    func startWatching(path: String, onChange: @escaping @MainActor () -> Void,
                       onRootRemoved: @escaping @MainActor () -> Void) -> Bool
    func stopWatching(path: String)
    func stopAll()
}

/// Abstraction over Chromium's unpacked reload call so L2 tests can inject a fake engine.
@MainActor
protocol ExtensionHotReloadEngine: AnyObject {
    var canReloadUnpacked: Bool { get }
    func isProfileLoaded(_ profilePath: String?) -> Bool
    func reloadUnpacked(atPath path: String, commandLine: Bool, profilePath: String?,
                        completion: @escaping @MainActor (_ extensionID: String?, _ error: String?) -> Void)
}

/// Production engine adapter: delegates directly to CraEngineRuntime (gated by respondsToSelector:).
@MainActor
final class LiveExtensionHotReloadEngine: ExtensionHotReloadEngine {
    static let shared = LiveExtensionHotReloadEngine()

    var canReloadUnpacked: Bool { ExtensionStore.canReloadUnpacked }

    func isProfileLoaded(_ profilePath: String?) -> Bool {
        CraEngineRuntime.loadState(ofProfile: profilePath) == 2
    }

    func reloadUnpacked(atPath path: String, commandLine: Bool, profilePath: String?,
                        completion: @escaping @MainActor (String?, String?) -> Void) {
        guard canReloadUnpacked else {
            completion(nil, L10n.tr("This engine version does not support live unpacked reloads."))
            return
        }
        CraEngineRuntime.reloadUnpackedExtension(atPath: path, commandLine: commandLine, profilePath: profilePath) { id, error in
            MainActor.assumeIsolated { completion(id, error) }
        }
    }
}

/// Production macOS FSEvents recursive directory watcher. Creates zero streams unless explicitly started.
@MainActor
final class FSEventDirectoryWatcher: FileSystemWatching {
    private final class CallbackBox {
        let root: String
        let onChange: @MainActor () -> Void
        let onRootRemoved: @MainActor () -> Void

        init(root: String, onChange: @escaping @MainActor () -> Void, onRootRemoved: @escaping @MainActor () -> Void) {
            self.root = root
            self.onChange = onChange
            self.onRootRemoved = onRootRemoved
        }
    }

    private let queue = DispatchQueue(label: "dk.kildahl.cra.extension-hot-reload.fs")
    private var streams: [String: FSEventStreamRef] = [:]

    deinit {
        for stream in streams.values {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }

    @discardableResult
    func startWatching(path: String, onChange: @escaping @MainActor () -> Void,
                       onRootRemoved: @escaping @MainActor () -> Void) -> Bool {
        let key = HotReloadSyncLimits.normalizedPath(path)
        stopWatching(path: key)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: key, isDirectory: &isDir), isDir.boolValue,
              let dir = opendir(key) else {
            CraLog.note("extension hot reload: cannot read \(key)")
            return false
        }
        closedir(dir)

        // FSEvents names files by their real path: compared with the folder as picked, one reached through a symlink
        // (~/code on another disk) would never reload.
        let box = CallbackBox(root: HotReloadSyncLimits.realPath(key), onChange: onChange, onRootRemoved: onRootRemoved)
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(box).toOpaque(),
            retain: { ptr in
                guard let ptr else { return nil }
                return UnsafeRawPointer(Unmanaged<CallbackBox>.fromOpaque(ptr).retain().toOpaque())
            },
            release: { ptr in
                guard let ptr else { return }
                Unmanaged<CallbackBox>.fromOpaque(ptr).release()
            },
            copyDescription: nil
        )
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagUseCFTypes
        )
        let callback: FSEventStreamCallback = { _, info, numEvents, eventPaths, eventFlags, _ in
            guard let info else { return }
            let box = Unmanaged<CallbackBox>.fromOpaque(info).takeUnretainedValue()
            let paths = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] ?? []
            var rootGone = false
            var relevant = false
            for i in 0..<numEvents {
                let flag = eventFlags[i]
                if (flag & FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagUnmount)) != 0 {
                    rootGone = true
                    break
                }
                if (flag & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs)) != 0 {
                    relevant = true
                    continue
                }
                if i < paths.count, !HotReloadIgnorePolicy.shouldIgnore(absolutePath: paths[i], root: box.root) {
                    relevant = true
                }
            }
            if rootGone {
                DispatchQueue.main.async { MainActor.assumeIsolated { box.onRootRemoved() } }
            } else if relevant {
                DispatchQueue.main.async { MainActor.assumeIsolated { box.onChange() } }
            }
        }
        guard let stream = FSEventStreamCreate(nil, callback, &context, [key] as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.1, flags) else {
            return false
        }
        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return false
        }
        streams[key] = stream
        return true
    }

    func stopWatching(path: String) {
        let key = HotReloadSyncLimits.normalizedPath(path)
        guard let stream = streams.removeValue(forKey: key) else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }

    func stopAll() {
        let keys = Array(streams.keys)
        for key in keys { stopWatching(path: key) }
    }
}

/// Watches opted-in local unpacked extensions and reloads them cleanly on file edits without restarting Cra.
/// Off-by-default: creates zero watchers and zero timers unless at least one extension has auto-reload enabled.
@MainActor
@Observable
final class ExtensionHotReloadService {
    private static var _shared: ExtensionHotReloadService?
    static var hasSharedInstance: Bool { _shared != nil }
    static var shared: ExtensionHotReloadService {
        if let existing = _shared { return existing }
        let service = ExtensionHotReloadService()
        _shared = service
        return service
    }

    static func stopSharedIfActive() {
        _shared?.stopAll()
    }

    /// One at a time: turned off and on again during a reload, two of them would write the same staging folder.
    nonisolated static let fileQueue = DispatchQueue(label: "dk.kildahl.cra.extension-hot-reload.files", qos: .userInitiated)

    /// Reloads that went through since launch, by extension (cra://debug?extensionAutoReload=).
    @ObservationIgnored private(set) var reloadCounts: [String: Int] = [:]
    private(set) var config: ExtensionHotReloadConfig
    private(set) var statuses: [String: HotReloadStatus] = [:]

    @ObservationIgnored private let watcher: FileSystemWatching
    @ObservationIgnored private let engine: ExtensionHotReloadEngine
    @ObservationIgnored private let scheduler: Scheduler
    @ObservationIgnored private let storeProvider: @MainActor () -> ExtensionStore
    @ObservationIgnored private let profilesProvider: @MainActor () -> [String]
    @ObservationIgnored private let backgroundRunner: (@escaping @Sendable () -> Void) -> Void
    @ObservationIgnored private let deliverOnMain: (@escaping @MainActor () -> Void) -> Void
    @ObservationIgnored private let debounceInterval: TimeInterval
    @ObservationIgnored private var coalescers: [String: HotReloadCoalescer] = [:]
    @ObservationIgnored private var pendingDebounces: [String: ScheduledWork] = [:]
    @ObservationIgnored private var watchedPaths: [String: String] = [:]
    /// The source folder as the last reload found it, loaded or refused: an event that leaves it so is no edit.
    @ObservationIgnored private var lastTried: [String: HotReloadSyncLimits.Snapshot] = [:]

    init(watcher: FileSystemWatching? = nil,
         engine: ExtensionHotReloadEngine? = nil,
         scheduler: Scheduler? = nil,
         storeProvider: @escaping @MainActor () -> ExtensionStore = { ExtensionStore.shared },
         profilesProvider: @escaping @MainActor () -> [String] = { ExtensionStore.profileFolders },
         backgroundRunner: @escaping (@escaping @Sendable () -> Void) -> Void = { ExtensionHotReloadService.fileQueue.async(execute: $0) },
         deliverOnMain: @escaping (@escaping @MainActor () -> Void) -> Void = { block in DispatchQueue.main.async { MainActor.assumeIsolated { block() } } },
         debounceInterval: TimeInterval = HotReloadCoalescer.defaultDebounceInterval) {
        self.watcher = watcher ?? FSEventDirectoryWatcher()
        self.engine = engine ?? LiveExtensionHotReloadEngine.shared
        self.scheduler = scheduler ?? LiveScheduler.shared
        self.storeProvider = storeProvider
        self.profilesProvider = profilesProvider
        self.backgroundRunner = backgroundRunner
        self.deliverOnMain = deliverOnMain
        self.debounceInterval = debounceInterval
        self.config = ExtensionStore.loadHotReloadConfig()
    }
}

extension ExtensionHotReloadService {
    // MARK: Public Settings UI API

    var activeWatchCount: Int { watchedPaths.count }
    var pendingDebounceCount: Int { pendingDebounces.count }

    /// True when the extension can offer an Auto-reload toggle in Settings ▸ Extensions.
    /// Web Store extensions, local .crx installs, and *.app/Contents symlinks return false.
    func isEligible(entry: ExtensionStore.Entry) -> Bool {
        guard engine.canReloadUnpacked else { return false }
        if entry.isChromeUnpacked { return true }
        if entry.isCraUnpackedCopy {
            return config.entry(for: entry.extensionID)?.kind.isCommandLineCopy == true
        }
        return false
    }

    func isEnabled(for entry: ExtensionStore.Entry) -> Bool {
        config.isEnabled(id: entry.extensionID)
    }

    func status(for entry: ExtensionStore.Entry) -> HotReloadStatus {
        statuses[entry.extensionID] ?? (isEnabled(for: entry) ? .watching : .idle)
    }

    func sourceDisplayName(for entry: ExtensionStore.Entry) -> String? {
        if let recorded = config.entry(for: entry.extensionID)?.kind.sourcePath {
            return URL(fileURLWithPath: recorded).lastPathComponent
        }
        if entry.isChromeUnpacked { return entry.url.lastPathComponent }
        return nil
    }

    func setEnabled(_ enabled: Bool, for entry: ExtensionStore.Entry) {
        guard let kind = targetKind(for: entry) else { return }
        if config.setEnabled(enabled, id: entry.extensionID, kind: kind) {
            ExtensionStore.saveHotReloadConfig(config)
        }
        if enabled {
            startWatching(id: entry.extensionID, kind: kind)
        } else {
            stopWatching(id: entry.extensionID, clearStatus: true)
        }
    }

    // MARK: Lifecycle

    /// Starts watchers only for persisted entries that are explicitly enabled. Zero cost when none are enabled.
    func startIfNeeded() {
        syncConfigFromDisk()
    }

    /// Re-reads persisted config after `ExtensionStore` records a new copy or drops removed extensions.
    func syncConfigFromDisk() {
        config = ExtensionStore.loadHotReloadConfig()
        guard engine.canReloadUnpacked else {
            stopAll()
            return
        }
        let enabledIDs = Set(config.entries.filter(\.value.enabled).keys)
        for id in Array(watchedPaths.keys) where !enabledIDs.contains(id) {
            stopWatching(id: id, clearStatus: true)
        }
        for (id, item) in config.entries where item.enabled {
            let norm = HotReloadSyncLimits.normalizedPath(item.kind.sourcePath)
            if watchedPaths[id] != norm {
                startWatching(id: id, kind: item.kind)
            }
        }
    }

    func stopAll() {
        for work in pendingDebounces.values { work.cancel() }
        pendingDebounces.removeAll()
        coalescers.removeAll()
        watchedPaths.removeAll()
        lastTried.removeAll()
        watcher.stopAll()
    }

    // MARK: Internal watch & reload pipeline

    private func targetKind(for entry: ExtensionStore.Entry) -> ExtensionHotReloadConfig.Kind? {
        if entry.isChromeUnpacked {
            return .chromeUnpacked(sourcePath: entry.url.standardizedFileURL.path)
        }
        if entry.isCraUnpackedCopy, let recorded = config.entry(for: entry.extensionID)?.kind, recorded.isCommandLineCopy {
            return recorded
        }
        return nil
    }

    private func startWatching(id: String, kind: ExtensionHotReloadConfig.Kind) {
        stopWatching(id: id, clearStatus: false)
        let norm = HotReloadSyncLimits.normalizedPath(kind.sourcePath)
        defer { if watchedPaths[id] != nil { catchUp(id: id, kind: kind) } }
        // Reuse the existing underlying watch if another extension already watches this exact directory,
        // fanning out events to every extension ID mapped to `norm`.
        if watchedPaths.values.contains(norm) {
            watchedPaths[id] = norm
            statuses[id] = .watching
            return
        }
        let ok = watcher.startWatching(path: norm, onChange: { [weak self] in
            self?.handleFileEvent(atPath: norm)
        }, onRootRemoved: { [weak self] in
            self?.handleSourceUnavailable(atPath: norm, message: HotReloadSyncLimits.Failure.sourceMissing.message)
        })
        if ok {
            watchedPaths[id] = norm
            statuses[id] = .watching
        } else {
            handleSourceUnavailable(for: id, message: L10n.tr("Could not watch this folder. Check folder access and try again."))
        }
    }

    /// Edits made before the switch was on, or while Cra was closed: Cra's own copy is behind them. One loaded in place
    /// isn't, as Chromium reads its folder at every start.
    private func catchUp(id: String, kind: ExtensionHotReloadConfig.Kind) {
        guard case .unpackedCopy(let source, let folderName) = kind else { return }
        let copy = ExtensionStore.directory.appendingPathComponent(folderName, isDirectory: true)
        let deliver = deliverOnMain
        backgroundRunner { [weak self] in
            guard !HotReloadSyncLimits.isUpToDate(copy: copy, with: URL(fileURLWithPath: source, isDirectory: true)) else { return }
            deliver { self?.handleFileEvent(for: id) }
        }
    }

    private func handleFileEvent(atPath path: String) {
        let ids = watchedPaths.filter { $0.value == path }.map(\.key).sorted()
        for id in ids { handleFileEvent(for: id) }
    }

    private func handleSourceUnavailable(atPath path: String, message: String) {
        let ids = watchedPaths.filter { $0.value == path }.map(\.key).sorted()
        for id in ids { handleSourceUnavailable(for: id, message: message) }
    }

    private func stopWatching(id: String, clearStatus: Bool) {
        pendingDebounces.removeValue(forKey: id)?.cancel()
        coalescers[id]?.reset()
        coalescers.removeValue(forKey: id)
        lastTried.removeValue(forKey: id)
        if let path = watchedPaths.removeValue(forKey: id) {
            // Only stop the underlying stream if no other extension watches the exact same directory.
            if !watchedPaths.values.contains(path) {
                watcher.stopWatching(path: path)
            }
        }
        if clearStatus { statuses.removeValue(forKey: id) }
    }

    private func handleSourceUnavailable(for id: String, message: String) {
        stopWatching(id: id, clearStatus: false)
        statuses[id] = .failed(message)
        CraLog.note("extension hot reload \(id): stopped watching (\(message))")
    }

    private func handleFileEvent(for id: String) {
        guard config.isEnabled(id: id) else { return }
        var coalescer = coalescers[id] ?? HotReloadCoalescer()
        let action = coalescer.eventReceived()
        coalescers[id] = coalescer
        if action == .scheduleDebounce {
            scheduleDebounce(for: id)
        }
    }

    private func scheduleDebounce(for id: String) {
        pendingDebounces[id]?.cancel()
        pendingDebounces[id] = scheduler.after(debounceInterval) { [weak self] in
            self?.pendingDebounces.removeValue(forKey: id)
            self?.debounceFired(for: id)
        }
    }

    private func debounceFired(for id: String) {
        guard config.isEnabled(id: id), let item = config.entry(for: id) else { return }
        var coalescer = coalescers[id] ?? HotReloadCoalescer()
        guard coalescer.debounceFired() == .startReload else { return }
        coalescers[id] = coalescer
        performReload(id: id, kind: item.kind)
    }

    private func performReload(id: String, kind: ExtensionHotReloadConfig.Kind) {
        let store = storeProvider()
        guard let entry = store.entries.first(where: { $0.extensionID == id }) else {
            finishReload(id: id, status: .idle)
            return
        }
        let targetProfiles = profilesProvider().filter { profile in
            entry.isEnabled(inProfile: profile) && engine.isProfileLoaded(ExtensionStore.profilePath(profile))
        }
        let sourceURL = URL(fileURLWithPath: kind.sourcePath, isDirectory: true)
        let last = lastTried[id]
        switch kind {
        case .chromeUnpacked:
            let deliver = deliverOnMain
            backgroundRunner { [weak self] in
                let found = HotReloadSyncLimits.snapshot(of: sourceURL)
                guard found != last else { return deliver { self?.finishUnchanged(id: id) } }
                let validation = ManifestSanityCheck.validate(folder: sourceURL)
                deliver {
                    guard let self else { return }
                    self.lastTried[id] = found
                    guard self.config.isEnabled(id: id) else {
                        self.finishReload(id: id, status: .idle)
                        return
                    }
                    switch validation {
                    case .invalid(let reason):
                        CraLog.note("extension hot reload \(id): skipped (\(reason.message))")
                        self.finishReload(id: id, status: .failed(reason.message))
                    case .valid:
                        self.reloadInProfiles(id: id, loadPath: sourceURL.path, commandLine: false,
                                              profiles: targetProfiles, rollback: nil)
                    }
                }
            }

        case .unpackedCopy(_, let folderName):
            let activeDir = ExtensionStore.directory.appendingPathComponent(folderName, isDirectory: true)
            let stagingRoot = ExtensionStore.hotReloadStagingDirectory
            let stagingDir = stagingRoot.appendingPathComponent("\(folderName).staging", isDirectory: true)
            let backupDir = stagingRoot.appendingPathComponent("\(folderName).backup", isDirectory: true)
            let deliver = deliverOnMain
            backgroundRunner { [weak self] in
                let found = HotReloadSyncLimits.snapshot(of: sourceURL)
                guard found != last else { return deliver { self?.finishUnchanged(id: id) } }
                let stageResult = Self.stageAndSwapCopy(source: sourceURL, active: activeDir,
                                                        staging: stagingDir, backup: backupDir)
                deliver {
                    guard let self else { return }
                    self.lastTried[id] = found
                    guard self.config.isEnabled(id: id) else {
                        if case .success = stageResult {
                            self.restoreBackup((active: activeDir, backup: backupDir, stagingRoot: stagingRoot, folderName: folderName))
                        }
                        self.finishReload(id: id, status: .idle)
                        return
                    }
                    switch stageResult {
                    case .failure(let message):
                        CraLog.note("extension hot reload \(id): staging failed (\(message))")
                        self.finishReload(id: id, status: .failed(message))
                    case .success:
                        self.reloadInProfiles(id: id, loadPath: activeDir.path, commandLine: true,
                                              profiles: targetProfiles,
                                              rollback: (active: activeDir, backup: backupDir, stagingRoot: stagingRoot, folderName: folderName))
                    }
                }
            }
        }
    }

    private enum StageResult: Sendable {
        case success
        case failure(String)
    }

    nonisolated private static func stageAndSwapCopy(source: URL, active: URL, staging: URL, backup: URL) -> StageResult {
        let fm = FileManager.default
        if case .invalid(let reason) = ManifestSanityCheck.validate(folder: source, fileManager: fm) {
            return .failure(reason.message)
        }
        let removed = StageResult.failure(L10n.tr("The extension was removed."))
        guard fm.fileExists(atPath: active.path) else { return removed }
        do {
            try fm.createDirectory(at: staging.deletingLastPathComponent(), withIntermediateDirectories: true)
            try HotReloadSyncLimits.copyFiltered(from: source, to: staging, fileManager: fm)
            if case .invalid(let reason) = ManifestSanityCheck.validate(folder: staging, fileManager: fm) {
                try? fm.removeItem(at: staging)
                return .failure(reason.message)
            }
            try? fm.removeItem(at: backup)
            // Removed from Cra while it was copied: putting the new copy in place would bring it back.
            guard fm.fileExists(atPath: active.path) else {
                try? fm.removeItem(at: staging)
                return removed
            }
            try fm.moveItem(at: active, to: backup)
            do {
                try fm.moveItem(at: staging, to: active)
            } catch {
                if fm.fileExists(atPath: backup.path) {
                    try? fm.moveItem(at: backup, to: active)
                }
                try? fm.removeItem(at: staging)
                return .failure(error.localizedDescription)
            }
            return .success
        } catch let failure as HotReloadSyncLimits.Failure {
            try? fm.removeItem(at: staging)
            return .failure(failure.message)
        } catch {
            try? fm.removeItem(at: staging)
            return .failure(error.localizedDescription)
        }
    }

    /// Puts the version that still runs back. Without a backup there is nothing to put back: the extension was removed
    /// meanwhile (ExtensionStore.remove takes the backup too).
    private func restoreBackup(_ rollback: RollbackInfo) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: rollback.backup.path) else { return }
        let failed = rollback.stagingRoot.appendingPathComponent("\(rollback.folderName).failed", isDirectory: true)
        if fm.fileExists(atPath: rollback.active.path) {
            try? fm.moveItem(at: rollback.active, to: failed)
        }
        try? fm.moveItem(at: rollback.backup, to: rollback.active)
        delete(failed)
    }

    /// Off the main thread: a project's folder can hold tens of thousands of files.
    private func delete(_ folder: URL) {
        backgroundRunner { try? FileManager.default.removeItem(at: folder) }
    }

    private typealias RollbackInfo = (active: URL, backup: URL, stagingRoot: URL, folderName: String)

    private func reloadInProfiles(id: String, loadPath: String, commandLine: Bool,
                                  profiles: [String], rollback: RollbackInfo?) {
        statuses[id] = .reloading
        guard !profiles.isEmpty else {
            // No loaded profile has this extension enabled right now: keep updated files (or backup cleaned) quietly.
            if let rollback { delete(rollback.backup) }
            storeProvider().reload()
            finishReload(id: id, status: .watching)
            return
        }
        reloadProfileStep(index: 0, succeededProfiles: [], id: id, loadPath: loadPath,
                          commandLine: commandLine, profiles: profiles, rollback: rollback)
    }

    private func reloadProfileStep(index: Int, succeededProfiles: [String], id: String, loadPath: String,
                                   commandLine: Bool, profiles: [String], rollback: RollbackInfo?) {
        if index >= profiles.count {
            if let rollback { delete(rollback.backup) }
            storeProvider().reload()
            CraLog.note("extension hot reload \(id): reloaded in \(profiles.joined(separator: ", "))")
            reloadCounts[id, default: 0] += 1
            finishReload(id: id, status: .reloaded)
            return
        }
        let profile = profiles[index]
        let profilePath = ExtensionStore.profilePath(profile)
        engine.reloadUnpacked(atPath: loadPath, commandLine: commandLine, profilePath: profilePath) { [weak self] _, error in
            guard let self else { return }
            if let error, !error.isEmpty {
                CraLog.note("extension hot reload \(id): failed in \(profile) (\(error))")
                if let rollback {
                    self.restoreBackup(rollback)
                    // If an earlier profile already loaded the broken copy, roll it back to the restored backup too.
                    for earlier in succeededProfiles {
                        self.engine.reloadUnpacked(atPath: rollback.active.path, commandLine: commandLine,
                                                   profilePath: ExtensionStore.profilePath(earlier)) { _, _ in }
                    }
                }
                self.finishReload(id: id, status: .failed(error))
                return
            }
            self.reloadProfileStep(index: index + 1, succeededProfiles: succeededProfiles + [profile],
                                   id: id, loadPath: loadPath, commandLine: commandLine,
                                   profiles: profiles, rollback: rollback)
        }
    }

    /// Nothing was edited since the last try, whose outcome the row goes on showing.
    private func finishUnchanged(id: String) {
        finishReload(id: id, status: statuses[id] ?? .watching)
    }

    private func finishReload(id: String, status: HotReloadStatus) {
        if config.isEnabled(id: id) {
            statuses[id] = status
        } else {
            statuses.removeValue(forKey: id)
            lastTried.removeValue(forKey: id)
        }
        var coalescer = coalescers[id] ?? HotReloadCoalescer()
        let action = coalescer.reloadFinished()
        coalescers[id] = coalescer
        if action == .scheduleDebounce, config.isEnabled(id: id) {
            scheduleDebounce(for: id)
        }
    }
}
