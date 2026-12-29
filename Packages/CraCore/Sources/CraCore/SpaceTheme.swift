import Foundation

/// Where the theme editor's pad puts a second and third colour (Arc: the saved theme's `wheel`, #632);
/// SpaceColorWheel places them. Here, with the theme, so a file that reads themes needs no more.
public enum SpaceThemeWheel: String, Codable, Sendable, CaseIterable {
    /// +40°, then −40°: a page-2 swatch.
    case analogous
    /// Across the wheel: 180°, or 150° and 210° (Arc's spelling, as its file has it).
    case complimentary
}

public enum SpaceThemeTexture: String, CaseIterable, Codable, Sendable {
    case grain, sand, denim, tweed

    /// Arc 1.174's window texture encoder scales the noise factor for each material.
    public var strength: Double {
        switch self {
        case .grain: 0.80
        case .sand: 0.15
        case .denim: 0.60
        case .tweed: 0.40
        }
    }
}

/// The original Arc stops, before deriving contrast and toolbar colors.
public struct SpaceThemeBackdrop: Codable, Equatable, Sendable {
    public struct Stop: Codable, Equatable, Sendable {
        public var red, green, blue, alpha: Double
        public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
            self.red = red
            self.green = green
            self.blue = blue
            self.alpha = alpha
        }
        public var hex: String {
            func byte(_ value: Double) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
            return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
        }

        public init?(hex: String) {
            guard let c = HexColor.components(hex) else { return nil }
            self.init(red: c.r, green: c.g, blue: c.b)
        }
    }
    public enum Translucency: String, Codable, Sendable { case light, dark, auto }
    public var wheel: SpaceThemeWheel?
    public var translucency: Translucency?
    public var base: [Stop]
    /// A gradient can have no overlay stops. A simple color has no overlay field.
    public var overlay: [Stop]?
    /// A basic color has no intensity modifier.
    public var intensity: Double?
    /// The empty color wheel uses Arc’s original two-stop background, including levels outside sRGB.
    static func colourless(dark: Bool, intensity: Double) -> Self {
        let stops: [Stop] = dark ? [
            .init(red: 0.0030348505824804306, green: 0.00801163725554943, blue: 0.12423918396234512),
            .init(red: 0.10257645696401596, green: -0.0005694620776921511, blue: 0.12350984662771225),
        ] : [
            .init(red: 0.7825282216072083, green: 0.7924899458885193, blue: 1.0133761167526245),
            .init(red: 1.0203664302825928, green: 0.8975197672843933, blue: 0.8998938202857971),
        ]
        return .init(base: stops, overlay: [], intensity: intensity, translucency: dark ? .dark : .light, wheel: .complimentary)
    }
    var handles: [Stop] {
        var result = Array(base.prefix(2))
        if let third = overlay?.last(where: { $0.alpha > 0 }) { result.append(third) }
        return result
    }

    public init(base: [Stop], overlay: [Stop]?, intensity: Double?, translucency: Translucency? = nil, wheel: SpaceThemeWheel? = nil) {
        self.wheel = wheel
        self.translucency = translucency
        self.base = base
        self.overlay = overlay
        self.intensity = intensity
    }
}

public struct SpaceTheme: Codable, Equatable {
    /// Arc stores one primary palette for the whole Space, independently of its background variants.
    public struct SavedPalette: Codable, Equatable, Sendable {
        public typealias Colors = [String: SpaceThemeBackdrop.Stop]
        public var primary: Colors
        public var light: Colors
        public var dark: Colors
    }
    /// Arc's default Space has the same four primaries in both appearances.
    static let defaultPrimaryColors: SavedPalette.Colors = [
        "midTone": .init(red: 0.5139257535271398, green: 0.5381175653059538, blue: 1.0143413391776335),
        "shaded": .init(red: 0.1841973066329956, green: 0.22479963302612305, blue: 1.0240697860717773),
        "shadedDark": .init(red: 0.12237322284034358, green: 0.16605252072365362, blue: 1.0258938698644293),
        "tintedLight": .init(red: 0.9260863121448228, green: 0.9297649806557461, blue: 1.0021807805599507),
    ]
    public var savedPalette: SavedPalette?

