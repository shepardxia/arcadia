import AppKit
import SwiftUI

/// Settings' first tab, laid out as Arc 1.172.2's Account tab (Victor, 12 Nov 2026): the default-browser banner over
/// the window, the member card on the left with Share, Save and Copy under it, and sharing on the right.
struct MemberPane: View {
    @Environment(SidebarStore.self) private var store
    private let system = SystemIntegration.shared
    @Bindable var nav: SettingsNavigation
    let actions: SettingsActions

    var body: some View {
        ScrollView(.vertical) {
            VStack(spacing: 0) {
                if !system.isDefaultBrowser {
                    DefaultBrowserBanner(prompting: system.isPromptingDefault) {
                        Task { await system.makeDefaultBrowser() }
                    }
                    .padding(.top, 14)
                }
                HStack(alignment: .top, spacing: 34) {
                    MemberCardColumn(variation: store.settings.memberCardVariation)
                        .frame(width: MemberCardFace.size.width)
                    VStack(alignment: .leading, spacing: 20) {
                        SyncSection()
                        ShareCraCard { nav.sharing = true }
                        YourDataSection(actions: actions)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 28)
            }
            .padding(.horizontal, 34)
            .padding(.bottom, SettingsMetrics.paneBottom)
        }
        .scrollIndicators(.automatic)
        .settingsSearchTarget("Member Card")
        .onAppear { system.refresh() }
        .sheet(isPresented: $nav.sharing) { ShareCraSheet() }
    }
}

/// Your data: import from another browser, and the two exports (bookmarks, and Arc 1.176's Export Data).
private struct YourDataSection: View {
    let actions: SettingsActions
    @Environment(SidebarStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeader("Your data")
            SettingsFeatureCard {
                SettingsPlainRow("Import from another browser",
                                 detail: importDetail,
                                 trailing: { Button("Import…") { actions.importData() } })
                SettingsCardDivider()
                SettingsPlainRow("Export spaces and pinned tabs",
                                 detail: "Save every space’s favorites, pinned tabs and folders as a bookmarks file that Chrome, Safari, Firefox and other browsers can import.",
                                 trailing: { Button("Export…") { SidebarExport.run(store, in: NSApp.keyWindow) } })
                SettingsCardDivider()
                // Arc 1.176's Export Data (GitHub #1200).
                SettingsPlainRow("Export spaces and tabs as text",
                                 detail: "Save every space, with its favorites, pinned tabs, folders and Today tabs, as one Markdown file, as Arc’s Export Data does.",
                                 trailing: { Button("Export Data") { SidebarExport.runDataExport(store, in: NSApp.keyWindow) } })
            }
        }
    }

    private var importDetail: String {
        let names = ImportSource.allCases.filter { !$0.kind.takesExportedFile && $0.isAvailable }.map(\.name)
        return names.isEmpty
            ? "Bring bookmarks, open tabs, passwords and sign-ins over from Safari."
            : "Bring spaces, tabs, folders, favorites, passwords, sign-ins and extensions over from \(names.joined(separator: ", ")), Safari and more."
    }
}

/// Arc's "Arc isn't your default browser." pill with its blue "Make Arc your default" button.
private struct DefaultBrowserBanner: View {
    let prompting: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text("Cra isn’t your default browser.").font(.system(size: 13))
            Button(action: action) {
                Label(prompting ? "Confirm in the Dialog…" : "Make Cra your default", systemImage: "heart.fill")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                    .padding(.horizontal, 10).frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(Color.settingsAccent))
            }
            .buttonStyle(.plain)
            .disabled(prompting)
        }
        .padding(.leading, 16).padding(.trailing, 6).frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.12)))
    }
}

// MARK: - The card

/// First run offers another design. Settings offers a clipboard copy of the saved design. The card turns toward the
/// pointer and lights its art there, as Arc's does (MemberCardTilt); the buttons and the picture they make stay flat.
/// A small editor for the name on the card: Done trims it, "Reset" clears it, and an empty name
/// means the macOS name too (Discussion #1585).
private struct MemberNameEditor: View {
    @Binding var name: String?
    @Binding var showing: Bool
    @State private var draft: String
    private let macName = NSFullUserName()

