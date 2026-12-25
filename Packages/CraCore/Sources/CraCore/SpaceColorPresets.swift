import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The theme editor's preset swatches (Arc 1.171: SpaceStyleEditor's preset pages). Arc's colours
/// are named colours in ARCClients_BaseAssets' asset catalog, four groups of nine
/// (ColorPickerBrand1–9, Drab, Pastel, Greyscale), defined in sRGB, extended linear sRGB or
/// Display P3; these are their sRGB values, as Arc writes them to StorableSidebar.json (Brand8 →
/// 0.4236, 0.7286, 0.8512). Each page also sets the pad's wheel (#632): a page-2 swatch is three
/// colours on Arc's `analogous` wheel, and every other page gives one colour, which + takes across
/// the wheel (`complimentary`).
public enum SpaceColorPresets {
    public typealias Stop = SpaceThemeBackdrop.Stop

    // Arc 1.174 ColorPicker assets resolved in extended sRGB. Brand sets use the catalog
    // color's native Display P3 saturation and brightness at hue offsets of +40° and −40°.
    private static let brandStops: [Stop] = [
        .init(red: 0.949999988079071, green: 0.9179999828338623, blue: 0.8939999938011169),
        .init(red: 0.949999988079071, green: 0.6079999804496765, blue: 0.7329999804496765),
        .init(red: 0.6510000228881836, green: 0.44699999690055847, blue: 0.6159999966621399),
        .init(red: 0.9490000009536743, green: 0.36900001764297485, blue: 0.42000001668930054),
        .init(red: 1.0000001192092896, green: 0.5220286846160889, blue: 0.3440929353237152),
        .init(red: 0.9725341200828552, green: 0.8349388241767883, blue: 0.3457501530647278),
        .init(red: 0.2035146951675415, green: 0.9099058508872986, blue: 0.5843826532363892),
        .init(red: 0.42361512780189514, green: 0.7285773754119873, blue: 0.8512415885925293),
        .init(red: 0.40031713247299194, green: 0.4041288197040558, blue: 0.537262499332428),
    ]
    private static let brandSecondStops: [Stop] = [
        .init(red: 0.9365244507789612, green: 0.9446905851364136, blue: 0.8920291066169739),
        .init(red: 0.9387522339820862, green: 0.6928294897079468, blue: 0.6094074845314026),
        .init(red: 0.6510024666786194, green: 0.44699692726135254, blue: 0.49640244245529175),
        .init(red: 0.9158497452735901, green: 0.6876267790794373, blue: 0.3523789048194885),
        .init(red: 0.942554235458374, green: 0.914993941783905, blue: 0.25540104508399963),
        .init(red: 0.6419472098350525, green: 0.9583556056022644, blue: 0.33059829473495483),
        .init(red: 0.2198074758052826, green: 0.8972974419593811, blue: 0.9040012955665588),
        .init(red: 0.49965834617614746, green: 0.4958839416503906, blue: 0.8625747561454773),
        .init(red: 0.4980021119117737, green: 0.3971371650695801, blue: 0.5361828207969666),
    ]
    private static let brandThirdStops: [Stop] = [
        .init(red: 0.9547159075737, green: 0.8946781754493713, blue: 0.9061713814735413),
        .init(red: 0.9348376393318176, green: 0.6089271306991577, blue: 0.9190242290496826),
        .init(red: 0.5394355654716492, green: 0.4524691104888916, blue: 0.6332923769950867),
        .init(red: 0.9489952921867371, green: 0.36901235580444336, blue: 0.7653842568397522),
        .init(red: 1.0135248899459839, green: 0.3339492082595825, blue: 0.594048798084259),
        .init(red: 1.0189919471740723, green: 0.45889586210250854, blue: 0.40259188413619995),
        .init(red: 0.480613112449646, green: 0.9071203470230103, blue: 0.38245484232902527),
        .init(red: 0.36056071519851685, green: 0.848655104637146, blue: 0.72099369764328),
        .init(red: 0.37793299555778503, green: 0.49124759435653687, blue: 0.5320023894309998),
    ]
    private static let pastelStops: [Stop] = [
        .init(red: 0.996231734752655, green: 0.9835761189460754, blue: 0.9805062413215637),
        .init(red: 0.9994640946388245, green: 0.9139904975891113, blue: 0.9529240727424622),
        .init(red: 0.9444188475608826, green: 0.8204858899116516, blue: 0.9246775507926941),
        .init(red: 1.0001401901245117, green: 0.7961010336875916, blue: 0.8201857209205627),
        .init(red: 1.0003284215927124, green: 0.8775531649589539, blue: 0.8268411755561829),
        .init(red: 1.0002111196517944, green: 0.9761880040168762, blue: 0.8981994986534119),
        .init(red: 0.8709762692451477, green: 0.9916996359825134, blue: 0.9215081334114075),
        .init(red: 0.8632045984268188, green: 0.952799379825592, blue: 0.9884981513023376),
        .init(red: 0.7735458016395569, green: 0.776086688041687, blue: 0.8980599045753479),
    ]
    private static let drabStops: [Stop] = [
        .init(red: 0.3061288893222809, green: 0.2279074788093567, blue: 0.3530443608760834),
        .init(red: 0.4106210172176361, green: 0.2097400426864624, blue: 0.34328436851501465),
        .init(red: 0.5609012842178345, green: 0.24905353784561157, blue: 0.25881141424179077),
        .init(red: 0.6923117637634277, green: 0.42675817012786865, blue: 0.24951136112213135),
        .init(red: 0.8429350256919861, green: 0.7006574869155884, blue: 0.3657592535018921),
        .init(red: 0.8048997521400452, green: 0.7998283505439758, blue: 0.6428281664848328),
        .init(red: 0.47877931594848633, green: 0.6641086935997009, blue: 0.5092676877975464),
        .init(red: 0.13260549306869507, green: 0.3812854290008545, blue: 0.2878447473049164),
        .init(red: 0.1471019685268402, green: 0.27008575201034546, blue: 0.4196871519088745),
    ]
    private static let greyscaleStops: [Stop] = [
        .init(red: 0.9999999403953552, green: 1.0000001192092896, blue: 1.0000001192092896),
        .init(red: 0.9000000357627869, green: 0.9000000357627869, blue: 0.9000000357627869),
        .init(red: 0.800000011920929, green: 0.800000011920929, blue: 0.800000011920929),
        .init(red: 0.699999988079071, green: 0.699999988079071, blue: 0.699999988079071),
        .init(red: 0.5, green: 0.5, blue: 0.5),
        .init(red: 0.3999999761581421, green: 0.3999999761581421, blue: 0.3999999761581421),
        .init(red: 0.19999998807907104, green: 0.19999998807907104, blue: 0.19999998807907104),
        .init(red: 0.10000000149011612, green: 0.10000000149011612, blue: 0.10000000149011612),
        .init(red: 0, green: 0, blue: 0),
    ]

