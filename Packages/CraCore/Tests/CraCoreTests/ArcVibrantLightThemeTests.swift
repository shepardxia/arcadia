import CraCore
import Foundation
import Testing

/// #2944 (Tracey, Discord): a light see-through (vibrant) theme from Arc lost its second colour. The import put the
/// bottom stop only 30 % of the way from the first base colour to the second, so both stops sat next to each other. Arc
/// draws the second one whole.
struct ArcVibrantLightThemeTests {
    typealias RGBA = SpaceGradient.RGBA

    static func space(_ base: [String], overlay: String? = nil, vibrant: Bool = true, appearance: String = "light") -> [String: Any] {
        func col(_ hex: String) -> [String: Any] {
            let k = HexColor.components(hex)!
            return ["red": k.r, "green": k.g, "blue": k.b, "alpha": 1.0, "colorSpace": "extendedSRGB"]
        }
        let clear: [String: Any] = ["red": 0.0, "green": 0.0, "blue": 0.0, "alpha": 0.0, "colorSpace": "extendedSRGB"]
        let gradient: [String: Any] = ["baseColors": base.map(col), "overlayColors": overlay.map { [clear, col($0)] } ?? [],
                                       "modifiers": ["intensityFactor": 0.8, "noiseFactor": 0.0, "overlay": "grain"],
                                       "translucencyStyle": "light", "wheel": ["analogous": [:]]]
        let half: [String: Any] = ["contentOverBackgroundAppearance": appearance, "isVibrant": vibrant,
                                   "style": ["color": ["_0": ["blendedGradient": ["_0": gradient]]]]]
        return ["customInfo": ["windowTheme": ["background": ["single": ["_0": half]]]]]
    }

    static let pink = "#F5A3C7", teal = "#4FD1C5", green = "#8EE07A"

    static func rgba(_ hex: String) -> RGBA {
        let k = HexColor.components(hex)!
        return RGBA(r: k.r, g: k.g, b: k.b)
    }

    /// Fixtures/arc-vibrant-light-samples.txt: offline Arc 1.177, a 1280×1084 pt window behind another, pink → teal, light
    /// and vibrant at intensity 0.8, without (duo) and with (tri) a green overlay.
    static let samples: [(x: Double, y: Double, duo: [Double], tri: [Double])] = {
        let url = Bundle.module.url(forResource: "arc-vibrant-light-samples", withExtension: "txt", subdirectory: "Fixtures")!
        return try! String(contentsOf: url, encoding: .utf8).split(separator: "\n").compactMap { line in
            let n = line.split(whereSeparator: { " ,|".contains($0) }).compactMap { Double($0) }
            return n.count == 8 ? (n[0], n[1], Array(n[2..<5]), Array(n[5..<8])) : nil
        }
    }()