    init(name: Binding<String?>, showing: Binding<Bool>) {
        self._name = name
        self._showing = showing
        _draft = State(initialValue: name.wrappedValue ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Name on your card").font(.headline)
            TextField("Full name", text: $draft, prompt: Text(macName))
                .textFieldStyle(.roundedBorder)
                .frame(width: 240)
            HStack {
                Button("Reset") { name = nil; showing = false }
                    .help("Use your macOS full name")
                Spacer()
                Button("Cancel") { showing = false }
                Button("Done") {
                    let trimmed = draft.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    name = trimmed.isEmpty ? nil : trimmed
                    showing = false
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(width: 280)
    }
}

struct MemberCardColumn: View {

    @Environment(SidebarStore.self) private var store
    @State private var showingNameEditor = false
    let variation: UInt
    var randomize: (() -> Void)?
    private var isFirstRun: Bool { randomize != nil }
    @State private var copied = false

    private var card: MemberCard {
        let card = MemberCard(fullName: isFirstRun ? NSFullUserName() : store.memberFullName, since: Self.joined, now: Date(), variation: variation)
        MemberCardHover.shared.name = card.name
        return card
    }

    /// The day Cra's data folder was made: the first time Cra ran on this Mac with this profile.
    private static var joined: Date {
        (try? AppPaths.supportDir.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date()
    }

    var body: some View {
        let card = card
        VStack(spacing: isFirstRun ? 33 : 18) {
            InteractiveMemberCard(card: card, isFirstRun: isFirstRun)
            HStack(spacing: isFirstRun ? 27 : 34) {
                if let image = Self.render(card, isFirstRun: isFirstRun) {
                    ShareLink(item: Image(nsImage: image), message: Text(isFirstRun ? "I just signed up for Arc by The Browser Company!" : ShareCra.text),
                              preview: SharePreview(isFirstRun ? "My Arc Card" : "My Cra card", image: Image(nsImage: image))) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .help("Share your card")
                }
                Button { save(card) } label: { Image(systemName: "square.and.arrow.down") }
                    .help("Save your card as a picture")
                if let randomize {
                    Button(action: randomize) { Image(systemName: "dice") }
                        .accessibilityLabel("Randomize card")
                        .help("Randomize your card")
                } else {
                    Button { copy(card) } label: { Image(systemName: copied ? "checkmark" : "doc.on.doc") }
                        .help("Copy your card")
                    Button { showingNameEditor = true } label: { Image(systemName: "pencil") }
                        .help("Edit the name on your card")
                        .popover(isPresented: $showingNameEditor) {
                            MemberNameEditor(name: Binding(get: { store.settings.memberName },
                                                           set: { store.settings.memberName = $0 }),
                                             showing: $showingNameEditor)
                        }
                }
            }
            .buttonStyle(.plain)
            .font(.system(size: 16))
            .foregroundStyle(isFirstRun ? Color.primary : Color.secondary)
        }
    }

    @MainActor static func render(_ card: MemberCard, isFirstRun: Bool = false) -> NSImage? {
        MemberCardHover.shared.pictures += 1
        let renderer = ImageRenderer(content: MemberCardFace(card: card, isFirstRun: isFirstRun).environment(\.colorScheme, .light))
        renderer.scale = 2
        return renderer.nsImage
    }

    private func save(_ card: MemberCard) {
        guard let image = Self.render(card, isFirstRun: isFirstRun), let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = isFirstRun ? "My Arc Card.png" : "My Cra Card.png"
        panel.allowedContentTypes = [.png]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? png.write(to: url)
    }

    private func copy(_ card: MemberCard) {
        guard let image = Self.render(card) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
        copied = true
        Task { try? await Task.sleep(for: .seconds(2)); copied = false }
    }
}

/// The card on screen, turned toward the pointer. A view of its own, so a pointer move redraws the card alone: in the
/// column it reran the column's body, which draws the 480 × 720 share picture and reads the data folder's creation
/// date (docs/reviewing.md: nothing expensive per update; `cra://debug?memberCard=` counts the pictures).
private struct TiltingMemberCard: View {
    let card: MemberCard
    /// What the pointer did. It is drawn through Reduce Motion as the setting is now, so a change of the setting shows
    /// with the pointer at rest (MemberCardTilt.drawn).
    @State private var tilt = MemberCardTilt.flat
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    /// The setting, or what a scenario set: `cra://debug?memberCardReduceMotion=` for this card, else
    /// `cra://debug?reduceMotion=` for the app (ReduceMotion). SwiftUI's value is read-only.
    private var reduceMotion: Bool { MemberCardHover.shared.reduceMotion ?? ReduceMotion.forced ?? systemReduceMotion }

    var body: some View {
        let reach = MemberCardTilt.reach(in: MemberCardFace.size)
        let drawn = tilt.drawn(reduceMotion: reduceMotion)
        MemberCardFace(card: card, hover: drawn)
            .scaleEffect(drawn.scale)
            // SwiftUI turns the left edge (about y) and the bottom edge (about x) of a positive angle toward the
            // viewer, with the eye one card height away, as Arc's card turns.
            .rotation3DEffect(.degrees(-drawn.yaw), axis: (x: 0, y: 1, z: 0))
            .rotation3DEffect(.degrees(-drawn.pitch), axis: (x: 1, y: 0, z: 0))
            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
            // The pointer is read in the flat card's points, so the turn doesn't move what is under it, and as far
            // around it as the grown, turned card reaches, so the card stays up while the pointer is on it near an
            // edge (MemberCardTilt.isOnCard). The padding back out keeps the layout to the flat card.
            .frame(width: MemberCardFace.size.width, height: MemberCardFace.size.height)
            // Where the flat card is in its window, for `cra://debug?memberCardPoint=` (a scripted Cra only).
            .clickTarget(MemberCardHover.target)
            .padding(reach)
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let point): hover(at: CGPoint(x: point.x - reach, y: point.y - reach))
                case .ended: leave()
                }
            }
            .padding(-reach)
            .onChange(of: MemberCardHover.shared.point) { _, point in
                if let point { hover(at: point) } else { leave() }
            }
            // A change of the setting redraws the card with the pointer at rest, so the readout follows it too.
            .onChange(of: reduceMotion) { _, now in MemberCardHover.shared.shown = tilt.drawn(reduceMotion: now) }
    }

    private func hover(at point: CGPoint) {
        guard MemberCardTilt.isOnCard(point, in: MemberCardFace.size, hovered: tilt.lightStrength > 0,
                                      reduceMotion: reduceMotion) else { return leave() }
        // Turned as with Reduce Motion off; the body draws it as the setting is.
        let next = MemberCardTilt.hovered(at: point, in: MemberCardFace.size, reduceMotion: false)
        guard next != tilt else { return }
        let coming = tilt.lightStrength == 0
        withAnimation(.smooth(duration: coming ? MemberCardTilt.settle : MemberCardTilt.follow)) { tilt = next }
        MemberCardHover.shared.shown = next.drawn(reduceMotion: reduceMotion)
    }

    private func leave() {
        let next = tilt.left
        guard next != tilt else { return }
        withAnimation(.smooth(duration: MemberCardTilt.settle)) { tilt = next }
        MemberCardHover.shared.shown = next.drawn(reduceMotion: reduceMotion)
    }
}

private struct InteractiveMemberCard: View {
    let card: MemberCard
    let isFirstRun: Bool
    @State private var pointer: CGPoint?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let size = MemberCardFace.size
        Color.clear.frame(width: size.width, height: size.height)
            .overlay {
                MemberCardFace(card: card, isFirstRun: isFirstRun, pointer: reduceMotion ? nil : pointer)
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    pointer = CGPoint(x: 2 * point.x / size.width - 1, y: 2 * point.y / size.height - 1)
                case .ended:
                    pointer = nil
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: pointer == nil)
    }
}

