import CraCEF
import Foundation
import SQLite3

/// Chromium's search engines, which chrome://settings/searchEngines edits (ChromiumSearchEngine):
/// the default from the profile's pref, read live, and the keywords from its Web Data, read again
/// when the file changes. Profiles are named as CraCEFRuntime takes them: nil is Default.
@MainActor
final class SearchEngines {
    static let shared = SearchEngines()

    /// The engine picked on the settings page; empty until one is.
    static let chosenPref = "default_search_provider_data.template_url_data"
    /// Chromium's copy of whichever engine is the default, its built-in one included.
    static let currentPref = "default_search_provider_data.mirrored_template_url_data"
    static let settingsPage = "chrome://settings/searchEngines"

    private var keywordCache: [String: (modified: Date, engines: [ChromiumSearchEngine])] = [:]
    /// Profiles whose older Cra engine setting went to Chromium this run (once, whatever came of it).
    private var migrated: Set<String> = []

    /// The engine typed searches go to. `legacy` is Cra's own setting: Chromium gets it once while
    /// it has no default of its own, and it stands in until the profile has loaded.
    func defaultEngine(profilePath: String?, legacy: SearchEngine) -> ChromiumSearchEngine {
        if let chosen = engine(pref: Self.chosenPref, profilePath: profilePath) { return chosen }
        let key = profilePath ?? ""
        // The pref reads as nil until the profile has loaded, as {} once it has and holds no engine.
        if legacy != .google, !migrated.contains(key), CraCEFRuntime.preference(Self.chosenPref, forProfile: profilePath) != nil {
            migrated.insert(key)
            let engine = ChromiumSearchEngine.migrating(legacy, among: keywords(profilePath: profilePath))
            if setDefault(engine, profilePath: profilePath) { return engine }
        }
        return engine(pref: Self.currentPref, profilePath: profilePath) ?? ChromiumSearchEngine(legacy)
    }

    private static let suggestionsPref = "search.suggest_enabled"

    /// Load a cold profile through the engine without opening a tab or contacting a site.
    func loadProfile(_ path: String?, completion: @escaping @MainActor () -> Void) {
        if CraCEFRuntime.loadState(ofProfile: path) == 2 { completion(); return }
        CraCEFRuntime.fetchURL("data:,", headers: nil, profilePath: path) { _, _, _, _ in
            DispatchQueue.main.async { completion() }
        }
    }

    func applyLegacySuggestionOptOut(profile: UUID?, store: SidebarStore) {
        let key = DownloadLocation.key(profileID: profile)
        guard store.settings.pendingSuggestionOptOuts?.contains(key) == true else { return }
        _ = setSuggestions(false, profile: profile, store: store)
    }

    @discardableResult
    func setSuggestions(_ enabled: Bool, profile: UUID?, store: SidebarStore) -> Bool {
        guard profile == nil || store.profile(profile) != nil else { return false }
        guard CraCEFRuntime.setPreference(Self.suggestionsPref, json: enabled ? "true" : "false",
                                          forProfile: store.profilePath(profile: profile)) else { return false }
        let key = DownloadLocation.key(profileID: profile)
        if store.settings.pendingSuggestionOptOuts?.contains(key) == true {
            store.settings.pendingSuggestionOptOuts?.remove(key)
        }
        return true
    }

    func suggestionsEnabled(profile: UUID?, store: SidebarStore) -> Bool {
        let key = DownloadLocation.key(profileID: profile)
        if store.settings.pendingSuggestionOptOuts?.contains(key) == true { return false }
        let path = store.profilePath(profile: profile)
        // Wait for the live preference, including managed policies, before sending any typed text.
        return CraCEFRuntime.preference(Self.suggestionsPref, forProfile: path) == "true"
    }