    /// One or two hex colors blended into a gradient (Arc: blendedGradient.baseColors).
    public var colors: [String] {
        didSet {
            if colors != oldValue {
                extendedColors = nil
                lightTranslucency = nil
            }
        }
    }
    /// 0...1, how saturated the gradient is rendered (Arc: intensityFactor).
    public var intensity: Double
    /// 0...1 grain overlay (Arc: noiseFactor).
    public var noise: Double
    private var storedTexture: SpaceThemeTexture?
    public var texture: SpaceThemeTexture {
        get { storedTexture ?? overlay ?? .grain }
        set {
            storedTexture = newValue == .grain ? nil : newValue
            overlay = storedTexture
        }
    }

    private enum CodingKeys: String, CodingKey {
        case extendedColors, lightTranslucency, savedPalette, colors, intensity, noise, background, appearance, vibrant, accent, solid, dark, key, wheel, overlay
        case storedTexture = "texture"
    }

    public var background: SpaceThemeBackdrop? = nil
    /// "auto" | "light" | "dark" (Arc: contentOverBackgroundAppearance).
    public var appearance: String
    /// Arc's isVibrant: the gradient is laid over the blurred desktop at
    /// `intensity` opacity instead of being painted opaque.
    public var vibrant: Bool = false
    /// The theme's raw first colour (Arc's base colour); drives the toolbar band.
    public var accent: String? = nil
    /// Arc's one-colour theme (blendedSingleColor): a flat fill laid over a dark, slightly
    /// see-through material, at `intensity` (SpacePalette.solidAlpha), not a gradient.
    public var solid: Bool = false
    /// Arc's Auto theme (background.appearanceBased): with `appearance` "auto" the space follows
    /// macOS, the fields above are its light half and this is the half shown while macOS is dark.
    /// nil on an "auto" theme with one set of colours (saved before 0.1.29, the old Edit Space sheet's
    /// Auto, a Zen import): it stays on the side its colours suit whatever macOS shows. The theme
    /// editor's Auto always writes both halves (SpaceThemeVariants).
    public var dark: Variant? = nil
    /// The theme editor's pad colours the theme was built from (Arc: the editor's key colour and
    /// the ones its wheel adds); nil for a preset or an import, whose own colours go on the pad.
    public var key: [String]? = nil
    /// The pad's wheel for two or three `key` colours (Arc: the saved theme's `wheel`), which + , −
    /// and a drag place them on (#632); nil for one colour, a preset or an import, and for a theme
    /// saved before 0.1.53 (SpaceColorPresets.wheel(of:) then picks it).
    public var wheel: SpaceThemeWheel? = nil
    /// The grain's texture as saved (Arc's `overlay`): nil is grain, so a theme from before #1293, or with grain, saves
    /// as it did. Read and set it as `texture`.
    public private(set) var overlay: ThemeOverlay? = nil
    /// Optional raw extended-sRGB [r, g, b] channels for wide-gamut Display P3 colors imported from Arc when any
    /// component falls outside [0, 1]; nil for standard sRGB themes.
    public var extendedColors: [[Double]]? = nil
    /// Arc's `translucencyStyle == "light"` on a vibrant dark theme: uses Arc's lighter backdrop (`solidActive` /
    /// `solidInactive`) instead of the darker macOS Dark one-colour or dark-gradient material.
    public var lightTranslucency: Bool? = nil

    /// One half of an Auto theme: everything but the appearance, which is the half's own.
    public struct Variant: Codable, Equatable {
        public var colors: [String] {
            didSet {
                if colors != oldValue {
                    extendedColors = nil
                    lightTranslucency = nil
                }
            }
        }
        public var intensity: Double
        public var noise: Double
        public var texture: SpaceThemeTexture = .grain
        public var background: SpaceThemeBackdrop? = nil
        public var vibrant: Bool = false
        public var accent: String? = nil
        public var solid: Bool = false
        public var extendedColors: [[Double]]? = nil
        public var lightTranslucency: Bool? = nil

