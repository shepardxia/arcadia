import Foundation

/// How a space's own picture is drawn (not in Arc). A picture of one colour (a logo drawn in black, say) is always in the
/// theme's ink, as a symbol is. One of several colours has them while its space is open, and is in two shades of the ink
/// while it's closed, so its shapes can still be told apart.
public enum SpaceIconTint {
    public enum Style: Equatable, Sendable {
        case ownColors
        /// One ink for the whole picture: a template the view tints.
        case ink
        case twoShades
    }

    public static func style(isOneColor: Bool, open: Bool) -> Style {
        if isOneColor { return .ink }
        return open ? .ownColors : .twoShades
    }

    /// The ink's strength at the faint end of the two shades: clearly weaker than full ink, and still seen at a closed
    /// space's 0.45 opacity.
    static let faintest = 0.34
    /// Pixels at least this opaque count; softer ones are the edges' antialiasing.
    static let minimumAlpha: UInt8 = 26
    /// Unpremultiplied channels this far apart (of 255) are still the same colour.
    static let tolerance = 24

    /// `rgba`: 8-bit RGBA pixels, premultiplied. True when the picture has opaque pixels and they share one colour.
    public static func isOneColor(rgba: [UInt8]) -> Bool {
        var first: (Int, Int, Int)?
        var i = 0
        while i + 3 < rgba.count {
            let a = Int(rgba[i + 3])
            if a >= Int(minimumAlpha) {
                let c = (Int(rgba[i]) * 255 / a, Int(rgba[i + 1]) * 255 / a, Int(rgba[i + 2]) * 255 / a)
                if let f = first {
                    if abs(c.0 - f.0) > tolerance || abs(c.1 - f.1) > tolerance || abs(c.2 - f.2) > tolerance { return false }
                } else {
                    first = c
                }
            }
            i += 4
        }
        return first != nil
    }

    /// `rgba` (as isOneColor takes it) in two shades of `ink`. The part that stands out most from the
    /// background gets the full ink: the picture's darkest on a light theme, its lightest on a dark one. The shades run
    /// over the picture's own range, so close colours are told apart too.
    public static func twoShades(rgba: [UInt8], ink: (r: UInt8, g: UInt8, b: UInt8, a: UInt8), dark: Bool) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: rgba.count)
        let starts = stride(from: 0, to: rgba.count - rgba.count % 4, by: 4)
        let seen = starts.lazy.filter { rgba[$0 + 3] >= minimumAlpha }.map { lightness(rgba, at: $0) }
        guard let low = seen.min(), let high = seen.max() else { return out }
        for i in starts where rgba[i + 3] > 0 {
            let tone = high > low ? min(1, max(0, (lightness(rgba, at: i) - low) / (high - low))) : 1
            let alpha = Double(rgba[i + 3]) / 255 * Double(ink.a) / 255 * (faintest + (1 - faintest) * (dark ? tone : 1 - tone))
            out[i] = UInt8((Double(ink.r) * alpha).rounded())
            out[i + 1] = UInt8((Double(ink.g) * alpha).rounded())
            out[i + 2] = UInt8((Double(ink.b) * alpha).rounded())
            out[i + 3] = UInt8((255 * alpha).rounded())
        }
        return out
    }

    /// 0 for black to 1 for white, of the pixel at `i` without its transparency.
    private static func lightness(_ rgba: [UInt8], at i: Int) -> Double {
        (0.2126 * Double(rgba[i]) + 0.7152 * Double(rgba[i + 1]) + 0.0722 * Double(rgba[i + 2])) / Double(rgba[i + 3])
    }
}
