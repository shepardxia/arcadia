import Foundation

/// The Netscape bookmark format used by browser exports and Safari's Bookmarks.html.
/// Leave the text and addresses escaped for the importer to decode once.
public enum BookmarkHTML {
    public enum Entry: Equatable {
        case folder(String, toolbar: Bool)
        case bookmark(String, url: String)
        case endFolder
    }

    public static func entries(in html: String) -> [Entry] {
        // A DT can be on its own line. A quoted value can itself contain a >. As in a page, a quote opens a value only
        // after its =, so a stray one (TAGS="a"b", TITLE=don't) doesn't take the entry, or the next, with it.
        let tag = #"<DT\s*>\s*<(H3|A)(?=\s|>)((?:[^>=]++|=\s*"[^"]*"|=\s*'[^']*'|=)*+)>(.*?)</\1\s*>|</DL\s*>"#
        let attribute = #"([^\s"'=<>/]+)\s*=\s*(?:"([^"]*)"|'([^']*)')"#
        guard let tags = try? NSRegularExpression(pattern: tag, options: [.caseInsensitive, .dotMatchesLineSeparators]),
              let attributes = try? NSRegularExpression(pattern: attribute) else { return [] }
        let source = html as NSString
        func value(_ name: String, in range: NSRange) -> String? {
            for match in attributes.matches(in: html, range: range) {
                guard source.substring(with: match.range(at: 1)).caseInsensitiveCompare(name) == .orderedSame else { continue }
                return source.substring(with: match.range(at: match.range(at: 2).location == NSNotFound ? 3 : 2))
            }
            return nil
        }
        return tags.matches(in: html, range: NSRange(location: 0, length: source.length)).compactMap { match in
            guard match.range(at: 1).location != NSNotFound else { return .endFolder }
            let title = source.substring(with: match.range(at: 3))
            if source.substring(with: match.range(at: 1)).lowercased() == "h3" {
                let toolbar = value("PERSONAL_TOOLBAR_FOLDER", in: match.range(at: 2))
                return .folder(title, toolbar: toolbar?.lowercased() == "true")
            }
            return value("HREF", in: match.range(at: 2)).map { .bookmark(title, url: $0) }
        }
    }
}
