/// The page rules that go with one network selection, including the source boundaries
/// needed for trusted scriptlets and :style(). Keep the inputs, not a second copy of
/// every network rule. Site pauses are applied separately and stay live on rollback.
public struct DesktopPageRules: Codable {
    private struct Source: Codable {
        let lines: [String]
        let trusted: Bool
    }

    private var standard: [Source] = []
    private var selected: [Source] = []
    private var prime: [String] = []
    private var standIns: [String] = []
    private var popups: [String] = []

    /// A pre-upgrade snapshot kept only the concatenated hiding rules. Without
    /// provenance none of them may run with extra privileges.
    public init(legacyHiding: [String]) {
        selected = [Source(lines: legacyHiding, trusted: false)]
    }

    public init(adRegions: [String], youTube: [CachedBlocklist], standardPopups: [String],
                lists: [CachedBlocklist], personal: CachedBlocklist?) {
        if !adRegions.isEmpty {
            standard.append(Source(lines: adRegions, trusted: false))
            for list in youTube {
                let trusted = Scriptlets.isTrusted(source: list.url)
                let lines = StandardYouTubeRules.rules(list).filter {
                    ScriptletTable.counts($0, trusted: trusted) || Scriptlets.parse($0) == nil
                }
                standard.append(Source(lines: lines, trusted: trusted))
            }
        }
        prime = PrimeVideoRules.lines(subscribed: lists.map(\.url))
        for list in lists {
            selected.append(Source(lines: list.hidingRules, trusted: Scriptlets.isTrusted(source: list.url)))
            popups += StandardPopupRules.rules(list)
        }
        if let personal {
            selected.append(Source(lines: personal.hidingRules, trusted: true))
            popups += StandardPopupRules.rules(personal)
        }
        popups += standardPopups
        standIns = StandardYouTubeRules.standIns(blocking: !adRegions.isEmpty || !lists.isEmpty)
    }

    public var builtInHiding: [String] { standard.flatMap(\.lines) }

    public struct Compiled {
        public let hiding: DesktopHidingRules
        public let scriptlets: ScriptletTable
        public let procedural: ProceduralTable
        public let popups: PopupFilters
        public let builtInCounts: (Int, Int)
        public let addedCounts: (Int, Int)
    }

    public func compile() -> Compiled {
        var scriptlets = ScriptletTable()
        var procedural = ProceduralTable()
        func add(_ source: Source) {
            scriptlets.add(lines: source.lines, trusted: source.trusted)
            procedural.add(lines: source.lines, trusted: source.trusted)
        }
        standard.forEach(add)
        scriptlets.add(lines: prime, trusted: false)
        let builtIn = (scriptlets.count, procedural.count)
        selected.forEach(add)
        let added = (scriptlets.count - builtIn.0, procedural.count - builtIn.1)
        scriptlets.add(lines: standIns, trusted: false)
        return Compiled(hiding: DesktopHidingRules(lines: builtInHiding + selected.flatMap(\.lines)),
                        scriptlets: scriptlets, procedural: procedural, popups: PopupFilters(lines: popups),
                        builtInCounts: builtIn, addedCounts: added)
    }
}
