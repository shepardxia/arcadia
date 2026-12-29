import AppKit
import CraEngine
import Observation

@MainActor
private final class LiveFolderPluginSidebarAdapter: LiveFolderPluginSidebar {
    private let store: SidebarStore

    init(_ store: SidebarStore) { self.store = store }

    func applyLiveFolderPluginSessionOrigins(_ origins: [UUID: [String]]) {
        store.applyLiveFolderPluginSessionOrigins(origins)
    }

    func liveFolderPluginConfigurations() -> [UUID: LiveFolderPluginConfiguration] {
        store.liveFolderPluginConfigurations()
    }

    func saveSidebarNow() -> Bool { store.saveSidebarNow() }
}

@MainActor
@Observable
final class LiveFolderPluginStore {
    struct Dependencies {
        typealias BeginReplacement = (URL, URL) throws -> LiveFolderPluginReplacement
        typealias LoadEntry = @MainActor (LiveFolderPluginStore, LiveFolderPluginPackage) async throws -> Entry
        typealias Refresh = @MainActor () -> Void
        typealias Sidebar = @MainActor () -> (any LiveFolderPluginSidebar)?
        typealias Verify = @MainActor (LiveFolderPluginStore, LiveFolderPluginPackage) async throws -> Void

        let beginReplacement: BeginReplacement
        let builtinDirectory: URL
        let loadEntry: LoadEntry
        let refresh: Refresh
        let sidebar: Sidebar
        let updateJournalURL: URL
        let userDirectory: URL
        let verify: Verify
    }

    private(set) var entries: [String: Entry] = [:]

    private(set) var packages: [LiveFolderPluginPackage] = []

    private(set) var failures: [String] = []

    private(set) var loaded = false

    private(set) var reloading = false

    private(set) var disabled: Set<String>

    @ObservationIgnored private let dependencies: Dependencies

    @ObservationIgnored private let disabledFile: JSONStore<[String]>

    private init() {
        let disabledFile = JSONStore<[String]>("disabled-live-folder-plugins.json")
        self.dependencies = Self.production
        self.disabledFile = disabledFile
        disabled = Set(disabledFile.load(or: { [] }))
    }

    init(dependencies: Dependencies, disabled: Set<String> = []) {
        self.dependencies = dependencies
        disabledFile = JSONStore<[String]>("disabled-live-folder-plugins.json")
        self.disabled = disabled
    }

    @ObservationIgnored private let reloads = OneAtATime()

    @ObservationIgnored private var suppressPendingUpdateRecovery = false

    @ObservationIgnored private var updateInProgress = false
}

extension LiveFolderPluginStore {
    struct Entry {
        let package: LiveFolderPluginPackage
        let presentation: LiveFolderPluginPresentation
        let icon: NSImage
        /// What the app shows: the plugin's words in Cra's language.
        var shown: LiveFolderPluginPresentation { presentation.localized }
        var shownName: String { L10n.lookup(package.manifest.name) }
    }

    private static var production: Dependencies {
        let directory = Self.directory
        return Dependencies(
            beginReplacement: { try LiveFolderPluginInstaller.beginReplacing(installed: $0, with: $1) },
            builtinDirectory: Bundle.main.resourceURL!.appendingPathComponent("live-folder-plugins", isDirectory: true),
            loadEntry: { store, package in try await store.loadEntry(package) },
            refresh: { LiveFolderManager.shared.refreshStale() },
            sidebar: { (NSApp.delegate as? AppDelegate).map { LiveFolderPluginSidebarAdapter($0.store) } },
            updateJournalURL: directory.appendingPathComponent(".plugin-update.json"),
            userDirectory: directory,
            verify: { store, package in try await store.verify(package) }
        )
    }

    static let shared = LiveFolderPluginStore()

    func isEnabled(_ id: String) -> Bool { !disabled.contains(id) }

    func isBundled(_ package: LiveFolderPluginPackage) -> Bool {
        package.isInside(dependencies.builtinDirectory)
    }

