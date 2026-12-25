import AppKit
import CraEngine
import ImageIO

/// What a window hands the page commands that both kinds of window run (#333): the page in front
/// (a browser window's open tab, or a Little Window's or Peek's own page), the window that holds it
/// and that window's toast.
@MainActor
protocol PageCommandHost: AnyObject {
    var pageCapture: PageCaptureSession { get }
    var commandBrowser: CraBrowser? { get }
    /// The page's address and title; nil when the window shows no page.
    var commandPage: (url: String, title: String)? { get }
    var commandWindow: NSWindow? { get }
    /// Where the page sits on screen: Share's list hangs from its top centre.
    var commandPageScreenRect: NSRect? { get }
    /// The page's colour as its toolbar takes it (a CSS hex), for Capture in Portrait Mode's Use Website Color.
    var commandPageColor: String? { get }
    func showCommandToast(_ text: String, subtitle: String?, action: ShinyToast.Action?)
}

extension PageCommandHost {
    func showCommandToast(_ text: String, action: ShinyToast.Action?) {
        showCommandToast(text, subtitle: nil, action: action)
    }
}

/// Share…, Copy URL as Quote, Save Page As, the two page captures and Jump to Selection, on the
/// page of the window in front. A Little Window in front runs them on its own page, not on the tab
/// of the browser window behind it (#333).
@MainActor
enum PageCommands {
    /// File ▸ Share…'s list, kept while it is open.
    private static var sharePicker: NSSharingServicePicker?

    /// File ▸ Share… (GitHub #279): the system's whole share list for the page in front (Arc's has
    /// Add to Reading List, AirDrop, Mail, Notes, Copy, Edit Extensions…), hanging from the top
    /// centre of the page as Arc 1.172.1 shows it.
    static func share(_ host: PageCommandHost) {
        guard let url = host.commandPage.flatMap({ SerializedURL.parse($0.url) }),
              let window = host.commandWindow, let content = window.contentView else { return }
        let page = host.commandPageScreenRect.map { content.convert(window.convertFromScreen($0), from: nil) } ?? content.bounds
        let top = content.isFlipped ? page.minY : page.maxY
        let anchor = NSRect(x: page.midX - 1, y: content.isFlipped ? top : top - 1, width: 2, height: 1)
        let picker = NSSharingServicePicker(items: [url])
        sharePicker = picker
        picker.show(relativeTo: anchor, of: content, preferredEdge: content.isFlipped ? .maxY : .minY)
    }

    /// Arc's Edit ▸ Copy URL as Quote (⌃⇧⌘C): the page's selection in quotes with a link that
    /// scrolls to it (CleanURL.quote; Arc's own link goes through arc.net).
    static func copyURLAsQuote(_ host: PageCommandHost) {
        guard let b = host.commandBrowser, let url = host.commandPage?.url else { return }
        let generation = b.navigationStarts
        b.evaluate(inIsolatedWorld: PageScript.world, params: #"{"expression":"document.getSelection()?.toString()","returnByValue":true}"#) { [weak host, weak b] result, _ in
            MainActor.assumeIsolated {
                guard let host, let b, !b.isClosed, host.commandWindow?.isVisible == true,
                      host.commandBrowser === b, b.navigationStarts == generation, host.commandPage?.url == url else { return }
                let value = result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                let text = (value?["result"] as? [String: Any])?["value"] as? String ?? ""
                guard let quote = CleanURL.quote(text, url: url) else { host.showCommandToast("Select Text to Copy as a Quote", action: nil); return }
                AppDelegate.pasteboard.clearContents()
                AppDelegate.pasteboard.setString(quote, forType: .string)
                host.showCommandToast("Copied Link", subtitle: "With Quote", action: nil)
            }
        }
    }

