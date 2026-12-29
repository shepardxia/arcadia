import AppKit
import Foundation

private let fixtureFolder = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!
private let secondFixtureFolder = UUID(uuidString: "CCCCCCCC-DDDD-EEEE-FFFF-AAAAAAAAAAAA")!

private enum FixtureError: Error {
    case beginFailed
    case confirmationChanged
    case loadFailed
    case rollbackFailed
    case saveFailed
}

@MainActor
private final class TestPluginSidebar: LiveFolderPluginSidebar {
    typealias Origins = [UUID: [String]]

    var configurations: [UUID: LiveFolderPluginConfiguration]
    var failNextSave = false
    var persisted: Origins
    var snapshotCalls = 0
    var mutationAfterSnapshotCall: (call: Int, body: @MainActor () -> Void)?
    let events: TestPluginStoreProbe

    init(configurations: [UUID: LiveFolderPluginConfiguration], events: TestPluginStoreProbe) {
        self.configurations = configurations
        persisted = Dictionary(uniqueKeysWithValues: configurations.map { ($0.key, $0.value.sessionOrigins) })
        self.events = events
    }

    func applyLiveFolderPluginSessionOrigins(_ origins: Origins) {
        events.events.append("apply")
        for (folder, value) in origins { configurations[folder]?.sessionOrigins = value }
    }

    func liveFolderPluginConfigurations() -> [UUID: LiveFolderPluginConfiguration] {
        snapshotCalls += 1
        if let mutation = mutationAfterSnapshotCall, mutation.call == snapshotCalls {
            mutationAfterSnapshotCall = nil
            DispatchQueue.main.async { MainActor.assumeIsolated { mutation.body() } }
        }
        return configurations
    }

    func saveSidebarNow() -> Bool {
        events.events.append("save")
        if failNextSave {
            failNextSave = false
            return false
        }
        persisted = Dictionary(uniqueKeysWithValues: configurations.map { ($0.key, $0.value.sessionOrigins) })
        return true
    }
}

@MainActor
private final class TestPluginVerificationGate {
    private var entered = false
    private var enteredWaiters: [CheckedContinuation<Void, Never>] = []
    private var releaseContinuation: CheckedContinuation<Void, Never>?

    func suspend() async {
        entered = true
        enteredWaiters.forEach { $0.resume() }
        enteredWaiters = []
        await withCheckedContinuation { releaseContinuation = $0 }
    }

    func waitUntilEntered() async {
        if entered { return }
        await withCheckedContinuation { enteredWaiters.append($0) }
    }

    func release() {
        releaseContinuation?.resume()
        releaseContinuation = nil
    }
}

@MainActor
private final class TestPluginStoreProbe {
    var beginCount = 0
    var events: [String] = []
    var failLoadNew = false
    var failLoadOld = false
    var refreshCount = 0
    var refreshSawCommitted = false
    var verificationGate: TestPluginVerificationGate?
}

@MainActor
private final class StoreFixture {
    struct FolderState: Equatable {
        let filters: [String]
        let settings: [String: String]
        let snapshot: LiveFolderPluginSnapshot?
        let state: [String: String]
        let tabs: [String]
    }

    typealias Origins = [UUID: [String]]

    let expectedNewOrigins = ["https://old.example", "https://new.example", "https://folder.example"]
    let incoming: URL
    let installed: URL
    let journalURL: URL
    let oldOrigins: Origins
    let probe: TestPluginStoreProbe
    let root: URL
    let secondIncoming: URL?
    let secondInstalled: URL?
    let sidebar: TestPluginSidebar
    let store: LiveFolderPluginStore
    var tabs: [UUID: [String]]

    private init(disabled: Bool, malformedSecondFolder: Bool, secondPlugin: Bool, installedDirectoryName: String) throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("cra-plugin-store-tests-\(UUID().uuidString)")
        let builtin = root.appendingPathComponent("builtin")
        let user = root.appendingPathComponent("plugins")
        installed = user.appendingPathComponent(installedDirectoryName)
        incoming = root.appendingPathComponent("incoming")
        if secondPlugin {
            secondInstalled = user.appendingPathComponent("second.plugin")
            secondIncoming = root.appendingPathComponent("second-incoming")
        } else {
            secondInstalled = nil
            secondIncoming = nil
        }
        journalURL = user.appendingPathComponent(".plugin-update.json")
        probe = TestPluginStoreProbe()
        try FileManager.default.createDirectory(at: builtin, withIntermediateDirectories: true)
        try Self.writePackage(at: installed, version: "1", origins: ["https://old.example"], script: "old")
        try Self.writePackage(
            at: incoming,
            version: "2",
            origins: ["https://old.example", "https://new.example"],
            script: "new"
        )
        if let secondInstalled, let secondIncoming {
            try Self.writePackage(
                at: secondInstalled,
                id: "second.plugin",
                version: "1",
                origins: ["https://second-old.example"],
                script: "second-old"
            )
            try Self.writePackage(
                at: secondIncoming,
                id: "second.plugin",
                version: "2",
                origins: ["https://second-old.example", "https://second-new.example"],
                script: "second-new"
            )
        }

        var configuration = LiveFolderPluginConfiguration(
            id: "example.plugin",
            settings: ["server": "https://folder.example/path"],
            filters: ["open"],
            state: ["cursor": "next"],
            sessionOrigins: ["https://old.example"]
        )
        configuration.snapshot = LiveFolderPluginSnapshot(items: [], state: ["snapshot": "kept"])
        var configurations = [fixtureFolder: configuration]
        tabs = [fixtureFolder: ["tab-1", "tab-2"]]
        if malformedSecondFolder {
            let second = UUID(uuidString: "BBBBBBBB-CCCC-DDDD-EEEE-FFFFFFFFFFFF")!
            configurations[second] = LiveFolderPluginConfiguration(
                id: "example.plugin",
                settings: ["server": "https://second.example/path"],
                filters: ["review"],
                sessionOrigins: ["https://old.example"]
            )
            tabs[second] = ["tab-3"]
        }
        if secondPlugin {
            configurations[secondFixtureFolder] = LiveFolderPluginConfiguration(
                id: "second.plugin",
                settings: ["server": "https://second-folder.example/path"],
                filters: ["open"],
                sessionOrigins: ["https://second-old.example"]
            )
            tabs[secondFixtureFolder] = ["tab-4"]
        }
        oldOrigins = Dictionary(uniqueKeysWithValues: configurations.map { ($0.key, $0.value.sessionOrigins) })
        sidebar = TestPluginSidebar(configurations: configurations, events: probe)

