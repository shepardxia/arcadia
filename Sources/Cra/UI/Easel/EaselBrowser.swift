import AppKit
import CraEngine
import Observation

/// An Easel's page (Arc's File ▸ New Easel ⌃⇧E, measured on Arc 1.172.1; docs/arc-parity.md
/// "Easels, measured"). Like WebKitBrowser it is a CraBrowser hosting its own view in
/// `containerView`, so the tab, split view, the sidebar row and closing work as for any page. The
/// tab's address is `easel://<id>`; the easel itself is `Easels/<id>.json` in the data folder, with
/// its pictures in `Easels/<id>/`.
final class EaselBrowser: NativeBrowser {
    /// Arc's Peek shows the canvas on #0B0B0B (white in Light, #1042), where a tab shows the space's backdrop through it.
    func usePeekLook() { MainActor.assumeIsolated { canvas.peekLook = true } }
    /// In a tab again (Peek's ⤢): the veiled backdrop.
    func usePageLook() { MainActor.assumeIsolated { canvas.peekLook = false } }

    private let canvas: EaselCanvasView

    init(frame: NSRect, url: String?, delegate: CraBrowserDelegate?, incognito: Bool, profilePath: String?) {
        let container = NSView(frame: frame)
        let id = url.flatMap(Easel.id(fromURL:)) ?? UUID()
        canvas = MainActor.assumeIsolated { EaselCanvasView(document: EaselFiles.current(id)) }
        super.init(content: container, address: url ?? "", delegate: delegate, incognito: incognito, profilePath: profilePath)
        MainActor.assumeIsolated {
            container.wantsLayer = true
            container.autoresizesSubviews = true
            canvas.sheetView.incognito = incognito
            canvas.profilePath = profilePath
            canvas.frame = container.bounds
            canvas.autoresizingMask = [.width, .height]
            container.addSubview(canvas)
            canvas.sheetView.openURL = { [weak self] url in
                guard let self, !self.isClosed, let address = Easel.webAddress(url) else { return }
                self.delegate?.browser(self, requestsNewTabWithURL: address, inBackground: false)
            }
            canvas.onTitle = { [weak self] title in
                guard let self else { return }
                self.delegate?.browser(self, didChangeTitle: title)
            }
            // The toolbar above takes the Easel's bar colour for the new appearance (#1042).
            canvas.onAppearanceChange = { [weak self] in self?.probeBackgroundColor() }
        }
    }

    convenience init(frame: NSRect, url: String?, delegate: CraBrowserDelegate?) {
        self.init(frame: frame, url: url, delegate: delegate, incognito: false, profilePath: nil)
    }

    /// View ▸ Zoom In, Zoom Out and Actual Size zoom the canvas (#580).
    override func zoomLevel() -> Double { MainActor.assumeIsolated { canvas.zoomLevel } }
    override func setZoomLevel(_ level: Double) { MainActor.assumeIsolated { canvas.zoomLevel = level } }
    var canvasView: EaselCanvasView { MainActor.assumeIsolated { canvas } }
    override var currentTitle: String { MainActor.assumeIsolated { canvas.document.title } }
    override func setFocused(_ focused: Bool) {
        MainActor.assumeIsolated { if focused { canvas.focus() } }
    }
    override func probeBackgroundColor() {
        // Arc's canvas is the window's backdrop under a 50 % black veil (#63614B over a gold
        // space's #C6BE96 sidebar): the card lets the backdrop through, the canvas veils it.
        delegate?.browser?(self, didReportBackgroundColor: "clear")
        // A dark bar colour, so the toolbar's glyphs and address are light over the veil; in Light a white one over
        // Arc's white Easel (#1042).
        delegate?.browser(self, didReportThemeColor: MainActor.assumeIsolated { EaselLook.tones.barColor })
    }
    override func close() {
        guard !isClosed else { return }
        MainActor.assumeIsolated {
            canvas.saveNow()
            EaselFiles.closed(canvas)
            canvas.closeLives()
            canvas.removeFromSuperview()
        }
        super.close()
    }
}

