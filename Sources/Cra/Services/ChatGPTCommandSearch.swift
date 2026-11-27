import Foundation
import Observation

/// Owns the single site search created by Max in each profile. Chromium's Settings page makes the
/// change through its live TemplateURLService, so open pages and the command bar see the same engine.
@MainActor @Observable
final class ChatGPTCommandSearch {
    static let shared = ChatGPTCommandSearch()
    static let title = "ChatGPT in the Command Bar"
    static let template = "https://chatgpt.com/?q={searchTerms}"
    private(set) var pending: Set<String> = []
    private(set) var errors: [String: String] = [:]

    func engine(profile: UUID?, store: SidebarStore, keywords: [ChromiumSearchEngine]? = nil) -> ChromiumSearchEngine? {
        let key = DownloadLocation.key(profileID: profile)
        guard let record = store.settings.chatGPTSearches[key] else { return nil }
        guard !record.guid.isEmpty || pending.contains(key) else { return nil }
        let rows = keywords ?? SearchEngines.shared.keywords(profilePath: store.profilePath(profile: profile))
        return rows.first {
            $0.id == record.id && (record.guid.isEmpty || $0.syncGUID == record.guid) && $0.keyword == record.keyword
                && $0.name == "ChatGPT" && $0.url == Self.template && $0.takesTab
        }
    }

    func set(_ on: Bool, profile: UUID?, store: SidebarStore) async {
        let key = DownloadLocation.key(profileID: profile)
        guard pending.insert(key).inserted else { return }
        defer { pending.remove(key) }
        errors[key] = nil
        let owned = engine(profile: profile, store: store)
        if on == (owned != nil) {
            if !on { store.settings.chatGPTSearches[key] = nil }
            return
        }
        let path = store.profilePath(profile: profile)
        guard profile == nil || path != nil else { return }

        // IDs are Chromium database IDs; the keyword is one of the two strings we offered.
        let operation: String
        if let owned {
            guard ["chatgpt", "chatgpt.com"].contains(owned.keyword) else { return }
            operation = """
                const row = rows.find(r => r.id === 'db:\(owned.id)');
                if (!row || row.name !== 'ChatGPT' || row.keyword !== '\(owned.keyword)' || row.url !== url) return 'off';
                if (row.default || !row.canBeRemoved) return 'protected';
                chrome.send('removeSearchEngine', [row.id]);
                return (await list()).some(r => r.id === row.id) ? 'failed' : 'off';
                """
        } else {
            operation = """
                const keyword = ['chatgpt', 'chatgpt.com'].find(k => !rows.some(r => r.keyword.toLowerCase() === k));
                if (!keyword) return 'collision';
                chrome.send('searchEngineEditStarted', [null]);
                chrome.send('searchEngineEditCompleted', ['ChatGPT', keyword, url]);
                const added = (await list()).find(r => r.name === 'ChatGPT' && r.keyword === keyword
                    && r.url === url && !rows.some(old => old.id === r.id));
                return added ? added.id + '/' + keyword : 'failed';
                """
        }
        let script = """
            (async () => {
                if (location.origin !== 'chrome://settings') return 'failed';
                const {sendWithPromise} = await import('chrome://resources/js/cr.js');
                const list = async () => Object.values(await sendWithPromise('getSearchEnginesList')).flat();
                const rows = await list();
                const url = 'https://chatgpt.com/?q=%s';
                \(operation)
            })()
            """
        var page: HiddenPage?
        let reply: String? = await withCheckedContinuation { continuation in
            page = HiddenPage(url: SearchEngines.settingsPage, profilePath: path, script: script) { value in
                continuation.resume(returning: value)
            }
        }
        page?.close()
        guard profile == nil || store.profile(profile) != nil else { return }
        switch reply {
        case "off":
            if let owned { SearchEngines.shared.removed(owned, profilePath: path) }
            store.settings.chatGPTSearches[key] = nil
        case "protected": errors[key] = "Choose another default search engine before turning this off."
        case "collision": errors[key] = "Both “chatgpt” and “chatgpt.com” are already in use in Search Settings."
        default:
            guard let reply, reply.hasPrefix("db:"),
                  let slash = reply.firstIndex(of: "/"), let id = Int64(reply[reply.index(reply.startIndex, offsetBy: 3)..<slash]) else {
                errors[key] = "Chromium couldn’t change the site search. Try again."
                return
            }
            let keyword = String(reply[reply.index(after: slash)...])
            let engine = ChromiumSearchEngine(id: id, name: "ChatGPT", keyword: keyword, url: Self.template)
            SearchEngines.shared.added(engine, profilePath: path)
            store.settings.chatGPTSearches[key] = ChatGPTSearchRecord(id: id, keyword: keyword, guid: "")
            // Chromium commits Web Data in batches. Record its GUID so a later user-created row
            // with the same keyword and URL can never be removed by this switch.
            for _ in 0..<40 {
                guard profile == nil || store.profile(profile) != nil else { return }
                if let saved = SearchEngines.shared.persistedKeywords(profilePath: path).first(where: {
                    $0.id == id && $0.keyword == keyword && $0.name == "ChatGPT" && $0.url == Self.template && !$0.syncGUID.isEmpty
                }) {
                    store.settings.chatGPTSearches[key] = ChatGPTSearchRecord(id: id, keyword: keyword, guid: saved.syncGUID)
                    return
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
            errors[key] = "Chromium created the shortcut but hasn’t saved it to this profile. Check Search Settings."
        }
    }
}