    public static let brand = brandStops.map(\.hex)
    public static let brandPairs = brandSecondStops.map(\.hex)
    public static let brandThirds = brandThirdStops.map(\.hex)
    public static let pastel = pastelStops.map(\.hex)
    public static let drab = drabStops.map(\.hex)
    public static let greyscale = greyscaleStops.map(\.hex)

    public struct Page: Equatable, Sendable {
        public let group: String
        public let stops: [[Stop]]
        public let wheel: SpaceThemeWheel
        public let swatches: [[String]]

        fileprivate init(_ group: String, _ primaries: [Stop], analogous: Bool = false) {
            self.group = group
            wheel = analogous ? .analogous : .complimentary
            stops = primaries.enumerated().map { i, first in
                analogous ? [first, brandSecondStops[i], brandThirdStops[i]] : [first]
            }
            swatches = stops.map { $0.map(\.hex) }
        }

        public var colors: [String] { swatches.map { $0[0] } }
        public var seconds: [String]? { wheel == .analogous ? brandPairs : nil }
        public var thirds: [String]? { wheel == .analogous ? brandThirds : nil }
        public func name(_ i: Int) -> String { "ColorPicker\(group)\(i + 1)" }
    }

    public static let pages = [
        Page("Brand", brandStops), Page("Brand", brandStops, analogous: true),
        Page("Pastel", pastelStops), Page("Drab", drabStops), Page("Greyscale", greyscaleStops),
    ]

