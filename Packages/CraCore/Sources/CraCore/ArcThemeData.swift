import Foundation
import CoreGraphics
#if canImport(AppKit)
import AppKit
#endif

/// Arc's Settings ▸ Advanced "Allow websites to get your theme data": pages get the space's
/// semantic palette as CSS variables (`--arc-palette-title` … `--arc-palette-minContrastColor`, names
/// from Arc 1.172.1's binary). Arc stores that palette per space (StorableSidebar.json
/// `semanticColorPalette.appearanceBased`); each slot is the primary palette (shadedDark, midTone,
/// tintedLight) or a mix of it with white or black, fitted to Arc's stored values (exact to 1/255
/// except focus, hover and the light subtitle, within 9/255), and checked live on Arc's default blue
/// space (dark scheme). Arc puts them on the page without touching its DOM (no inline style, no
/// <style>); Cra adopts a stylesheet from its isolated world, which the page's markup doesn't show.
public enum ArcThemeData {
    public struct Color: Equatable, Sendable {
        public var rgb: RGB
        public var alpha: Double
        public init(_ rgb: RGB, _ alpha: Double = 1) { (self.rgb, self.alpha) = (rgb, alpha) }

        /// `#RRGGBBAA`, alpha always written, as Arc writes them (measured live, Arc 1.172.1).
        public var css: String {
            func b(_ v: Double) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
            return String(format: "#%02X%02X%02X%02X", b(rgb.r), b(rgb.g), b(rgb.b), b(alpha))
        }
    }

    public enum Slot: String, CaseIterable {
        case title, subtitle, background, backgroundExtra
        case foregroundPrimary, foregroundSecondary, foregroundTertiary
        case focus, hover, cutoutColor, maxContrastColor, minContrastColor

        fileprivate func derived(shadedDark: @autoclosure () -> RGB, shaded: @autoclosure () -> RGB,
                                 midTone: @autoclosure () -> RGB, tintedLight: @autoclosure () -> RGB, dark: Bool) -> Color {
            switch self {
            case .title: return Color((dark ? RGB.white : .black).mixed(with: shadedDark(), dark ? 0.157 : 0.3))
            case .subtitle: return Color(RGB.black.mixed(with: tintedLight(), dark ? 0.5 : 0.782))
            case .background: return Color((dark ? RGB.black : .white).mixed(with: shadedDark(), dark ? 0.3 : 0.105))
            case .backgroundExtra: return Color((dark ? RGB.black : .white).mixed(with: shadedDark(), dark ? 0.15 : 0.01))
            case .foregroundPrimary: return Color(dark ? tintedLight() : shaded())
            case .foregroundSecondary: return Color(midTone())
            case .foregroundTertiary: return Color(dark ? shaded() : tintedLight())
            case .focus: return Color(RGB.white.mixed(with: shadedDark(), dark ? 0.842 : 0.523), dark ? 0.81 : 1)
            case .hover:
                let base = shadedDark()
                // Older default Spaces saved only the primary palette and focus. Arc's
                // default dark hover mixes 35/48 of its extended-sRGB primary with white.
                if dark, base == SpaceTheme.defaultPrimaryColors["shadedDark"]?.rgb {
                    return Color(RGB.white.mixed(with: base, 35.0 / 48), 0.48)
                }
                return Color(RGB.white.mixed(with: base, dark ? 0.762 : 0.209), dark ? 0.48 : 1)
            case .cutoutColor, .minContrastColor: return Color(dark ? shadedDark() : tintedLight())
            case .maxContrastColor: return Color(dark ? tintedLight() : shadedDark())
            }
        }
    }

    public static func palette(shadedDark: RGB, shaded: RGB, midTone: RGB, tintedLight: RGB, dark: Bool) -> [(String, Color)] {
        Slot.allCases.map { ($0.rawValue, $0.derived(shadedDark: shadedDark, shaded: shaded, midTone: midTone, tintedLight: tintedLight, dark: dark)) }
    }

    public static func color(_ slot: Slot, theme: SpaceTheme, dark: Bool) -> Color {
        if let stored = theme.savedPalette, let c = (dark ? stored.dark : stored.light)[slot.rawValue] {
            return Color(c.rgb, c.alpha)
        }
        return slot.derived(shadedDark: theme.shadedDark, shaded: theme.shaded, midTone: theme.midTone, tintedLight: theme.tintedLight, dark: dark)
    }

    public static func palette(theme: SpaceTheme, dark: Bool) -> [(String, Color)] {
        let stored = dark ? theme.savedPalette?.dark : theme.savedPalette?.light
        let derived = palette(shadedDark: theme.shadedDark, shaded: theme.shaded, midTone: theme.midTone, tintedLight: theme.tintedLight, dark: dark)
        guard let stored else { return derived }
        return derived.map { name, fallback in
            (name, stored[name].map { Color($0.rgb, $0.alpha) } ?? fallback)
        }
    }

    public static func declarations(theme: SpaceTheme, dark: Bool) -> String {
        let shown = theme.resolved(systemDark: dark)
        let background = shown.backdrop
        func css(_ stop: SpaceThemeBackdrop.Stop) -> String {
            #if canImport(AppKit)
            let color = NSColor(red: stop.red, green: stop.green, blue: stop.blue, alpha: stop.alpha)
            if let p3 = color.usingColorSpace(.displayP3) {
                return Color(RGB(p3.redComponent, p3.greenComponent, p3.blueComponent), p3.alphaComponent).css
            }
            #else
            let color = CGColor(srgbRed: stop.red, green: stop.green, blue: stop.blue, alpha: stop.alpha)
            if let space = CGColorSpace(name: CGColorSpace.displayP3),
               let c = color.converted(to: space, intent: .defaultIntent, options: nil)?.components, c.count == 4 {
                return Color(RGB(c[0], c[1], c[2]), c[3]).css
            }
            #endif
            return Color(RGB(stop.red, stop.green, stop.blue), stop.alpha).css
        }
        // Arc exports the Display P3 channel bytes in the page's hex strings.
        var properties = palette(theme: shown, dark: dark).map { name, color in
            let stop = SpaceThemeBackdrop.Stop(red: color.rgb.r, green: color.rgb.g, blue: color.rgb.b, alpha: color.alpha)
            return "--arc-palette-\(name): \(css(stop));"
        }
        if background.base.count == 1, background.overlay == nil {
            properties.append("--arc-background-simple-color: \(css(background.base[0]));")
        } else {
            for (i, stop) in background.base.enumerated() {
                properties.append("--arc-background-gradient-color\(i): \(css(stop));")
            }
            for (i, stop) in (background.overlay ?? []).enumerated() {
                properties.append("--arc-background-gradient-overlay-color\(i): \(css(stop));")
            }
        }
        return properties.joined(separator: " ")
    }

    /// The `:root` declarations a page gets: the palette, then the background's colours.
    public static func declarations(palette: [(String, Color)], gradient: [String]) -> String {
        var out = palette.map { "--arc-palette-\($0.0): \($0.1.css);" }
        // A one-colour theme is Arc's simple background, more colours its gradient (#RRGGBBAA too).
        let colors = gradient.map { HexColor.components($0).map { Color(RGB($0.r, $0.g, $0.b)).css } ?? $0 }
        if colors.count == 1 { out.append("--arc-background-simple-color: \(colors[0]);") }
        else { for (i, c) in colors.prefix(3).enumerated() { out.append("--arc-background-gradient-color\(i): \(c);") } }
        return out.joined(separator: " ")
    }
}
