import Foundation

/// Which of another browser's files hold an extension's settings and data, and when they may go into a Cra profile
/// (ExtensionDataImport). Chromium keeps each extension's chrome.storage and IndexedDB in folders of its own, so they can
/// be copied whole. Its localStorage is in one database with every site's, so it can't.
public enum ImportedExtensionData {
    /// A folder in the source profile and the one it becomes in Cra's, both relative to the profile folder.
    public struct Folder: Equatable, Sendable {
        public let source: String
        public let target: String

        public init(source: String, target: String) {
            self.source = source
            self.target = target
        }
    }

    public struct File: Equatable, Sendable {
        /// Relative to the folder that was listed.
        public let path: String
        public let size: Int
        public let modified: Date

        public init(path: String, size: Int, modified: Date) {
            self.path = path
            self.size = size
            self.modified = modified
        }
    }

    /// The folders of the extension `sourceID`, which Cra loads as `targetID`: an unpacked one without a manifest key gets
    /// its ID from its folder's path, so Cra's copy has another. IndexedDB writes the ID into its records, so it only
    /// comes along when the ID stays the same. None for a name that isn't an extension ID: it would be used as a path.
    public static func folders(sourceID: String, targetID: String) -> [Folder] {
        guard isExtensionID(sourceID), isExtensionID(targetID) else { return [] }
        var out = ["Local Extension Settings", "Sync Extension Settings"].map { Folder(source: "\($0)/\(sourceID)", target: "\($0)/\(targetID)") }
        if sourceID == targetID {
            // The last one is where Chromium keeps the databases it stores in SQLite instead of LevelDB.
            out += [".indexeddb.leveldb", ".indexeddb.blob", ""].map { "IndexedDB/chrome-extension_\(sourceID)_0\($0)" }
                .map { Folder(source: $0, target: $0) }
        }
        return out
    }

    public static func isExtensionID(_ id: String) -> Bool {
        id.utf8.count == 32 && id.utf8.allSatisfy { (UInt8(ascii: "a")...UInt8(ascii: "p")).contains($0) }
    }

    /// The source profile folders whose data may go to the Cra profile `target`, best first: one the extension is on in,
    /// one an imported space uses, Default, then by name. The first that has data wins. `profiles`: where the source has the
    /// extension, and whether it is on there.
    public static func sources(for target: String, profiles: [String: Bool], map: ImportProfileMap) -> [String] {
        func rank(_ folder: String) -> Int {
            (profiles[folder] == true ? 0 : 4) + (map.folders[folder] != nil ? 0 : 2) + (folder == "Default" ? 0 : 1)
        }
        return profiles.keys.filter { map.craFolder(forSource: $0) == target }.sorted { (rank($0), $0) < (rank($1), $1) }
    }

    /// LevelDB's lock and its own log of what it did.
    public static func isBookkeeping(_ path: String) -> Bool { ["LOCK", "LOG", "LOG.old"].contains(name(path)) }

    /// Whether a folder with these files holds anything the extension saved: a database that was only opened doesn't.
    public static func holdsData(_ files: [File]) -> Bool {
        files.contains { $0.size > 0 && !isBookkeeping($0.path) && name($0.path) != "CURRENT" && !name($0.path).hasPrefix("MANIFEST-") }
    }

    /// Whether files copied between these two listings belong together, as the browser may be writing them. LevelDB adds to
    /// its logs and copes with one cut short, but a file that came, went or was rewritten means a mix of old and new.
    public static func isWhole(before: [File], after: [File]) -> Bool {
        let then = before.filter { !isBookkeeping($0.path) }, now = Dictionary(after.map { ($0.path, $0) }, uniquingKeysWith: { $1 })
        guard then.count == now.values.filter({ !isBookkeeping($0.path) }).count else { return false }
        return then.allSatisfy { old in
            guard let new = now[old.path] else { return false }
            let grows = old.path.hasSuffix(".log") || name(old.path).hasPrefix("MANIFEST-")
            return grows ? new.size >= old.size : new == old
        }
    }

    private static func name(_ path: String) -> String { (path as NSString).lastPathComponent }
}