private enum MemberCardArtwork {
    static let bundle = Bundle.main.url(forResource: "ARC_MembershipCard", withExtension: "bundle").flatMap(Bundle.init(url:))
    static func image(_ name: String) -> NSImage? { bundle?.image(forResource: name) }
}

/// The same face supplies both the interactive card and the still image used for sharing.
struct MemberCardFace: View {
    static let size = CGSize(width: 240, height: 360)
    static let cream = Color(.sRGB, red: 252/255, green: 250/255, blue: 229/255)
    static let blue = Color(.sRGB, red: 0x3f / 255, green: 0x6d / 255, blue: 0xf5 / 255)
    static let coral = Color(.sRGB, red: 0xf0 / 255, green: 0x57 / 255, blue: 0x4f / 255)
    static let green = Color(.sRGB, red: 0x4f / 255, green: 0xbe / 255, blue: 0x7e / 255)
    /// The card's own frame, which places the light over the art.
    fileprivate static let space = "member card"

    let card: MemberCard
    /// The pointer's light over the art, on screen only: nil in the picture Share, Save and Copy make.
    var hover: MemberCardTilt?
    var isFirstRun = false
    var pointer: CGPoint?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            art
            Text(card.name)
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(theme.deep)
                .lineLimit(1).minimumScaleFactor(0.5)
                .padding(.top, 15)
            Text(card.nickname.uppercased())
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(theme.deep)
                .padding(.top, 2)
            Spacer(minLength: 0)
            HStack(spacing: -6) {
                ForEach(Array((isFirstRun ? [] : card.stamps).enumerated()), id: \.offset) { i, stamp in
                    // Older stamps fade, as Arc's first anniversary is paler than its second.
                    MemberStamp(stamp: stamp, color: theme.deep.opacity(i == card.stamps.count - 1 ? 1 : 0.5))
                        .rotationEffect(.degrees(i % 2 == 0 ? -8 : 6))
                }
            }
            .padding(.bottom, 10)
            HStack(alignment: .bottom) {
                HStack(spacing: 0) {
                    Text("ARCADIA").font(.system(size: 8, weight: .bold)).padding(.horizontal, 6)
                    Group {
                        if let lines = MemberCardArtwork.image("Lines") {
                            Image(nsImage: lines).renderingMode(.template).resizable()
                        } else {
                            Hatch().stroke(theme.deep.opacity(0.7), lineWidth: 0.6)
                        }
                    }
                    .frame(width: 12).clipped()
                    .overlay(Rectangle().stroke(theme.deep, lineWidth: 1))
                    Text(card.since.formatted(.dateTime.day().month(.abbreviated).year()))
                        .font(.system(size: 8, weight: .bold)).padding(.horizontal, 6)
                }
                .frame(height: 15)
                .overlay(RoundedRectangle(cornerRadius: 2).stroke(theme.deep, lineWidth: 1))
                Spacer(minLength: 4)
                if let wordmark = MemberCardArtwork.image("BrowserCompany") {
                    Image(nsImage: wordmark).renderingMode(.template).resizable().scaledToFit()
                        .frame(width: 46).accessibilityLabel("The Browser Company")
                } else {
                    Text("OPEN\nSOURCE").font(.system(size: 9, weight: .regular, design: .serif))
                        .multilineTextAlignment(.trailing).lineSpacing(-2)
                }
            }
            .foregroundStyle(theme.deep)
        }
        .padding(16)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Self.cream))
        .rotation3DEffect(.degrees(Double(pointer?.y ?? 0) * -5), axis: (x: 1, y: 0, z: 0), perspective: 0.45)
        .rotation3DEffect(.degrees(Double(pointer?.x ?? 0) * 5), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
        .scaleEffect(pointer == nil ? 1 : 1.10)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var art: some View {
        if let mask = MemberCardArtwork.image("Shape\(card.shape)") {
            MemberCardGradient(index: card.gradient, ink: theme.deep, pointer: pointer)
                .frame(width: 208, height: 192)
                .mask(Image(nsImage: mask).resizable())
        } else {
            LinearGradient(colors: [theme.light, theme.deep], startPoint: .topLeading, endPoint: .bottomTrailing)
                .mask {
                    ZStack {
                        Rectangle()
                        BrandMark(size: 174, mono: true).opacity(0.72).blendMode(.destinationOut)
                    }
                    .compositingGroup()
                }
                .frame(height: 192)
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        }
    }

    var theme: MemberCardTheme { MemberCardTheme.all[card.theme % MemberCardTheme.all.count] }
}