    /// The page that holds a theme's pad colours, so the editor opens where they are; nil when
    /// they are no preset's.
    public static func page(of key: [String]) -> Int? {
        let k = key.map { $0.uppercased() }
        return pages.firstIndex { $0.swatches.contains(k) }
    }

    /// The wheel for pad colours saved without one (before #632): a preset's own, else Cra's old
    /// one, which put a second and third colour 40° either side like Arc's analogous wheel. One
    /// colour's wheel doesn't matter: + on one colour always goes complimentary.
    public static func wheel(of key: [String]) -> SpaceColorWheel.Wheel {
        page(of: key).map { pages[$0].wheel } ?? (key.count > 1 ? .analogous : .complimentary)
    }

    /// Old Arc imports saved the original gradient stops but discarded the wheel.
    /// Its two possible sets put the second handle at distinct angles in Display P3.
    public static func editorWheel(for theme: SpaceTheme, colors: [String]) -> SpaceThemeWheel {
        if let saved = theme.wheel ?? theme.background?.wheel { return saved }
        guard theme.key == nil, theme.background != nil, colors.count >= 2 else { return wheel(of: colors) }
        let first = SpaceColorWheel.padHSB(colors[0]), second = SpaceColorWheel.padHSB(colors[1])
        guard first.saturation > 0.01, second.saturation > 0.01 else { return wheel(of: colors) }
        func distance(_ wheel: SpaceThemeWheel) -> Double {
            let offset = SpaceColorWheel.offsets(wheel, count: colors.count)[1]
            let difference = abs(second.hue - first.hue - offset).truncatingRemainder(dividingBy: 360)
            return min(difference, 360 - difference)
        }
        return distance(.complimentary) < distance(.analogous) ? .complimentary : .analogous
    }

    // MARK: The swatch row (#2206)

    /// The faint dark rim round each swatch. In giladgd's Arc recording (#2206, 20 Dec 2026) a mid grey swatch's
    /// edge is about 10 % darker than its fill for about 1.5 pt, and the white and black ones darken at the edge too;
    /// Cra drew none.
    public struct Rim: Equatable, Sendable {
        /// Black at this opacity.
        public let opacity: Double
        /// Inside the swatch's edge, in points.
        public let width: Double
    }
    public static let rim = Rim(opacity: 0.1, width: 1.5)

    /// Swatch size and gap: 24 pt circles 5.5 pt apart, nine to a page.
    public static let swatchSize = 24.0
    public static let swatchGap = 5.5
    /// How far apart two pages sit on the row: one page's width and one gap, so a page slides in right behind the last.
    public static var pagePitch: Double { 9 * swatchSize + 9 * swatchGap }

    /// Where the row sits to show `page`: pages side by side, the shown one at the start.
    public static func pageOffset(_ page: Int) -> Double { -Double(page) * pagePitch }

    /// Arc slides the row to another page instead of swapping it: › moves it left, ‹ right, as a critically damped
    /// spring. In the same recording at 48 frames a second the row is 11 % of the way after one frame, 55 % after
    /// three and 90 % after six, which a 0.2 s response gives (SwiftUI's `.spring(response:dampingFraction: 1)`).
    public static let pageSlideResponse = 0.2

    /// How far through the slide the row is `t` seconds after an arrow is pressed, 0…1.
    public static func pageSlideProgress(_ t: Double) -> Double {
        guard t > 0 else { return 0 }
        let w = 2 * Double.pi / pageSlideResponse
        return 1 - (1 + w * t) * exp(-w * t)
    }

    /// How the row ends beside the arrows: Arc fades the swatches sliding in and out there, Cra cut them off (#2320).
    public struct EdgeFade: Equatable, Sendable {
        /// How far past the row's end a swatch still shows, in points.
        public let outside: Double
        /// From nothing to all of it, in points.
        public let width: Double
    }
    /// giladgd's Arc recording on #2320 (item 23), the opacity of nine swatches crossing an end, pixel by pixel: the
    /// same straight fade at both ends, from 0 at 6 pt outside the row to 1 at 2 pt inside it.
    public static let edgeFade = EdgeFade(outside: 6, width: 8)
    public static var rowWidth: Double { pagePitch - swatchGap }

