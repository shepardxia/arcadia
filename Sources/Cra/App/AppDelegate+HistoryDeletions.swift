import CraCore
import CraEngine
import Foundation

/// What Chromium's history loses leaves Cra's own, which ⌘T reads: only the engine hears of an extension's
/// chrome.history.deleteUrl, deleteRange and deleteAll (#2934).
extension AppDelegate {
    func watchHistoryDeletions() {
        guard CraEngineRuntime.responds(to: #selector(CraEngineRuntime.setHistoryDeletionHandler(_:))) else { return }
        CraEngineRuntime.setHistoryDeletionHandler { [weak self] profilePath, timed, begin, end, only, deleted in
            MainActor.assumeIsolated {
                guard let self, let deletion = EngineHistoryDeletion(timed: timed, begin: begin, end: end, only: only, deleted: deleted,
                                                                     now: self.composition.clock.now) else { return }
                self.store.forget(deletion, profilePath: profilePath)
            }
        }
    }
}
