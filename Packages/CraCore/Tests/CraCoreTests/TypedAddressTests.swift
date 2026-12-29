import CraCore
import Testing

/// An address in the command bar's field, as ⌘L puts it there with its `https://`, finds the pages it begins (#2927).
struct TypedAddressTests {
    private func score(_ typed: String, title: String, url: String) -> Double {
        let key = CommandBarScore.Key(title: title.lowercased(), url: ChromePageAddress.commandBarPreview(url).lowercased(), host: "")
        return CommandBarScore.score(CommandBarScore.Query(typed), key, url: url)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2927"))
    func anAddressWithItsSchemeFindsThePagesItBegins() {
        // The report: ⌘L on this page, one letter deleted. No page matched an address that had its https://.
        #expect(score("https://duckduckgo.com/?q=tes", title: "test at DuckDuckGo", url: "https://duckduckgo.com/?q=test") == 95)
        #expect(score("http://duckduckgo.com/?q=tes", title: "", url: "https://www.duckduckgo.com/?q=Test") == 95, "http, www. and case don't tell pages apart")
        #expect(score("https://duckduckgo.com/?q=tes", title: "", url: "https://duckduckgo.com/?q=other") == 0)
        #expect(score("https://duck", title: "Duck ponds", url: "https://example.com/duck") == 0, "an address finds addresses, not titles")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2927"))
    func aLongAddressIsReadWhole() {
        // A row's own text stops after 67 characters, and Google's search addresses are far longer.
        let url = "https://www.google.com/search?q=how+to+sharpen+a+kitchen+knife&oq=how+to+sharpen+a+kitchen+knife&sourceid=chrome&ie=UTF-8"
        #expect(score(String(url.dropLast()).lowercased(), title: "how to sharpen a kitchen knife - Google Search", url: url) == 95)
        #expect(score("google.com/search?q=how+to+sharpen+a+kitchen+knife&oq=how+to+sharpen+a+kit", title: "", url: url) == 95, "without https:// too")
        #expect(score("google.com/search?q=how+to+sharpen+a+kitchen+knife&oq=how+to+cook", title: "", url: url) == 0)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2927"))
    func onlyAnAddressIsReadAsOne() {
        #expect(TypedAddress("https://") == nil)
        #expect(TypedAddress("https://www.") == nil)
        #expect(TypedAddress("duckduckgo") == nil)
        #expect(TypedAddress("https://duckduckgo.com/?q=two words") == nil)
        #expect(TypedAddress("cra://settings") == nil)
        // An address shown in Unicode is typed so; the page's own is Punycode.
        #expect(TypedAddress("https://bücher.example/a")?.begins("https://xn--bcher-kva.example/about") == true)
    }

    /// The hits of the letters before serve the next ones only while both are read the same way.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2927"))
    func hitsNarrowOnlyFromAnAddressTheTypedOneExtends() {
        #expect(CommandBarScore.canNarrow(from: "https://duck", to: "https://duckd"))
        #expect(!CommandBarScore.canNarrow(from: "https://", to: "https://d"), "https:// alone finds nothing")
        #expect(!CommandBarScore.canNarrow(from: "https://www", to: "https://www.g"))
        #expect(CommandBarScore.canNarrow(from: "duckduckgo.com", to: "duckduckgo.com/"))
        #expect(CommandBarScore.canNarrow(from: "swi", to: "swif"))
    }
}
