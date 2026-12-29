/// The mouse button of a link click as WebKit reports it (`WKNavigationAction.buttonNumber`): a bit for each button, as in
/// `NSEvent.pressedMouseButtons`, so left is 1, right 2 and middle 4, and 0 is no button. `NSEvent.buttonNumber` counts them
/// instead: the middle one is 2 there. Read as that, a middle click was a plain click on Safari's engine and loaded the link
/// in the page's own tab (#2890; measured with a WKWebView on macOS 26.7.5, 27 Dec 2026).
public enum WebKitMouseButton {
    public static func isMiddle(_ buttonNumber: Int) -> Bool { buttonNumber == 1 << 2 }
}
