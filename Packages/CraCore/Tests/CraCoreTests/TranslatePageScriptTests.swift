import CraCore
import Foundation
import JavaScriptCore
import Testing

/// The scripts that read and write a translated page (MobileTranslate), run on a small stand-in for a document: a list of
/// text nodes with a place on the screen. The translate-follows-page scenario runs them on a real page.
struct TranslatePageScriptTests {
    private func page() throws -> JSContext {
        let js = try #require(JSContext())
        js.evaluateScript(#"""
        var window = this, innerHeight = 800;
        var Node = { TEXT_NODE: 3 }, NodeFilter = { SHOW_TEXT: 4 };
        var timers = [], observers = [];
        function setTimeout(f) { timers.push(f); return timers.length; }
        function clearTimeout() {}
        function run() { const due = timers; timers = []; due.forEach(f => f()); }
        function MutationObserver(f) { this.f = f; this.observe = () => observers.push(this); this.disconnect = () => { observers = observers.filter(o => o !== this); }; }
        function text(value, top, shown = true) {
          const parent = { tagName: 'P', parentElement: null, isContentEditable: false, getAttribute: () => null,
                           classList: { contains: () => false }, checkVisibility: () => shown };
          return { nodeType: 3, nodeValue: value, parentElement: parent, isConnected: true, top };
        }
        var root = { nodeType: 1, isConnected: true, all: [] };
        var document = { body: root, documentElement: root,
          createRange: () => ({ selectNodeContents(n) { this.n = n; }, getBoundingClientRect() { return { width: 10, height: 10, top: this.n.top, bottom: this.n.top + 10 }; } }),
          createTreeWalker: r => { let i = -1; return { get currentNode() { return r.all[i]; }, nextNode: () => ++i < r.all.length }; } };
        function add(node) { root.all.push(node); observers.forEach(o => o.f([{ type: 'childList', addedNodes: [node] }])); return node; }
        function change(node, value) { node.nodeValue = value; observers.forEach(o => o.f([{ type: 'characterData', target: node }])); }
        var answer = 'none';
        function follow(p) { answer = 'none'; Promise.resolve(p).then(v => { answer = v; }); }
        var values = () => root.all.map(n => n.nodeValue).join('|');
        """#)
        js.exceptionHandler = { _, error in Issue.record("\(error?.toString() ?? "script error")") }
        return js
    }

    private func follow(_ js: JSContext) { js.evaluateScript("follow(\(MobileTranslate.followScript))") }

    private func answer(_ js: JSContext) -> [Int: String]? {
        js.evaluateScript("run()")
        return MobileTranslate.newTexts(js.evaluateScript("answer").toString())
    }

    /// The closed menu, first in the page's code, no longer goes before what is on the screen.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2991"))
    func whatIsOnTheScreenIsTranslatedFirst() throws {
        let js = try page()
        js.evaluateScript("add(text('Menü', 0, false)); add(text('Oben', -500)); add(text('Unten', 2000)); add(text(' Titel ', 100)); add(text('12:30', 5)); add(text('Text', 200))")
        #expect(js.evaluateScript(MobileTranslate.collectScript).toArray() as? [String] == ["Titel", "Text", "Unten", "Oben", "Menü"])
        js.evaluateScript(MobileTranslate.applyScript(updates: [0: "Title"]))
        #expect(js.evaluateScript("values()").toString() == "Menü|Oben|Unten| Title |12:30|Text")
    }

    /// Translate on a site that opened its next page in place reads the page there is now. A text still showing its
    /// translation gives its own words, and Use Original leaves what the page has written itself.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2991"))
    func aTranslatedPageIsReadAfresh() throws {
        let js = try page()
        js.evaluateScript("add(text('Kopf', 0)); add(text('Eins', 20))")
        js.evaluateScript(MobileTranslate.collectScript)
        js.evaluateScript(MobileTranslate.applyScript(["Head", "One"]))
        js.evaluateScript("root.all.pop(); add(text('Zwei', 20))")
        #expect(js.evaluateScript(MobileTranslate.collectScript).toArray() as? [String] == ["Kopf", "Zwei"])
        js.evaluateScript("root.all[1].nodeValue = 'Drei'")
        js.evaluateScript(MobileTranslate.applyScript(["Head", "Two"]))
        #expect(js.evaluateScript("values()").toString() == "Head|Drei", "a late translation doesn't replace newer words")
        js.evaluateScript(MobileTranslate.restoreScript)
        #expect(js.evaluateScript("values()").toString() == "Kopf|Drei")
    }

    /// What the page adds or changes later is asked for; a text translated before is written at once.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2991"))
    func newWordsAreFollowed() throws {
        let js = try page()
        js.evaluateScript("add(text('Kopf', 0))")
        js.evaluateScript(MobileTranslate.collectScript)
        js.evaluateScript("var early = add(text('Früh', 20))")
        js.evaluateScript(MobileTranslate.applyScript(["Head"]))
        follow(js)
        #expect(answer(js) == [1: "Früh"], "added while the first texts were translated")
        js.evaluateScript(MobileTranslate.applyScript(updates: [1: "Early"]))
        follow(js)
        #expect(answer(js) == nil && js.evaluateScript("answer").toString() == "none", "its own writes aren't news")
        js.evaluateScript("add(text('Kopf', 40)); change(early, 'Spät')")
        #expect(answer(js) == [1: "Spät"])
        #expect(js.evaluateScript("values()").toString() == "Head|Spät|Head")
        js.evaluateScript(MobileTranslate.applyScript(updates: [1: "Late"]))
        follow(js)
        js.evaluateScript(MobileTranslate.restoreScript)
        #expect(js.evaluateScript("answer").toString() == "" && js.evaluateScript("observers.length").toInt32() == 0, "Use Original ends it")
        #expect(js.evaluateScript("values()").toString() == "Kopf|Spät|Kopf")
        follow(js)
        #expect(js.evaluateScript("answer").toString() == "")
    }

    /// A clock on the page isn't translated for ever.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2991"))
    func aTextThatKeepsChangingIsLeftAlone() throws {
        let js = try page()
        js.evaluateScript("var clock = add(text('vor 0 Sekunden', 0))")
        js.evaluateScript(MobileTranslate.collectScript)
        js.evaluateScript(MobileTranslate.applyScript(["0 seconds ago"]))
        var asked = 0
        for second in 1...20 {
            follow(js)
            js.evaluateScript("change(clock, 'vor \(second) Sekunden')")
            guard let new = answer(js) else { continue }
            asked += 1
            js.evaluateScript(MobileTranslate.applyScript(updates: new.mapValues { $0 + "!" }))
        }
        #expect(asked == 5)
        #expect(MobileTranslate.newTexts("") == nil && MobileTranslate.newTexts(nil) == nil && MobileTranslate.newTexts("{}") == nil)
    }
}
