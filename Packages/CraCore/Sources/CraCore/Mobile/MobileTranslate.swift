import Foundation

/// Translate in the page menu (Arc Search 1.19). Arc Search sends the page to Google Translate;
/// Cra translates on the phone with Apple's Translation framework, so the page never leaves it.
/// The page's visible text is collected node by node, translated in batches, and written back;
/// the originals are kept on the page so "Show Original" puts them back without a reload.
/// The Mac's Translate uses the same scripts on macOS 15 and later (OnDeviceTranslation, #1201).
public enum MobileTranslate {
    /// Most characters in one batch handed to the translator.
    public static let batchCharacters = 4000
    /// Text nodes beyond this many are left as they are (a very long page).
    public static let nodeLimit = 3000

    /// Texts of a page that is followed (`followScript`) are translated up to this many: an endless feed stops there.
    public static let followLimit = 4 * nodeLimit
    /// A text the page itself changes more often than this, a clock's say, is left as the page has it.
    static let editLimit = 5

    /// What the scripts share. `texts`: the text nodes under `root` with letters in them, outside the head (the
    /// tab keeps the page's own title), scripts, styles, code and form fields, in document order. `place`: what is read first is translated first (#2991), since Apple's
    /// translator takes one text at a time: 0 on the screen, 1 below it, 2 above it, 3 not shown (a closed menu).
    /// `write`: a translation goes into its node, with the node's own leading and trailing whitespace, unless the page
    /// has put other words there since.
    private static let functions = """
      const skip = new Set(['HEAD','SCRIPT','STYLE','NOSCRIPT','TEXTAREA','INPUT','SELECT','OPTION','CODE','PRE','KBD','SAMP','SVG','MATH','TEMPLATE','IFRAME']);
      const wanted = node => {
        if (!/\\p{L}/u.test(node.nodeValue)) return false;
        for (let el = node.parentElement; el; el = el.parentElement) {
          if (skip.has(el.tagName) || el.isContentEditable || el.getAttribute('translate') === 'no' || el.classList.contains('notranslate')) return false;
        }
        return true;
      };
      const texts = root => {
        if (root.nodeType === Node.TEXT_NODE) return wanted(root) ? [root] : [];
        const found = [], walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
        while (walker.nextNode()) if (wanted(walker.currentNode)) found.push(walker.currentNode);
        return found;
      };
      const range = document.createRange();
      const place = node => {
        if (node.parentElement?.checkVisibility?.({ visibilityProperty: true }) === false) return 3;
        range.selectNodeContents(node);
        const box = range.getBoundingClientRect();
        if (!box.width || !box.height) return 3;
        return box.bottom <= 0 ? 2 : box.top >= innerHeight ? 1 : 0;
      };
      const write = (state, i, text) => {
        const node = state.nodes[i], original = state.originals[i];
        if (!node || text == null || (node.nodeValue !== original && node.nodeValue !== state.written[i])) return false;
        node.nodeValue = state.written[i] = original.match(/^\\s*/)[0] + text + original.match(/\\s*$/)[0];
        state.known.set(original.trim(), text);
        return true;
      };
    """

    /// Collects the page's visible text, what is on the screen first. Returns the texts (whitespace trimmed); the nodes
    /// stay in `window.__craTranslation` for `applyScript`. A page that is translated already is read afresh: a text that
    /// still shows its translation gives its own words, and what the page has put there since is new. It used to give the
    /// first translation's texts again, so on a site that opens its next page in the same document Translate wrote into
    /// nodes that were gone and the page stayed as it was (#2991).
    public static let collectScript = """
    (() => {
      \(functions)
      const before = window.__craTranslation, own = new Map();
      if (before) {
        before.stop?.();
        before.nodes.forEach((node, i) => { if (before.written[i] != null && node.nodeValue === before.written[i]) own.set(node, before.originals[i]); });
      }
      const nodes = texts(document.body || document.documentElement).map(node => ({ node, at: place(node) }))
        .sort((a, b) => a.at - b.at).map(found => found.node)
        .filter((node, i) => i < \(nodeLimit) || own.has(node));
      const originals = nodes.map(node => own.get(node) ?? node.nodeValue);
      window.__craTranslation = { nodes, originals, written: nodes.map(node => own.has(node) ? node.nodeValue : null), known: new Map(), translated: false };
      return originals.map(text => text.trim());
    })()
    """

