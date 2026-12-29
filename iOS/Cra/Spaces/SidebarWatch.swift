import CraCore
import Foundation

/// Says when the Mac wrote its sidebar again while Cra is open, so the phone follows a lock added or removed there
/// (Discussion #929): iCloud Drive tells of a new `sidebar.json`; CloudKit is asked once a minute, and only when a Mac syncs
/// through it. A test's `-CraSyncDir` folder is watched itself.
final class SidebarWatch: NSObject {
    private let changed: () -> Void
    private var query: NSMetadataQuery?
    private var folder: DispatchSourceFileSystemObject?
    private var timer: Timer?
    /// The copy last told of.
    private var seen: Date?

    init(changed: @escaping () -> Void) {
        self.changed = changed
        super.init()
        if let path = LaunchOptions.value("CraSyncDir") {
            if path != "demo" { watch(folder: path) }
        } else if FileManager.default.ubiquityIdentityToken != nil {
            watchICloudDrive()
        }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            if CloudSidebar.folder != nil { self?.changed() }
        }
    }

    deinit {
        timer?.invalidate()
        folder?.cancel()
        query?.stop()
        NotificationCenter.default.removeObserver(self)
    }

    private func watch(folder path: String) {
        let descriptor = open(path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in self?.changed() }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        folder = source
    }

    private func watchICloudDrive() {
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        query.predicate = NSPredicate(format: "%K == %@", NSMetadataItemFSNameKey, SettingsSync.sidebarName)
        for name in [NSNotification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryDidUpdate] {
            NotificationCenter.default.addObserver(self, selector: #selector(look), name: name, object: query)
        }
        self.query = query
        query.start()
    }

    /// iOS doesn't fetch another device's new copy by itself: it is asked for, and told of once it is here.
    @objc private func look() {
        guard let query else { return }
        query.disableUpdates()
        defer { query.enableUpdates() }
        for case let item as NSMetadataItem in query.results {
            guard let url = item.value(forAttribute: NSMetadataItemURLKey) as? URL,
                  let written = item.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date, written != seen else { continue }
            guard item.value(forAttribute: NSMetadataUbiquitousItemDownloadingStatusKey) as? String == NSMetadataUbiquitousItemDownloadingStatusCurrent else {
                try? FileManager.default.startDownloadingUbiquitousItem(at: url)
                continue
            }
            seen = written
            changed()
        }
    }
}