    /// How much of a swatch shows `x` points from the row's start, 0…1.
    public static func edgeOpacity(_ x: Double) -> Double {
        let fromEnd = min(x, rowWidth - x) + edgeFade.outside
        return min(max(fromEnd / edgeFade.width, 0), 1)
    }

    /// A new space's theme: one of Arc's bright colours, one colour on Auto.
    public static func newSpaceTheme(index: Int = Int.random(in: 0..<9)) -> SpaceTheme {
        SpaceThemeVariants.fromPad(stops: [brandStops[index % brand.count]], intensity: 0.8, noise: 0)
    }
}

/// The editor pad's colour wheel, measured in Arc 1.174 (offline, 20 Nov 2026, #632: swatches, + and −
/// pressed over AX, each set read back from StorableSidebar.json). Arc works in Display P3 HSB: a
/// colour's place is its P3 hue (angle) and saturation (distance from the centre), and every colour on
/// the pad is the first one turned round the wheel at the first one's P3 saturation and brightness, so
/// Arc's state is only the first colour, how many there are and the wheel. Its two wheels (`wheel:
/// analogous | complimentary` in the saved theme) place them:
/// - analogous (a page-2 swatch): +40°, then −40°
/// - complimentary (+ on one colour, from whatever page): two colours 180° apart, three at +150° and
///   +210°, so the second moves when the third comes and moves back when it goes.
/// Rebuilt this way, all 32 of Arc's saved sets came out within 1/255. Before #632 Cra had one rule,
/// ±40° in sRGB HSB, for every swatch.
public enum SpaceColorWheel {
    public typealias Wheel = SpaceThemeWheel

    public static let spread = 40.0

    /// The hue offset of pad colour `i` on the analogous wheel: 0 for the first, then +40°, −40°.
    public static func offset(_ i: Int) -> Double { i == 0 ? 0 : (i == 1 ? spread : -spread) }

    /// The hue offsets of `count` pad colours (at most three) on `wheel`.
    public static func offsets(_ wheel: Wheel, count: Int) -> [Double] {
        let all: [Double]
        switch wheel {
        case .analogous: all = [0, spread, -spread]
        case .complimentary: all = count >= 3 ? [0, 150, 210] : [0, 180]
        }
        return Array(all.prefix(max(0, min(count, 3))))
    }

    /// Whether the pad's − is on with `count` colours on the pad. Arc's takes the last one too, which
    /// leaves the pad empty: Arc's colourless theme (SpaceThemeVariants.colourless, #300).
    public static func canRemove(_ count: Int) -> Bool { count > 0 }

    /// Whether the pad's + is on with `count` colours on the pad.
    public static func canAdd(_ count: Int) -> Bool { count >= 1 && count < 3 }

    /// Whether the pad's + is on for these colours: as `canAdd(_:)`, and off while the first is a
    /// grey (Arc: `isGreyscale`), as Arc's is for its black and white swatches. A grey has no hue
    /// to turn, so a second colour came out white beside black, a gradient no handle could fix (#455).
    public static func canAdd(_ key: [String]) -> Bool {
        canAdd(key.count) && !(key.first.map(isGreyscale) ?? false)
    }

    /// A grey, black or white: no hue (saturation below a byte's rounding).
    public static func isGreyscale(_ hex: String) -> Bool { hsb(hex).saturation < 0.01 }

    /// The pad's brightness for a first colour: 0.95, the pad's bright colours.
    public static let padBrightness = 0.95

    /// The darkest a dragged grey goes: black keeps a hue to show once it is dragged off the centre,
    /// rather than staying black wherever it goes (Cra's choice; Arc's drag from black isn't measured).
    static let darkestDrag = 0.2

    /// How far from the pad's centre the saturation would run out, in points (#754).
    public static let padFade = 178.0

    /// The palest a press goes: Arc's knob dragged past the pad's corner stopped 175 pt out at 0.10,
    /// so a colour keeps its hue at the rim instead of turning grey (#754).
    public static let padPalest = 0.1