        /// A half written without `vibrant` or `solid` (by hand, or by a later Cra that drops them)
        /// reads them as off instead of failing the file.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            colors = try c.decode([String].self, forKey: .colors)
            intensity = try c.decode(Double.self, forKey: .intensity)
            noise = try c.decodeIfPresent(Double.self, forKey: .noise) ?? 0
            background = try c.decodeIfPresent(SpaceThemeBackdrop.self, forKey: .background)
            texture = (try? c.decode(SpaceThemeTexture.self, forKey: .texture)) ?? .grain
            vibrant = try c.decodeIfPresent(Bool.self, forKey: .vibrant) ?? false
            accent = try c.decodeIfPresent(String.self, forKey: .accent)
            solid = try c.decodeIfPresent(Bool.self, forKey: .solid) ?? false
            extendedColors = try c.decodeIfPresent([[Double]].self, forKey: .extendedColors)
            lightTranslucency = try c.decodeIfPresent(Bool.self, forKey: .lightTranslucency)
        }

        public init(colors: [String], intensity: Double, noise: Double, vibrant: Bool = false, accent: String? = nil, solid: Bool = false, texture: SpaceThemeTexture = .grain, background: SpaceThemeBackdrop? = nil,
                    extendedColors: [[Double]]? = nil, lightTranslucency: Bool? = nil) {
            self.colors = colors
            self.intensity = intensity
            self.noise = noise
            self.background = background
            self.texture = texture
            self.vibrant = vibrant
            self.accent = accent
            self.solid = solid
            self.extendedColors = extendedColors
            self.lightTranslucency = lightTranslucency
        }
    }

    public init(colors: [String], intensity: Double, noise: Double, appearance: String, vibrant: Bool = false, accent: String? = nil,
         solid: Bool = false, dark: Variant? = nil, key: [String]? = nil, wheel: SpaceThemeWheel? = nil, texture: SpaceThemeTexture = .grain, background: SpaceThemeBackdrop? = nil) {
        self.colors = colors
        self.intensity = intensity
        self.noise = noise
        self.appearance = appearance
        self.vibrant = vibrant
        self.accent = accent
        self.solid = solid
        self.dark = dark
        self.key = key
        self.wheel = wheel
        self.background = background
        self.storedTexture = texture == .grain ? nil : texture
        self.overlay = texture == .grain ? nil : texture
    }

    /// Imported backgrounds store the first two handles as base stops and the third in the overlay.
    /// Arc's empty pad also draws two stops, using its fixed light or dark background.
    public var editorColors: [String] { key ?? editorStops.map(\.hex) }

    public var editorStops: [SpaceThemeBackdrop.Stop] {
        if let key {
            if let background, background.handles.map(\.hex) == key.map({ $0.uppercased() }) { return background.handles }
            return key.compactMap(SpaceThemeBackdrop.Stop.init(hex:))
        }
        let source = backdrop
        if !vibrant, !solid, source.base.count == 2, source.overlay?.isEmpty == true {
            let reference = SpaceThemeBackdrop.colourless(dark: appearance == "dark", intensity: 0)
            if zip(source.base, reference.base).allSatisfy({ a, b in
                abs(a.red - b.red) < 1e-9 && abs(a.green - b.green) < 1e-9 && abs(a.blue - b.blue) < 1e-9 && a.alpha == b.alpha
            }) { return [] }
        }
        if let background, !background.base.isEmpty { return background.handles }
        let handles = solid || Set(colors).count == 1 ? Array(colors.prefix(1)) : colors
        return handles.compactMap(SpaceThemeBackdrop.Stop.init(hex:))
    }

    /// Arc saves the third color-wheel handle as a transparent-to-color vertical overlay.
    public var backdrop: SpaceThemeBackdrop {
        if let background, !background.base.isEmpty { return background }
        // Earlier versions stored only the fitted display colors for the empty wheel.
        if !solid && !vibrant {
            if accent == "#C8CAFF", colors == ["#CDCDFC", "#FFE5E5"] { return .colourless(dark: false, intensity: intensity) }
            if accent == "#010220", colors == ["#2C273B", "#32263A"] { return .colourless(dark: true, intensity: intensity == 1 ? 0.8 : intensity) }
        }
        let stops = colors.compactMap(SpaceThemeBackdrop.Stop.init(hex:))
        let base = Array(stops.prefix(solid ? 1 : 2))
        let overlay: [SpaceThemeBackdrop.Stop]? = solid || stops.count == 1 ? nil :
            stops.count > 2 ? [.init(red: 0, green: 0, blue: 0, alpha: 0), stops[2]] : []
        return .init(base: base.isEmpty ? [.init(red: 0.5, green: 0.5, blue: 0.5)] : base,
                     overlay: overlay, intensity: intensity)
    }

    /// Arc's Auto: a light and a dark half, shown as macOS' appearance says.
    public init(light: SpaceTheme, dark: SpaceTheme) {
        self = light
        appearance = "auto"
        self.dark = dark.variant
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        colors = try c.decodeIfPresent([String].self, forKey: .colors) ?? ["#1C242B", "#3A3660"]
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? 0.8
        noise = try c.decodeIfPresent(Double.self, forKey: .noise) ?? 0.15
        background = try c.decodeIfPresent(SpaceThemeBackdrop.self, forKey: .background)
        storedTexture = (try? c.decode(SpaceThemeTexture.self, forKey: .storedTexture)).flatMap { $0 == .grain ? nil : $0 }
        overlay = try? c.decode(SpaceThemeTexture.self, forKey: .overlay)
        appearance = try c.decodeIfPresent(String.self, forKey: .appearance) ?? "auto"
        vibrant = try c.decodeIfPresent(Bool.self, forKey: .vibrant) ?? false
        accent = try c.decodeIfPresent(String.self, forKey: .accent)
        solid = try c.decodeIfPresent(Bool.self, forKey: .solid) ?? false
        savedPalette = try? c.decodeIfPresent(SavedPalette.self, forKey: .savedPalette)
        // A dark half that can't be read is dropped, not the whole sidebar.json with it.
        dark = (try? c.decodeIfPresent(Variant.self, forKey: .dark)) ?? nil
        key = try c.decodeIfPresent([String].self, forKey: .key)
        // A wheel this Cra doesn't know falls back to the colours' own, not a failed sidebar.json.
        wheel = (try? c.decodeIfPresent(SpaceThemeWheel.self, forKey: .wheel)) ?? nil
        extendedColors = try? c.decodeIfPresent([[Double]].self, forKey: .extendedColors)
        lightTranslucency = try? c.decodeIfPresent(Bool.self, forKey: .lightTranslucency)
        // A light see-through import saved before #2944 gets its second colour back. The editor's own themes have a `key`.
        if vibrant, !solid, key == nil, appearance != "dark",
           let stops = Self.repairedStops(Array(colors.prefix(2)), accent: accent) {
            colors = stops + colors.dropFirst(2)
        }
    }

    /// The two base stops Cra saved for a light see-through import until #2944, with the second colour back in the bottom
    /// one, or nil when they aren't such stops. The old bottom stop was (first·0.7 + second·0.3), 20 % toward white, and
    /// `accent` is the first colour as Arc has it, so the second follows from the two, give or take 2/255.
    /// The top stop says whether they are: it has to be the one those two colours make. A theme repaired, imported since,
    /// or holding an overlay (before #1581) has another one. Two colours too close to tell the recipes apart by it stay.
    static func repairedStops(_ stops: [String], accent: String?) -> [String]? {
        guard stops.count == 2, let first = accent.flatMap(HexColor.components), let top = HexColor.components(stops[0]),
              let bottom = HexColor.components(stops[1]) else { return nil }
        let a = [first.r, first.g, first.b]
        let second = zip([bottom.r, bottom.g, bottom.b], a).map { (($0 - 0.2) / 0.8 - $1 * 0.7) / 0.3 }
        let slack = 4.0 / 255
        guard second.allSatisfy({ $0 > -slack && $0 < 1 + slack }) else { return nil }
        let b = second.map { max(0, min(1, $0)) }
        guard zip(a, b).contains(where: { abs($0 - $1) > 32.0 / 255 }) else { return nil }
        let made = zip(a, b).map { ($0 * 0.85 + $1 * 0.15) * 0.7 + 0.3 }
        guard zip(made, [top.r, top.g, top.b]).allSatisfy({ abs($0 - $1) <= 1.2 / 255 }) else { return nil }
        let end = b.map { Int((($0 * 0.8 + 0.2) * 255).rounded()) }
        return [stops[0], String(format: "#%02X%02X%02X", end[0], end[1], end[2])]
    }

    var variant: Variant {
        Variant(colors: colors, intensity: intensity, noise: noise, vibrant: vibrant, accent: accent, solid: solid, texture: texture, background: background,
                extendedColors: extendedColors, lightTranslucency: lightTranslucency)
    }

    /// Auto follows macOS; Light and Dark keep their look whatever macOS shows.
    public var followsSystem: Bool { appearance == "auto" }

    /// The theme as shown while macOS is dark or light: a Light or Dark theme as it is, an
    /// Auto one as the matching half with that half's appearance.
    public func resolved(systemDark: Bool) -> SpaceTheme {
        guard followsSystem else { return self }
        if let d = dark {
            if !systemDark { var t = self; t.appearance = "light"; t.dark = nil; return t }
            var t = SpaceTheme(colors: d.colors, intensity: d.intensity, noise: d.noise, appearance: "dark", vibrant: d.vibrant,
                               accent: d.accent, solid: d.solid, texture: d.texture, background: d.background)
            // The pad's colours belong to both halves: the dark one is the editor's too (drawnOverMaterial).
            t.key = key
            t.wheel = wheel
            t.savedPalette = savedPalette
            t.extendedColors = d.extendedColors
            t.lightTranslucency = d.lightTranslucency
            return t
        }
        // One set of colours keeps its look on both sides, as an Arc `single` theme does: swapping
        // it for a derived half made an imported space look nothing like Arc's while macOS ran the
        // other way (#171).
        var t = self
        t.appearance = isDark ? "dark" : "light"
        return t
    }

    /// The colour a space's own accents are drawn from (the tab switcher's selected card, the developer bar): the
    /// accent or first colour of the half macOS shows. An Auto space on a dark Mac took its light half's, so a fresh
    /// install's first space (Sky over Graphite) ringed ⌃Tab's card in Sky's blue while its sidebar was Graphite.
    public func accentSource(systemDark: Bool) -> String {
        let shown = resolved(systemDark: systemDark)
        return shown.accent ?? shown.colors.first ?? "#808080"
    }

    /// Whether a one-colour sidebar is drawn over Arc's light material rather than its dark one. Arc's
    /// follows its own appearance (View ▸ Appearance, which the theme editor's sun and moon set) and
    /// never changes the colour for it (offline Arc 1.172, 17 Nov 2026); a Cra space's Light or Dark
    /// stands in for that appearance, and Auto follows macOS, as Arc on Automatic does (#455).
    /// `forcedDark`: View ▸ Appearance set to Dark (true) or Light (false), nil on Automatic.
    public func usesLightMaterial(systemDark: Bool, forcedDark: Bool? = nil) -> Bool {
        !(forcedDark ?? systemDark)
    }

    /// Light or Dark as they are, Auto as macOS shows: Arc's appearance setting, which picks the
    /// one-colour material and the theme editor's card (light card, black controls) alike (#455).
    /// View ▸ Appearance set to Light or Dark (`forcedDark`) is that setting for every space, as in Arc,
    /// where it is one for the whole browser (#700).
    /// Which of the sun, moon and Auto the theme editor opens on for a space whose appearance is `appearance`: View ▸
    /// Appearance while it is Light or Dark (`forcedDark`), which the sidebar shows whatever the space says (#700), else
    /// the space's own (#1144).
    public static func themeEditorAppearance(_ appearance: String, forcedDark: Bool?) -> String {
        forcedDark.map { $0 ? "dark" : "light" } ?? appearance
    }

    public static func isLight(_ appearance: String, systemDark: Bool, forcedDark: Bool? = nil) -> Bool {
        if let forcedDark { return !forcedDark }
        switch appearance {
        case "light": return true
        case "dark": return false
        default: return !systemDark
        }
    }

    /// Dark first: colors borrowed from Victor's other projects (GhostWriter
    /// ink + brand purple, Spook's "wall" browns, Phantom's greys, moss, gold,
    /// ember), then a few lighter Arc-style gradients.
    public static let presets: [SpaceTheme] = [
        SpaceTheme(colors: ["#1C242B", "#3A3660"], intensity: 0.85, noise: 0.18, appearance: "dark"),  // Ink
        SpaceTheme(colors: ["#1C1712", "#2E2620"], intensity: 0.9, noise: 0.22, appearance: "dark"),   // Wall
        SpaceTheme(colors: ["#181818", "#262626"], intensity: 0.9, noise: 0.12, appearance: "dark"),   // Phantom
        SpaceTheme(colors: ["#0F2420", "#2F6F5E"], intensity: 0.75, noise: 0.18, appearance: "dark"),  // Moss
        SpaceTheme(colors: ["#2A1A14", "#A2481D"], intensity: 0.7, noise: 0.2, appearance: "dark"),    // Ember
        SpaceTheme(colors: ["#2A2310", "#7A5C0F"], intensity: 0.75, noise: 0.2, appearance: "dark"),   // Gold
        SpaceTheme(colors: ["#241C3A", "#6944AE"], intensity: 0.75, noise: 0.18, appearance: "dark"),  // Brand
        SpaceTheme(colors: ["#F8D558", "#A4F554"], intensity: 0.45, noise: 0.25, appearance: "light"),
        SpaceTheme(colors: ["#C7CAFF", "#FFE5E5"], intensity: 0.5, noise: 0.1, appearance: "light"),
        SpaceTheme(colors: ["#F4F1EA", "#E6DCC8"], intensity: 0.6, noise: 0.15, appearance: "light"),  // Parchment
    ]

    /// A fresh install's first space (Victor, 5 Dec 2026): Auto, so it follows macOS. Sky (pale blue to near-white)
    /// while macOS is light, Graphite (cool near-black greys) while it is dark.
    public static let firstSpace = SpaceTheme(
        light: SpaceTheme(colors: ["#DCEBFF", "#F2F7FF"], intensity: 0.55, noise: 0.1, appearance: "light"),
        dark: SpaceTheme(colors: ["#1E1F24", "#2C2E36"], intensity: 0.9, noise: 0.14, appearance: "dark"))

    /// Incognito windows: Arc's flat #0E0F13, no gradient and no grain (Arc for Mac in full screen, a screenshot in #1702; its
    /// empty card, #26272A, is that colour under Arc's 10 % veil). Arc for Windows has #181A1C (a recording of 22 Sep 2024,
    /// youtube.com/watch?v=Msu6zwpzsCc). Intensity 1 draws the colour as it is. It is there twice, as the editor writes one
    /// colour: a lone one gets a lighter second stop when drawn (SpaceTheme.palette).
    public static let incognito = SpaceTheme(colors: ["#0E0F13", "#0E0F13"], intensity: 1, noise: 0, appearance: "dark")

    /// Arc 1.171 over solid white and black backdrops (31 Oct 2026, nine colours, sRGB after undoing
    /// the display's P3): a one-colour theme shows α·colour + (1 − α)·(66 + 0.52·backdrop) while
    /// active, α·colour + (1 − α)·212 while inactive, with α = 0.19 + 0.55·intensity (fits 0.191,
    /// 0.459, 0.742 at 0, 0.5, 1; within 3/255). isVibrant and the text appearance don't matter.
    public static func solidAlpha(intensity: Double) -> Double { 0.19 + 0.55 * max(0, min(1, intensity)) }

    /// Whether the sidebar is drawn as Arc draws a theme made in its editor: the colours at
    /// `solidAlpha(intensity)` over Arc's material (SidebarBackdrop's solid one, light or dark by
    /// appearance). A one-colour theme always is (31 Oct, 17 Nov 2026), and so is a gradient made in
    /// the editor: Arc 1.174 on a fake home under Dark (20 Nov 2026), Brand8 and its pair (#6CBAD9,
    /// #7F7EDC) at 0.8 read 144/187/210 over white and 94/139/162 over black at the top: α 0.63 =
    /// solidAlpha(0.8) of the first colour over 63 + 0.53·backdrop; at 0.3 α ≈ 0.34. Until #643 Cra
    /// drew it opaque, then (on the way) with the imported themes' fit, nearly opaque above 0.5. An
    /// imported vibrant theme keeps the stops that fit baked in (ArcThemeImport).
    public var drawnOverMaterial: Bool { solid || (vibrant && key != nil) }

    /// An editor gradient whose colours read dark: Arc saves it with `translucencyStyle` dark and draws it
    /// over a darker material than one colour's (SidebarBackdrop.solidActiveDarkGradient, #643), unless Arc
    /// saved `translucencyStyle: "light"`.
    public var drawnOverDarkGradientMaterial: Bool { !solid && vibrant && key != nil && isDark && lightTranslucency != true }

    /// Whether Arc saves the theme with `translucencyStyle` light: an import says so itself (`lightTranslucency`), and
    /// Arc's editor writes light for every colour and gradient (Arc 1.178.2, read and checked live, 22 Dec 2026, #2363),
    /// so a theme with the pad's colours has it too, one saved by an older Cra as well.
    var hasLightStyle: Bool { lightTranslucency ?? !(key ?? []).isEmpty }

    /// Whether the docked sidebar lays the theme on Arc's darker one-colour grey while macOS shows Dark (#876): only a
    /// theme without the light style. Arc's floating sidebar stays on the dark grey with either (ikoshura's Arc,
    /// #1A1A1A at full intensity behind another app: docked 72, floating 27, #1304).
    public var dockedOnDarkGrey: Bool { solid && !hasLightStyle }
    /// The same for a gradient whose colours read dark.
    public var dockedOnDarkGradientGrey: Bool { drawnOverDarkGradientMaterial && !hasLightStyle }

    public var isDark: Bool {
        // Light and Dark from the theme editor keep a picked colour as it is, as Arc does, so its own
        // lightness picks the text (#392). Presets, imports and Auto's dark half have no pad colours;
        // Auto's light half has them as they are, as Light does (#677).
        if appearance == "dark" || appearance == "light", let key, !key.isEmpty {
            return (colors.first.flatMap(HexColor.luminance) ?? 1) < 0.45
        }
        if appearance == "dark" { return true }
        if appearance == "light" { return false }
        // auto: judge by the first color's luminance
        return (colors.first.flatMap(HexColor.luminance) ?? 1) < 0.45
    }
}

public enum HexColor {
    public static func components(_ hex: String) -> (r: Double, g: Double, b: Double)? {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        return (Double((v >> 16) & 0xff) / 255, Double((v >> 8) & 0xff) / 255, Double(v & 0xff) / 255)
    }
    public static func luminance(_ hex: String) -> Double? {
        guard let c = components(hex) else { return nil }
        return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
    }
}

