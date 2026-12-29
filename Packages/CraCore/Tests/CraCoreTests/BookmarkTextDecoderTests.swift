import CraCore
import Testing

struct BookmarkTextDecoderTests {
    let decode = BookmarkTextDecoder().decode

    @Test func addressesAndNamesDecodeOnce() {
        #expect(decode("?x=1&#38;y=2&#x26;z=3") == "?x=1&y=2&z=3")
        #expect(decode(" J&#xFC;rg  &#X1F680; &#128640; ") == "Jürg  🚀 🚀")
        #expect(decode("&amp;#38; &#38;amp; &#x26;lt; &amp;lt;") == "&#38; &amp; &lt; &lt;")
        #expect(decode("&lt;&gt;&quot;&#39;&amp;") == "<>\"'&")
    }

    @Test func invalidReferencesStayAsWrittenAndDoNotHideTheNextOne() {
        let invalid = "a&b &&#; &#x; &#0; &#xD800; &#1114112; &#123456789123456789; &#12A; &#42"
        #expect(decode(invalid + " &#0000038;") == invalid + " &")
    }
}
