import Foundation

/// The settings and data of imported extensions (ImportedExtensionData). Copied while the other browser may be running into
/// `pending-extension-data/<Cra profile>/<extension ID>`, then moved into the profile at the next launch before Chromium
/// opens it, like CredentialImport's rows. It is private (password managers, wallets): only IDs are logged.
enum ExtensionDataImport {
    static var pendingDirectory: URL { AppPaths.file("pending-extension-data") }

    enum Outcome { case nothing, staged, failed }

    /// Stages the data of `sourceID` in each Cra profile of `loadsIn` (nil: every one) that a source profile goes to.
    /// `profiles`: the folders under `userData` that have it, and whether it is on there.
    static func stage(sourceID: String, targetID: String, profiles: [String: Bool], userData: URL, map: ImportProfileMap,
                      loadsIn: Set<String>?) -> Outcome {
        let folders = ImportedExtensionData.folders(sourceID: sourceID, targetID: targetID)
        var outcome = Outcome.nothing
        for target in Set(profiles.keys.map { map.craFolder(forSource: $0) }).sorted() where loadsIn?.contains(target) ?? true {
            let source = ImportedExtensionData.sources(for: target, profiles: profiles, map: map)
                .map { userData.appendingPathComponent($0, isDirectory: true) }
                .first { dir in folders.contains { holdsData(dir.appendingPathComponent($0.source, isDirectory: true)) } }
            guard let source else { continue }
            let pending = pendingDirectory.appendingPathComponent("\(target)/\(targetID)", isDirectory: true)
            // Imported twice before a restart: the first stays, as the first import's cookies do.
            if FileManager.default.fileExists(atPath: pending.path) { continue }
            do {
                try copyWhole(folders, from: source, to: pending)
                if outcome != .failed { outcome = .staged }
            } catch {
                CraLog.note("could not copy the data of extension \(sourceID) for \(target) (\((error as NSError).domain) \((error as NSError).code))")
                outcome = .failed
            }
        }
        return outcome
    }

    /// Called from main.swift before Chromium starts. An extension that already has data in a profile keeps it, all of it:
    /// half of each would not fit together.
    static func applyPending(root: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: pendingDirectory.path) else { return }
        for profile in names(in: pendingDirectory) {
            let dir = pendingDirectory.appendingPathComponent(profile, isDirectory: true)
            for name in names(in: dir) {
                let item = dir.appendingPathComponent(name, isDirectory: true)
                // A copy or a move an earlier Cra didn't finish: a half copy goes, a half move goes on.
                if name.hasSuffix(copying) { try? fm.removeItem(at: item); continue }
                let resumes = name.hasSuffix(applying), id = resumes ? String(name.dropLast(applying.count)) : name
                apply(item, id: id, resumes: resumes, to: root.appendingPathComponent(profile, isDirectory: true))
            }
            if names(in: dir).isEmpty { try? fm.removeItem(at: dir) }
        }
        if names(in: pendingDirectory).isEmpty { try? fm.removeItem(at: pendingDirectory) }
    }

    private static let copying = ".copying", applying = ".applying"

    private static func apply(_ item: URL, id: String, resumes: Bool, to profile: URL) {
        let fm = FileManager.default
        let folders = ImportedExtensionData.folders(sourceID: id, targetID: id).map(\.target)
        if !resumes, folders.contains(where: { holdsData(profile.appendingPathComponent($0, isDirectory: true)) }) {
            CraLog.note("extension \(id) already has data in \(profile.lastPathComponent); the imported data is left out")
            try? fm.removeItem(at: item)
            return
        }
        let work = item.deletingLastPathComponent().appendingPathComponent(id + applying, isDirectory: true)
        var moved: [String] = []
        do {
            if !resumes { try fm.moveItem(at: item, to: work) }
            for folder in folders {
                let from = work.appendingPathComponent(folder, isDirectory: true), to = profile.appendingPathComponent(folder, isDirectory: true)
                guard fm.fileExists(atPath: from.path) else { continue }
                try makePrivateDirectory(to.deletingLastPathComponent())
                if fm.fileExists(atPath: to.path) { try fm.removeItem(at: to) }
                try fm.moveItem(at: from, to: to)
                moved.append(folder)
            }
            try? fm.removeItem(at: work)
            CraLog.note("imported the data of extension \(id) into \(profile.lastPathComponent)")
        } catch {
            // Back as it was: Chromium opens the profile next, and the next launch tries again.
            for folder in moved { try? fm.moveItem(at: profile.appendingPathComponent(folder), to: work.appendingPathComponent(folder)) }
            try? fm.moveItem(at: work, to: item.deletingLastPathComponent().appendingPathComponent(id, isDirectory: true))
            CraLog.note("the data of extension \(id) for \(profile.lastPathComponent) stays pending (\((error as NSError).domain) \((error as NSError).code))")
        }
    }

    /// Copies until nothing but a log changed meanwhile; a database that never rests is left out rather than copied torn.
    private static func copyWhole(_ folders: [ImportedExtensionData.Folder], from source: URL, to pending: URL) throws {
        let fm = FileManager.default
        let staging = pending.appendingPathExtension(String(copying.dropFirst()))
        defer { try? fm.removeItem(at: staging) }
        for _ in 0..<5 {
            try? fm.removeItem(at: staging)
            try makePrivateDirectory(staging)
            let before = try folders.map { try files(in: source.appendingPathComponent($0.source, isDirectory: true)) }
            var error: Error?
            do {
                for (folder, listed) in zip(folders, before) where ImportedExtensionData.holdsData(listed) {
                    for file in listed where !ImportedExtensionData.isBookkeeping(file.path) {
                        let to = staging.appendingPathComponent(folder.target).appendingPathComponent(file.path)
                        try makePrivateDirectory(to.deletingLastPathComponent())
                        try fm.copyItem(at: source.appendingPathComponent(folder.source).appendingPathComponent(file.path), to: to)
                    }
                }
            } catch let e { error = e }
            let after = try folders.map { try files(in: source.appendingPathComponent($0.source, isDirectory: true)) }
            guard zip(before, after).allSatisfy({ ImportedExtensionData.isWhole(before: $0, after: $1) }) else { continue }
            if let error { throw error }
            return try fm.moveItem(at: staging, to: pending)
        }
        throw CocoaError(.fileReadUnknown)
    }

    private static func holdsData(_ folder: URL) -> Bool { ImportedExtensionData.holdsData((try? files(in: folder)) ?? []) }

    /// The regular files in a folder and the folders in it; none when it isn't there.
    private static func files(in folder: URL) throws -> [ImportedExtensionData.File] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: folder.path) else { return [] }
        return try fm.subpathsOfDirectory(atPath: folder.path).compactMap { path in
            // Gone since the listing: the next listing shows it.
            guard let a = try? fm.attributesOfItem(atPath: folder.appendingPathComponent(path).path), a[.type] as? FileAttributeType == .typeRegular else { return nil }
            return .init(path: path, size: a[.size] as? Int ?? 0, modified: a[.modificationDate] as? Date ?? .distantPast)
        }
    }

    private static func names(in dir: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0 != ".DS_Store" }.sorted()
    }

    /// Owner only, as Chromium makes its profile folders.
    private static func makePrivateDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
}
