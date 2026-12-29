import CraCore
import CraEngine
import Foundation

/// Tells the engine the sidebar's order of the tabs, so extensions see them in it (`chrome.tabs`, #2862).
/// `ExtensionTabOrder` decides what the order is and when the engine has to hear of it; this reads the store and the
/// windows' pages for it. On an engine without `orderPages` it does nothing.
@MainActor
final class ExtensionTabs {
    static let shared = ExtensionTabs()

    private var order = ExtensionTabOrder()
    private var store: SidebarStore?
    private var windows: () -> [MainWindowController] = { [] }
    private var lookScheduled = false

    func install(store: SidebarStore, windows: @escaping () -> [MainWindowController]) {
        guard CraEngineRuntime.responds(to: #selector(CraEngineRuntime.orderPages(_:))) else { return }
        self.store = store
        self.windows = windows
        store.onChange.append { [weak self] in self?.scheduleLook() }
    }

    /// `tab`'s page was made, loads or closed: one the engine wasn't told the place of is at the end of its list.
    func pageUpdated(_ tab: UUID) {
        if order.isNew(tab) { scheduleLook() }
    }

    /// An extension opened `tab` without showing it (chrome.tabs.create with active: false).
    func openedInBackground(_ tab: UUID) { order.openedInBackground(tab) }

    /// In a turn of its own, once for all the steps of a change: a change to the sidebar can come from inside an engine
    /// callback, and Chromium stops at a tab strip changed in the middle of another change to it.
    private func scheduleLook() {
        guard store != nil, !lookScheduled else { return }
        lookScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.lookScheduled = false
            self?.look()
        }
    }

    private func look() {
        guard let store else { return }
        let windows = windows()
        var pages: [UUID: [CraBrowser]] = [:]
        for window in windows {
            for (tab, runtime) in window.browsers.runtimes where runtime.browser.isCreated && !runtime.browser.isClosed {
                pages[tab, default: []].append(runtime.browser)
            }
        }
        // The spaces, then an incognito or Blank Window's own.
        let spaces = store.orderedSpaces + windows.compactMap { window in
            store.isStandalone(space: window.focusedSpaceID) ? store.space(window.focusedSpaceID) : nil
        }
        let tabs = ExtensionTabOrder.tabs(live: Set(pages.keys),
                                          containers: spaces.flatMap { [$0.favoritesContainerID, $0.pinnedContainerID, $0.todayContainerID] },
                                          parent: { store.item($0)?.parentID }, children: { store.item($0)?.children ?? [] })
        guard order.look(tabs, selected: windows.map(\.selectedTabID)) else { return }
        CraEngineRuntime.orderPages(tabs.flatMap { pages[$0] ?? [] })
    }
}