    /// How far the theme's colours are from Arc's pixels (rms, of 255). The material behind and its veil are grey in both
    /// apps, so whichever grey wash fits best is allowed: what is left is the colours themselves.
    static func misfit(_ theme: SpaceTheme, _ arc: KeyPath<(x: Double, y: Double, duo: [Double], tri: [Double]), [Double]>) -> Double {
        let (base, overlay) = SpaceGradient.layers(theme.colors)
        let stops = base.map(rgba)
        let drawn: [[Double]] = samples.map { p in
            let t = SpaceGradient.position(x: p.x, y: p.y, width: 1280, height: 1084)
            let c = SpaceGradient.color(stops, at: t)
            var out = [c.r, c.g, c.b].map { $0 * 255 * 0.95 + 212 * 0.05 }
            if let o = overlay.map(rgba) {
                let a = SpaceGradient.overlayLayerOpacity(at: p.y / 1084, baseOpacity: 0.95)
                out = zip(out, [o.r, o.g, o.b]).map { $0 + ($1 * 255 - $0) * a }
            }
            return out
        }
        var best = Double.infinity
        for wash in stride(from: 0.0, through: 0.7, by: 0.05) {
            for grey in stride(from: 120.0, through: 255, by: 9) {
                var squares = 0.0
                for (d, p) in zip(drawn, samples) {
                    for (a, b) in zip(d, p[keyPath: arc]) { let e = a + (grey - a) * wash - b; squares += e * e }
                }
                best = min(best, (squares / Double(samples.count * 3)).squareRoot())
            }
        }
        return best
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2944"))
    func theColoursFitArcsPixels() throws {
        try #require(Self.samples.count == 56)
        let duo = try #require(ArcThemeImport.theme(from: Self.space([Self.pink, Self.teal])))
        let tri = try #require(ArcThemeImport.theme(from: Self.space([Self.pink, Self.teal], overlay: Self.green)))
        let two = Self.misfit(duo, \.duo), three = Self.misfit(tri, \.tri)
        #expect(two < 9, "two colours within 9/255 rms of Arc, \(two)")
        #expect(three < 10, "three colours within 10/255 rms of Arc, \(three)")
    }

    /// The second stop is the second base colour, 20 % toward white; the third colour is untouched by it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2944"))
    func theSecondColourComesOverWhole() throws {
        let duo = try #require(ArcThemeImport.theme(from: Self.space([Self.pink, Self.teal])))
        #expect(duo.colors == ["#E7C3D8", "#72DAD1"])
        #expect(duo.vibrant && duo.accent == Self.pink)
        let tri = try #require(ArcThemeImport.theme(from: Self.space([Self.pink, Self.teal], overlay: Self.green)))
        #expect(tri.colors == ["#E7C3D8", "#72DAD1", "#A5E695"])
        // Opaque themes had both colours already.
        let opaque = try #require(ArcThemeImport.theme(from: Self.space([Self.pink, Self.teal], vibrant: false)))
        #expect(opaque.colors == ["#E4A8C7", Self.teal])
    }

    // MARK: Spaces already imported

    /// What Cra up to 1.0.6 saved for the same Arc spaces.
    static let oldDuo = ["#E7C3D8", "#CFC0D2"], oldTri = ["#E7C3D8", "#CFC0D2", "#A5E695"]

    static func load(_ colors: [String], accent: String? = pink, more: [String: Any] = [:]) throws -> SpaceTheme {
        var o: [String: Any] = ["colors": colors, "intensity": 0.8, "noise": 0.0, "appearance": "light", "vibrant": true]
        o["accent"] = accent
        o.merge(more) { $1 }
        return try JSONDecoder().decode(SpaceTheme.self, from: JSONSerialization.data(withJSONObject: o))
    }

    static func apart(_ a: String, _ b: String) -> Double {
        let x = HexColor.components(a)!, y = HexColor.components(b)!
        return max(abs(x.r - y.r), abs(x.g - y.g), abs(x.b - y.b)) * 255
    }

    /// The old stops and the accent (the first base colour as it was) still hold the second base colour, so a saved import
    /// gets it back as the file loads, without Arc.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2944"), arguments: [oldDuo, oldTri])
    func aSavedImportGetsItsSecondColourBack(old: [String]) throws {
        let theme = try Self.load(old)
        #expect(theme.colors.count == old.count && theme.colors[0] == old[0] && theme.colors.last == (old.count == 3 ? old[2] : theme.colors[1]))
        #expect(Self.apart(theme.colors[1], "#72DAD1") <= 3, "\(theme.colors[1])")
        let again = try JSONDecoder().decode(SpaceTheme.self, from: JSONEncoder().encode(theme))
        #expect(again == theme, "once")
    }

    /// Every pair, not only this one: the repair lands on the fresh import, and leaves a repaired or fresh one alone.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2944"))
    func theRepairLandsOnTheFreshImportForEveryPair() throws {
        func hex(_ v: [Double]) -> String { String(format: "#%02X%02X%02X", Int((v[0] * 255).rounded()), Int((v[1] * 255).rounded()), Int((v[2] * 255).rounded())) }
        let levels = [0.0, 0.33, 0.71, 1.0]
        let cube = levels.flatMap { r in levels.flatMap { g in levels.map { [r, g, $0] } } }
        for (i, a) in cube.enumerated() {
            for b in cube + [a.map { min(1, $0 + 0.03) }, a.map { max(0, $0 - 0.06) }, cube[(i + 1) % cube.count].map { $0 * 0.9 + 0.04 }] {
                let fresh = try #require(ArcThemeImport.theme(from: Self.space([hex(a), hex(b)])))
                let kept = try Self.load(fresh.colors, accent: fresh.accent)
                #expect(kept.colors == fresh.colors, "a fresh import of \(hex(a)) \(hex(b)) stays")
                let far = zip(a, b).map { abs($0 - $1) }.max()! * 255
                let x = HexColor.components(hex(a))!, y = HexColor.components(hex(b))!
                let old = zip([x.r, x.g, x.b], [y.r, y.g, y.b]).map { ($0 * 0.7 + $1 * 0.3) * 0.8 + 0.2 }
                let repaired = try Self.load([fresh.colors[0], hex(old)], accent: fresh.accent)
                if far > 40 {
                    #expect(Self.apart(repaired.colors[1], fresh.colors[1]) <= 3, "\(hex(a)) \(hex(b)): \(repaired.colors[1]) for \(fresh.colors[1])")
                }
                #expect(try Self.load(repaired.colors, accent: repaired.accent).colors == repaired.colors, "\(hex(a)) \(hex(b)) twice")
            }
        }
    }

    /// Everything that isn't such an import loads as it was saved: a theme from Cra's editor, a dark, opaque or one-colour
    /// one, one without its accent, and a three-colour space from before 1.0.1, whose stops hold the overlay instead of the
    /// second colour (only Arc's file still has that one).
    @Test(.bug("https://github.com/crabrowser/cra/issues/2944"))
    func otherThemesLoadAsSaved() throws {
        #expect(try Self.load(Self.oldDuo, more: ["key": [Self.pink, Self.teal]]).colors == Self.oldDuo)
        #expect(try Self.load(Self.oldDuo, more: ["appearance": "dark"]).colors == Self.oldDuo)
        #expect(try Self.load(Self.oldDuo, more: ["vibrant": false]).colors == Self.oldDuo)
        #expect(try Self.load(Self.oldDuo, more: ["solid": true]).colors == Self.oldDuo)
        #expect(try Self.load(Self.oldDuo, accent: nil).colors == Self.oldDuo)
        #expect(try Self.load(["#F1E58A", "#FBC67D"], accent: "#F8D558").colors == ["#F1E58A", "#FBC67D"])
        #expect(try Self.load(["#E7C3D8"]).colors == ["#E7C3D8"])
    }

    /// The editor finds a space's dots in Arc's file by its colours: as imported now, as repaired, and as saved before.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2944"))
    func theEditorStillFindsArcsDots() throws {
        let space = Self.space([Self.pink, Self.teal], overlay: Self.green)
        let file = try JSONSerialization.data(withJSONObject: ["sidebar": ["containers": [["spaces": ["id", space]]]]])
        let dots = try #require(ArcThemeImport.pad(from: space))
        #expect(dots.key == [Self.pink, Self.teal, Self.green])
        let fresh = try #require(ArcThemeImport.theme(from: space))
        let repaired = try Self.load(Self.oldTri)
        #expect(ArcThemeImport.pad(for: fresh, inSidebar: file) == dots)
        #expect(ArcThemeImport.pad(for: repaired, inSidebar: file) == dots)
        var before = fresh
        before.colors = Self.oldTri
        #expect(ArcThemeImport.pad(for: before, inSidebar: file) == dots)
        var other = fresh
        other.colors[1] = "#72C0D1"
        #expect(ArcThemeImport.pad(for: other, inSidebar: file) == nil)
    }
}