    /// Arc's File ▸ Save Page As (⇧⌘S): Chrome's two formats, a single-file web archive or the
    /// page's HTML. A PDF is saved as itself, downloaded from its address, as Arc does (GitHub #1699).
    static func savePageAs(_ host: PageCommandHost) {
        guard let b = host.commandBrowser, let window = host.commandWindow, let page = host.commandPage else { return }
        let panel = NSSavePanel()
        let format = SaveFormatPicker(panel: panel, options: [("Web Page, Single File", "mhtml"), ("Web Page, HTML Only", "html")])
        panel.accessoryView = format.view
        let base = page.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = (base.isEmpty ? "Page" : base) + ".mhtml"
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: window) { [weak host] response in
            guard response == .OK, let dest = panel.url else { return }
            let single = format.fileExtension == "mhtml"
            let (method, params) = single
                ? ("Page.captureSnapshot", #"{"format":"mhtml"}"#)
                : ("Runtime.evaluate", #"{"expression":"'<!DOCTYPE html>\n'+document.documentElement.outerHTML","returnByValue":true}"#)
            b.sendDevToolsMethod(method, params: params) { result, error in
                MainActor.assumeIsolated {
                    let o = result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                    let text = single ? o?["data"] as? String : (o?["result"] as? [String: Any])?["value"] as? String
                    guard let text, (try? Data(text.utf8).write(to: dest, options: .atomic)) != nil else {
                        NSLog("Cra: save page failed: %@", error ?? "no data")
                        host?.showCommandToast("Couldn’t Save the Page", action: nil)
                        return
                    }
                    host?.showCommandToast("Page Saved", action: nil)
                }
            }
        }
    }

    static func captureFullPage(_ host: PageCommandHost) {
        host.pageCapture.cancel()
        guard let browser = host.commandBrowser else { return }
        let url = host.commandPage?.url
        let generation = host.pageCapture.generation
        let navigation = browser.navigationStarts
        @MainActor func current() -> Bool {
            host.pageCapture.generation == generation && browser.navigationStarts == navigation && host.commandWindow?.isVisible == true
                && host.commandBrowser === browser && host.commandPage?.url == url
        }
        // Arc's FullPageCaptureDelay is half a second. Fast screenshots go straight to the result.
        let progress = Task { @MainActor in
            try await Task.sleep(for: .milliseconds(500))
            if current() { host.showCommandToast("Capture in Progress", action: nil) }
        }
        Task { @MainActor in
            defer { progress.cancel() }
            let metrics = await captureReply(browser, "Page.getLayoutMetrics", params: "{}")
            guard current() else { return }
            guard let metrics, let layout = try? JSONSerialization.jsonObject(with: Data(metrics.utf8)) as? [String: Any],
                  let size = (layout["cssContentSize"] ?? layout["contentSize"]) as? [String: Any],
                  let width = size["width"] as? Double, let height = size["height"] as? Double,
                  width > 0, height > 0 else {
                host.showCommandToast("Capture Failed", action: nil)
                return
            }
            guard max(width, height) <= 16384 else {
                host.showCommandToast("This page is too large to capture in full", action: nil)
                return
            }
            let params = #"{"format":"png","captureBeyondViewport":true,"clip":{"x":0,"y":0,"width":\#(width),"height":\#(height),"scale":1}}"#
            let result = await captureReply(browser, "Page.captureScreenshot", params: params)
            guard current() else { return }
            guard let result,
                  let png = await Task.detached(priority: .userInitiated, operation: {
                      completeCapture(result, width: width, height: height)
                  }).value else {
                if current() { host.showCommandToast("Capture Failed", action: nil) }
                return
            }
            if current() { deliverCapture(png, to: host) }
        }
    }

    private static func captureReply(_ browser: CraBrowser, _ method: String, params: String) async -> String? {
        await withCheckedContinuation { done in
            browser.sendDevToolsMethod(method, params: params) { result, _ in done.resume(returning: result) }
        }
    }

    /// Verify the bounds in the PNG header before publishing it. Both engines can capture at
    /// display scale, so allow one pixel of rounding in each dimension.
    nonisolated private static func completeCapture(_ json: String, width: Double, height: Double) -> Data? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let base64 = object["data"] as? String, let png = Data(base64Encoded: base64),
              let source = CGImageSourceCreateWithData(png as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Double, let h = info[kCGImagePropertyPixelHeight] as? Double,
              w > 0, h > 0, abs(w * height - h * width) <= width + height else { return nil }
        return png
    }

    /// Decorate the visible tab at its current viewport and scroll position.
    static func capturePortrait(_ host: PageCommandHost, anchor: NSView? = nil, quick: Bool = false) {
        host.pageCapture.cancel()
        let popover = PortraitCapturePopover.shared
        if popover.isShown && !quick { popover.close(); return }
        guard let browser = host.commandBrowser, host.commandWindow != nil else { return }
        let generation = host.pageCapture.generation
        let navigation = browser.navigationStarts
        let url = host.commandPage?.url
        browser.captureScreenshot(params: #"{"format":"png","captureBeyondViewport":false}"#) { [weak browser, weak host, weak anchor] shot, _ in
            MainActor.assumeIsolated {
                guard let host, host.pageCapture.generation == generation, let window = host.commandWindow, window.isVisible,
                      let browser, browser === host.commandBrowser, browser.navigationStarts == navigation, host.commandPage?.url == url else { return }
                guard let image = MainWindowController.screenshotImage(shot) else {
                    host.showCommandToast("Capture Failed", action: nil)
                    return
                }
                guard let content = window.contentView else { return }
                let page = NSImage(cgImage: image, size: CGSize(width: image.width, height: image.height))
                let source = PortraitCapturePopover.Source(page: page, siteColor: PortraitCapture.parseColor(host.commandPageColor),
                                                           wallpaper: desktopPicture(for: window))
                let button = anchor?.window === window ? anchor : nil
                let pageRect = host.commandPageScreenRect.map { content.convert(window.convertFromScreen($0), from: nil) } ?? content.bounds
                popover.show(relativeTo: button?.bounds ?? pageRect, of: button ?? content, edge: button == nil ? .minX : .minY,
                             source: source, quick: quick) { [weak host, weak browser] png, size in
                    guard let host, host.commandWindow?.isVisible == true, host.pageCapture.generation == generation,
                          let browser, host.commandBrowser === browser, browser.navigationStarts == navigation else { return }
                    CraLog.note("portrait capture copied \(Int(size.width))x\(Int(size.height))")
                    deliverCapture(png, to: host)
                }
            }
        }
    }

    /// The window's screen's desktop picture, for Use Desktop Wallpaper; nil when macOS gives none it can draw.
    private static func desktopPicture(for window: NSWindow) -> NSImage? {
        guard let screen = window.screen ?? NSScreen.main, let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue,
              let image = NSImage(contentsOf: url), image.size.width > 0 else { return nil }
        return image
    }

    /// Arc's (and Chrome's) Edit ▸ Find ▸ Jump to Selection (⌘J): the page scrolls its selection into view.
    static func jumpToSelection(_ browser: CraBrowser?) {
        browser?.executeJavaScript("(()=>{const s=getSelection();if(!s.rangeCount)return;const n=s.getRangeAt(0).startContainer;"
            + "(n.nodeType===1?n:n.parentElement)?.scrollIntoView({block:'center'});})()")
    }

    private static func deliverCapture(_ png: Data, to host: PageCommandHost) {
        copyCapture(png, from: host)
        CaptureSound.play()
        host.showCommandToast("Screenshot Copied to Clipboard", action: ShinyToast.Action(title: "Save") { [weak host] in
            guard let host, let window = host.commandWindow else { return }
            saveCapture(png, over: window, host: host)
        })
    }


    // Full-page captures can be many screens tall. Preserve TIFF for apps that request it
    // without decoding and re-encoding the whole image during every copy.
    private final class CaptureTIFF: NSObject, NSPasteboardItemDataProvider {
        func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
            guard type == .tiff, let png = item.data(forType: .png), let tiff = NSImage(data: png)?.tiffRepresentation else { return }
            item.setData(tiff, forType: .tiff)
        }
    }
    private static let captureTIFF = CaptureTIFF()

