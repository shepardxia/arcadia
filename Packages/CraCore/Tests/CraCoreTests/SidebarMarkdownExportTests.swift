import CraCore
import Foundation
import Testing

struct SidebarMarkdownExportTests {
    @Test func exportsSpaceOrderSavedURLsAndEmptyFolders() {
        var doc = SidebarDocument.fresh()
        doc.spaces[0].title = "Résumé\nDesk"
        let space = doc.spaces[0]
        let favorite = SidebarItem.tab("https://a.test/%2F", parent: space.favoritesContainerID)
        let folder = SidebarItem.folder("Empty", parent: space.pinnedContainerID)
        let today = SidebarItem.tab("file:///tmp/a.md", parent: space.todayContainerID)
        doc.items = doc.items.map { item in
            var root = item
            root.children = [favorite, folder, today].filter { $0.parentID == item.id }.map(\.id)
            return root
        } + [favorite, folder, today]
        var second = SidebarDocument.fresh()
        second.spaces[0].title = ""
        doc.spaces.insert(second.spaces[0], at: 0)
        doc.spaceOrder += second.spaceOrder
        doc.items += second.items
        let expected = "# Résumé Desk\n\n## Favorites\n- https://a.test/%2F\n- file:///tmp/a.md\n\n## Empty\n\n# Space 2\n"
        #expect(Data(doc.markdownExport().utf8) == Data(expected.utf8))
        doc.spaceOrder = []
        #expect(doc.markdownExport().isEmpty)
    }
}