    /// The P3 saturation of a press `distance` points from the pad's centre, as Arc's pad gives it
    /// (Arc 1.174.2, offline, 25 Nov 2026, #754): full at the centre, falling evenly towards the rim,
    /// never below `padPalest`. Presses 40, 80, 120 and 160 pt right of the centre read 0.78, 0.54,
    /// 0.32 and 0.12 at an even brightness, and a page-1 swatch at 0.55 sat 79 pt out. Cra had it the
    /// other way round, white at the centre and full at 153 pt, so a drag outward deepened the colour
    /// where Arc's pales it.
    public static func padSaturation(distance: Double) -> Double { max(padPalest, min(1, 1 - distance / padFade)) }

    /// How far from the pad's centre a colour's knob sits: where a press gives its saturation. A grey
    /// has no hue to place it by and sits at the centre, where Arc shows its black swatch.
    public static func padDistance(_ hex: String) -> Double {
        isGreyscale(hex) ? 0 : (1 - min(1, padHSB(hex).saturation)) * padFade
    }

    /// The knob a press on the pad takes (#754): the topmost one under the pointer (`knobs` bottom to
    /// top: centre and radius), else the main one (0), which then comes to the press, as Arc's pad does.
    /// Each knob had a drag of its own over the pad's, and a knob just placed often wouldn't move.
    public static func grabbedKnob(at point: CGPoint, knobs: [(centre: CGPoint, radius: CGFloat)]) -> Int {
        knobUnder(point, knobs: knobs) ?? 0
    }

    /// The topmost knob under `point`, nil off every knob.
    public static func knobUnder(_ point: CGPoint, knobs: [(centre: CGPoint, radius: CGFloat)]) -> Int? {
        knobs.indices.reversed().first { i in
            hypot(point.x - knobs[i].centre.x, point.y - knobs[i].centre.y) <= knobs[i].radius
        }
    }

    /// How far the pointer goes from a press on a knob before the colours move, in points.
    public static let pressSlop = 3.0

    /// Whether a press at `start`, now at `point`, moves the pad's colours yet (#1330). A press on the empty pad
    /// brings the main knob to it at once (#754). A press on a knob only takes it, as in Arc's editor, until the
    /// pointer moves: placing the knob under a press a few points off its centre turned the whole set, and on a pad
    /// whose colours aren't where the wheel puts them (an Arc import's) a click on a small dot moved the big one.
    public static func pressMoves(onKnob: Bool, from start: CGPoint, to point: CGPoint) -> Bool {
        !onKnob || hypot(point.x - start.x, point.y - start.y) >= pressSlop
    }

    public typealias Stop = SpaceThemeBackdrop.Stop

    /// Turns extra handles around the original primary in Display P3. Keep that primary exactly
    /// as it was saved when the user presses + or −.
    public static func resized(stops: [Stop], count: Int, wheel: Wheel) -> [Stop] {
        guard count > 0, let first = stops.first else { return [] }
        let p = padHSB(first)
        return [first] + offsets(wheel, count: count).dropFirst().map {
            padStop(hue: p.hue + $0, saturation: p.saturation, brightness: p.brightness)
        }
    }

    public static func placing(stops: [Stop], handle: Int, hue: Double, saturation: Double, wheel: Wheel) -> [Stop] {
        let brightness = stops.first.map {
            let p = padHSB($0)
            return p.saturation < 0.01 ? max(p.brightness, darkestDrag) : p.brightness
        } ?? padBrightness
        let turns = offsets(wheel, count: max(1, stops.count))
        let primary = hue - turns[min(max(0, handle), turns.count - 1)]
        return turns.map { padStop(hue: primary + $0, saturation: saturation, brightness: brightness) }
    }

    static func set(hue: Double, saturation: Double, brightness: Double, count: Int, wheel: Wheel) -> [String] {
        offsets(wheel, count: max(1, count)).map { padHex(hue: hue + $0, saturation: saturation, brightness: brightness) }
    }

    public static func placed(_ key: [String], handle: Int, hue: Double, saturation: Double, wheel: Wheel) -> [String] {
        placing(stops: key.compactMap(Stop.init(hex:)), handle: handle, hue: hue, saturation: saturation, wheel: wheel).map(\.hex)
    }

