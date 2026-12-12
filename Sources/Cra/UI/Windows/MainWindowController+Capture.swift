import AppKit
import CraCEF
import ImageIO

@MainActor
final class PageCaptureSession {
    private(set) var generation: UInt64 = 0
    var request: UUID?
    var overlay: CaptureOverlay?
    var privateCopyChangeCount: Int?

    func clearPrivateCopy() {
        let board = AppDelegate.pasteboard
        if let privateCopyChangeCount, board.changeCount == privateCopyChangeCount { board.clearContents() }
        privateCopyChangeCount = nil
    }

    func cancel() {
        generation &+= 1
        request = nil
        // The source is going away. Dismiss without restoring focus to it.
        overlay?.onFinish = nil
        overlay?.close()
        overlay = nil
    }
}

/// The mouse can reach its endpoint before Chromium finishes taking the picture.
@MainActor
final class CaptureDrag {
    let start: CGPoint
    private(set) var end: CGPoint
    private(set) var released = false
    private(set) var cancelled = false
    private weak var overlay: CaptureOverlay?

    init(start: CGPoint, end: CGPoint) {
        self.start = start
        self.end = end
    }

    func attach(to overlay: CaptureOverlay) {
        self.overlay = overlay
        overlay.updateDrag(self)
    }

    func move(to point: CGPoint, released: Bool) {
        guard !cancelled, !self.released else { return }
        end = point
        self.released = released
        overlay?.updateDrag(self)
    }

    func cancel() {
        guard !released else { return }
        cancelled = true
        overlay?.close()
    }
}