    /// Makes `engine` the profile's default, as picking it on the settings page does.
    @discardableResult
    func setDefault(_ engine: ChromiumSearchEngine, profilePath: String?) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: engine.templateURLData),
              let json = String(data: data, encoding: .utf8) else { return false }
        return CraCEFRuntime.setPreference(Self.chosenPref, json: json, forProfile: profilePath)
    }

    private func engine(pref: String, profilePath: String?) -> ChromiumSearchEngine? {
        guard let json = CraCEFRuntime.preference(pref, forProfile: profilePath),
              let d = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else { return nil }
        return ChromiumSearchEngine(templateURLData: d)
    }

    /// WebUI changes take effect before Chromium's batched database write. Make its acknowledged
    /// addition or removal visible to bars opened during that interval.
    private enum KeywordChange {
        case added(ChromiumSearchEngine), removed(ChromiumSearchEngine)
    }
    private var changes: [String: KeywordChange] = [:]

    func added(_ engine: ChromiumSearchEngine, profilePath: String?) {
        changes[profilePath ?? "Default"] = .added(engine)
    }

    func removed(_ engine: ChromiumSearchEngine, profilePath: String?) {
        changes[profilePath ?? "Default"] = .removed(engine)
    }

    func keywords(profilePath: String?) -> [ChromiumSearchEngine] {
        let rows = persistedKeywords(profilePath: profilePath)
        let key = profilePath ?? "Default"
        switch changes[key] {
        case .added(let engine):
            if !rows.contains(where: { $0.id == engine.id }) { return rows + [engine] }
        case .removed(let engine):
            if rows.contains(where: { $0.syncGUID == engine.syncGUID }) {
                return rows.filter { $0.syncGUID != engine.syncGUID }
            }
        case nil: return rows
        }
        changes[key] = nil
        return rows
    }

    func persistedKeywords(profilePath: String?) -> [ChromiumSearchEngine] {
        let file = keywordsFile(profilePath: profilePath)
        guard let modified = Self.modificationDate(file) else { return [] }
        let cached = keywordCache[file.path]
        if let cached, cached.modified == modified { return cached.engines }
        guard let engines = Self.readKeywords(file) else { return cached?.engines ?? [] }
        keywordCache[file.path] = (modified, engines)
        return engines
    }

    /// Chromium batches keyword writes for up to five seconds. A bar opened in that gap can
    /// pick up the saved shortcuts as soon as Web Data changes.
    func watchKeywords(profilePath: String?, onChange: @escaping @MainActor () -> Void) -> DispatchSourceFileSystemObject? {
        let file = keywordsFile(profilePath: profilePath)
        let fd = open(file.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .global(qos: .userInitiated))
        source.setEventHandler { [weak self, weak source] in
            guard let modified = Self.modificationDate(file), let engines = Self.readKeywords(file),
                  Self.modificationDate(file) == modified else { return }
            DispatchQueue.main.async { [weak self, weak source] in
                guard let self, source?.isCancelled == false else { return }
                // Another bar may already have picked up a newer edit.
                let cachedDate = self.keywordCache[file.path]?.modified ?? .distantPast
                if cachedDate <= modified {
                    self.keywordCache[file.path] = (modified, engines)
                }
                onChange()
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        return source
    }

    private func keywordsFile(profilePath: String?) -> URL {
        let dir = profilePath.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? AppPaths.chromiumCache.appendingPathComponent("Default", isDirectory: true)
        return dir.appendingPathComponent("Web Data")
    }

    private nonisolated static func modificationDate(_ file: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate]) as? Date
    }

    /// Chromium holds the database open with an exclusive lock, so it is read as immutable: no
    /// locks taken, nothing written. A failed read leaves the last complete result cached.
    nonisolated static func readKeywords(_ file: URL) -> [ChromiumSearchEngine]? {
        guard let path = file.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        var db: OpaquePointer?
        guard sqlite3_open_v2("file:\(path)?immutable=1", &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        defer { sqlite3_close(db) }
        let sql = """
        SELECT id, short_name, keyword, url, suggest_url, favicon_url, prepopulate_id, safe_for_autoreplace,
               is_active, starter_pack_id, sync_guid FROM keywords
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        func text(_ i: Int32) -> String { sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "" }
        var out: [ChromiumSearchEngine] = []
        var status = sqlite3_step(stmt)
        while status == SQLITE_ROW {
            out.append(ChromiumSearchEngine(
                id: sqlite3_column_int64(stmt, 0), name: text(1), keyword: text(2), url: text(3), suggestURL: text(4), faviconURL: text(5),
                prepopulateID: Int(sqlite3_column_int(stmt, 6)), safeForAutoreplace: sqlite3_column_int(stmt, 7) != 0,
                isActive: Int(sqlite3_column_int(stmt, 8)), starterPackID: Int(sqlite3_column_int(stmt, 9)), syncGUID: text(10)))
            status = sqlite3_step(stmt)
        }
        guard status == SQLITE_DONE else { return nil }
        return out.filter { !$0.keyword.isEmpty && !$0.url.isEmpty }
    }
}
