import Foundation

/// What Cra puts on the clipboard for a page's address.
public enum CleanURL {
    private static let prefixes = [
        "_bta_c", "_bta_tid", "_ga", "_hsenc", "_hsmi", "_ke", "_openstat", "dm_i", "ef_id", "epik", "gclsrc",
        "gdffi", "gdfms", "gdftrk", "hsa_", "igsh", "matomo_", "mc_", "mkwid", "msclkid", "mtm_", "ns_",
        "oly_anon_id", "oly_enc_id", "otc", "pcrid", "piwik_", "pk_", "rb_clickid", "redirect_log_mongo_id",
        "redirect_mongo_id", "ref", "s_kwcid", "sb_referer_host", "soc_src", "soc_trk", "spm", "sr_", "stm_",
        "trk_", "gad_", "utm_", "vero_",
    ]
    private static let names: Set<String> = [
        "cm_mmc", "fbclid", "gad_source", "gclid", "ref", "pla", "spm", "si", "trackingId", "mt", "mcid", "linkCode",
        "srsltid", "ocid", "trk", "ncid", "mtc", "srcid", "nr_email_referer", "_pos", "_sid", "_ss",
    ]
    private static let amazonPrefixes = ["_encoding", "ascsubtag", "pd_rd_", "pf", "pf_rd_", "psc", "tag", "ie", "hv"]

    /// Arc 1.174 uses case-sensitive names and prefixes on decoded query items.
    private static func cleaning(_ address: String) -> (url: String, removed: Bool) {
        guard var parts = URLComponents(string: address),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host?.lowercased(), parts.query?.contains(";") != true else { return (address, false) }
        func belongs(to domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }

        let amazon = belongs(to: "amazon.com")
        let items = parts.queryItems ?? []
        guard !items.isEmpty || amazon else { return (address, false) }
        var exact = names
        if belongs(to: "reddit.com") { exact.insert("share_id") }
        var removedReferral = false
        if amazon {
            exact.formUnion(["content-id", "crid", "dib", "dib_tag", "keywords", "qid", "rnid", "s", "sprefix", "th"])
            if let url = parts.url, url.lastPathComponent.hasPrefix("ref=") {
                let parent = url.deletingLastPathComponent().path(percentEncoded: true)
                parts.percentEncodedPath = parent.hasSuffix("/") ? String(parent.dropLast()) : parent
                removedReferral = true
            }
        } else if belongs(to: "ebay.com") {
            exact.formUnion(["_trkparms", "_trksid", "_from", "hash", "_skw", "itmmeta", "itmprp"])
        } else if belongs(to: "youtube.com") {
            exact.formUnion(["feature", "app", "embeds_referring_euri", "source_ve_path"])
        } else if belongs(to: "twitter.com") || belongs(to: "x.com") {
            exact.formUnion(["t", "s"])
        }
        let kept = items.filter { item in
            !exact.contains(item.name) && !prefixes.contains(where: item.name.hasPrefix)
                && !(amazon && amazonPrefixes.contains(where: item.name.hasPrefix))
        }
        parts.queryItems = kept.isEmpty ? nil : kept
        guard let cleaned = parts.string else { return (address, false) }
        return (cleaned, removedReferral || kept.count != items.count)
    }

    public static func withoutTrackers(_ url: String) -> String { cleaning(url).url }

    public struct Copy {
        public let text: String
        public let confirmation: String
        public init(_ urls: [String]) {
            let cleaned = urls.map(CleanURL.cleaning)
            text = cleaned.map { $0.url }.joined(separator: "\n")
            if cleaned.contains(where: { $0.removed }) {
                confirmation = urls.count > 1 ? "Copied clean links without trackers" : "Copied a clean link without trackers"
            } else {
                confirmation = urls.count > 1 ? "Copied URLs" : "Copied Current URL"
            }
        }
    }

    /// The tabs Copy URL (⇧⌘C) copies (#322): with tabs picked in the sidebar, every pick in sidebar
    /// order, as in Arc ("Copied item links"); otherwise the open tab. A pick no longer listed (its
    /// folder closed since) still counts, as ⌘W still closes it, and goes after the listed ones.
    public static func tabsToCopy(picked: Set<UUID>, listed: [UUID], open: UUID?) -> [UUID] {
        guard !picked.isEmpty else { return open.map { [$0] } ?? [] }
        let shown = listed.filter(picked.contains)
        return shown + picked.subtracting(shown).sorted { $0.uuidString < $1.uuidString }
    }

    /// What ⇧⌘C puts on the clipboard for those tabs: each address without trackers, one per line.
    public static func links(_ urls: [String]) -> String {
        urls.map(withoutTrackers).joined(separator: "\n")
    }

    public static func markdown(title: String, url: String) -> String {
        "[\(title)](\(withoutTrackers(url)))"
    }

    /// Copy URL as Quote: the selection in curly quotes, then a link that scrolls to it and marks it
    /// (a text fragment, `#:~:text=`). Arc links to a quote card on arc.net; nothing leaves the Mac
    /// here, so the link is the page's own. Longer quotes link by their first and last five words.
    public static func quote(_ selection: String, url: String) -> String? {
        let words = selection.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        guard !words.isEmpty else { return nil }
        let text = words.joined(separator: " ")
        let base = withoutTrackers(String(url[..<(url.firstIndex(of: "#") ?? url.endIndex)]))
        let directive = words.count > 10
            ? escape(words.prefix(5).joined(separator: " ")) + "," + escape(words.suffix(5).joined(separator: " "))
            : escape(text)
        return "“\(text)”\n\(base)#:~:text=\(directive)"
    }

    /// Text-fragment escaping: percent-encode everything but unreserved characters, and `-`, `,`
    /// and `&` too, which are the directive's own syntax.
    private static func escape(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
}
