import CraCore
import Testing

struct BookmarkHTMLTests {
    @Test func whitespaceAndQuotesKeepTheFolderAndItsLinks() {
        let html = """
            <dt> <h3 personal_toolbar_folder = 'TRUE'>Bar</H3>
            <dl><p>
            <DT>
                <a title='1 > 0' data-href="other" HREF = 'https://example.com/a?x=1&amp;y=2'>One</a>
            <DT><A
                href = "https://example.com/b" ICON="icon">Two</A>
            </dl>
            """
        #expect(BookmarkHTML.entries(in: html) == [
            .folder("Bar", toolbar: true),
            .bookmark("One", url: "https://example.com/a?x=1&amp;y=2"),
            .bookmark("Two", url: "https://example.com/b"),
            .endFolder,
        ])
    }

    @Test func onlyTheNamedAttributeCounts() {
        let html = """
            <DT><H3 DATA-PERSONAL_TOOLBAR_FOLDER="true">Folder</H3>
            <DT><A DATA-HREF="other">No address</A>
            <DT><A TITLE='the HREF="wrong" one'>No address either</A>
            <DT><A HREF="right" DATA-HREF="other">Keep</A>
            """
        #expect(BookmarkHTML.entries(in: html) == [.folder("Folder", toolbar: false), .bookmark("Keep", url: "right")])
    }

    /// A page reads these, and Cra did before it told attributes apart: a quote only opens a value after its `=`.
    @Test(arguments: [
        #"<A HREF="right" TAGS="a"b">One</A>"#,
        #"<A TAGS="a"b" HREF="right">One</A>"#,
        #"<A HREF="right" TITLE=don't>One</A>"#,
        #"<A ADD_DATE="1"HREF="right" PRIVATE>One</A>"#,
    ])
    func untidyAttributesStillImport(_ link: String) {
        let next = #"<DT><A HREF="next">it's "Two"</A>"#
        #expect(BookmarkHTML.entries(in: "<DT>" + link + "\n" + next)
            == [.bookmark("One", url: "right"), .bookmark(#"it's "Two""#, url: "next")])
    }
}