        let presentation = try JSONDecoder().decode(
            LiveFolderPluginPresentation.self,
            from: Data(#"{"folderTitle":"Example","menuTitle":"Example","icon":"icon.png","filters":[],"statusMessages":{}}"#.utf8)
        )
        let dependencies = LiveFolderPluginStore.Dependencies(
            beginReplacement: { [probe] installed, source in
                probe.beginCount += 1
                probe.events.append("begin")
                return try LiveFolderPluginInstaller.beginReplacing(installed: installed, with: source)
            },
            builtinDirectory: builtin,
            loadEntry: { [probe] _, package in
                probe.events.append("load:\(package.script)")
                if probe.failLoadNew, package.script == "new" { throw FixtureError.loadFailed }
                if probe.failLoadOld, package.script == "old" { throw FixtureError.loadFailed }
                return LiveFolderPluginStore.Entry(
                    package: package,
                    presentation: presentation,
                    icon: NSImage(size: NSSize(width: 16, height: 16))
                )
            },
            refresh: { [probe, journalURL, user, sidebar] in
                probe.refreshCount += 1
                let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: user.path)) ?? []
                probe.refreshSawCommitted = !FileManager.default.fileExists(atPath: journalURL.path)
                    && !leftovers.contains(where: {
                        $0.hasPrefix(".install-") || $0.hasPrefix(".replaced-") || $0.hasPrefix(".replacement-")
                    })
                    && sidebar.persisted[fixtureFolder] == sidebar.configurations[fixtureFolder]?.sessionOrigins
            },
            sidebar: { [sidebar] in sidebar },
            updateJournalURL: journalURL,
            userDirectory: user,
            verify: { [probe] _, package in
                if package.manifest.id == "example.plugin", let gate = probe.verificationGate {
                    await gate.suspend()
                }
            }
        )
        store = LiveFolderPluginStore(
            dependencies: dependencies,
            disabled: disabled ? ["example.plugin"] : []
        )

        if malformedSecondFolder {
            let second = UUID(uuidString: "BBBBBBBB-CCCC-DDDD-EEEE-FFFFFFFFFFFF")!
            sidebar.configurations[second]?.settings = [:]
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    static func make(
        disabled: Bool = false,
        malformedSecondFolder: Bool = false,
        secondPlugin: Bool = false,
        installedDirectoryName: String = "example.plugin"
    ) async throws -> StoreFixture {
        let fixture = try StoreFixture(
            disabled: disabled,
            malformedSecondFolder: malformedSecondFolder,
            secondPlugin: secondPlugin,
            installedDirectoryName: installedDirectoryName
        )
        await fixture.store.reload()
        fixture.probe.events = []
        return fixture
    }

    /// A launch with one plugin of Cra's own beside the added one, and a recovery journal nothing can read.
    static func unreadableJournal() async throws -> StoreFixture {
        let fixture = try StoreFixture(disabled: false, malformedSecondFolder: false, secondPlugin: false, installedDirectoryName: "example.plugin")
        try writePackage(at: fixture.root.appendingPathComponent("builtin/cra.example"), id: "cra.example", version: "1",
                         origins: ["https://builtin.example"], script: "builtin")
        try Data("not a journal".utf8).write(to: fixture.journalURL)
        await fixture.store.reload()
        return fixture
    }

    static func pendingRecovery(oldFailsToLoad: Bool = false) async throws -> StoreFixture {
        let fixture = try StoreFixture(disabled: false, malformedSecondFolder: false, secondPlugin: false, installedDirectoryName: "example.plugin")
        fixture.probe.failLoadOld = oldFailsToLoad
        let replacement = try LiveFolderPluginInstaller.beginReplacing(
            installed: fixture.installed,
            with: fixture.incoming
        )
        fixture.sidebar.applyLiveFolderPluginSessionOrigins([
            fixtureFolder: fixture.expectedNewOrigins,
        ])
        _ = fixture.sidebar.saveSidebarNow()
        let journal = LiveFolderPluginUpdateJournal(
            pluginID: "example.plugin",
            installedDirectory: try LiveFolderPluginPackage(directory: fixture.installed).directory,
            oldSessionOrigins: fixture.oldOrigins
        )
        try JSONEncoder().encode(journal).write(to: fixture.journalURL, options: .atomic)
        guard FileManager.default.fileExists(atPath: replacement.backup.path) else {
            throw FixtureError.beginFailed
        }
        fixture.probe.events = []
        await fixture.store.reload()
        return fixture
    }

    var currentOrigins: Origins {
        Dictionary(uniqueKeysWithValues: sidebar.configurations.map { ($0.key, $0.value.sessionOrigins) })
    }

    var folderStateExceptOrigins: [UUID: FolderState] {
        Dictionary(uniqueKeysWithValues: sidebar.configurations.map { id, configuration in
            (id, FolderState(
                filters: configuration.filters,
                settings: configuration.settings,
                snapshot: configuration.snapshot,
                state: configuration.state,
                tabs: tabs[id] ?? []
            ))
        })
    }

    func confirmation() throws -> LiveFolderPluginInstallConfirmation {
        try store.plan(for: LiveFolderPluginPackage(directory: incoming))
    }

    func installedContents() throws -> String {
        try String(contentsOf: installed.appendingPathComponent("main.js"), encoding: .utf8)
    }

    func update(_ confirmation: LiveFolderPluginInstallConfirmation? = nil) async throws {
        let confirmation = try confirmation ?? self.confirmation()
        try await store.update(incoming, confirmed: confirmation)
    }

    func writeIncomingScript(_ script: String) throws {
        try script.write(to: incoming.appendingPathComponent("main.js"), atomically: true, encoding: .utf8)
    }

    func writeInstalledScript(_ script: String) throws {
        try script.write(to: installed.appendingPathComponent("main.js"), atomically: true, encoding: .utf8)
    }

    private static func writePackage(
        at directory: URL,
        id: String = "example.plugin",
        version: String,
        origins: [String],
        script: String
    ) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let manifest: [String: Any] = [
            "apiVersion": 1,
            "entry": "main.js",
            "id": id,
            "name": "Example",
            "sessionOrigins": origins,
            "sessionSetting": "server",
            "version": version,
        ]
        try JSONSerialization.data(withJSONObject: manifest).write(to: directory.appendingPathComponent("manifest.json"))
        try script.write(to: directory.appendingPathComponent("main.js"), atomically: true, encoding: .utf8)
    }
}