    /// Writes `translations` (one per collected text, in order) into the page.
    public static func applyScript(_ translations: [String]) -> String {
        let json = (try? JSONSerialization.data(withJSONObject: translations)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        return """
        (() => {
          const state = window.__craTranslation; if (!state) return 0;
          \(functions)
          const out = \(json);
          out.forEach((text, i) => write(state, i, text));
          state.translated = true;
          return out.length;
        })()
        """
    }

    /// Writes some of the translations (collected text's index → translation) into the page as they come. The Mac writes
    /// each part as Apple's translator hands it over, so the top of a long page reads translated in about a second instead
    /// of after the whole page (#1311).
    public static func applyScript(updates: [Int: String]) -> String {
        let object = Dictionary(uniqueKeysWithValues: updates.map { (String($0.key), $0.value) })
        let json = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return """
        (() => {
          const state = window.__craTranslation; if (!state) return 0;
          \(functions)
          const out = \(json);
          let written = 0;
          for (const key in out) if (write(state, Number(key), out[key])) written++;
          state.translated = true;
          return written;
        })()
        """
    }

    /// The next words a translated page adds or changes (#2991): what loads as it is read, or the next page of a site
    /// that opens it in the same document. A promise of `{"<index>": "<text>"}` as JSON for `applyScript(updates:)`, or
    /// of '' once there is nothing more to follow (Use Original, or another translation). A text that was translated
    /// before is written at once, without asking. Nothing runs while the page's text stands still.
    public static let followScript = """
    (() => {
      const state = window.__craTranslation;
      if (!state || !state.translated) return '';
      \(functions)
      state.wake?.('');
      if (!state.stop) {
        const index = new Map(state.nodes.map((node, i) => [node, i])), edits = new Map();
        // The whole page once: what came while the first texts were being translated.
        const changed = new Set([document.documentElement]);
        let timer = 0;
        const look = () => {
          timer = 0;
          if (!state.wake) return;
          const found = new Set();
          for (const root of changed) if (root.isConnected) for (const node of texts(root)) found.add(node);
          changed.clear();
          const out = {};
          for (const node of found) {
            let i = index.get(node);
            if (i === undefined) {
              if (state.nodes.length >= \(followLimit)) continue;
              i = state.nodes.push(node) - 1;
              index.set(node, i);
            } else {
              if (node.nodeValue === state.written[i] || node.nodeValue === state.originals[i] && state.written[i] == null) continue;
              const count = (edits.get(i) ?? 0) + 1;
              edits.set(i, count);
              if (count > \(editLimit)) continue;
            }
            state.originals[i] = node.nodeValue;
            state.written[i] = null;
            const text = node.nodeValue.trim();
            if (!write(state, i, state.known.get(text))) out[i] = text;
          }
          if (Object.keys(out).length) state.wake(JSON.stringify(out));
        };
        state.schedule = () => { if (!timer && changed.size && state.wake) timer = setTimeout(look, 250); };
        const observer = new MutationObserver(records => {
          for (const record of records) {
            if (record.type === 'characterData') changed.add(record.target);
            else for (const node of record.addedNodes) changed.add(node);
          }
          state.schedule();
        });
        observer.observe(document.documentElement, { childList: true, characterData: true, subtree: true });
        state.stop = () => { observer.disconnect(); clearTimeout(timer); state.stop = null; state.wake?.(''); };
      }
      return new Promise(done => {
        state.wake = words => { state.wake = null; done(words); };
        state.schedule();
      });
    })()
    """

    /// `followScript`'s answer: the new texts by their index, or nil when there is nothing more to follow.
    public static func newTexts(_ json: String?) -> [Int: String]? {
        guard let data = json?.data(using: .utf8), let found = try? JSONDecoder().decode([String: String].self, from: data) else { return nil }
        let texts = Dictionary(uniqueKeysWithValues: found.compactMap { key, text in Int(key).map { ($0, text) } })
        return texts.isEmpty ? nil : texts
    }

    /// Puts the page's own words back.
    public static let restoreScript = """
    (() => {
      const state = window.__craTranslation; if (!state) return 0;
      state.stop?.();
      state.nodes.forEach((node, i) => { if (state.written[i] != null && node.nodeValue === state.written[i]) node.nodeValue = state.originals[i]; });
      state.written.fill(null);
      state.translated = false;
      return state.nodes.length;
    })()
    """

    /// The texts' indices in batches of at most `maxCharacters` (a longer text is a batch of its own).
    public static func batches(_ texts: [String], maxCharacters: Int = batchCharacters) -> [[Int]] {
        var result: [[Int]] = []
        var current: [Int] = []
        var size = 0
        for (index, text) in texts.enumerated() {
            if !current.isEmpty, size + text.count > maxCharacters {
                result.append(current)
                current = []
                size = 0
            }
            current.append(index)
            size += text.count
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    /// A sample of the page's text to tell its language by: the longest texts first, up to `limit` characters.
    public static func languageSample(_ texts: [String], limit: Int = 2000) -> String {
        var sample = ""
        for text in texts.sorted(by: { $0.count > $1.count }) {
            guard sample.count < limit else { break }
            sample += text + " "
        }
        return String(sample.prefix(limit))
    }
}
