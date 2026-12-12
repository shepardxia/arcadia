import AppKit
import CraCEF

@MainActor
final class MainWindowController: NSWindowController {
    let browsers = CaptureTestBrowsers()
    let pageCapture = PageCaptureSession()
    var onCaptureFinished: ((CaptureOverlay.Action?, Data?) -> Void)?
    /// Where the last capture came from (page points, the page's size): an easel keeps it.
    var capturedFrom: (rect: CGRect, page: CGSize)?

    func showToast(_ text: String) {}

    func captureFinished(_ action: CaptureOverlay.Action?, _ png: Data?, in peek: LittleWindowController? = nil,
                         from: (browser: CraBrowser, rect: CGRect, page: CGSize)? = nil, fallback: Easel.Capture? = nil) {
        capturedFrom = from.map { ($0.rect, $0.page) }
        onCaptureFinished?(action, png)
    }
}

@MainActor
final class LittleWindowController: NSWindowController {
    var browser: CraBrowser?
    let pageCapture = PageCaptureSession()
    weak var captureDestination: MainWindowController?
    var hasPage = true
    var isCard = false
    var isPeek = true
    var isParked = false
    var closingPeek = false

    func showToast(_ text: String) {}
}

@MainActor
final class CaptureTestBrowsers {
    var visibleRuntime: TabRuntime?
}

@MainActor
final class TabRuntime {
    let browser: CraBrowser
    var hostWindow: NSWindow?

    init(browser: CraBrowser) { self.browser = browser }
}

enum EmbeddedPages {
    static func pageViews(of window: NSWindow) -> [NSView]? { window.contentView?.subviews }
}
