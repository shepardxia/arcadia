import Foundation

extension SidebarDocument {
    /// Arc's Settings export writes URL bullets before folder headings at each level.
    /// Favorites have their own section. Pinned and Today share the Space heading.
    public func markdownExport() -> String {
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let bySpace = Dictionary(spaces.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func oneLine(_ text: String) -> String {
            text.split(whereSeparator: \.isNewline).joined(separator: " ")
        }
        func append(_ ids: [UUID], depth: Int, visited: inout Set<UUID>, to lines: inout [String]) {
            var folders: [SidebarItem] = []
            for id in ids {
                guard visited.insert(id).inserted, let item = byID[id] else { continue }
                switch item.data {
                case .tab(let tab):
                    lines.append("- " + (URL(string: tab.savedURL)?.absoluteString ?? ""))
                case .folder:
                    folders.append(item)
                case .split, .container:
                    append(item.children, depth: depth, visited: &visited, to: &lines)
                }
            }
            for folder in folders {
                lines.append("")
                lines.append(String(repeating: "#", count: min(6, depth)) + " " + oneLine(folder.title ?? ""))
                append(folder.children, depth: depth + 1, visited: &visited, to: &lines)
            }
        }
        return spaceOrder.compactMap { bySpace[$0] }.enumerated().map { index, space in
            let title = space.title.isEmpty ? "Space \(index + 1)" : oneLine(space.title)
            var block = ["# " + title]
            var visited = Set<UUID>()
            var favorites: [String] = []
            append(byID[space.favoritesContainerID]?.children ?? [], depth: 3, visited: &visited, to: &favorites)
            if !favorites.isEmpty { block += ["", "## Favorites"] + favorites }
            let roots = [space.pinnedContainerID, space.todayContainerID].flatMap { byID[$0]?.children ?? [] }
            append(roots, depth: 2, visited: &visited, to: &block)
            return block.joined(separator: "\n") + "\n"
        }.joined(separator: "\n")
    }
}