    /// Where the pointer put the pad's first colour: its Display P3 hue (degrees), saturation and
    /// brightness. The saved hex can't always hold it (#1196): near the centre most full colours are
    /// past sRGB and come back from the hex clipped, at another hue and paler.
    public struct Place: Equatable, Sendable {
        public var hue: Double
        public var saturation: Double
        public var brightness: Double
        public init(hue: Double, saturation: Double, brightness: Double) {
            self.hue = hue; self.saturation = saturation; self.brightness = brightness
        }
    }

    /// `held` while the first colour is still the one it gives, else nil: a swatch, + on another
    /// colour or an editor opened on a saved theme starts again from the hex.
    static func holds(_ key: [String], _ held: Place?) -> Place? {
        guard let held, let first = key.first,
              padHex(hue: held.hue, saturation: held.saturation, brightness: held.brightness) == first else { return nil }
        return held
    }

    /// The first colour's place: the held one, else read from its hex.
    static func place(of first: String, _ key: [String], held: Place?) -> Place {
        if let h = holds(key, held) { return h }
        let p = padHSB(first)
        return Place(hue: p.hue, saturation: p.saturation, brightness: p.brightness)
    }

    /// Where the pad draws its knobs, first colour first: each one's angle (its P3 hue, degrees) and
    /// distance from the centre (points).
    public static func knobs(_ key: [String], wheel: Wheel, held: Place?) -> [(hue: Double, distance: Double)] {
        guard let h = holds(key, held) else { return key.prefix(3).map { (padHSB($0).hue, padDistance($0)) } }
        let distance = (1 - min(1, h.saturation)) * padFade
        return offsets(wheel, count: key.count).map { (h.hue + $0, distance) }
    }

    /// A drag of handle `handle` to `hue` and `saturation`: the colours, as `placed`, and where the
    /// drag put the first one, which the next frame of the drag goes on from.
    public static func dragged(_ key: [String], handle: Int, hue: Double, saturation: Double, wheel: Wheel,
                               held: Place?) -> (key: [String], held: Place) {
        let brightness = holds(key, held)?.brightness ?? key.first.map { first in
            let b = padHSB(first).brightness
            return isGreyscale(first) ? max(b, darkestDrag) : b
        } ?? padBrightness
        let count = max(1, key.count)
        let turn = offsets(wheel, count: count)[min(max(0, handle), count - 1)]
        return (set(hue: hue - turn, saturation: saturation, brightness: brightness, count: count, wheel: wheel),
                Place(hue: hue - turn, saturation: saturation, brightness: brightness))
    }

    /// The pad after +: one colour more on the wheel, from the first one's hue, saturation and
    /// brightness (a dark colour gets dark companions, #455). + on one colour turns to the
    /// complimentary wheel whatever page the colour came from, as Arc's does; + on two keeps the
    /// wheel. Unchanged when + is off.
    public static func adding(to key: [String], wheel: Wheel, held: Place? = nil) -> (key: [String], wheel: Wheel) {
        guard canAdd(key), let first = key.first else { return (key, wheel) }
        let w = key.count == 1 ? Wheel.complimentary : wheel
        let p = place(of: first, key, held: held)
        return ([first] + set(hue: p.hue, saturation: p.saturation, brightness: p.brightness, count: key.count + 1, wheel: w).dropFirst(), w)
    }

    public static func removing(from key: [String], wheel: Wheel, held: Place? = nil) -> [String] {
        guard let first = key.first, key.count > 1 else { return [] }
        let p = place(of: first, key, held: held)
        return [first] + set(hue: p.hue, saturation: p.saturation, brightness: p.brightness, count: key.count - 1, wheel: wheel).dropFirst()
    }

    public static func padHSB(_ hex: String) -> (hue: Double, saturation: Double, brightness: Double) {
        padHSB(Stop(hex: hex) ?? .init(red: 0.5, green: 0.5, blue: 0.5))
    }

    #if canImport(CoreGraphics)
    private static let srgb = CGColorSpace(name: CGColorSpace.extendedSRGB)!
    private static let p3 = CGColorSpace(name: CGColorSpace.displayP3)!

