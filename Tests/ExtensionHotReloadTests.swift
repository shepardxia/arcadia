import AppKit
import CraCore
import CraEngine
import Foundation

@MainActor
final class FakeWatcher: FileSystemWatching {
    private(set) var startCalls: [String] = []
    private(set) var stopCalls: [String] = []
    private(set) var stopAllCalls = 0
    private(set) var active: [String: (onChange: @MainActor () -> Void, onRootRemoved: @MainActor () -> Void)] = [:]
    var failPaths: Set<String> = []

    @discardableResult
    func startWatching(path: String, onChange: @escaping @MainActor () -> Void,
                       onRootRemoved: @escaping @MainActor () -> Void) -> Bool {
        let key = HotReloadSyncLimits.normalizedPath(path)
        startCalls.append(key)
        guard !failPaths.contains(key) else { return false }
        active[key] = (onChange, onRootRemoved)
        return true
    }

    func stopWatching(path: String) {
        let key = HotReloadSyncLimits.normalizedPath(path)
        stopCalls.append(key)
        active.removeValue(forKey: key)
    }

    func stopAll() {
        stopAllCalls += 1
        active.removeAll()
    }

    func emitChange(at path: String) {
        let key = HotReloadSyncLimits.normalizedPath(path)
        active[key]?.onChange()
    }

    func emitRootRemoved(at path: String) {
        let key = HotReloadSyncLimits.normalizedPath(path)
        active[key]?.onRootRemoved()
    }
}

@MainActor
final class FakeReloadEngine: ExtensionHotReloadEngine {
    struct Call: Equatable {
        let path: String
        let commandLine: Bool
        let profile: String
    }

    var canReloadUnpacked = true
    var loadedProfiles: Set<String> = ["Default"]
    private(set) var calls: [Call] = []
    /// Optional async holding queue for testing mid-reload event coalescing.
    var holdCompletions = false
    private var held: [() -> Void] = []
    /// Per-call result override: returns (extensionID, error).
    var handler: ((Call) -> (String?, String?))?

    func isProfileLoaded(_ profilePath: String?) -> Bool {
        let key = profilePath.map { ($0 as NSString).lastPathComponent } ?? "Default"
        return loadedProfiles.contains(key)
    }

    func reloadUnpacked(atPath path: String, commandLine: Bool, profilePath: String?,
                        completion: @escaping @MainActor (String?, String?) -> Void) {
        let key = profilePath.map { ($0 as NSString).lastPathComponent } ?? "Default"
        let call = Call(path: path, commandLine: commandLine, profile: key)
        calls.append(call)
        let deliver = {
            if let handler = self.handler {
                let result = handler(call)
                completion(result.0, result.1)
            } else {
                completion("reloaded-id", nil)
            }
        }
        if holdCompletions {
            held.append(deliver)
        } else {
            deliver()
        }
    }

    func flushHeld() {
        let batch = held
        held.removeAll()
        for run in batch { run() }
    }
}

@main
@MainActor
enum ExtensionHotReloadTests {
    static var checks = 0
    static var failures: [String] = []

    static func check(_ condition: Bool, _ message: String) {
        checks += 1
        if !condition {
            failures.append(message)
            print("FAIL: \(message)")
        }
    }

