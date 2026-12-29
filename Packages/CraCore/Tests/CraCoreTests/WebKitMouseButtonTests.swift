import CraCore
import Testing

struct WebKitMouseButtonTests {
    /// What WKWebView reported for real presses of each button on a link (macOS 26.7.5).
    @Test(.bug("https://github.com/crabrowser/cra/issues/2890"))
    func theMiddleButtonIsWebKitsFour() {
        #expect(WebKitMouseButton.isMiddle(4))
        // No button (a key, a script), left, right.
        for other in [0, 1, 2] { #expect(!WebKitMouseButton.isMiddle(other)) }
    }
}
