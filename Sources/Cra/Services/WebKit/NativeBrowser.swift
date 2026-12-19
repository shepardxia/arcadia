import AppKit
import CraEngine

/// A sidebar tab backed by an AppKit view. BrowserManager attaches it like any other page.
class NativeBrowser: CraBrowser, NativePage {
    private let content: NSView
    private let address: String
    private var closed = false

    private let privateSession: Bool
    private let owningProfile: String?
    override var isIncognito: Bool { privateSession }
    override var profilePath: String? { owningProfile }

    init(content: NSView, address: String, delegate: CraBrowserDelegate?, incognito: Bool, profilePath: String?) {
        privateSession = incognito
        owningProfile = profilePath
        self.content = content
        self.address = address
        super.init()
        self.delegate = delegate
        // BrowserManager associates the browser with its tab after the factory returns.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.closed else { return }
            let title = self.currentTitle
            self.delegate?.browser(self, didChangeURL: self.address)
            self.delegate?.browser(self, didChangeTitle: title)
            self.delegate?.browser?(self, didChangeCommittedLoad: true)
            self.delegate?.browser(self, didChangeLoading: false, canGoBack: false, canGoForward: false)
            self.delegate?.browser(self, didFinishLoadingURL: self.address, title: title, statusCode: 200)
            self.probeBackgroundColor()
        }
    }

    nonisolated func owns(_ url: String) -> Bool { url == address }
    override var containerView: NSView { content }
    override var hostWindow: NSWindow? { nil }
    override var currentURL: String { address }
    override var isLoading: Bool { false }
    override var hasCommittedLoad: Bool { true }
    override var canGoBack: Bool { false }
    override var canGoForward: Bool { false }
    override var isCreated: Bool { !closed }
    override var isClosed: Bool { closed }
    override var hasDevTools: Bool { false }

    override func loadURL(_ url: String) {
        guard url != address else { return }
        _ = delegate?.browser?(self, handsOffNavigationToURL: url, method: "GET")
    }
    override func reload() {}
    override func reloadIgnoringCache() {}
    override func stopLoading() {}
    override func goBack() {}
    override func goForward() {}
    override func setFocused(_ focused: Bool) {}
    override func probeBackgroundColor() {}
    override func executeJavaScript(_ script: String) {}
    override func evaluate(inIsolatedWorld world: String, params: String, completion: @escaping (String?, String?) -> Void) {
        DispatchQueue.main.async { completion(nil, "this tab has no web content") }
    }
    override func sendDevToolsMethod(_ method: String, params: String, completion: @escaping (String?, String?) -> Void) {
        DispatchQueue.main.async { completion(nil, "\(method): this tab has no web content") }
    }
    override func sslStatus() -> CraSSLStatus? { nil }
    override func print() {}
    override func notifyMoveOrResizeStarted() {}

    override func close() {
        guard !closed else { return }
        closed = true
        MainActor.assumeIsolated { content.removeFromSuperview() }
        DispatchQueue.main.async { [self] in delegate?.browserDidClose(self) }
    }
}