/// Where easels live: one JSON file each, their pictures in a folder of the same name.
@MainActor
enum EaselFiles {
    static var folder: URL {
        let u = AppPaths.supportDir.appendingPathComponent(SettingsSync.easelsName, isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static func store(_ id: UUID) -> JSONStore<Easel> {
        _ = folder
        return JSONStore<Easel>("\(SettingsSync.easelsName)/\(id.uuidString).json", decoder: Easel.documentDecoder())
    }
    static func load(_ id: UUID) -> Easel { store(id).load(or: { Easel(id: id) }) }

    // MARK: Easels open in tabs

    /// A canvas holds what its easel is now; its file follows 0.4 s after an edit (JSONStore.save)
    /// and is written over when the tab closes. So whatever reads or changes an easel that is open
    /// goes through its canvas.
    private final class Open { weak var canvas: EaselCanvasView? }
    private static var open: [UUID: [Open]] = [:]

    static func opened(_ canvas: EaselCanvasView) {
        let entry = Open()
        entry.canvas = canvas
        open[canvas.document.id] = (open[canvas.document.id] ?? []).filter { $0.canvas != nil } + [entry]
    }

    static func closed(_ canvas: EaselCanvasView) {
        let id = canvas.document.id
        open[id]?.removeAll { $0.canvas == nil || $0.canvas === canvas }
        if open[id]?.isEmpty == true { open[id] = nil }
    }

    /// Every canvas open, for cra://debug?easelLives=.
    static var allCanvases: [EaselCanvasView] { open.values.flatMap { $0.compactMap(\.canvas) } }

    /// Every canvas showing the easel, the one opened last at the end.
    static func canvases(for id: UUID) -> [EaselCanvasView] { open[id]?.compactMap(\.canvas) ?? [] }

    static func canvas(for id: UUID) -> EaselCanvasView? { canvases(for: id).last }


    static func propagate(_ document: Easel, from sender: EaselCanvasView) {
        for canvas in canvases(for: document.id) where canvas !== sender {
            canvas.receive(document, editedAt: sender.editedAt)
        }
    }

    /// The easel as it is now: its canvas's, or its file's.
    static func current(_ id: UUID) -> Easel { canvas(for: id)?.document ?? load(id) }

    /// Library ▸ Easels and the capture menu list the easels: this counts the changes they show
    /// (one made, renamed, deleted, a capture added), so a list on screen follows.
    @Observable final class Changes {
        @MainActor static let shared = Changes()
        var count = 0
    }

    static func listChanged() { Changes.shared.count += 1 }

    /// Sync's change to an easel open in a tab, made on each of its canvases: `change` gets what that canvas
    /// shows and returns the easel it shows next, nil to delete it. False when no tab has it open, or it
    /// was deleted here: that canvas saves nothing, so the service writes the file.
    static func changeOpen(_ id: UUID, _ change: (Easel) -> Easel?) -> Bool {
        let shown = canvases(for: id)
        guard !deleted.contains(id), !shown.isEmpty else { return false }
        for each in shown {
            // Deleted on the other Mac (nil for every canvas): the closing canvases write nothing back;
            // their tabs close with `closeTabs`.
            guard let new = change(each.document) else { delete(id); return true }
            if new != each.document { each.replace(with: new) }
        }
        return true
    }

    /// After sync changed the easels: Library lists them again, and one deleted here that a bundle
    /// brought back (Import) saves again, its canvases still loaded (a Favorite) showing Import's copy.
    static func synced() {
        let back = deleted.filter { FileManager.default.fileExists(atPath: store($0).url.path) }
        deleted.subtract(back)
        for id in back {
            let easel = load(id)
            for canvas in canvases(for: id) { canvas.replace(with: easel) }
        }
        listChanged()
    }

    /// Easels deleted this session: a tab still closing must not write one back.
    static var deleted: Set<UUID> = []

    /// Runs the removal a second after a delete; a test runs it when it chooses.
    static var afterDelete: (@escaping @MainActor @Sendable () -> Void) -> Void = {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: $0)
    }

    /// Deleting from Library ▸ Easels: the easel's file and its pictures.
    static func delete(_ id: UUID) {
        deleted.insert(id)
        (canvas(for: id)?.store ?? store(id)).remove()
        EaselFolder.remove(id, in: folder)
        // An edit made just before is written 0.4 s later (JSONStore.save): remove what it writes too, unless Import or
        // a drawing brought the easel back since.
        afterDelete { if deleted.contains(id) { EaselFolder.remove(id, in: folder) } }
        listChanged()
    }

    /// An easel going (Library ▸ Easels ▸ Delete, or deleted on another Mac): every tab showing it
    /// closes through `close`, and none writes it back.
    static func closeTabs(of id: UUID, in store: SidebarStore, close: (UUID) -> Void) {
        deleted.insert(id)
        let url = Easel(id: id).url
        for tab in store.allTabs() where tab.tab?.url == url { close(tab.id) }
    }

    /// Arc's capture menu ▸ Send To…: the capture added below what the easel holds. With `source`
    /// (the page it came from) it is a capture that can go live, else a plain picture.
    static func add(picture png: Data, to id: UUID, source: Easel.Capture? = nil) -> Bool {
        guard !deleted.contains(id) else { return false }
        var easel = current(id)
        let bottom = easel.items.map { $0.frame.y + $0.frame.height }.max() ?? 160
        guard let item = captureItem(png, easel: id, source: source, at: .init(120, bottom + 40)) else { return false }
        // Open in a tab: onto its canvas, which shows it at once and saves it. Written to the file
        // behind the canvas's back, the picture was gone as soon as the canvas saved again.
        if let canvas = canvas(for: id) {
            canvas.sheetView.insert(item)
            return true
        }
        easel.items.append(item)
        return saveCapture(item, in: easel)
    }

    /// File ▸ New Easel: an empty easel, on disk before its tab opens (a canvas writes none), so Library ▸ Easels lists it.
    static var newEaselID: UUID?
    static func create() -> Easel {
        let easel = Easel()
        newEaselID = easel.id
        store(easel.id).saveNow(easel)
        listChanged()
        return easel
    }

    /// Arc's capture menu ▸ New Easel: an easel with the capture on it, under the title.
    static func create(withPicture png: Data, source: Easel.Capture? = nil) -> Easel? {
        var easel = Easel()
        guard let item = captureItem(png, easel: easel.id, source: source, at: .init(120, 160)) else { return nil }
        easel.items = [item]
        return saveCapture(item, in: easel) ? easel : nil
    }

    private static func saveCapture(_ item: Easel.Item, in easel: Easel) -> Bool {
        guard store(easel.id).saveNow(easel) else {
            for name in Easel.files(of: item) {
                try? FileManager.default.removeItem(at: pictures(easel.id).appendingPathComponent(name))
            }
            return false
        }
        listChanged()
        return true
    }

    private static func captureItem(_ png: Data, easel id: UUID, source: Easel.Capture?, at p: Easel.Point) -> Easel.Item? {
        guard let image = NSImage(data: png) else { return nil }
        let name = UUID().uuidString + ".png"
        guard (try? png.write(to: pictures(id).appendingPathComponent(name), options: .atomic)) != nil else { return nil }
        // The capture's size on the page, at most 640 pt across.
        let size = source?.area.map { NSSize(width: $0.width, height: $0.height) } ?? image.size
        let scale = min(1, 640 / max(size.width, size.height, 1))
        let frame = Easel.Rect(x: p.x, y: p.y, width: size.width * scale, height: size.height * scale)
        guard var capture = source else { return Easel.Item(kind: .image(file: name), frame: frame) }
        capture.image = name
        return Easel.Item(kind: .capture(capture), frame: frame)
    }

    static func exportSource(_ selected: UUID?) -> EaselWebExport.Source {
        .init(directory: folder, open: open.compactMapValues { $0.compactMap(\.canvas).last?.document }, deleted: deleted, selected: selected)
    }

    /// Every easel on disk, newest edit first, for Library ▸ Easels.
    static func all() -> [(id: UUID, title: String, edited: Date)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let decoder = Easel.documentDecoder()
        var listed = files.filter { $0.pathExtension == "json" }.compactMap { url -> (id: UUID, title: String, edited: Date)? in
            guard let data = try? Data(contentsOf: url), let e = try? decoder.decode(Easel.self, from: data) else { return nil }
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            // An easel open in a tab has the name on its canvas; its file gets it a moment later.
            let live = canvas(for: e.id)
            return (e.id, live?.document.title ?? e.title, max(date, live?.editedAt ?? .distantPast))
        }
        for id in open.keys where !deleted.contains(id) && !listed.contains(where: { $0.id == id }) {
            if let canvas = canvas(for: id) { listed.append((id, canvas.document.title, Date())) }
        }
        return listed.sorted { $0.edited > $1.edited }
    }
    static func picturesFolder(_ id: UUID) -> URL {
        AppPaths.supportDir
            .appendingPathComponent(SettingsSync.easelsName, isDirectory: true)
            .appendingPathComponent(id.uuidString, isDirectory: true)
    }
    static func pictures(_ id: UUID) -> URL {
        let u = picturesFolder(id)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
}