    static func copyCapture(_ png: Data, from host: PageCommandHost) {
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        item.setDataProvider(captureTIFF, forTypes: [.tiff])
        AppDelegate.pasteboard.clearContents()
        if AppDelegate.pasteboard.writeObjects([item]), host.commandBrowser?.isIncognito == true {
            host.pageCapture.privateCopyChangeCount = AppDelegate.pasteboard.changeCount
        }
    }

    /// The toast's Save: Arc's "Save Capture Image" panel, in Downloads.
    static func saveCapture(_ png: Data, over window: NSWindow, host: PageCommandHost, done: @escaping () -> Void = {}) {
        let panel = NSSavePanel()
        panel.title = "Save Capture Image"
        panel.nameFieldStringValue = captureFileName()
        panel.allowedContentTypes = [.png]
        panel.directoryURL = DownloadsFolder.current
        panel.beginSheetModal(for: window) { [weak host] response in
            guard response == .OK, let url = panel.url else { return done() }
            Task { @MainActor [weak host] in
                defer { done() }
                do {
                    try await Task.detached(priority: .userInitiated) {
                        try png.write(to: url, options: .atomic)
                    }.value
                } catch {
                    NSLog("Cra: saving a capture failed: %@", error.localizedDescription)
                    host?.showCommandToast("Failed to Save Capture", action: nil)
                }
            }
        }
    }

