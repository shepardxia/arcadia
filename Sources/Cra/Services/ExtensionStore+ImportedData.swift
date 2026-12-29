import Foundation

extension ExtensionStore {
    /// Copies an extension in for `profiles` and stages the settings and data it has in the other browser
    /// (ExtensionDataImport), for the next launch.
    nonisolated static func importExtension(_ ext: ImportableExtension, profiles: Set<String>?, from userData: URL,
                                            map: ImportProfileMap) throws -> ExtensionDataImport.Outcome {
        try importExtension(ext, profiles: profiles)
        return stageData(of: ext, profiles: profiles, from: userData, map: map)
    }

    /// Stages the data of an extension that is in Extensions/ already.
    nonisolated static func stageData(of ext: ImportableExtension, profiles: Set<String>?, from userData: URL,
                                      map: ImportProfileMap) -> ExtensionDataImport.Outcome {
        let folder = directory.appendingPathComponent(ext.id, isDirectory: true)
        let manifest = (try? Data(contentsOf: folder.appendingPathComponent("manifest.json")))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        return ExtensionDataImport.stage(sourceID: ext.id, targetID: chromiumID(key: manifest?["key"] as? String, folder: folder),
                                         profiles: ext.profiles, userData: userData, map: map, loadsIn: profiles)
    }
}
