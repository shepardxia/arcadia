import Foundation

/// Each tab's saved back and forward list (PageHistory, GitHub #273), one file a tab in the data
/// folder's PageHistory/, so a navigation rewrites only its own tab's file, not sidebar.json.
/// Incognito pages never get one.
@MainActor
final class PageHistoryStore {
    static let shared = PageHistoryStore()
    static let folder = "PageHistory"
    private var files: [UUID: JSONStore<PageHistory>] = [:]
    /// What was saved this run, ahead of the debounced write.
    private var latest: [UUID: PageHistory] = [:]

    init() {
        try? FileManager.default.createDirectory(at: AppPaths.file(Self.folder), withIntermediateDirectories: true)
    }

    private func file(_ id: UUID) -> JSONStore<PageHistory> {
        if let f = files[id] { return f }
        let f = JSONStore<PageHistory>("\(Self.folder)/\(id.uuidString).json")
        files[id] = f
        return f
    }

    private func load(_ id: UUID) -> PageHistory? {
        if let h = latest[id] { return h }
        let historyFile = file(id)
        let history = historyFile.load { PageHistory(engine: .chromium, url: "", state: Data(), savedAt: .distantPast) }
        if !history.state.isEmpty { return history }
        guard let backup = historyFile.loadBackup(), !backup.state.isEmpty else { return nil }
        return backup
    }

    func load(_ id: UUID, profileDirectory: String) -> PageHistory? {
        guard let history = load(id), history.profileDirectory == nil || history.profileDirectory == profileDirectory else { return nil }
        return history
    }

    func save(_ snapshot: PageHistory, for id: UUID, profileDirectory: String, now: Bool = false) {
        var history = snapshot
        history.profileDirectory = profileDirectory
        latest[id] = history
        if now { file(id).saveNow(history) } else { file(id).save(history) }
    }

    func move(from source: UUID, to destination: UUID) {
        guard let history = load(source) else { return }
        latest[destination] = history
        if file(destination).saveNow(history) { remove(source) }
    }

    func remove(_ id: UUID) {
        file(id).remove()
        files[id] = nil
        latest[id] = nil
    }

    /// Drops tab `id`'s list, its file and .bak, and any save still waiting to write it.
    func forget(_ id: UUID) {
        file(id).remove()
        files[id] = nil
        latest[id] = nil
    }

    /// Drops every file but `kept`'s (PageHistory.kept), with its .bak.
    func prune(keeping kept: Set<UUID>) {
        let dir = AppPaths.file(Self.folder)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        var candidates = Set(files.keys)
        for name in names {
            let file = dir.appendingPathComponent(name)
            let json = file.pathExtension == "bak" ? file.deletingPathExtension() : file
            guard json.pathExtension == "json",
                  let id = UUID(uuidString: json.deletingPathExtension().lastPathComponent) else { continue }
            candidates.insert(id)
        }
        for id in candidates.subtracting(kept) {
            remove(id)
        }
    }
}