/// A mesh follows the pointer beneath the stationary die-cut. Each row is one of the observed card palettes.
private struct MemberCardGradient: View {
    let index: Int
    let ink: Color
    let pointer: CGPoint?
    private static let palettes: [[UInt32]] = [
        [0xab376c, 0xab3958, 0xa53c57, 0x8e2f7b, 0xca425f, 0x953d71, 0xb83668, 0xb62537, 0x942a59],
        [0x5db596, 0x1ca574, 0x3aad85, 0x81a492, 0x7cc4a8, 0x5bb794, 0x47a57f, 0xadccba, 0xa5b2a1],
        [0xc87c1b, 0xd98749, 0xc2774c, 0xa26820, 0xb26717, 0xd07b58, 0x4e492b, 0xb26908, 0xb9661e],
        [0x436481, 0x465a79, 0x536f8f, 0x48769f, 0x2d6d87, 0x737c9d, 0x744997, 0x34658d, 0x44446f],
        [0x6f4382, 0x554c84, 0x374f7f, 0x904379, 0x6e3785, 0x38497f, 0x985175, 0x6d3e84, 0x484283],
        [0x259f82, 0x239e81, 0x269982, 0x338d86, 0x23a182, 0x19b683, 0x5b5789, 0x3a7b85, 0x1bb381],
        [0x2d567c, 0x1d3f55, 0x20374c, 0x3479a1, 0x1c3a54, 0x223955, 0x3b89b4, 0x336584, 0x67688b],
        [0xd94437, 0xdd422a, 0xd8310e, 0xde3e22, 0xda4026, 0xd53504, 0xd4110a, 0xd1170a, 0xc74604],
    ]
    private static let points: [SIMD2<Float>] = [0, 0.5, 1].flatMap { (y: Float) in
        [0, 0.5, 1].map { SIMD2($0, y) }
    }

