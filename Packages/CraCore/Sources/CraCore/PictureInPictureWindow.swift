/// Chromium's Picture in Picture windows, the video's and the Document one (Google Meet's call), as accessibility
/// clients see them.
///
/// Arc's Picture in Picture stays on screen when AeroSpace shows another workspace; Cra's stayed behind on the
/// workspace it opened on (live, 29 Nov 2026). AeroSpace keeps a standard window in its workspace and hides it with
/// it (`WindowManagers.workspaceHolds`), and Chromium's window answers AXStandardWindow. It answers
/// AXSystemFloatingWindow instead, from its first appearance: AeroSpace sorts a window once, when it first sees it.
/// The title, its buttons and the page inside stay where VoiceOver finds them; VoiceOver calls it a "system floating
/// window" rather than a "standard window".
public enum PictureInPictureWindow {
    public static let subrole = "AXSystemFloatingWindow"

    /// Whether a window is one of Chromium's Picture in Picture windows: Chromium's (`NativeWidgetMac…`), floating
    /// and top-level (Chromium's bubbles and menus are child windows).
    public static func isChromiums(className: String, floating: Bool, hasParent: Bool) -> Bool {
        className.hasPrefix("NativeWidgetMac") && floating && !hasParent
    }

    /// The subrole a window answers, given AppKit's.
    public static func subrole(appKit: String?, className: String, floating: Bool, hasParent: Bool) -> String? {
        isChromiums(className: className, floating: floating, hasParent: hasParent) ? subrole : appKit
    }

    /// How opaque a window is, given what Chromium asks for. Chromium fades its Picture in Picture window in over half
    /// a second, a step at a time on the main thread, which a tab switch keeps busy: the video came up late and in
    /// jumps (#2889). Arc's is there from one frame to the next, so the video's window under Cra's overlay
    /// (`underOverlay`) is opaque from the start and stays so.
    public static func opacity(asked: Double, underOverlay: Bool) -> Double { underOverlay ? 1 : asked }
}