    private static func convert(_ c: RGB, from source: CGColorSpace, to destination: CGColorSpace) -> RGB? {
        guard let color = CGColor(colorSpace: source, components: [c.r, c.g, c.b, 1]),
              let channels = color.converted(to: destination, intent: .defaultIntent, options: nil)?.components else { return nil }
        return RGB(channels[0], channels[1], channels[2])
    }
    #endif

    /// Display P3 components for an Arc stop stored in extended sRGB.
    static func displayP3(_ color: RGB) -> RGB {
        #if canImport(CoreGraphics)
        return convert(color, from: srgb, to: p3) ?? SpaceTheme.displayP3(color)
        #else
        return SpaceTheme.displayP3(color)
        #endif
    }

    public static func padHSB(_ stop: Stop) -> (hue: Double, saturation: Double, brightness: Double) {
        let c = displayP3(stop.rgb)
        return hsb(r: c.r, g: c.g, b: c.b)
    }

    private static func padStop(hue: Double, saturation: Double, brightness: Double) -> Stop {
        let p = rgb(hue: hue, saturation: saturation, brightness: brightness)
        let color = RGB(p.r, p.g, p.b)
        #if canImport(CoreGraphics)
        let c = convert(color, from: p3, to: srgb) ?? SpaceTheme.sRGB(fromDisplayP3: color)
        #else
        let c = SpaceTheme.sRGB(fromDisplayP3: color)
        #endif
        return Stop(red: c.r, green: c.g, blue: c.b)
    }

    public static func padHex(hue: Double, saturation: Double, brightness: Double) -> String {
        padStop(hue: hue, saturation: saturation, brightness: brightness).hex
    }

    /// A colour's sRGB HSB (hue in degrees), which the favourites' outline colours use.
    public static func hsb(_ hex: String) -> (hue: Double, saturation: Double, brightness: Double) {
        let c = HexColor.components(hex) ?? (0.5, 0.5, 0.5)
        return hsb(r: c.r, g: c.g, b: c.b)
    }

    private static func hsb(r: Double, g: Double, b: Double) -> (hue: Double, saturation: Double, brightness: Double) {
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        var h = 0.0
        if d > 0 {
            if mx == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
            else if mx == g { h = (b - r) / d + 2 }
            else { h = (r - g) / d + 4 }
            h = (h * 60 + 360).truncatingRemainder(dividingBy: 360)
        }
        return (h, mx == 0 ? 0 : d / mx, mx)
    }

    /// `hue` in degrees (any value, wrapped), saturation and brightness 0...1, in sRGB.
    public static func hex(hue: Double, saturation: Double, brightness: Double) -> String {
        let c = rgb(hue: hue, saturation: saturation, brightness: brightness)
        return hex(r: c.r, g: c.g, b: c.b)
    }

    private static func rgb(hue: Double, saturation: Double, brightness: Double) -> (r: Double, g: Double, b: Double) {
        let h = ((hue.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360) / 60
        let s = max(0, min(1, saturation)), v = max(0, min(1, brightness))
        let c = v * s, x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1)), m = v - c
        switch Int(h) % 6 {
        case 0: return (c + m, x + m, m)
        case 1: return (x + m, c + m, m)
        case 2: return (m, c + m, x + m)
        case 3: return (m, x + m, c + m)
        case 4: return (x + m, m, c + m)
        default: return (c + m, m, x + m)
        }
    }

    private static func hex(r: Double, g: Double, b: Double) -> String {
        func byte(_ v: Double) -> Int { Int((max(0, min(1, v)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }
}

/// The theme editor's pad: its colours, first one first, and the wheel + , − and a drag place them on.
public struct ThemePad: Equatable, Sendable {
    public var key: [String]
    public var wheel: SpaceThemeWheel
    public init(key: [String], wheel: SpaceThemeWheel) { self.key = key; self.wheel = wheel }
}

public extension SpaceTheme {
    /// What the theme editor's pad opens with: the colours the theme was built from on their wheel. A theme
    /// without them (a preset, an import, a space from before 0.1.53) puts its own colours there, one handle for
    /// a flat fill, which stores its colour twice.
    var pad: ThemePad {
        let key = self.key ?? (solid || Set(colors).count == 1 ? Array(colors.prefix(1)) : colors)
        return ThemePad(key: key, wheel: wheel ?? SpaceColorPresets.wheel(of: key))
    }
}