    static func writeManifest(in dir: URL, name: String, version: String, extra: [String: Any] = [:]) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var obj: [String: Any] = ["manifest_version": 3, "name": name, "version": version]
        for (k, v) in extra { obj[k] = v }
        try JSONSerialization.data(withJSONObject: obj).write(to: dir.appendingPathComponent("manifest.json"))
    }

    static func setLiveSettings(_ settings: [String: Any], profile: String = "Default") throws {
        let profileDir = AppPaths.chromiumCache.appendingPathComponent(profile, isDirectory: true)
        try FileManager.default.createDirectory(at: profileDir, withIntermediateDirectories: true)
        let key = profile == "Default" ? "Default" : profileDir.path
        CraEngineRuntime.settingsByProfile[key] = String(decoding: try JSONSerialization.data(withJSONObject: settings), as: UTF8.self)
    }

    static func freshEnv(_ name: String) throws -> (root: URL, watcher: FakeWatcher, engine: FakeReloadEngine, scheduler: ManualScheduler, store: ExtensionStore, service: ExtensionHotReloadService) {
        let base = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CRA_DATA_DIR"]!, isDirectory: true).standardizedFileURL
        let root = base.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.removeItem(at: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        AppPaths.supportDir = root
        CraEngineRuntime.settingsByProfile = [:]
        CraEngineRuntime.unpackedReloads = []
        ExtensionStore.canReloadUnpackedOverride = true
        ExtensionStore.profileFoldersSource = { ["Default"] }

        let watcher = FakeWatcher()
        let engine = FakeReloadEngine()
        let scheduler = ManualScheduler()
        let store = ExtensionStore()
        let service = ExtensionHotReloadService(
            watcher: watcher,
            engine: engine,
            scheduler: scheduler,
            storeProvider: { store },
            profilesProvider: { ExtensionStore.profileFolders },
            backgroundRunner: { $0() },
            deliverOnMain: { $0() },
            debounceInterval: 0.3
        )
        ExtensionStore.onHotReloadConfigChanged = { [weak service] in
            service?.syncConfigFromDisk()
        }
        return (root, watcher, engine, scheduler, store, service)
    }

    static func main() throws {
        try testZeroCostWhenOffAndEligibility()
        try testCraCopyStageSwapAndRollback()
        try testChromeUnpackedDebounceCoalescingAndErrors()
        try testMultiProfileDisabledSkipAndRollback()
        try testSymlinkEscapeRejectedAndCrashRecovery()
        try testRemovalCleanupAndWatchFailure()
        try testDisableMidReloadCancelsAndRestoresBackup()
        try testSamePathFanOutAndStorePruneAndWebStoreCollision()
        try testFSEventDirectoryWatcherLifecycle()
        try testFSEventsThroughSymlink()
        try testRemovedMidReloadStaysRemoved()
        try testCatchesUpWithEarlierEdits()
        try testEventWithoutEditReloadsNothing()
        try testMovedSourceFolderSaysSo()

        print("ExtensionHotReloadTests: \(checks) checks, \(failures.count) failures")
        if !failures.isEmpty { exit(1) }
    }

    /// Off-by-default creates zero watchers/timers; Web Store, .crx, and .app symlinks are ineligible.
    static func testZeroCostWhenOffAndEligibility() throws {
        let (root, watcher, engine, scheduler, store, service) = try freshEnv("zero-cost")

        // Start with nothing enabled -> zero watchers, zero timers
        service.startIfNeeded()
        check(watcher.startCalls.isEmpty, "startIfNeeded with empty config must create zero watchers")
        check(scheduler.pendingCount == 0, "startIfNeeded with empty config must schedule zero timers")
        check(service.activeWatchCount == 0, "activeWatchCount must be 0 when off")

        // Set up: 1) Chrome unpacked (location 4), 2) Web Store (location 1, from_webstore),
        // 3) Local .crx (location 1, from_webstore: false), 4) Cra copy via add(folder:), 5) .app bundle symlink
        let unpackedDir = root.appendingPathComponent("dev-unpacked", isDirectory: true)
        let storeDir = AppPaths.chromiumCache.appendingPathComponent("Default/Extensions/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/1.0", isDirectory: true)
        let crxDir = AppPaths.chromiumCache.appendingPathComponent("Default/Extensions/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb/1.0", isDirectory: true)
        try writeManifest(in: unpackedDir, name: "Dev Unpacked", version: "1.0")
        try writeManifest(in: storeDir, name: "Web Store Ext", version: "1.0")
        try writeManifest(in: crxDir, name: "Local Crx Ext", version: "1.0")
        try setLiveSettings([
            "cccccccccccccccccccccccccccccccc": ["location": 4, "path": unpackedDir.path],
            "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa": ["location": 1, "from_webstore": true, "path": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/1.0"],
            "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb": ["location": 1, "from_webstore": false, "path": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb/1.0"],
        ])

        let copySrc = root.appendingPathComponent("dev-copy-src", isDirectory: true)
        try writeManifest(in: copySrc, name: "Cra Copy Ext", version: "1.0")
        try store.add(folder: copySrc)

        let appBundleExt = root.appendingPathComponent("Host.app/Contents/Resources/ext", isDirectory: true)
        try writeManifest(in: appBundleExt, name: "App Bundle Ext", version: "1.0")
        try store.add(folder: appBundleExt)

        // Adding extensions must NOT start any watcher automatically (off-by-default)
        check(watcher.startCalls.isEmpty, "adding unpacked extensions must not start watchers while off")
        check(scheduler.pendingCount == 0, "adding unpacked extensions must not schedule timers while off")

        let unpackedEntry = store.entries.first { $0.extensionID == "cccccccccccccccccccccccccccccccc" }!
        let storeEntry = store.entries.first { $0.extensionID == "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" }!
        let crxEntry = store.entries.first { $0.extensionID == "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" }!
        let copyEntry = store.entries.first { $0.name == "Cra Copy Ext" }!
        let appEntry = store.entries.first { $0.name == "App Bundle Ext" }!

        check(service.isEligible(entry: unpackedEntry), "location 4 unpacked extension must be eligible")
        check(service.isEligible(entry: copyEntry), "Cra unpacked copy with recorded source must be eligible")
        check(!service.isEligible(entry: storeEntry), "Web Store extension must NOT be eligible")
        check(!service.isEligible(entry: crxEntry), "Local .crx extension must NOT be eligible in v1")
        check(!service.isEligible(entry: appEntry), "Symlinked *.app/Contents extension must NOT be eligible")
        check(service.sourceDisplayName(for: unpackedEntry) == "dev-unpacked", "sourceDisplayName for location 4")
        check(service.sourceDisplayName(for: copyEntry) == "dev-copy-src", "sourceDisplayName for Cra copy")

        // When engine lacks selector, nothing is eligible
        engine.canReloadUnpacked = false
        check(!service.isEligible(entry: unpackedEntry), "ineligible when engine cannot reload unpacked")
        check(!service.isEligible(entry: copyEntry), "copy ineligible when engine cannot reload unpacked")
        engine.canReloadUnpacked = true

        // Turning on then off tears down watcher completely
        service.setEnabled(true, for: unpackedEntry)
        check(service.activeWatchCount == 1, "turning on starts exactly 1 watcher")
        service.setEnabled(false, for: unpackedEntry)
        check(service.activeWatchCount == 0, "turning off last entry tears down all watchers")
        check(watcher.active.isEmpty, "underlying watcher map must be empty when off")
        check(scheduler.pendingCount == 0, "pending timers must be cancelled when turned off")
    }

    /// Cra copy: valid edit stages -> swaps -> reloads; broken manifest aborts pre-swap; engine error rolls back .backup.
    static func testCraCopyStageSwapAndRollback() throws {
        let (root, watcher, engine, scheduler, store, service) = try freshEnv("cra-copy")
        let src = root.appendingPathComponent("my-ext", isDirectory: true)
        try writeManifest(in: src, name: "Copy Ext", version: "1.0.0")
        try Data("v1".utf8).write(to: src.appendingPathComponent("bg.js"))
        try store.add(folder: src)

        let entry = store.entries.first { $0.name == "Copy Ext" }!
        let activeDir = entry.url
        service.setEnabled(true, for: entry)
        check(service.status(for: entry) == .watching, "initial status is watching")

        // 1. Valid edit in source -> debounced -> staged -> swapped -> reloaded
        try writeManifest(in: src, name: "Copy Ext", version: "1.1.0")
        try Data("v2".utf8).write(to: src.appendingPathComponent("bg.js"))
        watcher.emitChange(at: src.path)
        check(engine.calls.isEmpty, "reload waits for debounce")
        scheduler.advance(by: 0.3)

        check(engine.calls.count == 1, "engine called once after debounce")
        check(engine.calls[0] == FakeReloadEngine.Call(path: activeDir.path, commandLine: true, profile: "Default"),
              "Cra copy reloads with commandLine=true at constant activeDir path")
        check(service.status(for: entry) == .reloaded, "status transitions to reloaded")
        check((try? String(contentsOf: activeDir.appendingPathComponent("bg.js"), encoding: .utf8)) == "v2",
              "activeDir updated to v2")
        check(store.entries.first { $0.extensionID == entry.extensionID }?.version == "1.1.0",
              "ExtensionStore reloaded new version 1.1.0")
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: ExtensionStore.hotReloadStagingDirectory.path)) ?? []
        check(leftovers.isEmpty, "backup cleaned after successful reload")

        // 2. Broken manifest.json -> aborts BEFORE touching activeDir or engine
        try Data("{broken json".utf8).write(to: src.appendingPathComponent("manifest.json"))
        try Data("v3-broken".utf8).write(to: src.appendingPathComponent("bg.js"))
        watcher.emitChange(at: src.path)
        scheduler.advance(by: 0.3)

        check(engine.calls.count == 1, "broken manifest must not call engine")
        check(service.status(for: entry).errorMessage != nil, "broken manifest sets error status")
        check((try? String(contentsOf: activeDir.appendingPathComponent("bg.js"), encoding: .utf8)) == "v2",
              "activeDir remains intact at v2 when manifest is broken")

        // 3. Valid manifest on disk, but Chromium engine rejects it -> restores .backup -> activeDir stays v2!
        try writeManifest(in: src, name: "Copy Ext", version: "1.2.0")
        try Data("v3-rejected".utf8).write(to: src.appendingPathComponent("bg.js"))
        engine.handler = { _ in (nil, "Invalid declarative_net_request ruleset") }
        watcher.emitChange(at: src.path)
        scheduler.advance(by: 0.3)

        check(engine.calls.count == 2, "engine attempted reload")
        check(service.status(for: entry) == .failed("Invalid declarative_net_request ruleset"), "engine error surfaced")
        check((try? String(contentsOf: activeDir.appendingPathComponent("bg.js"), encoding: .utf8)) == "v2",
              "activeDir rolled back to v2 after engine rejection")
        let manifestAfterRollback = try Data(contentsOf: activeDir.appendingPathComponent("manifest.json"))
        check(ManifestSanityCheck.validate(data: manifestAfterRollback) == .valid(name: "Copy Ext", version: "1.1.0", manifestVersion: 3),
              "manifest rolled back to 1.1.0")

        // 4. Next valid save recovers automatically
        engine.handler = nil
        try writeManifest(in: src, name: "Copy Ext", version: "1.2.1")
        try Data("v4".utf8).write(to: src.appendingPathComponent("bg.js"))
        watcher.emitChange(at: src.path)
        scheduler.advance(by: 0.3)
        check(service.status(for: entry) == .reloaded, "subsequent valid save recovers to reloaded")
        check((try? String(contentsOf: activeDir.appendingPathComponent("bg.js"), encoding: .utf8)) == "v4",
              "activeDir updated to v4 on recovery")
    }

    /// Chrome unpacked (location 4): burst debounce, in-flight coalescing, broken manifest abort, engine error preservation.
    static func testChromeUnpackedDebounceCoalescingAndErrors() throws {
        let (root, watcher, engine, scheduler, store, service) = try freshEnv("chrome-unpacked")
        let src = root.appendingPathComponent("unpacked-ext", isDirectory: true)
        let id = "dddddddddddddddddddddddddddddddd"
        try writeManifest(in: src, name: "Unpacked Ext", version: "1.0")
        try setLiveSettings([id: ["location": 4, "path": src.path]])
        store.reload()

        let entry = store.entries.first { $0.extensionID == id }!
        service.setEnabled(true, for: entry)

        // Rapid burst within debounce window -> resets timer, fires only once
        engine.holdCompletions = true
        watcher.emitChange(at: src.path)
        scheduler.advance(by: 0.2)
        watcher.emitChange(at: src.path)
        scheduler.advance(by: 0.2)
        check(engine.calls.isEmpty, "burst resets debounce timer")
        scheduler.advance(by: 0.15)
        check(engine.calls.count == 1, "burst fires single reload")
        check(engine.calls[0] == FakeReloadEngine.Call(path: src.path, commandLine: false, profile: "Default"),
              "Chrome unpacked reloads with commandLine=false")
        check(service.status(for: entry) == .reloading, "status is reloading while in-flight")

        // Multiple events during in-flight reload coalesce into 1 trailing reload
        try writeManifest(in: src, name: "Unpacked Ext", version: "1.0.1")
        watcher.emitChange(at: src.path)
        watcher.emitChange(at: src.path)
        engine.flushHeld()
        check(service.status(for: entry) == .reloaded, "first reload completed")
        check(engine.calls.count == 1, "trailing retry waits for debounce")
        scheduler.advance(by: 0.3)
        check(engine.calls.count == 2, "single trailing retry fired")
        engine.holdCompletions = false
        engine.flushHeld()

        // Invalid manifest skips engine completely
        try Data("not json".utf8).write(to: src.appendingPathComponent("manifest.json"))
        watcher.emitChange(at: src.path)
        scheduler.advance(by: 0.3)
        check(engine.calls.count == 2, "invalid manifest skips Chrome unpacked reload")
        check(service.status(for: entry).errorMessage != nil, "invalid manifest sets error status")
    }

    /// Multi-profile: skips disabled and unloaded profiles; rolls back earlier succeeded profile if a later profile fails.
    static func testMultiProfileDisabledSkipAndRollback() throws {
        let (root, watcher, engine, scheduler, store, service) = try freshEnv("multi-profile")
        ExtensionStore.profileFoldersSource = { ["Default", "Profile 1", "Profile 2"] }
        engine.loadedProfiles = ["Default", "Profile 1"] // Profile 2 unloaded

        let src = root.appendingPathComponent("shared-copy", isDirectory: true)
        try writeManifest(in: src, name: "Multi Ext", version: "1.0")
        try Data("v1".utf8).write(to: src.appendingPathComponent("bg.js"))
        try store.add(folder: src)
        let entry = store.entries.first { $0.name == "Multi Ext" }!

        // Disable in Profile 1
        try setLiveSettings([:], profile: "Default")
        try setLiveSettings([entry.extensionID: ["location": 8, "state": 0]], profile: "Profile 1")
        try setLiveSettings([:], profile: "Profile 2")
        store.reload()

        let refreshed = store.entries.first { $0.extensionID == entry.extensionID }!
        service.setEnabled(true, for: refreshed)

        try writeManifest(in: src, name: "Multi Ext", version: "1.1")
        watcher.emitChange(at: src.path)
        scheduler.advance(by: 0.3)

        check(engine.calls.count == 1 && engine.calls[0].profile == "Default",
              "skips disabled Profile 1 and unloaded Profile 2")

        // Now enable in Profile 1, fail on Profile 1 -> must roll back disk and reload backup in Default
        try setLiveSettings([entry.extensionID: ["location": 8, "state": 1]], profile: "Profile 1")
        store.reload()
        try writeManifest(in: src, name: "Multi Ext", version: "1.2")
        try Data("v3-bad".utf8).write(to: src.appendingPathComponent("bg.js"))
        engine.handler = { call in
            if call.profile == "Profile 1" { return (nil, "Profile 1 load error") }
            return ("reloaded-id", nil)
        }
        watcher.emitChange(at: src.path)
        scheduler.advance(by: 0.3)

        check(service.status(for: refreshed) == .failed("Profile 1 load error"), "surfaces second profile failure")
        check((try? String(contentsOf: refreshed.url.appendingPathComponent("bg.js"), encoding: .utf8)) == "v1",
              "disk rolled back to previous copy on second-profile failure")
        check(engine.calls.last?.profile == "Default", "earlier succeeded profile reloaded with restored backup")
    }

    /// Escaping symlink rejected pre-swap; crash recovery in loadList restores missing activeDir and skips dot-dirs.
    static func testSymlinkEscapeRejectedAndCrashRecovery() throws {
        let (root, watcher, engine, scheduler, store, service) = try freshEnv("symlink-and-recovery")
        let src = root.appendingPathComponent("sym-ext", isDirectory: true)
        try writeManifest(in: src, name: "Sym Ext", version: "1.0")
        try Data("safe".utf8).write(to: src.appendingPathComponent("bg.js"))
        try store.add(folder: src)
        let entry = store.entries.first { $0.name == "Sym Ext" }!
        service.setEnabled(true, for: entry)

        // Add symlink pointing outside src
        let secret = root.appendingPathComponent("outside-secret.txt")
        try Data("secret".utf8).write(to: secret)
        try FileManager.default.createSymbolicLink(at: src.appendingPathComponent("leak.txt"), withDestinationURL: secret)

        watcher.emitChange(at: src.path)
        scheduler.advance(by: 0.3)
        check(engine.calls.isEmpty, "escaping symlink rejected before touching engine")
        check(service.status(for: entry).errorMessage != nil, "escaping symlink reports error")
        check(!FileManager.default.fileExists(atPath: entry.url.appendingPathComponent("leak.txt").path),
              "escaping symlink never copied into activeDir")

        // Simulate crash mid-swap: activeDir missing, .backup exists in staging dir, plus a stray dot-folder in Extensions/
        let fm = FileManager.default
        try fm.createDirectory(at: ExtensionStore.hotReloadStagingDirectory, withIntermediateDirectories: true)
        let backup = ExtensionStore.hotReloadStagingDirectory.appendingPathComponent("\(entry.id).backup", isDirectory: true)
        try fm.moveItem(at: entry.url, to: backup)
        // A build folder can start with a dot (.output): its copy loads as any other.
        let dotFolder = root.appendingPathComponent(".output", isDirectory: true)
        try writeManifest(in: dotFolder, name: "Dot Folder", version: "1.0")
        try store.add(folder: dotFolder)

        let loaded = ExtensionStore.loadList(profileIsFree: true)
        check(fm.fileExists(atPath: entry.url.appendingPathComponent("manifest.json").path),
              "loadList recovers missing activeDir from .backup")
        check(loaded.paths.contains(entry.url.path), "recovered extension included in loadList")
        check(loaded.paths.contains(where: { $0.hasSuffix("/.output") }), "a folder whose name starts with a dot loads")
        check(store.entries.contains { $0.name == "Dot Folder" }, "and is listed")
    }

    /// Removing extension cleans config & stops watcher; unreadable/deleted source fails gracefully and stops watching.
    static func testRemovalCleanupAndWatchFailure() throws {
        let (root, watcher, _, _, store, service) = try freshEnv("cleanup-and-watch-fail")
        let src = root.appendingPathComponent("rm-ext", isDirectory: true)
        try writeManifest(in: src, name: "Rm Ext", version: "1.0")
        try store.add(folder: src)
        let entry = store.entries.first { $0.name == "Rm Ext" }!

        service.setEnabled(true, for: entry)
        check(service.activeWatchCount == 1, "watcher active before remove")

        // Root deleted/unmounted -> stops watching and records failure
        watcher.emitRootRemoved(at: src.path)
        check(service.activeWatchCount == 0, "root removal stops watcher")
        check(service.status(for: entry).errorMessage != nil, "root removal records error")

        // Re-enable when watcher fails (e.g., TCC denied) -> fails cleanly with 0 active watchers
        watcher.failPaths.insert(HotReloadSyncLimits.normalizedPath(src.path))
        service.setEnabled(true, for: entry)
        check(service.activeWatchCount == 0, "failed watch start leaves 0 active watchers")
        check(service.status(for: entry).errorMessage != nil, "watch failure sets error status")

        // Removing extension clears hot-reload config completely
        watcher.failPaths.removeAll()
        service.setEnabled(true, for: entry)
        store.remove(entry)
        check(service.activeWatchCount == 0, "removing extension stops its watcher")
        check(ExtensionStore.loadHotReloadConfig().entry(for: entry.extensionID) == nil,
              "removing extension drops persisted hot-reload config entry")
    }

    /// Disabling Auto-reload while background staging/validation is in flight cancels reload and restores .backup.
    static func testDisableMidReloadCancelsAndRestoresBackup() throws {
        let base = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CRA_DATA_DIR"]!, isDirectory: true).standardizedFileURL
        let root = base.appendingPathComponent("disable-mid-reload", isDirectory: true)
        try? FileManager.default.removeItem(at: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        AppPaths.supportDir = root
        CraEngineRuntime.settingsByProfile = [:]
        ExtensionStore.canReloadUnpackedOverride = true
        ExtensionStore.profileFoldersSource = { ["Default"] }

        var queuedDeliveries: [@MainActor () -> Void] = []
        let watcher = FakeWatcher()
        let engine = FakeReloadEngine()
        let scheduler = ManualScheduler()
        let store = ExtensionStore()
        let service = ExtensionHotReloadService(
            watcher: watcher,
            engine: engine,
            scheduler: scheduler,
            storeProvider: { store },
            profilesProvider: { ExtensionStore.profileFolders },
            backgroundRunner: { $0() },
            deliverOnMain: { queuedDeliveries.append($0) },
            debounceInterval: 0.3
        )
        ExtensionStore.onHotReloadConfigChanged = { [weak service] in
            service?.syncConfigFromDisk()
        }

        // 1. Cra copy: stage completes while enabled, user toggles off before main delivery -> restores backup, skips engine
        let src = root.appendingPathComponent("copy-mid", isDirectory: true)
        try writeManifest(in: src, name: "Mid Copy", version: "1.0")
        try Data("v1".utf8).write(to: src.appendingPathComponent("bg.js"))
        try store.add(folder: src)
        let copyEntry = store.entries.first { $0.name == "Mid Copy" }!
        service.setEnabled(true, for: copyEntry)

        try writeManifest(in: src, name: "Mid Copy", version: "2.0")
        try Data("v2".utf8).write(to: src.appendingPathComponent("bg.js"))
        watcher.emitChange(at: src.path)
        scheduler.advance(by: 0.3)
        check(queuedDeliveries.count == 1, "staging delivery queued")

        // Disable BEFORE delivery runs
        service.setEnabled(false, for: copyEntry)
        if !queuedDeliveries.isEmpty { queuedDeliveries.removeFirst()() }
        check(engine.calls.isEmpty, "disabling mid-reload skips engine call for Cra copy")
        check((try? String(contentsOf: copyEntry.url.appendingPathComponent("bg.js"), encoding: .utf8)) == "v1",
              "disabling mid-reload restores activeDir from .backup")
        check(service.status(for: copyEntry) == .idle, "status stays idle after mid-reload cancel")

        // 2. Chrome unpacked: disable before validation delivers -> skips engine
        let unpacked = root.appendingPathComponent("unpacked-mid", isDirectory: true)
        let id = "eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee"
        try writeManifest(in: unpacked, name: "Mid Unpacked", version: "1.0")
        try setLiveSettings([id: ["location": 4, "path": unpacked.path]])
        store.reload()
        let unpackedEntry = store.entries.first { $0.extensionID == id }!
        service.setEnabled(true, for: unpackedEntry)
        watcher.emitChange(at: unpacked.path)
        scheduler.advance(by: 0.3)
        check(queuedDeliveries.count == 1, "unpacked validation delivery queued")
        service.setEnabled(false, for: unpackedEntry)
        if !queuedDeliveries.isEmpty { queuedDeliveries.removeFirst()() }
        check(engine.calls.isEmpty, "disabling mid-reload skips engine call for Chrome unpacked")
    }

    /// Two extensions sharing a watched folder share one watcher stream; pruning drops removed extensions; Web Store + unpacked collision stays ineligible.
    static func testSamePathFanOutAndStorePruneAndWebStoreCollision() throws {
        let (root, watcher, engine, scheduler, store, service) = try freshEnv("fanout-and-collision")
        let sharedSrc = root.appendingPathComponent("shared-src", isDirectory: true)
        try writeManifest(in: sharedSrc, name: "Shared Src", version: "1.0")

        // Add two separate Cra copies from the same source folder (dest "shared-src" and "shared-src-2")
        try store.add(folder: sharedSrc)
        try store.add(folder: sharedSrc)
        let copies = store.entries.filter { $0.name == "Shared Src" }
        check(copies.count == 2, "two copies created from same source")

        service.setEnabled(true, for: copies[0])
        service.setEnabled(true, for: copies[1])
        check(watcher.startCalls.count == 1, "same-path watchers share one underlying stream without overwrite")
        check(service.activeWatchCount == 2, "both extensions tracked as watching")

        // One change fans out to both extensions
        watcher.emitChange(at: sharedSrc.path)
        scheduler.advance(by: 0.3)
        check(engine.calls.count == 2, "single directory event fans out to both watching extensions")

        // Disabling first keeps underlying stream alive for second
        service.setEnabled(false, for: copies[0])
        check(watcher.stopCalls.isEmpty, "disabling one watcher keeps shared stream alive")
        check(watcher.active.count == 1, "shared stream still active")
        service.setEnabled(false, for: copies[1])
        check(watcher.stopCalls.count == 1, "disabling last watcher stops shared stream")

        // ExtensionStore.reload() prunes persisted hot-reload entry when unpacked extension disappears
        let ephemeralDir = root.appendingPathComponent("ephemeral-unpacked", isDirectory: true)
        let ephemeralID = "ffffffffffffffffffffffffffffffff"
        try writeManifest(in: ephemeralDir, name: "Ephemeral", version: "1.0")
        try setLiveSettings([ephemeralID: ["location": 4, "path": ephemeralDir.path]])
        store.reload()
        let ephemeralEntry = store.entries.first { $0.extensionID == ephemeralID }!
        service.setEnabled(true, for: ephemeralEntry)
        check(ExtensionStore.loadHotReloadConfig().isEnabled(id: ephemeralID), "persisted before removal")
        try setLiveSettings([:])
        store.reload()
        check(ExtensionStore.loadHotReloadConfig().entry(for: ephemeralID) == nil, "reload prunes removed extension from hot-reload config")
        check(service.activeWatchCount == 0, "pruned extension stops watcher")

        // Web Store in Default + same ID unpacked in Profile 1 must NOT be treated as Chrome unpacked
        ExtensionStore.profileFoldersSource = { ["Default", "Profile 1"] }
        let collideID = "abababababababababababababababab"
        let storeDir = AppPaths.chromiumCache.appendingPathComponent("Default/Extensions/\(collideID)/1.0", isDirectory: true)
        let p1Unpacked = root.appendingPathComponent("p1-unpacked", isDirectory: true)
        try writeManifest(in: storeDir, name: "Hybrid Ext", version: "1.0")
        try writeManifest(in: p1Unpacked, name: "Hybrid Ext", version: "1.0")
        try setLiveSettings([collideID: ["location": 1, "from_webstore": true, "path": "\(collideID)/1.0"]], profile: "Default")
        try setLiveSettings([collideID: ["location": 4, "path": p1Unpacked.path]], profile: "Profile 1")
        store.reload()
        let hybrid = store.entries.first { $0.extensionID == collideID }!
        check(hybrid.fromWebStore, "hybrid entry marked fromWebStore")
        check(!hybrid.isChromeUnpacked, "Web Store + unpacked same-ID collision must NOT expose isChromeUnpacked")
        check(!service.isEligible(entry: hybrid), "hybrid Web Store entry must NOT be eligible for hot reload")
    }

    /// Smoke-tests production FSEventDirectoryWatcher start/stop/missing-dir/stopAll cleanly without sleeps.
    static func testFSEventDirectoryWatcherLifecycle() throws {
        let base = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CRA_DATA_DIR"]!, isDirectory: true).standardizedFileURL
        let dir = base.appendingPathComponent("fsevent-smoke", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let fsWatcher = FSEventDirectoryWatcher()
        check(!fsWatcher.startWatching(path: base.appendingPathComponent("does-not-exist").path, onChange: {}, onRootRemoved: {}),
              "FSEventDirectoryWatcher returns false for missing directory")
        check(fsWatcher.startWatching(path: dir.path, onChange: {}, onRootRemoved: {}),
              "FSEventDirectoryWatcher starts on existing directory")
        fsWatcher.stopWatching(path: dir.path)
        check(fsWatcher.startWatching(path: dir.path, onChange: {}, onRootRemoved: {}),
              "FSEventDirectoryWatcher restarts cleanly")
        fsWatcher.stopAll()
    }

    /// Runs the main queue until `done`, at most `seconds`: FSEvents answers within a second, a busy Mac later.
    static func wait(_ seconds: TimeInterval, until done: () -> Bool) {
        let end = Date(timeIntervalSinceNow: seconds)
        while !done(), Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
    }

    /// The real watcher: a source folder reached through a symlink reports its edits (FSEvents names the real path), and
    /// Chromium's own _metadata folder, written by every load, doesn't count as one.
    static func testFSEventsThroughSymlink() throws {
        let fm = FileManager.default
        let base = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CRA_DATA_DIR"]!, isDirectory: true)
            .appendingPathComponent("fsevent-link", isDirectory: true)
        try fm.createDirectory(at: base.appendingPathComponent("real/ext/_metadata"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: base.appendingPathComponent("link").path, withDestinationPath: "real")
        let real = base.appendingPathComponent("real/ext", isDirectory: true)
        // Edits from before the watcher started may still be on their way.
        wait(1) { false }
        var changes = 0
        let watcher = FSEventDirectoryWatcher()
        check(watcher.startWatching(path: base.appendingPathComponent("link/ext").path, onChange: { changes += 1 }, onRootRemoved: {}),
              "watches a folder through a symlink")
        wait(1) { false }
        changes = 0
        try Data("rules".utf8).write(to: real.appendingPathComponent("_metadata/_ruleset1"))
        wait(1.5) { changes > 0 }
        check(changes == 0, "Chromium's _metadata folder isn't an edit")
        try Data("1".utf8).write(to: real.appendingPathComponent("bg.js"))
        wait(10) { changes > 0 }
        check(changes > 0, "an edit under a symlinked path is reported")
        // A build that starts by deleting its output folder.
        try fm.removeItem(at: real)
        wait(1) { false }
        changes = 0
        try fm.createDirectory(at: real, withIntermediateDirectories: true)
        try Data("2".utf8).write(to: real.appendingPathComponent("bg.js"))
        wait(10) { changes > 0 }
        check(changes > 0, "a folder deleted and made again is still watched")
        watcher.stopAll()
    }

    /// Removed from Cra while its new version is being copied or loaded, an extension doesn't come back.
    static func testRemovedMidReloadStaysRemoved() throws {
        let fm = FileManager.default
        func leftovers() -> [String] { (try? fm.contentsOfDirectory(atPath: ExtensionStore.hotReloadStagingDirectory.path)) ?? [] }

        // While Chromium loads it: the reload then fails, which puts the backup back.
        let (root, watcher, engine, scheduler, store, service) = try freshEnv("removed-mid-reload")
        let src = root.appendingPathComponent("gone", isDirectory: true)
        try writeManifest(in: src, name: "Gone", version: "1.0")
        try store.add(folder: src)
        let entry = store.entries.first { $0.name == "Gone" }!
        service.setEnabled(true, for: entry)
        try writeManifest(in: src, name: "Gone", version: "1.1")
        engine.holdCompletions = true
        engine.handler = { _ in (nil, "Manifest file is missing or unreadable") }
        watcher.emitChange(at: src.path)
        scheduler.advance(by: 0.3)
        check(engine.calls.count == 1, "reload in flight")
        store.remove(entry)
        engine.flushHeld()
        check(!fm.fileExists(atPath: entry.url.path), "removed while Chromium loads it: stays removed")
        _ = ExtensionStore.loadList(profileIsFree: true)
        check(!fm.fileExists(atPath: entry.url.path), "and at the next launch")
        check(leftovers().isEmpty, "nothing left in the staging folder")

        // While its files are copied: the copy isn't put where the removed one was.
        engine.holdCompletions = false
        try store.add(folder: src)
        let again = store.entries.first { $0.name == "Gone" }!
        service.setEnabled(true, for: again)
        try writeManifest(in: src, name: "Gone", version: "1.2")
        watcher.emitChange(at: src.path)
        try fm.removeItem(at: again.url)
        let calls = engine.calls.count
        scheduler.advance(by: 0.3)
        check(engine.calls.count == calls, "removed while its files are copied: not loaded")
        check(!fm.fileExists(atPath: again.url.path), "and not put back")
    }

    /// Turned on, or at the next launch: edits made before then reach Cra's copy without another save. An extension
    /// that is up to date isn't reloaded, which would look like an update to it at every launch.
    static func testCatchesUpWithEarlierEdits() throws {
        let (root, _, engine, scheduler, store, service) = try freshEnv("catch-up")
        let src = root.appendingPathComponent("behind", isDirectory: true)
        try writeManifest(in: src, name: "Behind", version: "1.0")
        try store.add(folder: src)
        let entry = store.entries.first { $0.name == "Behind" }!
        service.setEnabled(true, for: entry)
        scheduler.advance(by: 0.3)
        check(engine.calls.isEmpty, "an up-to-date copy isn't reloaded")
        service.setEnabled(false, for: entry)
        try writeManifest(in: src, name: "Behind", version: "1.0.1")
        service.setEnabled(true, for: entry)
        scheduler.advance(by: 0.3)
        check(engine.calls.count == 1, "turned on: earlier edits are loaded")

        // The next launch, after an edit with Cra closed.
        service.stopAll()
        try writeManifest(in: src, name: "Behind", version: "1.0.22")
        service.startIfNeeded()
        scheduler.advance(by: 0.3)
        check(engine.calls.count == 2, "launch: edits made while Cra was closed are loaded")
        check(store.entries.first { $0.name == "Behind" }?.version == "1.0.22", "with their version")
        service.stopAll()
        service.startIfNeeded()
        scheduler.advance(by: 0.3)
        check(engine.calls.count == 2, "the launch after that loads nothing again")
    }

    /// Copying the source clones its files, which macOS reports as a change to each: every reload was followed by the
    /// next, 380 in two minutes. An event that leaves the folder as the last try found it reloads nothing.
    static func testEventWithoutEditReloadsNothing() throws {
        let (root, watcher, engine, scheduler, store, service) = try freshEnv("event-without-edit")
        let src = root.appendingPathComponent("still", isDirectory: true)
        try writeManifest(in: src, name: "Still", version: "1.0")
        try store.add(folder: src)
        let inPlace = root.appendingPathComponent("in-place", isDirectory: true)
        let id = "abcdabcdabcdabcdabcdabcdabcdabcd"
        try writeManifest(in: inPlace, name: "In Place", version: "1.0")
        try setLiveSettings([id: ["location": 4, "path": inPlace.path]])
        store.reload()
        for (name, folder) in [("Still", src), ("In Place", inPlace)] {
            let entry = store.entries.first { $0.name == name }!
            service.setEnabled(true, for: entry)
            func event() { watcher.emitChange(at: folder.path); scheduler.advance(by: 0.3) }
            try writeManifest(in: folder, name: name, version: "1.0.1")
            let before = engine.calls.count
            event(); event(); event()
            check(engine.calls.count == before + 1, "\(name): one edit, one reload")
            check(service.status(for: entry) == .reloaded, "\(name): the row still says so")

            // Refused by Chromium: not tried again and again either, until the next save.
            engine.handler = { _ in (nil, "refused") }
            try writeManifest(in: folder, name: name, version: "1.0.22")
            event(); event(); event()
            check(engine.calls.count == before + 2, "\(name): a refused version is tried once")
            check(service.status(for: entry) == .failed("refused"), "\(name): and the row still says why")
            engine.handler = nil
            try writeManifest(in: folder, name: name, version: "1.0.333")
            event()
            check(engine.calls.count == before + 3, "\(name): the next save is loaded")
        }
        // A folder that can't be copied (a link out of it) isn't tried again and again: its other files were cloned.
        try FileManager.default.createSymbolicLink(atPath: src.appendingPathComponent("out").path, withDestinationPath: "/etc/hosts")
        let still = store.entries.first { $0.name == "Still" }!
        watcher.emitChange(at: src.path); scheduler.advance(by: 0.3)
        let first = service.status(for: still)
        watcher.emitChange(at: src.path); scheduler.advance(by: 0.3)
        check(first.errorMessage != nil && service.status(for: still) == first, "a link out of the folder: said once")
    }

    /// The source folder moved away: the row says the folder is gone, not that its manifest.json is (seen by shiroemons on
    /// #2983). It stays watched, as a build that deletes its output folder first looks the same, and reloads once back.
    static func testMovedSourceFolderSaysSo() throws {
        let (root, watcher, engine, scheduler, store, service) = try freshEnv("moved-source")
        let copied = root.appendingPathComponent("copied", isDirectory: true)
        try writeManifest(in: copied, name: "Copied", version: "1.0")
        try store.add(folder: copied)
        let inPlace = root.appendingPathComponent("in-place", isDirectory: true)
        try writeManifest(in: inPlace, name: "In Place", version: "1.0")
        try setLiveSettings(["abcdabcdabcdabcdabcdabcdabcdabcd": ["location": 4, "path": inPlace.path]])
        store.reload()
        let away = root.appendingPathComponent("away", isDirectory: true)
        for (name, folder) in [("Copied", copied), ("In Place", inPlace)] {
            let entry = store.entries.first { $0.name == name }!
            service.setEnabled(true, for: entry)
            let before = engine.calls.count
            try FileManager.default.moveItem(at: folder, to: away)
            watcher.emitChange(at: folder.path); scheduler.advance(by: 0.3)
            check(service.status(for: entry) == .failed(HotReloadSyncLimits.Failure.sourceMissing.message),
                  "\(name): a moved folder is named as gone (\(service.status(for: entry)))")
            check(engine.calls.count == before, "\(name): nothing is reloaded from it")
            try FileManager.default.moveItem(at: away, to: folder)
            try writeManifest(in: folder, name: name, version: "1.0.1")
            watcher.emitChange(at: folder.path); scheduler.advance(by: 0.3)
            check(engine.calls.count == before + 1 && service.status(for: entry) == .reloaded, "\(name): back in its place, it reloads")
        }
    }
}
