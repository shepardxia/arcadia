import CraCore
import Foundation
import Testing

/// An imported extension brings its settings and data (chrome.storage, IndexedDB) from the other browser.
struct ImportedExtensionDataTests {
    let id = "aaaabbbbccccddddeeeeffffgggghhhh"
    let other = "ppppoooonnnnmmmmllllkkkkjjjjiiii"

    func file(_ path: String, _ size: Int = 10, at seconds: Double = 0) -> ImportedExtensionData.File {
        .init(path: path, size: size, modified: Date(timeIntervalSince1970: seconds))
    }

    @Test func anExtensionsOwnFoldersComeAlong() {
        #expect(ImportedExtensionData.folders(sourceID: id, targetID: id).map(\.source) == [
            "Local Extension Settings/\(id)", "Sync Extension Settings/\(id)",
            "IndexedDB/chrome-extension_\(id)_0.indexeddb.leveldb", "IndexedDB/chrome-extension_\(id)_0.indexeddb.blob",
            "IndexedDB/chrome-extension_\(id)_0",
        ])
        #expect(ImportedExtensionData.folders(sourceID: id, targetID: id).allSatisfy { $0.source == $0.target })
    }

    @Test func aCopyWithAnotherIDGetsChromeStorageOnly() {
        #expect(ImportedExtensionData.folders(sourceID: id, targetID: other) == [
            .init(source: "Local Extension Settings/\(id)", target: "Local Extension Settings/\(other)"),
            .init(source: "Sync Extension Settings/\(id)", target: "Sync Extension Settings/\(other)"),
        ])
    }

    @Test(arguments: ["", "../../Default", "aaaabbbbccccddddeeeeffffgggghhhz", "AAAABBBBCCCCDDDDEEEEFFFFGGGGHHHH", "aaaabbbbccccddddeeeeffffgggghhhha"])
    func aNameThatIsNoIDNamesNoFolder(name: String) {
        #expect(ImportedExtensionData.folders(sourceID: name, targetID: id).isEmpty)
        #expect(ImportedExtensionData.folders(sourceID: id, targetID: name).isEmpty)
    }

    @Test func eachCraProfileTakesItsOwnSourceProfiles() {
        let map = ImportProfileMap(folders: ["Default": "Default", "Profile 2": "Profile X"])
        let on = ["Default": true, "Profile 1": true, "Profile 2": true]
        #expect(ImportedExtensionData.sources(for: "Profile X", profiles: on, map: map) == ["Profile 2"])
        #expect(ImportedExtensionData.sources(for: "Default", profiles: on, map: map) == ["Default", "Profile 1"])
        #expect(ImportedExtensionData.sources(for: "Profile Y", profiles: on, map: map).isEmpty)
    }

    @Test func theProfileWhereItIsOnComesFirst() {
        // Chrome's import binds no profiles: every one goes to Default.
        #expect(ImportedExtensionData.sources(for: "Default", profiles: ["Default": false, "Profile 2": true, "Profile 1": true], map: ImportProfileMap())
                == ["Profile 1", "Profile 2", "Default"])
        // An imported space uses Profile 3; none uses Default.
        #expect(ImportedExtensionData.sources(for: "Default", profiles: ["Default": true, "Profile 3": true], map: ImportProfileMap(folders: ["Profile 3": "Default"]))
                == ["Profile 3", "Default"])
    }

    @Test func aDatabaseThatWasOnlyOpenedHoldsNothing() {
        #expect(!ImportedExtensionData.holdsData([]))
        #expect(!ImportedExtensionData.holdsData([file("CURRENT"), file("MANIFEST-000001"), file("LOCK", 0), file("LOG"), file("LOG.old"), file("000003.log", 0)]))
        #expect(ImportedExtensionData.holdsData([file("CURRENT"), file("MANIFEST-000001"), file("000003.log", 1)]))
        #expect(ImportedExtensionData.holdsData([file("000005.ldb")]))
        #expect(ImportedExtensionData.holdsData([file("1/00/2")]), "a blob")
    }

    @Test func aCopyMadeWhileTheBrowserWritesIsWholeOrMadeAgain() {
        let before = [file("CURRENT"), file("MANIFEST-000001"), file("000003.log"), file("000005.ldb"), file("LOG")]
        #expect(ImportedExtensionData.isWhole(before: before, after: before))
        #expect(ImportedExtensionData.isWhole(before: before, after: [file("CURRENT"), file("MANIFEST-000001", 20, at: 1), file("000003.log", 30, at: 1),
                                                                     file("000005.ldb"), file("LOG", 99, at: 1), file("LOG.old")]), "logs only grew")
        #expect(!ImportedExtensionData.isWhole(before: before, after: before + [file("000006.ldb")]), "a table came")
        #expect(!ImportedExtensionData.isWhole(before: before, after: before.filter { $0.path != "000005.ldb" }), "a table went")
        #expect(!ImportedExtensionData.isWhole(before: before, after: before.filter { $0.path != "000005.ldb" } + [file("000007.ldb")]))
        #expect(!ImportedExtensionData.isWhole(before: before, after: before.map { $0.path == "CURRENT" ? file("CURRENT", 10, at: 1) : $0 }), "rewritten")
        #expect(!ImportedExtensionData.isWhole(before: before, after: before.map { $0.path == "000003.log" ? file("000003.log", 2) : $0 }), "cut")
    }
}