    var body: some View {
        Group {
            if #available(macOS 15, *) {
                MeshGradient(width: 3, height: 3, points: Self.points,
                             colors: Self.palettes[index - 1].map(MemberCardTheme.rgb))
            } else if let image = MemberCardArtwork.image("fallback-gradient-\(index)") {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                LinearGradient(colors: Self.palettes[index - 1].prefix(3).map(MemberCardTheme.rgb),
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .frame(width: 208, height: 192)
        .rotationEffect(.degrees(pointer.map { -90 - 70 * Double($0.x) + 24 * Double($0.y) } ?? 0))
        .scaleEffect(pointer == nil ? 1 : 1.6)
        .offset(x: (pointer?.x ?? 0) * 10, y: (pointer?.y ?? 0) * 10)
        .overlay {
            if let pointer {
                let center = UnitPoint(x: 0.85 + 0.45 * pointer.x, y: 0.65 + 0.55 * pointer.y)
                RadialGradient(colors: [ink.opacity(0.52), .clear], center: center,
                               startRadius: 4, endRadius: 108)
            }
        }
        .overlay(.white.opacity(pointer == nil ? 0 : 0.13))
        .clipped()
    }
}

/// A member's colours: the gradient behind the C, from its light corner to its deep one, and the deep one for the
/// name and the ink. Pairs of Cra's mark colours (brand/README.md), the light end a tint of the deep one's neighbour.
struct MemberCardTheme {
    let light: Color
    let deep: Color

    fileprivate static func rgb(_ hex: UInt32) -> Color {
        Color(.sRGB, red: Double(hex >> 16 & 0xff) / 255, green: Double(hex >> 8 & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }

    /// Inks sampled from the first-run card recording.
    static let all = [
        MemberCardTheme(light: rgb(0xf7c2a6), deep: rgb(0xac0a05)),
        MemberCardTheme(light: rgb(0xb9cbff), deep: rgb(0x551d68)),
        MemberCardTheme(light: rgb(0xd3efb9), deep: rgb(0x049361)),
        MemberCardTheme(light: rgb(0xfbe3a0), deep: rgb(0xb30883)),
    ]
}

/// A round stamp in the style of Arc's anniversary stamps: two rings and what it stands for in the middle.
private struct MemberStamp: View {
    let stamp: MemberCard.Stamp
    let color: Color

    var body: some View {
        ZStack {
            Circle().fill(MemberCardFace.cream)
            if case .anniversary(let years) = stamp, let ring = MemberCardArtwork.image("stamp") {
                Image(nsImage: ring).renderingMode(.template).resizable().foregroundStyle(color)
                Text("\(years)").font(.system(size: 14, weight: .heavy, design: .rounded)).foregroundStyle(color)
            } else {
                Circle().stroke(color, lineWidth: 1.5)
                Circle().inset(by: 4).stroke(color, style: StrokeStyle(lineWidth: 0.8, dash: [2, 1.5]))
                VStack(spacing: 0) {
                    switch stamp {
                    case .early(let year):
                        Text("EARLY").font(.system(size: 6.5, weight: .heavy))
                        Text("’\(year % 100)").font(.system(size: 13, weight: .heavy, design: .rounded))
                    case .months(let n):
                        Text("\(n)").font(.system(size: 15, weight: .heavy, design: .rounded))
                        Text(n == 1 ? "MONTH" : "MONTHS").font(.system(size: 5.5, weight: .heavy))
                    case .anniversary(let n):
                        Text("\(n)").font(.system(size: 15, weight: .heavy, design: .rounded))
                        Text(n == 1 ? "YEAR" : "YEARS").font(.system(size: 5.5, weight: .heavy))
                    }
                }
                .foregroundStyle(color)
            }
        }
        .frame(width: 40, height: 40)
    }
}

/// The diagonal lines in the card's date box.
private struct Hatch: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        var x = rect.minX - rect.height
        while x < rect.maxX {
            p.move(to: CGPoint(x: x, y: rect.maxY))
            p.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += 2.5
        }
        return p
    }
}

/// The pointer's light over the art: white in its middle, fading out over more than the card's width, so it washes
/// the whole art and most on the pointer's side, as Arc's does. Placed by the card's frame, which the art is 16 pt
/// inside of. It comes up quickly and fades slowly.
private struct ArtLight: View {
    let hover: MemberCardTilt

    var body: some View {
        GeometryReader { g in
            let art = g.frame(in: .named(MemberCardFace.space))
            let card = MemberCardFace.size
            RadialGradient(colors: [.white.opacity(MemberCardTilt.lightOpacity), .white.opacity(0)],
                           center: UnitPoint(x: (hover.light.x * card.width - art.minX) / max(art.width, 1),
                                             y: (hover.light.y * card.height - art.minY) / max(art.height, 1)),
                           startRadius: 0, endRadius: MemberCardTilt.lightReach * card.width)
        }
        .opacity(hover.lightStrength)
        .animation(hover.lightStrength == 0 ? .easeOut(duration: MemberCardTilt.lightFade) : .smooth(duration: MemberCardTilt.follow),
                   value: hover.lightStrength)
        .allowsHitTesting(false)
    }
}

/// `cra://debug?memberCardHover=<x>,<y>|off`: the pointer on Settings' member card at that point (in the flat card's
/// points, 240 × 360, past them in the band the grown card reaches) or gone, as a mouse moves it, so a scenario turns
/// the card with no mouse. `memberCard=<label>`:
/// "member card <label>: yaw=… pitch=… scale=… light=<x>,<y> strength=… pictures=<n>", what the card last turned to,
/// and how many share pictures the column drew since the last readout, then none again.
@MainActor
@Observable
final class MemberCardHover {
    @ObservationIgnored var name = ""
    static let shared = MemberCardHover()
    var point: CGPoint?
    /// Reduce Motion as a scenario sets it (nil: the system's setting).
    var reduceMotion: Bool?
    @ObservationIgnored var shown = MemberCardTilt.flat
    /// The share pictures MemberCardColumn.render drew since the last readout: none for a pointer move.
    @ObservationIgnored var pictures = 0

    static func move(_ value: String) {
        let xy = value.split(separator: ",").compactMap { Double($0) }
        shared.point = xy.count == 2 ? CGPoint(x: xy[0], y: xy[1]) : nil
    }

    static func readout(_ label: String) -> String {
        let t = shared.shown, pictures = shared.pictures
        shared.pictures = 0
        func n(_ v: Double) -> String { String(format: "%.2f", v) }
        return "member card \(label): yaw=\(n(t.yaw)) pitch=\(n(t.pitch)) scale=\(n(t.scale)) "
            + "light=\(n(t.light.x)),\(n(t.light.y)) strength=\(n(t.lightStrength)) pictures=\(pictures)"
    }

    /// The flat card's name in DialogClick.frames.
    static let target = "member card"

    /// `cra://debug?memberCardPoint=<x>,<y>`: "member card point: <x> <y>", that point of the flat card (its 240 × 360
    /// points, past them in the band the grown card reaches) in top-left screen points, as `rowPoint` gives a row's:
    /// where scripts/scenario.sh's `click member-card <x>,<y> move` puts the real pointer, so the card's own
    /// `.onContinuousHover` reads it. "none" with no Settings window on the card's tab.
    static func screenPoint(_ value: String, in window: NSWindow?) -> String {
        let xy = value.split(separator: ",").compactMap { Double($0) }
        guard xy.count == 2, let card = DialogClick.frames[target], let window, let root = window.contentView,
              let top = NSScreen.screens.first?.frame.maxY else { return "member card point: none" }
        let x = card.minX + xy[0], y = card.minY + xy[1]
        let p = window.convertPoint(toScreen: root.convert(NSPoint(x: x, y: root.isFlipped ? y : root.bounds.height - y), to: nil))
        return "member card point: \(Int(p.x)) \(Int(top - p.y))"
    }
}

// MARK: - Sharing Cra

/// Arc's "Gift Arc to a Friend" card. Arc unlocks icons for gifts it counts on its server; Cra counts nothing, so the
/// card only asks.
private struct ShareCraCard: View {
    let share: () -> Void

    var body: some View {
        SettingsCard {
            SettingsCardRow {
                Text("Share Cra with a Friend").font(.system(size: 13))
            } trailing: {
                Button(action: share) { Label("Share Cra", systemImage: "gift") }
            }
            SettingsCardDivider()
            Text("Cra is free and open source, and it grows by word of mouth. Know someone who’d like it? Send them the link.")
                .font(.system(size: 13)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, SettingsMetrics.cardRowInset)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Arc's "Share Arc with a friend" sheet: the mark, a big title, and a ticket with the message and the link over a
/// COPY LINK button. Cra's adds the system's share menu under the ticket (Messages, Mail and the rest).
struct ShareCraSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    /// Set when AppKit hangs the sheet on a browser window (the Library's gift button): SwiftUI's dismiss closes only
    /// what SwiftUI presented, as Settings' sheet is.
    var close: (() -> Void)?

    private static let background = Color(.sRGB, red: 0.11, green: 0.11, blue: 0.12)
    private static let ticket = Color(.sRGB, red: 0.13, green: 0.19, blue: 0.2)
    private static let green = MemberCardFace.green

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button { if let close { close() } else { dismiss() } } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .medium)).foregroundStyle(.white.opacity(0.8))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }
            BrandMark(size: 64).padding(.top, 4)
            Text("Share Cra\nwith a friend")
                .font(.system(size: 44, weight: .black, design: .rounded))
                .multilineTextAlignment(.center).lineSpacing(-6)
                .foregroundStyle(.white)
                .padding(.top, 14)
            Text("Thanks for sharing Cra!").font(.system(size: 15)).foregroundStyle(.white.opacity(0.85))
                .padding(.top, 14)
            ticket.padding(.top, 26)
            ShareLink(item: URL(string: ShareCra.link)!, message: Text(ShareCra.message)) {
                Label("Share…", systemImage: "square.and.arrow.up").font(.system(size: 13, weight: .medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.85))
            .padding(.top, 18)
        }
        .padding(.horizontal, 28).padding(.top, 20).padding(.bottom, 26)
        .frame(width: 470)
        .background(Self.background)
        .environment(\.colorScheme, .dark)
    }

