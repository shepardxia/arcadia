import CraEngine
import Foundation

/// Follows the selection in the document represented by a window's sidebar address.
@MainActor
final class QuoteSelectionObserver {
    private weak var browser: CraBrowser?
    private var page: UUID?
    private var navigation = 0
    private var token = UUID()

    func follow(_ candidate: CraBrowser?, page id: UUID?, changed: @escaping (UUID?) -> Void) {
        let source = candidate.flatMap { browser -> CraBrowser? in
            guard browser.hasCommittedLoad, let scheme = URL(string: browser.currentURL)?.scheme,
                  ["http", "https"].contains(scheme) else { return nil }
            return browser
        }
        let pageID = source == nil ? nil : id
        let generation = source?.navigationStarts ?? 0
        guard source !== browser || pageID != page || generation != navigation else { return }
        if let previous = browser, !previous.isClosed {
            let cancel = "window.__craQuoteWait?.token === '\(token)' && window.__craQuoteWait.cancel()"
            previous.evaluate(inIsolatedWorld: PageScript.world, params: Self.params(cancel)) { _, _ in }
        }
        token = UUID()
        page = pageID
        navigation = generation
        browser = source
        changed(nil)
        if let source, let pageID { wait(source, page: pageID, token: token, previous: nil, changed: changed) }
    }

    private func wait(_ source: CraBrowser, page: UUID, token: UUID, previous: Bool?, changed: @escaping (UUID?) -> Void) {
        // Resolve once when eligibility changes. No repeated timer, and only the boolean crosses
        // into the browser until the user actually copies the quote.
        let last = previous.map { $0 ? "true" : "false" } ?? "null"
        let js = """
        new Promise(resolve => {
          const previous = \(last);
          const finish = value => {
            document.removeEventListener('selectionchange', read);
            window.removeEventListener('pagehide', cancel);
            delete window.__craQuoteWait;
            resolve(value);
          };
          const cancel = () => finish(null);
          const read = () => {
            const s = document.getSelection();
            const selected = !!s && !s.isCollapsed && !!s.toString().trim();
            if (selected !== previous) finish(selected);
          };
          window.__craQuoteWait?.cancel();
          window.__craQuoteWait = { token: '\(token)', cancel };
          document.addEventListener('selectionchange', read);
          window.addEventListener('pagehide', cancel);
          read();
        })
        """
        source.evaluate(inIsolatedWorld: PageScript.world, params: Self.params(js), ifCurrent: { [weak self] in
            self?.token == token
        }) { [weak self, weak source] reply, _ in
            MainActor.assumeIsolated {
                guard let self, let source, self.token == token, let reply,
                      let result = try? JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any],
                      let selected = (result["result"] as? [String: Any])?["value"] as? Bool else { return }
                changed(selected ? page : nil)
                self.wait(source, page: page, token: token, previous: selected, changed: changed)
            }
        }
    }

    private static func params(_ expression: String) -> String {
        let data = try! JSONSerialization.data(withJSONObject: ["expression": expression, "awaitPromise": true, "returnByValue": true])
        return String(decoding: data, as: UTF8.self)
    }
}