private final class Fixture {
    typealias Origins = [UUID: [String]]

    enum BeginFailure {
        case none
        case cleanupBlocked
        case rollback
    }

    let installed: URL
    let journalURL: URL
    let pluginRoot: URL
    let source: URL
    var blockJournalRemovalOnNextSave = false
    var failLoadNew = false
    var failLoadOld = false
    var failNextSave = false
    private(set) var loadOldCount = 0

    private let beginFailure: BeginFailure
    private let failRollback: Bool
    private let journalDirectory: URL
    private let originsURL: URL
    private var origins: Origins

    lazy var operation = makeOperation()

    init(
        oldOrigins: Origins,
        failRollback: Bool = false,
        beginFailure: BeginFailure = .none
    ) throws {
        pluginRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("cra-plugin-update-tests-\(UUID().uuidString)")
        installed = pluginRoot.appendingPathComponent("installed")
        source = pluginRoot.appendingPathComponent("source")
        journalDirectory = pluginRoot.appendingPathComponent("state")
        journalURL = journalDirectory.appendingPathComponent("update.json")
        originsURL = pluginRoot.appendingPathComponent("origins.json")
        origins = oldOrigins
        self.beginFailure = beginFailure
        self.failRollback = failRollback

        try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: journalDirectory, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: installed.appendingPathComponent("main.js"))
        try Data("new".utf8).write(to: source.appendingPathComponent("main.js"))
        try writeOrigins()
    }

    deinit {
        try? setJournalDirectoryWritable(true)
        try? FileManager.default.removeItem(at: pluginRoot)
    }

    static func interruptedAfterReplacement(oldOrigins: Origins, newOrigins: Origins) throws -> Fixture {
        let fixture = try Fixture(oldOrigins: oldOrigins)
        try fixture.writeJournal(oldOrigins: oldOrigins)
        _ = try LiveFolderPluginInstaller.beginReplacing(installed: fixture.installed, with: fixture.source)
        fixture.origins = newOrigins
        try fixture.writeOrigins()
        return fixture
    }

    static func interruptedAfterJournalRemoval(oldOrigins: Origins, newOrigins: Origins) throws -> Fixture {
        let fixture = try interruptedAfterReplacement(oldOrigins: oldOrigins, newOrigins: newOrigins)
        try FileManager.default.removeItem(at: fixture.journalURL)
        return fixture
    }

    var currentOrigins: Origins { origins }

    func installedContents() throws -> String {
        try String(contentsOf: installed.appendingPathComponent("main.js"), encoding: .utf8)
    }

    func sourceContents() throws -> String {
        try String(contentsOf: source.appendingPathComponent("main.js"), encoding: .utf8)
    }

    func persistedOrigins() throws -> Origins {
        try JSONDecoder().decode(Origins.self, from: Data(contentsOf: originsURL))
    }

    func leftovers() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: pluginRoot.path)
            .filter {
                $0.hasPrefix(".install-")
                    || $0.hasPrefix(".replaced-")
                    || $0.hasPrefix(".replacement-")
            }
            .sorted()
    }

    func removeJournalDirectory() throws {
        try FileManager.default.removeItem(at: journalDirectory)
    }

    func setJournalDirectoryWritable(_ writable: Bool) throws {
        guard FileManager.default.fileExists(atPath: journalDirectory.path) else { return }
        try FileManager.default.setAttributes(
            [.posixPermissions: writable ? 0o700 : 0o500],
            ofItemAtPath: journalDirectory.path
        )
    }

    func writeCorruptJournal() throws {
        try Data("not json".utf8).write(to: journalURL, options: .atomic)
    }

    func writeJournal(
        pluginID: String = "example.plugin",
        installedDirectory: URL? = nil,
        oldOrigins: Origins
    ) throws {
        let journal = LiveFolderPluginUpdateJournal(
            pluginID: pluginID,
            installedDirectory: installedDirectory ?? installed,
            oldSessionOrigins: oldOrigins
        )
        try JSONEncoder().encode(journal).write(to: journalURL, options: .atomic)
    }

    private func makeOperation() -> LiveFolderPluginUpdateOperation {
        let readOrigins: LiveFolderPluginUpdateOperation.ReadOrigins = { [unowned self] in origins }
        let applyOrigins: LiveFolderPluginUpdateOperation.ApplyOrigins = { [unowned self] in origins = $0 }
        let saveOrigins: LiveFolderPluginUpdateOperation.SaveOrigins = { [unowned self] in
            if failNextSave {
                failNextSave = false
                throw FixtureError.saveFailed
            }
            try writeOrigins()
            if blockJournalRemovalOnNextSave {
                blockJournalRemovalOnNextSave = false
                try setJournalDirectoryWritable(false)
            }
        }
        let loadNew: LiveFolderPluginUpdateOperation.Load = { [unowned self] in
            if failLoadNew { throw FixtureError.loadFailed }
        }
        let loadOld: LiveFolderPluginUpdateOperation.Load = { [unowned self] in
            loadOldCount += 1
            if failLoadOld { throw FixtureError.loadFailed }
        }

        switch beginFailure {
        case .cleanupBlocked:
            return operation(
                readOrigins: readOrigins,
                applyOrigins: applyOrigins,
                saveOrigins: saveOrigins,
                loadNew: loadNew,
                loadOld: loadOld,
                beginReplacement: { [unowned self] _, _ in
                    try setJournalDirectoryWritable(false)
                    throw FixtureError.beginFailed
                }
            )
        case .rollback:
            return operation(
                readOrigins: readOrigins,
                applyOrigins: applyOrigins,
                saveOrigins: saveOrigins,
                loadNew: loadNew,
                loadOld: loadOld,
                beginReplacement: { installed, source in
                    var moves = 0
                    return try LiveFolderPluginInstaller.beginReplacing(installed: installed, with: source) { from, to in
                        moves += 1
                        if moves > 1 { throw FixtureError.rollbackFailed }
                        try FileManager.default.moveItem(at: from, to: to)
                    }
                }
            )
        case .none where failRollback:
            return operation(
                readOrigins: readOrigins,
                applyOrigins: applyOrigins,
                saveOrigins: saveOrigins,
                loadNew: loadNew,
                loadOld: loadOld,
                beginReplacement: { installed, source in
                    try LiveFolderPluginInstaller.beginReplacing(installed: installed, with: source) { from, to in
                        if from.lastPathComponent.hasPrefix(".replaced-"),
                           to.standardizedFileURL.path == installed.standardizedFileURL.path
                        {
                            throw FixtureError.rollbackFailed
                        }
                        try FileManager.default.moveItem(at: from, to: to)
                    }
                }
            )
        case .none:
            return operation(
                readOrigins: readOrigins,
                applyOrigins: applyOrigins,
                saveOrigins: saveOrigins,
                loadNew: loadNew,
                loadOld: loadOld
            )
        }
    }

    private func operation(
        readOrigins: @escaping LiveFolderPluginUpdateOperation.ReadOrigins,
        applyOrigins: @escaping LiveFolderPluginUpdateOperation.ApplyOrigins,
        saveOrigins: @escaping LiveFolderPluginUpdateOperation.SaveOrigins,
        loadNew: @escaping LiveFolderPluginUpdateOperation.Load,
        loadOld: @escaping LiveFolderPluginUpdateOperation.Load,
        beginReplacement: LiveFolderPluginUpdateOperation.BeginReplacement? = nil
    ) -> LiveFolderPluginUpdateOperation {
        if let beginReplacement {
            return LiveFolderPluginUpdateOperation(
                pluginID: "example.plugin",
                installed: installed,
                source: source,
                journalURL: journalURL,
                readOrigins: readOrigins,
                applyOrigins: applyOrigins,
                saveOrigins: saveOrigins,
                loadNew: loadNew,
                loadOld: loadOld,
                beginReplacement: beginReplacement
            )
        }
        return LiveFolderPluginUpdateOperation(
            pluginID: "example.plugin",
            installed: installed,
            source: source,
            journalURL: journalURL,
            readOrigins: readOrigins,
            applyOrigins: applyOrigins,
            saveOrigins: saveOrigins,
            loadNew: loadNew,
            loadOld: loadOld
        )
    }

    private func writeOrigins() throws {
        try JSONEncoder().encode(origins).write(to: originsURL, options: .atomic)
    }
}

