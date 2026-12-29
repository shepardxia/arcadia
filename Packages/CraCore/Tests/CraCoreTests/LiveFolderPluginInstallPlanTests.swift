import CraCore
import Foundation
import Testing

/// A manifest with only the fields an update decision reads. Shared with the other plugin-update tests.
func manifest(id: String = "example", version: String, origins: [String] = [], setting: String? = nil) -> LiveFolderPluginManifest {
    var object: [String: Any] = ["id": id, "name": "Example", "version": version, "apiVersion": 1, "entry": "main.js",
                                 "sessionOrigins": origins]
    object["sessionSetting"] = setting
    return try! JSONDecoder().decode(LiveFolderPluginManifest.self, from: JSONSerialization.data(withJSONObject: object))
}

struct LiveFolderPluginInstallPlanTests {
    @Test(arguments: [
        ("1", "1", ComparisonResult.orderedSame), ("1.2", "1.2.0", .orderedSame), ("1.10", "1.9", .orderedDescending),
        ("1.0.1", "1.1", .orderedAscending), ("2", "10", .orderedAscending), ("0.9.9", "1", .orderedAscending),
    ])
    func comparesVersionsAsNumbers(a: String, b: String, expected: ComparisonResult) {
        #expect(LiveFolderPluginInstallPlan.compareVersions(a, b) == expected)
    }

    @Test(arguments: ["", "1.", ".1", "1..2", "01", "1.02", "1.0-beta", "v1", "1.a", " 1"])
    func refusesToCompareOtherVersionForms(version: String) {
        #expect(LiveFolderPluginInstallPlan.compareVersions(version, "1") == nil)
        #expect(LiveFolderPluginInstallPlan.compareVersions("1", version) == nil)
    }