    /// The sites `configuration`'s folder may be read from with the user's session.
    func origins(_ configuration: LiveFolderPluginConfiguration, _ package: LiveFolderPluginPackage) throws -> [LiveFolderSessionOrigin] {
        try configuration.allowedOrigins(package.manifest, bundled: isBundled(package)).map { try LiveFolderSessionOrigin($0) }
    }

    func setEnabled(_ enabled: Bool, id: String) async {
        if enabled { disabled.remove(id) } else { disabled.insert(id) }
        disabledFile.saveNow(disabled.sorted())
        await reload()
        await LiveFolderManager.shared.migrateFolders()
        dependencies.refresh()
    }

    /// What adding `package` does, together with the exact packages and folder consent shown to the user.
    func plan(for package: LiveFolderPluginPackage) throws -> LiveFolderPluginInstallConfirmation {
        let installed = packages.first { $0.manifest.id == package.manifest.id }
        return try LiveFolderPluginInstallConfirmation(
            installingAt: package.directory,
            installedAt: installed?.directory,
            installedIsBuiltIn: installed.map(isBundled) ?? false,
            folders: try sidebarStore().liveFolderPluginConfigurations()
        )
    }

    func install(_ directory: URL) async throws {
        let package = try LiveFolderPluginPackage(directory: directory)
        guard !packages.contains(where: { $0.manifest.id == package.manifest.id }) else {
            throw LiveFolderPluginError.invalidManifest("A plugin with this ID is already installed")
        }
        try await dependencies.verify(self, package)
        try FileManager.default.createDirectory(at: dependencies.userDirectory, withIntermediateDirectories: true)
        let staging = dependencies.userDirectory.appendingPathComponent(".install-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        try FileManager.default.copyItem(at: directory, to: staging)
        try FileManager.default.moveItem(at: staging, to: dependencies.userDirectory.appendingPathComponent(package.manifest.id, isDirectory: true))
        await reload()
    }

    /// Replaces the installed package only while the packages, folder settings, and saved consent still match the dialog.
    func update(_ directory: URL, confirmed: LiveFolderPluginInstallConfirmation) async throws {
        guard !updateInProgress else {
            throw LiveFolderPluginError.invalidManifest(
                L10n.tr("A plugin update is already in progress. Wait for it to finish, then try again.")
            )
        }
        updateInProgress = true
        defer { updateInProgress = false }

        guard case .update = confirmed.decision else {
            throw LiveFolderPluginError.invalidManifest(L10n.tr("This plugin can no longer be updated. Add the plugin again."))
        }
        guard let confirmedInstalled = confirmed.installed,
              !isBundled(confirmedInstalled),
              confirmedInstalled.directory.deletingLastPathComponent()
                == dependencies.userDirectory.resolvingSymlinksInPath().standardizedFileURL else {
            throw LiveFolderPluginError.invalidManifest(L10n.tr("Only installed user plugins can be updated."))
        }

        let sidebar = try sidebarStore()
        var fresh = try updateConfirmation(
            installingAt: directory,
            installedAt: confirmedInstalled.directory,
            folders: sidebar.liveFolderPluginConfigurations()
        )
        try requireMatchingConfirmation(fresh, confirmed: confirmed)
        try await dependencies.verify(self, fresh.installing)

        // verify runs the package asynchronously. Read both packages and every folder again immediately
        // before the journal and replacement are written.
        let finalFolders = sidebar.liveFolderPluginConfigurations()
        fresh = try updateConfirmation(
            installingAt: directory,
            installedAt: confirmedInstalled.directory,
            folders: finalFolders
        )
        try requireMatchingConfirmation(fresh, confirmed: confirmed)
        guard case .update(let update) = fresh.decision else {
            throw LiveFolderPluginError.invalidManifest(L10n.tr("This plugin can no longer be updated. Add the plugin again."))
        }
        let oldOrigins = try completeOldOrigins(for: update.sessionOrigins, in: finalFolders)

        let id = fresh.installing.manifest.id
        let installedDirectory = confirmedInstalled.directory
        let expectedEnabled = isEnabled(id)
        let operation = LiveFolderPluginUpdateOperation(
            pluginID: id,
            installed: installedDirectory,
            source: directory,
            journalURL: dependencies.updateJournalURL,
            readOrigins: { oldOrigins },
            applyOrigins: { sidebar.applyLiveFolderPluginSessionOrigins($0) },
            saveOrigins: {
                guard sidebar.saveSidebarNow() else {
                    throw LiveFolderPluginError.invalidManifest(L10n.tr("The plugin update couldn’t save its folders."))
                }
            },
            loadNew: { [unowned self] in
                await loadPackages(recoverPendingUpdate: false)
                let expected = try LiveFolderPluginPackage(directory: installedDirectory)
                guard expected.manifest == confirmed.installing.manifest,
                      expected.script == confirmed.installing.script,
                      packages.contains(expected),
                      !expectedEnabled || entries[id]?.package == expected else {
                    throw LiveFolderPluginError.invalidManifest(L10n.tr("The updated plugin couldn’t be loaded."))
                }
                guard folderPlanningState(in: sidebar.liveFolderPluginConfigurations(), matches: finalFolders,
                                          folders: Array(update.sessionOrigins.keys)) else {
                    throw LiveFolderPluginError.invalidManifest(
                        L10n.tr("The plugin or one of its folders changed after confirmation. Add the plugin again.")
                    )
                }
            },
            loadOld: { [unowned self] in
                await loadPackages(recoverPendingUpdate: false)
                guard packages.contains(confirmedInstalled),
                      !expectedEnabled || entries[id]?.package == confirmedInstalled else {
                    throw LiveFolderPluginError.invalidManifest(L10n.tr("The old plugin couldn’t be loaded during recovery."))
                }
            },
            beginReplacement: dependencies.beginReplacement
        )

        suppressPendingUpdateRecovery = true
        defer { suppressPendingUpdateRecovery = false }
        let prepared = try operation.prepare(oldOrigins: oldOrigins)
        try await operation.finish(prepared, newOrigins: update.sessionOrigins)
        dependencies.refresh()
    }

    private func completeOldOrigins(
        for target: [UUID: [String]],
        in folders: [UUID: LiveFolderPluginConfiguration]
    ) throws -> [UUID: [String]] {
        var result: [UUID: [String]] = [:]
        for folder in target.keys {
            guard let configuration = folders[folder] else {
                throw LiveFolderPluginError.invalidManifest(
                    L10n.tr("The plugin or one of its folders changed after confirmation. Add the plugin again.")
                )
            }
            result[folder] = configuration.sessionOrigins
        }
        return result
    }

    private func folderPlanningState(
        in current: [UUID: LiveFolderPluginConfiguration],
        matches expected: [UUID: LiveFolderPluginConfiguration],
        folders: [UUID]
    ) -> Bool {
        folders.allSatisfy { folder in
            guard let current = current[folder], let expected = expected[folder] else { return false }
            return current.id == expected.id
                && current.sessionOrigins == expected.sessionOrigins
                && current.settings == expected.settings
        }
    }

    private func updateConfirmation(
        installingAt: URL,
        installedAt: URL,
        folders: [UUID: LiveFolderPluginConfiguration]
    ) throws -> LiveFolderPluginInstallConfirmation {
        try LiveFolderPluginInstallConfirmation(
            installingAt: installingAt,
            installedAt: installedAt,
            installedIsBuiltIn: false,
            folders: folders
        )
    }

    private func requireMatchingConfirmation(
        _ fresh: LiveFolderPluginInstallConfirmation,
        confirmed: LiveFolderPluginInstallConfirmation
    ) throws {
        if case .folderSetupInvalid = fresh.decision {
            throw LiveFolderPluginError.invalidManifest(
                L10n.tr("One or more current plugin folders have a missing or invalid setup address. Fix or delete those folders, then add the plugin again.")
            )
        }
        guard case .update = fresh.decision else {
            throw LiveFolderPluginError.invalidManifest(L10n.tr("This plugin can no longer be updated. Add the plugin again."))
        }
        guard fresh == confirmed else {
            throw LiveFolderPluginError.invalidManifest(L10n.tr("The plugin or one of its folders changed after confirmation. Add the plugin again."))
        }
    }

    private func sidebarStore() throws -> any LiveFolderPluginSidebar {
        guard let sidebar = dependencies.sidebar() else {
            throw LiveFolderPluginError.invalidManifest(L10n.tr("The plugin update can’t access the current folders."))
        }
        return sidebar
    }

    private func loadEntry(_ package: LiveFolderPluginPackage) async throws -> Entry {
        if !package.isInside(dependencies.builtinDirectory), package.manifest.needsBundledPackage {
            throw LiveFolderPluginError.invalidManifest("Legacy migration metadata and POST requests are reserved for bundled plugins")
        }
        let data = try await invoke(package, method: "describe", input: Data("{}".utf8), origins: [], profile: nil)
        let presentation = try JSONDecoder().decode(LiveFolderPluginPresentation.self, from: data)
        try presentation.validate()
        let iconURL = try package.resource(presentation.icon)
        guard let icon = NSImage(contentsOf: iconURL) else {
            throw LiveFolderPluginError.invalidManifest("Invalid plugin icon")
        }
        icon.isTemplate = true
        return Entry(package: package, presentation: presentation, icon: icon)
    }

    /// The checks every plugin passes before it is added: a manifest Cra accepts, a `describe` answer it can show, an icon.
    private func verify(_ package: LiveFolderPluginPackage) async throws {
        guard !package.manifest.needsBundledPackage else {
            throw LiveFolderPluginError.invalidManifest("Legacy migration metadata and POST requests are reserved for bundled plugins")
        }
        let data = try await invoke(package, method: "describe", input: Data("{}".utf8), origins: [], profile: nil)
        let presentation = try JSONDecoder().decode(LiveFolderPluginPresentation.self, from: data)
        try presentation.validate()
        guard NSImage(contentsOf: try package.resource(presentation.icon)) != nil else {
            throw LiveFolderPluginError.invalidManifest("Invalid plugin icon")
        }
    }

    func remove(_ package: LiveFolderPluginPackage) async throws {
        guard !isBundled(package), package.directory.deletingLastPathComponent() == dependencies.userDirectory.resolvingSymlinksInPath().standardizedFileURL else {
            throw LiveFolderPluginError.invalidManifest("Only installed user plugins can be removed")
        }
        try FileManager.default.trashItem(at: package.directory, resultingItemURL: nil)
        await reload()
    }

    static var directory: URL { AppPaths.supportDir.appendingPathComponent("LiveFolderPlugins", isDirectory: true) }

    func entry(for live: LiveFolderData) -> Entry? {
        if let id = live.plugin?.id { return entries[id] }
        return entries.values.first { $0.package.manifest.legacySource == live.source.rawValue }
    }

    func entry(forCommand id: String) -> Entry? {
        entries.values.first { isEnabled($0.package.manifest.id) && Self.commandID($0) == id }
    }

    static func commandID(_ entry: Entry) -> String {
        entry.package.manifest.legacyCommand ?? "liveFolderPlugin:" + entry.package.manifest.id
    }

    private static var executable: URL {
        Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("CraPluginHost")
    }

    /// Reads both plugin folders again. A call while one runs waits for a second pass that starts
    /// after it, so an install or a toggle never returns before its plugin is (or isn't) loaded.
    func reload() async {
        await reloads.run { [self] in
            reloading = true
            await loadPackages()
            reloading = false
        }
    }

    private func recoverPendingPluginUpdate() async throws {
        let journalURL = dependencies.updateJournalURL
        guard FileManager.default.fileExists(atPath: journalURL.path) else {
            if FileManager.default.fileExists(atPath: dependencies.userDirectory.path) {
                try LiveFolderPluginInstaller.recover(in: dependencies.userDirectory)
            }
            return
        }

        let journal = try JSONDecoder().decode(
            LiveFolderPluginUpdateJournal.self,
            from: Data(contentsOf: journalURL)
        )
        let pluginRoot = dependencies.userDirectory.resolvingSymlinksInPath().standardizedFileURL
        guard journal.installedDirectory.deletingLastPathComponent() == pluginRoot else {
            throw LiveFolderPluginError.invalidManifest(L10n.tr("The pending plugin update has invalid recovery information."))
        }
        let sidebar = try sidebarStore()
        let id = journal.pluginID
        let operation = LiveFolderPluginUpdateOperation(
            pluginID: id,
            installed: journal.installedDirectory,
            source: journal.installedDirectory,
            journalURL: journalURL,
            readOrigins: { journal.oldSessionOrigins },
            applyOrigins: { sidebar.applyLiveFolderPluginSessionOrigins($0) },
            saveOrigins: {
                guard sidebar.saveSidebarNow() else {
                    throw LiveFolderPluginError.invalidManifest(L10n.tr("The plugin update couldn’t restore its folders."))
                }
            },
            loadNew: {},
            loadOld: { [unowned self] in
                await loadPackages(recoverPendingUpdate: false)
                // The old files being back is enough: a plugin that didn't load before the update either shows its
                // own error and can be removed, instead of failing recovery at every launch.
                guard packages.contains(where: { $0.manifest.id == id && $0.directory == journal.installedDirectory }) else {
                    throw LiveFolderPluginError.invalidManifest(L10n.tr("The old plugin couldn’t be loaded during recovery."))
                }
            }
        )
        try await operation.recoverIfNeeded()
    }

    private func loadPackages(recoverPendingUpdate: Bool = true) async {
        var recoveryFailure: String?
        if recoverPendingUpdate && !suppressPendingUpdateRecovery {
            do {
                try await recoverPendingPluginUpdate()
            } catch {
                recoveryFailure = error.localizedDescription
            }
        }
        let builtin = dependencies.builtinDirectory
        // Added plugins wait until the interrupted update is settled. Cra's own don't depend on it.
        let roots = recoveryFailure == nil ? [builtin, dependencies.userDirectory] : [builtin]
        let scanned: (packages: [LiveFolderPluginPackage], errors: [String]) = await Task.detached(priority: .utility) {
            var directories: [URL] = []
            var errors: [String] = []
            for root in roots {
                do {
                    guard FileManager.default.fileExists(atPath: root.path) else { continue }
                    directories += try FileManager.default.contentsOfDirectory(at: root,
                        includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
                        .filter { try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true }
                        .sorted { $0.lastPathComponent < $1.lastPathComponent }
                } catch { errors.append(error.localizedDescription) }
            }
            let catalog = LiveFolderPluginCatalog(directories: directories)
            errors += catalog.failures.map { "\($0.directory.lastPathComponent): \($0.message)" }
            return (catalog.packages, errors)
        }.value
        packages = scanned.packages
        var errors = (recoveryFailure.map { [$0] } ?? []) + scanned.errors
        var loadedEntries: [String: Entry] = [:]
        for package in scanned.packages {
            do {
                guard isEnabled(package.manifest.id) else { continue }
                loadedEntries[package.manifest.id] = try await dependencies.loadEntry(self, package)
            } catch { errors.append("\(package.manifest.id): \(error.localizedDescription)") }
        }
        entries = loadedEntries
        KeyBindingRegistry.shared.setPluginActions(loadedEntries.values.sorted { $0.package.manifest.name < $1.package.manifest.name }.map { entry in
            let manifest = entry.package.manifest
            return KeyAction(id: Self.commandID(entry), name: manifest.command?.title ?? L10n.tr("Add \(manifest.name) Live Folder"),
                             section: .file, shortcuts: [], triggers: manifest.command?.triggers ?? [manifest.name])
        })
        failures = errors
        loaded = true
    }

    func invoke(_ package: LiveFolderPluginPackage, method: String, input: Data,
                origins: [LiveFolderSessionOrigin], profile: String?,
                isCurrent: @escaping @MainActor @Sendable () -> Bool = { true }) async throws -> Data {
        let executable = Self.executable
        let id = package.manifest.id
        let posts = isBundled(package) ? package.manifest.sessionPosts ?? [] : []
        // The helper's pipe and each session request block their thread until the answer comes (up
        // to the 30 s deadline): a queue of their own, not Swift's cooperative pool, which has a
        // thread per core and stalls every other task in Cra while they are all waiting.
        return try await withCheckedThrowingContinuation { continuation in
            Self.queue.async {
                continuation.resume(with: Result {
                    try LiveFolderPluginProcess.invoke(executable: executable, script: package.script, method: method,
                        input: input, origins: origins, posts: posts) { request in
                            try Self.fetch(request, origins: origins, profile: profile, pluginID: id, isCurrent: isCurrent)
                        }
                })
            }
        }
    }

    nonisolated private static let queue = DispatchQueue(label: "cra.live-folder-plugins", qos: .utility, attributes: .concurrent)

    /// CRA_LIVE_FOLDER_DEBUG=1 writes every session response a plugin gets to <data dir>/live-folder-debug/.
    nonisolated private static let debug = ProcessInfo.processInfo.environment["CRA_LIVE_FOLDER_DEBUG"] == "1"

    nonisolated private static func dump(_ method: String, _ request: String, _ response: LiveFolderPluginResponse, pluginID: String) {
        let dir = AppPaths.file("live-folder-debug")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let text = "\(method) \(request)\nstatus \(response.status)\nfinal \(response.url)\n\n\(response.body)"
        let file = dir.appendingPathComponent("\(pluginID)-\(Int(Date().timeIntervalSince1970 * 1000)).txt")
        try? text.write(to: file, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    nonisolated private static func fetch(_ request: LiveFolderPluginRequest,
                                          origins: [LiveFolderSessionOrigin], profile: String?, pluginID: String,
                                          isCurrent: @escaping @MainActor @Sendable () -> Bool) throws -> LiveFolderPluginResponse {
        var address = request.url
        for _ in 0..<10 {
            guard let url = URL(string: address), origins.contains(where: { $0.permits(url) }) else {
                return LiveFolderPluginResponse(status: 401, url: request.url, body: "")
            }
            let pending = PluginSessionResponse()
            let target = address
            DispatchQueue.main.async {
                guard isCurrent(), LiveFolderPluginStore.shared.isEnabled(pluginID),
                      LiveFolderPluginStore.shared.packages.contains(where: { $0.manifest.id == pluginID }) else {
                    pending.resolve(LiveFolderPluginResponse(status: 0, url: target, body: ""))
                    return
                }
                let answer: (Int, String, String, String) -> Void = { status, finalURL, _, body in
                    pending.resolve(LiveFolderPluginResponse(status: status, url: finalURL, body: body))
                }
                if let json = request.json {
                    CraEngineRuntime.postPluginURL(target, json: json, headers: request.headers, profilePath: profile, completion: answer)
                } else {
                    CraEngineRuntime.fetchPluginURL(target, headers: request.headers, profilePath: profile, completion: answer)
                }
            }
            let response = try pending.wait()
            if debug { dump(request.json == nil ? "GET" : "POST", target, response, pluginID: pluginID) }
            if (300..<400).contains(response.status) {
                // What was posted never follows a redirect to an address the manifest didn't name.
                if request.json != nil { return LiveFolderPluginResponse(status: 401, url: request.url, body: "") }
                address = response.url
                continue
            }
            return response
        }
        throw LiveFolderPluginError.executionFailed("Too many session redirects")
    }
}

private final class PluginSessionResponse: @unchecked Sendable {
    private let lock = NSLock()
    private let ready = DispatchSemaphore(value: 0)
    private var response: LiveFolderPluginResponse?

    func resolve(_ value: LiveFolderPluginResponse) {
        lock.lock()
        response = value
        lock.unlock()
        ready.signal()
    }

    func wait() throws -> LiveFolderPluginResponse {
        guard ready.wait(timeout: .now() + 40) == .success else {
            throw LiveFolderPluginError.executionFailed("Session request timed out")
        }
        lock.lock()
        defer { lock.unlock() }
        guard let response else { throw LiveFolderPluginError.executionFailed("Missing session response") }
        return response
    }
}