@main
@MainActor
private enum LiveFolderPluginUpdateTests {
    typealias Origins = Fixture.Origins
    typealias Test = () async throws -> Void

    private static let oldOrigins = [fixtureFolder: ["https://a.example"]]
    private static let newOrigins = [fixtureFolder: ["https://b.example"]]
    private static var failures = 0

    static func main() async {
        let tests: [(String, Test)] = [
            ("confirmation-installed-script", changingTheInstalledScriptAfterConfirmationRefusesBeforeReplacement),
            ("confirmation-incoming-script", changingTheIncomingScriptAfterConfirmationRefusesBeforeReplacement),
            ("confirmation-folder-settings", changingFolderSettingsAfterConfirmationRefusesBeforeReplacement),
            ("confirmation-saved-consent", changingSavedConsentAfterConfirmationRefusesBeforeReplacement),
            ("store-preserves-folder-state", storeUpdatePreservesSettingsFiltersSnapshotsAndTabs),
            ("store-rejects-malformed-folder", storeUpdateRejectsOneMalformedFolderBeforeMovingFiles),
            ("store-rejects-disappeared-folder", disappearedFolderRefusesBeforeMovingFiles),
            ("store-preserves-disabled-state", disabledPluginStaysDisabledAfterUpdate),
            ("store-load-failure-rollback", loadedPackageFailureRollsBackTheStoreState),
            ("store-save-failure-rollback", saveFailureRollsBackTheProductionStoreState),
            ("store-pending-recovery", aPendingJournalRecoversBeforeTheNormalScan),
            ("store-recovery-no-recursion", recoveryReloadDoesNotRecurse),
            ("store-failed-recovery-keeps-built-ins", aFailedRecoveryKeepsCrasOwnPlugins),
            ("store-recovery-of-a-broken-plugin", recoveryEndsWhenTheOldPluginWasAlreadyBroken),
            ("store-refresh-after-commit", refreshRunsOnlyAfterCommit),
            ("store-serializes-concurrent-updates", concurrentUpdatesAreRejectedBeforeVerification),
            ("store-suspension-boundary", changeAtFormerRunSuspensionDoesNotApplyAStalePlan),
            ("store-updates-the-loaded-directory", storeUpdatesTheDirectoryThePluginWasLoadedFrom),
            ("success", successfulUpdateCommitsFilesAndOrigins),
            ("load-new-failure", loadFailureRestoresFilesAndOrigins),
            ("save-failure", saveFailureRestoresFilesAndOrigins),
            ("rollback-failure", rollbackFailureKeepsRecoveryFilesAndNamesTheirLocation),
            ("startup-recovery", aJournalLeftBeforeCommitRestoresFilesAndOrigins),
            ("committed-marker-recovery", aMarkerLeftAfterJournalRemovalCommitsTheNewFiles),
            ("rollback-load-old-failure", rollbackLoadOldFailureRetainsJournalAndOrigins),
            ("startup-load-old-failure", startupRecoveryLoadOldFailureRetainsJournalForRetry),
            ("journal-write-failure", journalWriteFailureDoesNotTouchState),
            ("journal-removal-failure", journalRemovalFailureRollsBackAndRetainsJournal),
            ("corrupt-journal", corruptJournalDoesNotTouchState),
            ("mismatched-plugin-id", mismatchedPluginIDDoesNotTouchState),
            ("mismatched-installed-path", mismatchedInstalledPathDoesNotTouchState),
            ("begin-replacement-failure", beginReplacementFailureRemovesJournalAndLocalizesRecoveryError),
            ("begin-cleanup-failure", beginReplacementCleanupFailureReportsJournal),
        ]
        let requested = Set(CommandLine.arguments.dropFirst())
        if !requested.isEmpty {
            let known = Set(tests.map(\.0))
            for unknown in requested.subtracting(known).sorted() {
                failures += 1
                fputs("FAIL: unknown test \(unknown)\n", stderr)
            }
        }
        for (name, test) in tests where requested.isEmpty || requested.contains(name) {
            await run(name, test)
        }
        guard failures == 0 else { exit(1) }
        print("PASS: LiveFolderPluginUpdateTests")
    }

