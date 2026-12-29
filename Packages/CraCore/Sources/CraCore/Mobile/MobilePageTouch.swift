import Foundation

/// What a page on the iPhone does with a touch itself, so Cra's own swipes and pinch leave it alone (#3013). A game or a
/// map moves under the fingers without scrolling or zooming anything WebKit knows of: MapTap's globe turned and zoomed
/// out under a pinch, and Summarize opened over it. Such a page says so, as the web has it do: in CSS (`touch-action`),
/// or by cancelling the touch as it starts. `script` reads that as a finger comes down and Swift decides here.
public enum MobilePageTouch {
    public struct Claim: OptionSet, Equatable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        /// Sideways drags: no Back or Forward, but from the screen's edge.
        public static let drag = Claim(rawValue: 1)
        /// Pinches: no Summarize and no tab row.
        public static let pinch = Claim(rawValue: 2)
    }

    public static let messageName = "craTouch"

    /// `own` are the touch-actions of what the finger is on and everything around it, `page` those of the page's body
    /// and root element. An element that leaves sideways panning out (`none`, `pan-y`) moves something sideways itself,
    /// as most carousels do. On the whole page `pan-y` only stops it from sliding about, so there `none` alone counts.
    /// A pinch is only the page's with `none`: `pan-x pan-y` is how a page that has no zoom of its own forbids the browser's.
    public static func claim(own: [String], page: [String], cancelled: Bool) -> Claim {
        if cancelled || (own + page).contains(where: { words($0).contains("none") }) { return [.drag, .pinch] }
        return own.contains { !allowsSideways(words($0)) } ? .drag : []
    }

    /// From `script`'s message; nothing for anything else.
    public static func claim(message: Any) -> Claim {
        guard let message = message as? [String: Any] else { return [] }
        return claim(own: message["own"] as? [String] ?? [], page: message["page"] as? [String] ?? [],
                     cancelled: message["cancelled"] as? Bool ?? false)
    }

    private static func words(_ action: String) -> [Substring] { action.split(separator: " ") }

    private static func allowsSideways(_ words: [Substring]) -> Bool {
        words.isEmpty || words.contains { ["auto", "manipulation", "pan-x", "pan-left", "pan-right"].contains($0) }
    }

    /// Only a page with something to say sends a message. Whether the page cancels the touch is known once its own
    /// listeners have run, whichever they are.
    public static let script = """
    (() => {
      const say = body => { try { window.webkit.messageHandlers.\(messageName).postMessage(body); } catch (e) {} };
      window.addEventListener('touchstart', event => {
        const own = [], page = [];
        for (const node of event.composedPath()) {
          if (node.nodeType !== 1) continue;
          const action = getComputedStyle(node).touchAction;
          if (!action || action === 'auto' || action === 'manipulation') continue;
          (node === document.body || node === document.documentElement ? page : own).push(action);
        }
        if (own.length || page.length) say({ own, page, cancelled: false });
        setTimeout(() => { if (event.defaultPrevented) say({ own: [], page: [], cancelled: true }); }, 0);
      }, { capture: true, passive: true });
    })();
    """
}
