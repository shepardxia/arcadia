import CraCore
import Foundation

/// The pop-up rules in use (`MobilePopups`, #2989): the added lists', handed over by `BlockLists`, and EasyList's, which
/// Cra fetches once a day for these rules alone while Block Ads is on, as Standard does on the Mac. Only those rules are
/// kept, in the data folder's Blocklists folder.
@MainActor
final class PopupLists {
    static let shared = PopupLists()

    private(set) var popups = MobilePopups.none

    private var added: [String] = []
    private var sources: [String] = []
    private var kept: [String: CachedBlocklist] = [:]
    private var fetching: Set<String> = []
    /// What `popups` was last built from, so the same rules aren't read twice and a slower build never wins.
    private var published: [String] = []

    private init() {}

    /// The added lists' pop-up rules, every list's in one.
    func setAdded(_ rules: [String]) {
        added = rules
        publish()
    }

    /// The lists to fetch for these settings (`MobilePopups.sources`), at launch and after a change in Settings.
    func follow(_ settings: MobileSettings) {
        let wanted = Self.wanted(settings)
        guard wanted != sources else { return }
        sources = wanted
        Task.detached(priority: .utility) {
            let read = wanted.compactMap { (try? String(contentsOf: Self.file($0), encoding: .utf8)).flatMap(CachedBlocklist.init(text:)) }
            await MainActor.run {
                for list in read where self.kept[list.url] == nil { self.kept[list.url] = list }
                self.publish()
                self.refreshDue()
            }
        }
    }

    /// Fetches what is a day old or has no copy yet.
    func refreshDue() {
        CustomBlocklist.due(sources, fetched: kept.mapValues(\.fetched), now: Date(), atLaunch: true).forEach { fetch($0) }
    }

    /// A test's data folder fetches nothing from the network: `-CraPopupList <address>` names a list to fetch instead.
    private static func wanted(_ settings: MobileSettings) -> [String] {
        if let list = LaunchOptions.value("CraPopupList") { return MobilePopups.sources(for: settings, from: [list]) }
        return LaunchOptions.value("CraDataDir") == nil ? MobilePopups.sources(for: settings) : []
    }

    nonisolated private static func file(_ address: String) -> URL {
        BlockLists.folder.appendingPathComponent(MobilePopups.keptFileName(for: address))
    }

    private func fetch(_ address: String) {
        guard let url = URL(string: address), fetching.insert(address).inserted else { return }
        let fetchedAt = Date()
        Task {
            let list: CachedBlocklist? = await Task.detached(priority: .utility) {
                guard case .success(let text) = await BlockLists.load(url) else { return nil }
                let list = DesktopHidingRules.readStandard(text, address: address, fetched: fetchedAt, youTube: false, popups: true)
                // Not the list, such as a hotel network's sign-in page: the kept copy stays.
                guard !list.networkRules.isEmpty else { return nil }
                try? list.text.write(to: Self.file(address), atomically: true, encoding: .utf8)
                return list
            }.value
            fetching.remove(address)
            guard let list else { return }
            kept[address] = list
            publish()
        }
    }

    private func publish() {
        let rules = added + sources.flatMap { kept[$0]?.networkRules ?? [] }
        guard rules != published else { return }
        published = rules
        Task.detached(priority: .utility) {
            let popups = MobilePopups(rules: rules)
            await MainActor.run {
                if self.published == rules { self.popups = popups }
            }
        }
    }
}