    private static func run(_ name: String, _ test: Test) async {
        do {
            try await test()
        } catch {
            failures += 1
            fputs("FAIL: \(name): \(error)\n", stderr)
        }
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard !condition() else { return }
        failures += 1
        fputs("FAIL: \(message)\n", stderr)
    }

    private static func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String) {
        expect(actual == expected, "\(message): got \(actual), expected \(expected)")
    }

    private static func expectError(_ operation: () async throws -> Void) async -> any Error {
        do {
            try await operation()
            expect(false, "expected an error")
            return FixtureError.loadFailed
        } catch {
            return error
        }
    }

    private static func expectThrows(_ operation: () async throws -> Void) async {
        _ = await expectError(operation)
    }

    private static func assertOrigins(_ fixture: Fixture, _ expected: Origins, _ context: String) throws {
        expectEqual(fixture.currentOrigins, expected, "in-memory origins \(context)")
        expectEqual(try fixture.persistedOrigins(), expected, "persisted origins \(context)")
    }

    private static func assertPackagesUnchanged(_ fixture: Fixture, _ context: String) throws {
        expectEqual(try fixture.installedContents(), "old", "installed package \(context)")
        expectEqual(try fixture.sourceContents(), "new", "source package \(context)")
    }

    private static func assertFullyClean(_ fixture: Fixture) throws {
        expectEqual(try fixture.leftovers(), [], "replacement files")
        expect(!FileManager.default.fileExists(atPath: fixture.journalURL.path), "journal remains")
    }

    private static func assertLocalizedRecoveryError(_ error: any Error, at expectedURL: URL) {
        guard let updateError = error as? LiveFolderPluginUpdateError else {
            expect(false, "expected LiveFolderPluginUpdateError, got \(type(of: error))")
            return
        }
        switch updateError {
        case .cleanupFailed(_, _, let recoveryURL),
             .recoveryFailed(_, _, let recoveryURL):
            expectEqual(recoveryURL.standardizedFileURL.path, expectedURL.standardizedFileURL.path, "recovery URL")
        }
        expect(L10nPseudo.isPseudo(error.localizedDescription), "recovery error bypasses localization")
        expect(error.localizedDescription.contains(expectedURL.path), "error omits recovery location")
    }

    private static func withPseudoLocalization(_ operation: () async throws -> Void) async rethrows {
        L10n.install(L10nCatalog(language: L10nCatalog.pseudoLanguage, strings: [:]))
        defer { L10n.install(.english) }
        try await operation()
    }

    private static func changingTheInstalledScriptAfterConfirmationRefusesBeforeReplacement() async throws {
        let fixture = try await StoreFixture.make()
        let confirmation = try fixture.confirmation()
        try fixture.writeInstalledScript("changed")
        await expectThrows { try await fixture.update(confirmation) }
        expectEqual(try fixture.installedContents(), "changed", "installed package after changed installed script")
        expectEqual(fixture.currentOrigins, fixture.oldOrigins, "origins after changed installed script")
        expect(!FileManager.default.fileExists(atPath: fixture.journalURL.path), "journal after changed installed script")
    }

    private static func changingTheIncomingScriptAfterConfirmationRefusesBeforeReplacement() async throws {
        let fixture = try await StoreFixture.make()
        let confirmation = try fixture.confirmation()
        try fixture.writeIncomingScript("changed")
        await expectThrows { try await fixture.update(confirmation) }
        expectEqual(try fixture.installedContents(), "old", "installed package after changed incoming script")
        expect(!FileManager.default.fileExists(atPath: fixture.journalURL.path), "journal after changed incoming script")
    }

    private static func changingFolderSettingsAfterConfirmationRefusesBeforeReplacement() async throws {
        let fixture = try await StoreFixture.make()
        let confirmation = try fixture.confirmation()
        fixture.sidebar.configurations[fixtureFolder]?.settings = ["server": "https://changed.example"]
        await expectThrows { try await fixture.update(confirmation) }
        expectEqual(try fixture.installedContents(), "old", "installed package after changed folder settings")
        expect(!FileManager.default.fileExists(atPath: fixture.journalURL.path), "journal after changed folder settings")
    }

    private static func changingSavedConsentAfterConfirmationRefusesBeforeReplacement() async throws {
        let fixture = try await StoreFixture.make()
        let confirmation = try fixture.confirmation()
        fixture.sidebar.configurations[fixtureFolder]?.sessionOrigins = ["https://changed.example"]
        await expectThrows { try await fixture.update(confirmation) }
        expectEqual(try fixture.installedContents(), "old", "installed package after changed saved consent")
        expect(!FileManager.default.fileExists(atPath: fixture.journalURL.path), "journal after changed saved consent")
    }

    private static func storeUpdatesTheDirectoryThePluginWasLoadedFrom() async throws {
        let fixture = try await StoreFixture.make(installedDirectoryName: "example-plugin-renamed")
        try await fixture.update()
        expectEqual(try fixture.installedContents(), "new", "the loaded directory holds the new version")
        let pluginRoot = fixture.installed.deletingLastPathComponent()
        let byID = pluginRoot.appendingPathComponent("example.plugin")
        expect(!FileManager.default.fileExists(atPath: byID.path), "no second copy is made under the plugin's id")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: pluginRoot.path)
            .filter { $0.hasPrefix(".install-") || $0.hasPrefix(".replaced-") || $0.hasPrefix(".replacement-") }
        expectEqual(leftovers, [], "no working copies are left")
        expectEqual(fixture.sidebar.configurations[fixtureFolder]?.sessionOrigins, fixture.expectedNewOrigins, "the folder gets the new sites")
    }

    private static func storeUpdatePreservesSettingsFiltersSnapshotsAndTabs() async throws {
        let fixture = try await StoreFixture.make()
        let before = fixture.folderStateExceptOrigins
        try await fixture.update()
        expectEqual(fixture.folderStateExceptOrigins, before, "folder state after update")
        expectEqual(fixture.currentOrigins[fixtureFolder], fixture.expectedNewOrigins, "folder origins after update")
        expect(fixture.store.packages.contains(where: { $0.script == "new" }), "new package was not published")
        expect(fixture.store.entries["example.plugin"]?.package.script == "new", "enabled entry was not published")
    }

    private static func storeUpdateRejectsOneMalformedFolderBeforeMovingFiles() async throws {
        let fixture = try await StoreFixture.make(malformedSecondFolder: true)
        await expectThrows { try await fixture.update() }
        expectEqual(try fixture.installedContents(), "old", "installed package after malformed folder")
        expectEqual(fixture.currentOrigins, fixture.oldOrigins, "origins after malformed folder")
        expectEqual(fixture.probe.beginCount, 0, "replacement began for malformed folder")
        expect(!FileManager.default.fileExists(atPath: fixture.journalURL.path), "journal after malformed folder")
    }

    private static func disappearedFolderRefusesBeforeMovingFiles() async throws {
        let fixture = try await StoreFixture.make()
        let confirmation = try fixture.confirmation()
        fixture.sidebar.configurations[fixtureFolder] = nil

        await expectThrows { try await fixture.update(confirmation) }

        expectEqual(try fixture.installedContents(), "old", "installed package after folder disappearance")
        expectEqual(fixture.probe.beginCount, 0, "replacement began after folder disappearance")
        expect(!FileManager.default.fileExists(atPath: fixture.journalURL.path), "journal after folder disappearance")
    }

    private static func disabledPluginStaysDisabledAfterUpdate() async throws {
        let fixture = try await StoreFixture.make(disabled: true)
        try await fixture.update()
        expect(!fixture.store.isEnabled("example.plugin"), "disabled plugin was enabled")
        expectEqual(try fixture.installedContents(), "new", "installed package after disabled update")
        expect(fixture.store.packages.contains(where: { $0.script == "new" }), "disabled package was not published")
        expect(fixture.store.entries["example.plugin"] == nil, "disabled entry was published")
    }

    private static func loadedPackageFailureRollsBackTheStoreState() async throws {
        let fixture = try await StoreFixture.make()
        fixture.probe.failLoadNew = true
        await expectThrows { try await fixture.update() }
        expectEqual(try fixture.installedContents(), "old", "installed package after load failure")
        expectEqual(fixture.currentOrigins, fixture.oldOrigins, "origins after load failure")
        expectEqual(fixture.sidebar.persisted, fixture.oldOrigins, "persisted origins after load failure")
    }

    private static func saveFailureRollsBackTheProductionStoreState() async throws {
        let fixture = try await StoreFixture.make()
        fixture.sidebar.failNextSave = true
        await expectThrows { try await fixture.update() }
        expectEqual(try fixture.installedContents(), "old", "installed package after store save failure")
        expectEqual(fixture.currentOrigins, fixture.oldOrigins, "origins after store save failure")
        expectEqual(fixture.sidebar.persisted, fixture.oldOrigins, "persisted origins after store save failure")
    }

    private static func aPendingJournalRecoversBeforeTheNormalScan() async throws {
        let fixture = try await StoreFixture.pendingRecovery()
        expectEqual(try fixture.installedContents(), "old", "installed package after store startup recovery")
        expectEqual(fixture.currentOrigins, fixture.oldOrigins, "origins after store startup recovery")
        expectEqual(fixture.sidebar.persisted, fixture.oldOrigins, "persisted origins after store startup recovery")
        expect(!FileManager.default.fileExists(atPath: fixture.journalURL.path), "journal after store startup recovery")
        guard let save = fixture.probe.events.firstIndex(of: "save"),
              let load = fixture.probe.events.firstIndex(where: { $0.hasPrefix("load:") }) else {
            expect(false, "store recovery events were incomplete")
            return
        }
        expect(save < load, "normal scan loaded a package before recovery saved old origins")
    }

    private static func recoveryReloadDoesNotRecurse() async throws {
        let fixture = try await StoreFixture.pendingRecovery()
        let loads = fixture.probe.events.filter { $0.hasPrefix("load:") }
        expectEqual(loads, ["load:old", "load:old"], "recovery scan count")
    }

    private static func aFailedRecoveryKeepsCrasOwnPlugins() async throws {
        let fixture = try await StoreFixture.unreadableJournal()
        expectEqual(fixture.store.packages.map(\.manifest.id), ["cra.example"], "packages after a failed recovery")
        expectEqual(Array(fixture.store.entries.keys), ["cra.example"], "loaded plugins after a failed recovery")
        expectEqual(fixture.store.failures.count, 1, "failures shown after a failed recovery")
        expectEqual(try fixture.installedContents(), "old", "installed package after a failed recovery")
    }

    /// Recovery is done once the old files and sites are back. A plugin that didn't load before the update either is
    /// listed with its error, where Remove… reaches it, and doesn't hold recovery up at every launch.
    private static func recoveryEndsWhenTheOldPluginWasAlreadyBroken() async throws {
        let fixture = try await StoreFixture.pendingRecovery(oldFailsToLoad: true)
        expectEqual(try fixture.installedContents(), "old", "installed package after recovering a broken plugin")
        expectEqual(fixture.sidebar.persisted, fixture.oldOrigins, "persisted origins after recovering a broken plugin")
        expect(!FileManager.default.fileExists(atPath: fixture.journalURL.path), "journal after recovering a broken plugin")
        expectEqual(fixture.store.packages.map(\.manifest.id), ["example.plugin"], "packages after recovering a broken plugin")
        expectEqual(fixture.store.failures.count, 1, "failures shown after recovering a broken plugin")
    }

    private static func refreshRunsOnlyAfterCommit() async throws {
        let fixture = try await StoreFixture.make()
        try await fixture.update()
        expectEqual(fixture.probe.refreshCount, 1, "refresh count")
        expect(fixture.probe.refreshSawCommitted, "refresh ran before the update committed")
    }

    private static func concurrentUpdatesAreRejectedBeforeVerification() async throws {
        let fixture = try await StoreFixture.make(secondPlugin: true)
        guard let secondIncoming = fixture.secondIncoming,
              let secondInstalled = fixture.secondInstalled else {
            expect(false, "second plugin fixture is missing")
            return
        }
        let firstConfirmation = try fixture.confirmation()
        let secondConfirmation = try fixture.store.plan(for: LiveFolderPluginPackage(directory: secondIncoming))
        let gate = TestPluginVerificationGate()
        fixture.probe.verificationGate = gate
        let firstUpdate = Task { try await fixture.update(firstConfirmation) }
        await gate.waitUntilEntered()
        defer { gate.release() }

        await withPseudoLocalization {
            let error = await expectError {
                try await fixture.store.update(secondIncoming, confirmed: secondConfirmation)
            }
            expectEqual(
                error.localizedDescription,
                L10n.tr("A plugin update is already in progress. Wait for it to finish, then try again."),
                "concurrent update error"
            )
        }
        expectEqual(fixture.probe.beginCount, 0, "replacement count while first update is verifying")
        expect(!FileManager.default.fileExists(atPath: fixture.journalURL.path),
               "journal was created while first update was verifying")
        expectEqual(
            try String(contentsOf: secondInstalled.appendingPathComponent("main.js"), encoding: .utf8),
            "second-old",
            "second package while first update is verifying"
        )

        gate.release()
        try await firstUpdate.value
        expectEqual(try fixture.installedContents(), "new", "first package after serialized update")
        expectEqual(
            try String(contentsOf: secondInstalled.appendingPathComponent("main.js"), encoding: .utf8),
            "second-old",
            "second package after serialized update"
        )
        expectEqual(fixture.currentOrigins[fixtureFolder], fixture.expectedNewOrigins,
                    "first origins after serialized update")
        expectEqual(fixture.currentOrigins[secondFixtureFolder], ["https://second-old.example"],
                    "second origins after serialized update")
        expectEqual(fixture.probe.refreshCount, 1, "refresh count after serialized update")
        expect(fixture.probe.refreshSawCommitted, "first update did not refresh after commit")
    }

    private static func changeAtFormerRunSuspensionDoesNotApplyAStalePlan() async throws {
        let fixture = try await StoreFixture.make()
        let confirmation = try fixture.confirmation()
        fixture.sidebar.mutationAfterSnapshotCall = (call: fixture.sidebar.snapshotCalls + 2, body: {
            fixture.sidebar.configurations[fixtureFolder]?.settings = ["server": "https://changed.example"]
        })

        await expectThrows { try await fixture.update(confirmation) }

        expectEqual(try fixture.installedContents(), "old", "installed package after suspension-boundary change")
        expect(!FileManager.default.fileExists(atPath: fixture.journalURL.path), "journal after suspension-boundary change")
        expectEqual(fixture.sidebar.configurations[fixtureFolder]?.settings,
                    ["server": "https://changed.example"], "changed folder settings")
    }

    private static func successfulUpdateCommitsFilesAndOrigins() async throws {
        let fixture = try Fixture(oldOrigins: oldOrigins)
        try await fixture.operation.run(newOrigins: newOrigins)
        expectEqual(try fixture.installedContents(), "new", "installed package after success")
        expectEqual(try fixture.sourceContents(), "new", "source package after success")
        try assertOrigins(fixture, newOrigins, "after success")
        try assertFullyClean(fixture)
    }

    private static func loadFailureRestoresFilesAndOrigins() async throws {
        let fixture = try Fixture(oldOrigins: oldOrigins)
        fixture.failLoadNew = true
        await expectThrows { try await fixture.operation.run(newOrigins: newOrigins) }
        try assertPackagesUnchanged(fixture, "after load failure")
        try assertOrigins(fixture, oldOrigins, "after load failure")
        expectEqual(fixture.loadOldCount, 1, "old package reload count after load failure")
        try assertFullyClean(fixture)
    }

    private static func saveFailureRestoresFilesAndOrigins() async throws {
        let fixture = try Fixture(oldOrigins: oldOrigins)
        fixture.failNextSave = true
        await expectThrows { try await fixture.operation.run(newOrigins: newOrigins) }
        try assertPackagesUnchanged(fixture, "after save failure")
        try assertOrigins(fixture, oldOrigins, "after save failure")
        expectEqual(fixture.loadOldCount, 1, "old package reload count after save failure")
        try assertFullyClean(fixture)
    }

    private static func rollbackFailureKeepsRecoveryFilesAndNamesTheirLocation() async throws {
        let fixture = try Fixture(oldOrigins: oldOrigins, failRollback: true)
        fixture.failLoadNew = true
        try await withPseudoLocalization {
            let error = await expectError { try await fixture.operation.run(newOrigins: newOrigins) }
            let leftovers = try fixture.leftovers()
            guard let backup = leftovers.first(where: { $0.hasPrefix(".replaced-") }) else {
                expect(false, "backup is missing")
                return
            }
            assertLocalizedRecoveryError(error, at: fixture.pluginRoot.appendingPathComponent(backup))
            expectEqual(leftovers.filter { $0.hasPrefix(".replacement-") }.count, 1, "marker count")
            expectEqual(leftovers.filter { $0.hasPrefix(".install-") }.count, 0, "staging count")
            expect(FileManager.default.fileExists(atPath: fixture.journalURL.path), "journal was removed")
            try assertOrigins(fixture, oldOrigins, "after rollback failure")
        }
    }

    private static func aJournalLeftBeforeCommitRestoresFilesAndOrigins() async throws {
        let fixture = try Fixture.interruptedAfterReplacement(oldOrigins: oldOrigins, newOrigins: newOrigins)
        try await fixture.operation.recoverIfNeeded()
        try assertPackagesUnchanged(fixture, "after startup recovery")
        try assertOrigins(fixture, oldOrigins, "after startup recovery")
        expectEqual(fixture.loadOldCount, 1, "old package reload count after recovery")
        try assertFullyClean(fixture)
    }

    private static func aMarkerLeftAfterJournalRemovalCommitsTheNewFiles() async throws {
        let fixture = try Fixture.interruptedAfterJournalRemoval(oldOrigins: oldOrigins, newOrigins: newOrigins)
        try await fixture.operation.recoverIfNeeded()
        expectEqual(try fixture.installedContents(), "new", "installed package after commit recovery")
        expectEqual(try fixture.sourceContents(), "new", "source package after commit recovery")
        try assertOrigins(fixture, newOrigins, "after commit recovery")
        expectEqual(fixture.loadOldCount, 0, "old package reload count after commit recovery")
        try assertFullyClean(fixture)
    }

    private static func rollbackLoadOldFailureRetainsJournalAndOrigins() async throws {
        let fixture = try Fixture(oldOrigins: oldOrigins)
        fixture.failLoadNew = true
        fixture.failLoadOld = true
        await withPseudoLocalization {
            let error = await expectError { try await fixture.operation.run(newOrigins: newOrigins) }
            assertLocalizedRecoveryError(error, at: fixture.journalURL)
        }
        try assertPackagesUnchanged(fixture, "after rollback old-load failure")
        try assertOrigins(fixture, oldOrigins, "after rollback old-load failure")
        expect(FileManager.default.fileExists(atPath: fixture.journalURL.path), "journal was removed after old-load failure")
        expectEqual(try fixture.leftovers(), [], "replacement files after old-load failure")
    }

    private static func startupRecoveryLoadOldFailureRetainsJournalForRetry() async throws {
        let fixture = try Fixture.interruptedAfterReplacement(oldOrigins: oldOrigins, newOrigins: newOrigins)
        fixture.failLoadOld = true
        await expectThrows { try await fixture.operation.recoverIfNeeded() }
        try assertPackagesUnchanged(fixture, "after startup old-load failure")
        try assertOrigins(fixture, oldOrigins, "after startup old-load failure")
        expect(FileManager.default.fileExists(atPath: fixture.journalURL.path), "journal was removed after startup old-load failure")
        expectEqual(try fixture.leftovers(), [], "replacement files after startup old-load failure")

        fixture.failLoadOld = false
        try await fixture.operation.recoverIfNeeded()
        try assertPackagesUnchanged(fixture, "after startup retry")
        try assertOrigins(fixture, oldOrigins, "after startup retry")
        try assertFullyClean(fixture)
    }

    private static func journalWriteFailureDoesNotTouchState() async throws {
        let fixture = try Fixture(oldOrigins: oldOrigins)
        try fixture.removeJournalDirectory()
        let error = await expectError { try await fixture.operation.run(newOrigins: newOrigins) }
        expect(!(error is LiveFolderPluginUpdateError), "journal creation failure claimed recovery artifacts")
        try assertPackagesUnchanged(fixture, "after journal write failure")
        try assertOrigins(fixture, oldOrigins, "after journal write failure")
        expect(!FileManager.default.fileExists(atPath: fixture.journalURL.path), "journal artifact exists")
        expectEqual(try fixture.leftovers(), [], "replacement files after journal write failure")
    }

    private static func journalRemovalFailureRollsBackAndRetainsJournal() async throws {
        let fixture = try Fixture(oldOrigins: oldOrigins)
        fixture.blockJournalRemovalOnNextSave = true
        await withPseudoLocalization {
            let error = await expectError { try await fixture.operation.run(newOrigins: newOrigins) }
            assertLocalizedRecoveryError(error, at: fixture.journalURL)
        }
        try assertPackagesUnchanged(fixture, "after journal removal failure")
        try assertOrigins(fixture, oldOrigins, "after journal removal failure")
        expect(FileManager.default.fileExists(atPath: fixture.journalURL.path), "journal disappeared after removal failure")
        expectEqual(try fixture.leftovers(), [], "replacement files after journal removal failure")
        try fixture.setJournalDirectoryWritable(true)
    }

    private static func corruptJournalDoesNotTouchState() async throws {
        let fixture = try Fixture(oldOrigins: oldOrigins)
        try fixture.writeCorruptJournal()
        await expectThrows { try await fixture.operation.recoverIfNeeded() }
        try assertPackagesUnchanged(fixture, "after corrupt journal")
        try assertOrigins(fixture, oldOrigins, "after corrupt journal")
        expect(FileManager.default.fileExists(atPath: fixture.journalURL.path), "corrupt journal was removed")
        expectEqual(try fixture.leftovers(), [], "replacement files after corrupt journal")
    }

    private static func mismatchedPluginIDDoesNotTouchState() async throws {
        let fixture = try Fixture(oldOrigins: oldOrigins)
        try fixture.writeJournal(pluginID: "other.plugin", oldOrigins: newOrigins)
        await expectThrows { try await fixture.operation.recoverIfNeeded() }
        try assertPackagesUnchanged(fixture, "after plugin ID mismatch")
        try assertOrigins(fixture, oldOrigins, "after plugin ID mismatch")
        expect(FileManager.default.fileExists(atPath: fixture.journalURL.path), "mismatched journal was removed")
        expectEqual(try fixture.leftovers(), [], "replacement files after plugin ID mismatch")
    }

    private static func mismatchedInstalledPathDoesNotTouchState() async throws {
        let fixture = try Fixture(oldOrigins: oldOrigins)
        let other = fixture.pluginRoot.appendingPathComponent("other-installed")
        try fixture.writeJournal(installedDirectory: other, oldOrigins: newOrigins)
        await expectThrows { try await fixture.operation.recoverIfNeeded() }
        try assertPackagesUnchanged(fixture, "after installed path mismatch")
        try assertOrigins(fixture, oldOrigins, "after installed path mismatch")
        expect(!FileManager.default.fileExists(atPath: other.path), "mismatched installed path was touched")
        expect(FileManager.default.fileExists(atPath: fixture.journalURL.path), "mismatched journal was removed")
        expectEqual(try fixture.leftovers(), [], "replacement files after installed path mismatch")
    }

    private static func beginReplacementFailureRemovesJournalAndLocalizesRecoveryError() async throws {
        let fixture = try Fixture(oldOrigins: oldOrigins, beginFailure: .rollback)
        try await withPseudoLocalization {
            let error = await expectError { try await fixture.operation.run(newOrigins: newOrigins) }
            let leftovers = try fixture.leftovers()
            guard let backup = leftovers.first(where: { $0.hasPrefix(".replaced-") }) else {
                expect(false, "begin failure backup is missing")
                return
            }
            assertLocalizedRecoveryError(error, at: fixture.pluginRoot.appendingPathComponent(backup))
            expect(!FileManager.default.fileExists(atPath: fixture.journalURL.path), "journal remains after begin failure")
        }
        try assertOrigins(fixture, oldOrigins, "after begin failure")
    }

    private static func beginReplacementCleanupFailureReportsJournal() async throws {
        let fixture = try Fixture(oldOrigins: oldOrigins, beginFailure: .cleanupBlocked)
        await withPseudoLocalization {
            let error = await expectError { try await fixture.operation.run(newOrigins: newOrigins) }
            assertLocalizedRecoveryError(error, at: fixture.journalURL)
        }
        try assertPackagesUnchanged(fixture, "after begin cleanup failure")
        try assertOrigins(fixture, oldOrigins, "after begin cleanup failure")
        expect(FileManager.default.fileExists(atPath: fixture.journalURL.path), "journal does not remain after cleanup failure")
        expectEqual(try fixture.leftovers(), [], "replacement files after begin cleanup failure")
        try fixture.setJournalDirectoryWritable(true)
    }
}