    private var ticket: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                Text(ShareCra.message)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { Self.shown["message"] = $0 }
                Text(ShareCra.link).textSelection(.enabled)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { Self.shown["link"] = $0 }
            }
            .font(Self.font)
            .foregroundStyle(.white)
            // As tall as its lines, so they wrap as Arc's do: the sheet's stack gave the ticket less height than they
            // need, and each stopped at the end of its first line with "…".
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.top, 28).padding(.bottom, 24)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(ShareCra.link, forType: .string)
                copied = true
                Task { try? await Task.sleep(for: .seconds(2)); copied = false }
            } label: {
                Text(copied ? "COPIED!" : "COPY LINK")
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Self.green))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(8)
            .padding(.bottom, 4)
            .background(Self.green.opacity(0.75))
        }
        .background(Self.ticket)
        .clipShape(TicketEdges())
        .overlay(TicketEdges().stroke(Self.green, lineWidth: 1.5))
        .frame(width: 340)
    }
}

extension ShareCraSheet {
    /// The ticket's message and link.
    private static let font = Font.system(size: 14)
    /// The size the ticket's message and link were last laid out at.
    private static var shown: [String: CGSize] = [:]

    /// `cra://debug?shareTicket=<label>`: how many lines the ticket shows of the message and of the link, and cut=1
    /// when one needs more lines than that at its width, so it ends in "…".
    static func readout(_ label: String) -> String {
        let lines = [("message", ShareCra.message), ("link", ShareCra.link)].map { name, text in
            guard let size = shown[name] else { return "\(name) not shown" }
            // SwiftUI measures the same text a point wider than it was laid out: one line of it, and all of it.
            let measure = NSHostingController(rootView: Text(text).font(Self.font))
            let line = measure.sizeThatFits(in: NSSize(width: size.width + 1, height: 0)).height
            let whole = measure.sizeThatFits(in: NSSize(width: size.width + 1, height: .greatestFiniteMagnitude)).height
            return "\(name) lines=\(Int((size.height / line).rounded())) cut=\(whole - size.height > line / 2 ? 1 : 0)"
        }
        return "share ticket \(label): " + lines.joined(separator: ", ")
    }
}

/// A ticket's torn top and bottom: a zigzag across each end, straight sides.
private struct TicketEdges: Shape {
    var tooth: CGFloat = 9
    var depth: CGFloat = 4

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let n = max(1, Int((rect.width / tooth).rounded()))
        let w = rect.width / CGFloat(n)
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + depth))
        for i in 0..<n {
            let x = rect.minX + CGFloat(i) * w
            p.addLine(to: CGPoint(x: x + w / 2, y: rect.minY))
            p.addLine(to: CGPoint(x: x + w, y: rect.minY + depth))
        }
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - depth))
        for i in 0..<n {
            let x = rect.maxX - CGFloat(i) * w
            p.addLine(to: CGPoint(x: x - w / 2, y: rect.maxY))
            p.addLine(to: CGPoint(x: x - w, y: rect.maxY - depth))
        }
        p.closeSubpath()
        return p
    }
}
