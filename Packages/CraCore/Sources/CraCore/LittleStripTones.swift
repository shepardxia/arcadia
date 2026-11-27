import Foundation

/// The Little Window strip's colours for the space "Open in" names (Arc's Little Arc).
///
/// Arc draws the strip from its default theme's dark palette in every space. Measured on 1.168 with
/// the yellow "Victor" space focused, and on 1.172.1, where every sampled pixel stayed the same when
/// switching between two spaces (#329). Only the space's name in "Open in <Space>" takes the space's
/// colour (Arc: `semanticColorPalette.dark.foregroundPrimary`; Victor → #FCEDBC). #549 reported the
/// unthemed strip as a bug; it stays as Arc has it.
public struct LittleStripTones: Equatable, Sendable {
    /// Dark Little Arc 1.174, sampled across the dithered gradient above the address field.
    public static let stripLeft = RGB(37 / 255, 37.5 / 255, 56 / 255)
    public static let stripMiddle = RGB(42 / 255, 37.5 / 255, 56 / 255)
    public static let stripRight = RGB(51.5 / 255, 36.5 / 255, 55.5 / 255)

    public var left: RGB
    public var right: RGB
    /// The space's name in "Open in <Space>", and the Peek buttons' glyphs: the Space's
    /// dark foregroundPrimary color.
    public var spaceName: RGB

    public init(target theme: SpaceTheme, systemDark: Bool) {
        let shown = theme.resolved(systemDark: systemDark)
        left = Self.stripLeft
        right = Self.stripRight
        spaceName = ArcThemeData.color(.foregroundPrimary, theme: shown, dark: true).rgb
    }
}