    static func captureFileName() -> String {
        CaptureLibrary.fileName()
    }
}

/// Save Page As's Format pop-up (Chrome's "Web Page, Single File" and "Web Page, HTML Only");
/// switching it swaps the name's extension.
@MainActor
final class SaveFormatPicker: NSObject {
    let view: NSView
    private let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    private weak var panel: NSSavePanel?
    private let options: [(title: String, ext: String)]
    var fileExtension: String { options[popup.indexOfSelectedItem].ext }

    init(panel: NSSavePanel, options: [(title: String, ext: String)]) {
        self.panel = panel
        self.options = options
        let label = NSTextField(labelWithString: "Format:")
        popup.addItems(withTitles: options.map(\.title))
        let row = NSStackView(views: [label, popup])
        row.edgeInsets = NSEdgeInsets(top: 10, left: 20, bottom: 10, right: 20)
        view = row
        super.init()
        popup.target = self
        popup.action = #selector(changed)
    }

    @objc private func changed() {
        guard let panel else { return }
        let name = (panel.nameFieldStringValue as NSString).deletingPathExtension
        panel.nameFieldStringValue = name + "." + fileExtension
    }
}

extension MainWindowController: PageCommandHost {
    var commandBrowser: CraBrowser? { currentBrowser }
    var commandPage: (url: String, title: String)? {
        guard let item = selectedTabID.flatMap({ store.item($0) }), let tab = item.tab else { return nil }
        return (tab.url, item.displayTitle)
    }
    var commandWindow: NSWindow? { window }
    var commandPageScreenRect: NSRect? { browsers.visibleRuntime.flatMap(pageScreenRect) }
    var commandPageColor: String? { browsers.visibleRuntime?.themeColor }
    func showCommandToast(_ text: String, subtitle: String?, action: ShinyToast.Action?) { showToast(text, subtitle: subtitle, action: action) }
}

extension LittleWindowController: PageCommandHost {
    var commandBrowser: CraBrowser? { browser }
    var commandPage: (url: String, title: String)? {
        hasPage ? (currentURL, browser?.currentTitle ?? state.title) : nil
    }
    var commandWindow: NSWindow? { window }
    var commandPageScreenRect: NSRect? {
        guard let view = browser?.containerView, let w = view.window, w === window, !view.isHiddenOrHasHiddenAncestor else { return nil }
        return w.convertToScreen(view.convert(view.bounds, to: nil))
    }
    var commandPageColor: String? { state.themeColor }
    func showCommandToast(_ text: String, subtitle: String?, action: ShinyToast.Action?) { showToast(text, subtitle: subtitle, action: action) }
}

/// Messages' compose window for a capture (#2154): shown over the capture's window, and `done` once it has gone, sent or
/// not, so the capture it came from takes the keys back.
@MainActor
final class CaptureShare: NSObject, NSSharingServiceDelegate {
    private static var live: Set<CaptureShare> = []
    private let window: NSWindow?
    private let done: () -> Void

    private init(window: NSWindow?, done: @escaping () -> Void) {
        self.window = window
        self.done = done
    }

    static func perform(_ service: NSSharingService, items: [Any], from window: NSWindow?, done: @escaping () -> Void) {
        let share = CaptureShare(window: window, done: done)
        live.insert(share)
        service.delegate = share
        service.perform(withItems: items)
    }

    private func end() {
        guard Self.live.remove(self) != nil else { return }
        done()
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, sourceWindowForShareItems items: [Any],
                                    sharingContentScope: UnsafeMutablePointer<NSSharingService.SharingContentScope>) -> NSWindow? {
        MainActor.assumeIsolated { window }
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        MainActor.assumeIsolated { end() }
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        MainActor.assumeIsolated { end() }
    }
}