    @Test func plansEachCase() {
        let old = manifest(version: "1.0.0", origins: ["https://github.com"])
        #expect(LiveFolderPluginInstallPlan(installing: old, installed: nil, installedIsBuiltIn: false) == .install)
        let unchangedOrigins = manifest(version: "1.1.0", origins: ["https://github.com"])
        #expect(LiveFolderPluginInstallPlan(installing: unchangedOrigins, installed: old, installedIsBuiltIn: false)
            == .update(LiveFolderPluginUpdate(addedOrigins: [], sessionOrigins: [:], installedManifest: old,
                                              installingManifest: unchangedOrigins)))
        let addedOrigin = manifest(version: "1.1.0", origins: ["https://github.com:443", "https://api.github.com"])
        #expect(LiveFolderPluginInstallPlan(installing: addedOrigin, installed: old, installedIsBuiltIn: false)
            == .update(LiveFolderPluginUpdate(addedOrigins: ["https://api.github.com"], sessionOrigins: [:],
                                              installedManifest: old, installingManifest: addedOrigin)))
        let removedOrigin = manifest(version: "1.1.0", origins: [])
        #expect(LiveFolderPluginInstallPlan(installing: removedOrigin, installed: old, installedIsBuiltIn: false)
            == .update(LiveFolderPluginUpdate(addedOrigins: [], sessionOrigins: [:], installedManifest: old,
                                              installingManifest: removedOrigin)))
        #expect(LiveFolderPluginInstallPlan(installing: manifest(version: "2"), installed: old, installedIsBuiltIn: true) == .builtIn)
        #expect(LiveFolderPluginInstallPlan(installing: manifest(version: "1.0"), installed: old, installedIsBuiltIn: false) == .sameVersion)
        #expect(LiveFolderPluginInstallPlan(installing: manifest(version: "0.9"), installed: old, installedIsBuiltIn: false) == .olderVersion)
        #expect(LiveFolderPluginInstallPlan(installing: manifest(version: "1.1-beta"), installed: old, installedIsBuiltIn: false) == .incomparable)
    }

    @Test func treatsAnAddedOrRenamedSetupAsChanged() {
        let none = manifest(version: "1")
        let server = manifest(version: "1", setting: "server")
        #expect(LiveFolderPluginInstallPlan(installing: manifest(version: "2", setting: "server"), installed: none, installedIsBuiltIn: false) == .setupChanged)
        #expect(LiveFolderPluginInstallPlan(installing: manifest(version: "2", setting: "host"), installed: server, installedIsBuiltIn: false) == .setupChanged)
        let sameSetup = manifest(version: "2", setting: "server")
        #expect(LiveFolderPluginInstallPlan(installing: sameSetup, installed: server, installedIsBuiltIn: false)
            == .update(LiveFolderPluginUpdate(addedOrigins: [], sessionOrigins: [:], installedManifest: server,
                                              installingManifest: sameSetup)))
        let removedSetup = manifest(version: "2")
        #expect(LiveFolderPluginInstallPlan(installing: removedSetup, installed: server, installedIsBuiltIn: false)
            == .update(LiveFolderPluginUpdate(addedOrigins: [], sessionOrigins: [:], installedManifest: server,
                                              installingManifest: removedSetup)))
    }

    @Test func asksForAnOriginMissingFromTheFoldersSavedConsent() throws {
        let id = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let old = manifest(version: "1", origins: ["https://a.example", "https://b.example"])
        let new = manifest(version: "2", origins: ["https://a.example", "https://b.example"])
        let folder = LiveFolderPluginConfiguration(id: "example", settings: [:], filters: [], sessionOrigins: ["https://a.example"])
        let plan = LiveFolderPluginInstallPlan(installing: new, installed: old, installedIsBuiltIn: false, folders: [id: folder])
        #expect(plan == .update(LiveFolderPluginUpdate(addedOrigins: ["https://b.example"], sessionOrigins: [id: ["https://a.example", "https://b.example"]], installedManifest: old, installingManifest: new)))
    }

    @Test func combinesWhatEachFolderHasNotAccepted() throws {
        let first = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let second = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let old = manifest(version: "1", origins: ["https://a.example", "https://b.example"])
        let new = manifest(version: "2", origins: ["https://a.example", "https://b.example", "https://c.example"])
        let folders = [
            first: LiveFolderPluginConfiguration(id: "example", settings: [:], filters: [], sessionOrigins: ["https://a.example"]),
            second: LiveFolderPluginConfiguration(id: "example", settings: [:], filters: [], sessionOrigins: ["https://b.example"]),
        ]
        let plan = LiveFolderPluginInstallPlan(installing: new, installed: old, installedIsBuiltIn: false, folders: folders)
        let expected = ["https://a.example", "https://b.example", "https://c.example"]
        #expect(plan == .update(LiveFolderPluginUpdate(addedOrigins: expected, sessionOrigins: [first: expected, second: expected], installedManifest: old, installingManifest: new)))
    }

    @Test func listsTypedOriginsAfterManifestOriginsInStableOrder() throws {
        let first = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let second = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let old = manifest(version: "1", setting: "server")
        let new = manifest(version: "2", origins: ["https://api.example"], setting: "server")
        let folders = [
            first: LiveFolderPluginConfiguration(id: "example", settings: ["server": "https://z.example/path"], filters: [], sessionOrigins: []),
            second: LiveFolderPluginConfiguration(id: "example", settings: ["server": "https://a.example/path"], filters: [], sessionOrigins: []),
        ]
        let plan = LiveFolderPluginInstallPlan(installing: new, installed: old, installedIsBuiltIn: false, folders: folders)
        guard case .update(let update) = plan else {
            Issue.record("Expected update")
            return
        }
        #expect(update.addedOrigins == ["https://api.example", "https://a.example", "https://z.example"])
    }

    @Test func normalizesTypedOriginsBeforeSorting() throws {
        let first = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let second = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let old = manifest(version: "1", setting: "server")
        let new = manifest(version: "2", setting: "server")
        let folders = [
            first: LiveFolderPluginConfiguration(id: "example", settings: ["server": "HTTPS://Z.EXAMPLE:443/path"], filters: [], sessionOrigins: []),
            second: LiveFolderPluginConfiguration(id: "example", settings: ["server": "https://a.example:443/path"], filters: [], sessionOrigins: []),
        ]
        let plan = LiveFolderPluginInstallPlan(installing: new, installed: old, installedIsBuiltIn: false, folders: folders)
        guard case .update(let update) = plan else {
            Issue.record("Expected update")
            return
        }
        #expect(update.addedOrigins == ["https://a.example", "https://z.example"])
    }

    @Test func refusesTheWholeUpdateWhenOneFolderSetupIsInvalid() throws {
        let valid = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let broken = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let old = manifest(version: "1", setting: "server")
        let new = manifest(version: "2", setting: "server")
        let folders = [
            valid: LiveFolderPluginConfiguration(id: "example", settings: ["server": "https://a.example/path"], filters: [], sessionOrigins: ["https://a.example"]),
            broken: LiveFolderPluginConfiguration(id: "example", settings: [:], filters: [], sessionOrigins: ["https://b.example"]),
        ]
        let plan = LiveFolderPluginInstallPlan(installing: new, installed: old, installedIsBuiltIn: false, folders: folders)
        #expect(plan == .folderSetupInvalid)
    }

    @Test func refusalsSayWhatToDo() {
        let older = LiveFolderPluginInstallPlan.olderVersion.refusal(name: "GitHub Search", version: "1.0.0", installedVersion: "1.1.0")
        #expect(older?.message == "Version 1.1.0 of “GitHub Search” is already installed, which is newer. To use version 1.0.0 instead, remove the plugin, then add this version.")
        let incomparable = LiveFolderPluginInstallPlan.incomparable.refusal(name: "GitHub Search", version: "1.0-beta", installedVersion: "1.0.0")
        #expect(incomparable?.message == "Cra can’t tell whether version 1.0-beta of “GitHub Search” is newer than the installed 1.0.0. To use it anyway, remove the plugin, then add this version.")
        let setup = LiveFolderPluginInstallPlan.setupChanged.refusal(name: "GitHub Search", version: "1.1.0", installedVersion: "1.0.0")
        #expect(setup?.title == "Can’t update “GitHub Search”")
        #expect(setup?.message == "Version 1.1.0 sets up its folders differently, so your current “GitHub Search” folders wouldn’t work with it. To use it, delete those folders, remove the plugin, add version 1.1.0, and create the folders again.")
        let invalidSetup = LiveFolderPluginInstallPlan.folderSetupInvalid.refusal(
            name: "GitHub Search", version: "1.1.0", installedVersion: "1.0.0")
        #expect(invalidSetup?.message == "Version 1.1.0 can’t use one or more current “GitHub Search” folders because their setup address is missing or invalid. Fix or delete those folders, then add the plugin again.")
        #expect(LiveFolderPluginInstallPlan.sameVersion.refusal(name: "GitHub Search", version: "1.0.0", installedVersion: "1.0.0")?.message
            == "Version 1.0.0 of “GitHub Search” is already installed.")
        #expect(LiveFolderPluginInstallPlan.builtIn.refusal(name: "GitHub", version: "2", installedVersion: "1.0.1")?.message
            == "“GitHub” comes with Cra and can’t be replaced.")
        #expect(LiveFolderPluginInstallPlan.builtIn.refusal(name: "GitHub", version: "2", installedVersion: "1.0.1")?.title
            == "Can’t update “GitHub”")
        #expect(LiveFolderPluginInstallPlan.install.refusal(name: "X", version: "1", installedVersion: "1") == nil)
        let installed = manifest(version: "1")
        let installing = manifest(version: "2")
        let update = LiveFolderPluginUpdate(addedOrigins: [], sessionOrigins: [:], installedManifest: installed,
                                            installingManifest: installing)
        #expect(LiveFolderPluginInstallPlan.update(update).refusal(name: "X", version: "2", installedVersion: "1") == nil)
    }
}