extension MainWindowController {
    /// Arc's Capture (⇧⌘2 again closes it): the page dims, a click takes the element under the
    /// pointer and a drag a rectangle, then a menu copies, saves or sends it (CaptureOverlay).
    /// Chromium draws the picture it works on (Page.captureScreenshot), so it holds the page
    /// whatever display the window is on and whatever is in front of it.
    /// `liftImageAt` (Capture Image… on an image, page points from its top left): the image there
    /// is taken at once and moves to the middle of the page with the menu beside it, as in Arc.
    func capturePage(liftImageAt point: NSPoint? = nil, in little: LittleWindowController? = nil, drag: CaptureDrag? = nil) {
        let session = little?.pageCapture ?? pageCapture
        if let open = session.overlay, open.isOpen {
            let sameWindow = open.parentWindow === (little?.window ?? self.window)
            open.close()
            if point == nil && drag == nil && sameWindow { return }
        }
        guard session.request == nil, let source = captureSource(in: little) else { return }
        session.cancel()
        let b = source.browser
        let navigation = b.navigationStarts
        let request = UUID()
        session.request = request
        guard let point else { takeCapture(b, liftImageAt: nil, in: little, request: request, drag: drag); return }
        // Where the image is first: the picture is taken with the menu already closed.
        let scale = source.window.backingScaleFactor
        let script = ContentCapture.imageRectScript(x: point.x * scale, y: point.y * scale)
        let params = (try? JSONSerialization.data(withJSONObject: ["expression": script, "returnByValue": true]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        b.evaluate(inIsolatedWorld: PageScript.world, params: params) { [weak self, weak b] result, _ in
            MainActor.assumeIsolated {
                guard session.request == request else { return }
                guard let self, let b else { session.request = nil; return }
                let value = result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                    .flatMap { ($0["result"] as? [String: Any])?["value"] as? [String: Any] }
                guard let value, let source = self.captureSource(in: little), source.browser === b, b.navigationStarts == navigation,
                      let rect = ContentCapture.elementRect(fromPicker: value, scale: scale, pageBounds: CGRect(origin: .zero, size: source.rect.size))
                else { session.request = nil; return }
                self.takeCapture(b, liftImageAt: rect, in: little, request: request)
            }
        }
    }


    static func screenshotImage(_ shot: String?) -> CGImage? {
        guard let shot, let o = try? JSONSerialization.jsonObject(with: Data(shot.utf8)) as? [String: Any],
              let b64 = o["data"] as? String, let png = Data(base64Encoded: b64),
              let source = CGImageSourceCreateWithData(png as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// Testing without the pointer (cra://debug?capturePick=x,y, `deeper=1` as if ⌥ were held): what
    /// a click at that point of the page (points from its top left) would capture. Logs
    /// "capture pick: <tag> x,y wxh" in page points, or "capture pick: nothing".
    func debugCapturePick(at point: NSPoint, deeper: Bool) {
        guard let source = captureSource(in: nil) else { CraLog.note("capture pick: no page"); return }
        let scale = source.window.backingScaleFactor
        let script = ContentCapture.pickerScript(x: point.x * scale, y: point.y * scale)
        let params = (try? JSONSerialization.data(withJSONObject: ["expression": script, "returnByValue": true]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        source.browser.evaluate(inIsolatedWorld: PageScript.world, params: params) { result, _ in
            DispatchQueue.main.async {
                let chosen = result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                    .flatMap { ($0["result"] as? [String: Any])?["value"] as? [String: Any] }
                    .flatMap(ContentCapture.pickerStack(from:))
                    .flatMap { ContentCapture.choose(in: $0, deeper: deeper) }
                guard let chosen, let r = ContentCapture.elementRect(chosen, scale: scale, pageBounds: CGRect(origin: .zero, size: source.rect.size)) else {
                    CraLog.note("capture pick: nothing"); return
                }
                CraLog.note("capture pick: \(chosen.tag) \(Int(r.minX.rounded())),\(Int(r.minY.rounded())) \(Int(r.width.rounded()))x\(Int(r.height.rounded()))")
            }
        }
    }

    /// Testing without the pointer (cra://debug?captureMenu=<typed>&run=<row>): part of the page
    /// captured as Capture Image… does, so the menu shows beside it; `typed` goes in its field,
    /// cra.log lists the rows left, and the row titled `run` is then chosen.
    func debugCaptureMenu(typed: String, run: String?) {
        // A menu already showing takes the text and the choice.
        if let overlay = pageCapture.overlay, overlay.isOpen {
            CraLog.note("capture menu: \(overlay.debugMenu(typed: typed, run: run))")
            return
        }
        guard pageCapture.request == nil, let source = captureSource(in: nil) else { CraLog.note("capture menu: no page"); return }
        let request = UUID()
        pageCapture.request = request
        let rect = CGRect(x: 40, y: 40, width: max(60, min(320, source.rect.width - 80)), height: max(60, min(200, source.rect.height - 80)))
        takeCapture(source.browser, liftImageAt: rect, in: nil, request: request, staysWithoutKeys: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let overlay = self?.pageCapture.overlay, overlay.isOpen else { CraLog.note("capture menu: none"); return }
            CraLog.note("capture menu: \(overlay.debugMenu(typed: typed, run: run))")
        }
    }

    private func takeCapture(_ b: CraBrowser, liftImageAt image: CGRect?, in little: LittleWindowController?, request: UUID,
                             staysWithoutKeys: Bool = false, drag: CaptureDrag? = nil) {
        let session = little?.pageCapture ?? pageCapture
        let navigation = b.navigationStarts
        let lift = image
        b.captureScreenshot(params: #"{"format":"png","captureBeyondViewport":false}"#) { [weak self, weak b] shot, error in
            MainActor.assumeIsolated {
                guard session.request == request else { return }
                guard let shot else {
                    session.request = nil
                    guard let self, let b, self.captureSource(in: little)?.browser === b else { return }
                    self.showCaptureToast("Capture Failed", in: little)
                    return
                }
                CapturePixels.prepare(shot) { [weak self, weak b] pixels in
                    guard session.request == request else { return }
                    session.request = nil
                    guard drag?.cancelled != true, let self, let b, let source = self.captureSource(in: little),
                          source.browser === b, b.navigationStarts == navigation else { return }
                    guard let pixels else { self.showCaptureToast("Capture Failed", in: little); return }
                    let overlay = CaptureOverlay(over: source.window, pageRect: source.rect, pixels: pixels, browser: b)
                    let capturedURL = b.currentURL
                    let original = Easel.webAddress(capturedURL).map { _ in
                        Easel.Capture(url: capturedURL, title: b.currentTitle.isEmpty ? nil : b.currentTitle, image: "", captured: Date())
                    }
                    overlay.staysWithoutKeys = staysWithoutKeys
                    overlay.onFinish = { [weak self, weak overlay, weak b, weak session] action, png in
                        session?.overlay = nil
                        let from = b.flatMap { browser in
                            guard browser.navigationStarts == navigation, browser.currentURL == capturedURL,
                                  let overlay, let rect = overlay.takenRect else { return nil as (browser: CraBrowser, rect: CGRect, page: CGSize)? }
                            return (browser: browser, rect: rect, page: overlay.pageSize)
                        }
                        self?.captureFinished(action, png, in: little, from: from, fallback: original)
                    }
                    session.overlay = overlay
                    if let lift { overlay.lift(lift) }
                    else if let drag { drag.attach(to: overlay) }
                    else { CaptureOverlay.showShortcutTip?(source.window) }
                }
            }
        }
    }

    private func showCaptureOverlay(_ pixels: CapturePixels, over source: (browser: CraBrowser, window: NSWindow, rect: NSRect),
                                    browser b: CraBrowser, lift: CGRect?, in peek: LittleWindowController?, staysWithoutKeys: Bool) {
        let started = CACurrentMediaTime()
        let overlay = CaptureOverlay(over: source.window, pageRect: source.rect, pixels: pixels, browser: b)
        CaptureOverlay.noteBuilt(seconds: CACurrentMediaTime() - started)
        overlay.staysWithoutKeys = staysWithoutKeys
        overlay.onFinish = { [weak self, weak overlay, weak b] action, png in
            let from = b.flatMap { b in overlay?.takenRect.map { (browser: b, rect: $0, page: overlay?.pageSize ?? .zero) } }
            self?.captureFinished(action, png, in: peek, from: from)
        }
        captureOverlay = overlay
        if let lift { overlay.lift(lift) }
    }

    func hasCapture(in peek: LittleWindowController) -> Bool {
        guard let window = peek.window else { return false }
        return captureOverlay?.isOpen == true && captureOverlay?.parentWindow === window
    }

    /// Reveals the host browser window if hidden when an ordinary Little Window sends a capture to
    /// an easel, so the new or updated easel is visible (#835).
    func revealForLittleWindowEasel(from peek: LittleWindowController?) {
        if peek?.isPeek == false, window?.isVisible != true { showWindow(nil) }
    }

    /// Shows a Capture toast on the Little Window when Capture originated there, else on this window (#835).
    func showCaptureToast(_ text: String, in peek: LittleWindowController?) {
        if let peek { peek.showToast(text) } else { showToast(text) }
    }

    /// The focused page on screen, whether its view is embedded in the card or in its own window.
    private func captureSource(in little: LittleWindowController?) -> (browser: CraBrowser, window: NSWindow, rect: NSRect)? {
        let browser: CraBrowser
        let window: NSWindow
        let host: NSWindow?
        if let little {
            guard little.canCapturePage, let b = little.browser, let w = little.window else { return nil }
            browser = b
            window = w
            host = b.hostWindow
        } else {
            guard let rt = browsers.visibleRuntime, let w = self.window else { return nil }
            browser = rt.browser
            window = w
            host = rt.hostWindow
        }
        guard browser.isCreated, !browser.isClosed else { return nil }
        guard let rect = pageScreenRect(browser: browser, host: host) else { return nil }
        return (browser, window, rect)
    }

    func pageScreenRect(_ rt: TabRuntime) -> NSRect? {
        pageScreenRect(browser: rt.browser, host: rt.hostWindow)
    }

    private func pageScreenRect(browser: CraBrowser, host: NSWindow?) -> NSRect? {
        let view = host.flatMap { EmbeddedPages.pageViews(of: $0)?.last } ?? browser.containerView
        guard let w = view.window, !view.isHiddenOrHasHiddenAncestor, view.bounds.width > 1, view.bounds.height > 1 else { return nil }
        return w.convertToScreen(view.convert(view.bounds, to: nil))
    }
}
