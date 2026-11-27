import SwiftUI
import CoreText

private enum SetupTypography {
    private static let bold = Bundle.main.url(forResource: "Inter-Bold", withExtension: "ttf", subdirectory: "easel-export/fonts")
        .flatMap { CGDataProvider(url: $0 as CFURL) }.flatMap(CGFont.init)

    static func heading(_ size: CGFloat) -> Font {
        guard let bold else { return .system(size: size, weight: .bold) }
        return Font(CTFontCreateWithGraphicsFont(bold, size, nil, nil))
    }
}

struct SetupInstructions: View {
    let title: String
    let subtitle: String
    let accent: Color
    var buttonText: Color? = nil
    let back: () -> Void
    let next: () -> Void
    var skip: (() -> Void)? = nil
    @Environment(\.colorScheme) private var scheme
    private var ink: Color { scheme == .dark ? .white : .black }
    private var paper: Color { scheme == .dark ? Color(white: 0.118) : .white }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: back) {
                Label("Back", systemImage: "arrow.left")
                    .font(.system(size: 10, weight: .medium))
            }
            .buttonStyle(.plain)
            Text(title)
                .font(SetupTypography.heading(24))
                .tracking(-0.85)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 11)
            Text(subtitle)
                .font(.system(size: 11.5))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 17)
            Spacer(minLength: 0)
            Button(action: next) {
                Text("Next").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(buttonText ?? paper)
                    .frame(maxWidth: .infinity).frame(height: 29)
                    .background(accent, in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
            if let skip {
                Button("Skip for now", action: skip)
                    .buttonStyle(.plain).font(.system(size: 10, weight: .medium))
                    .foregroundStyle(ink.opacity(0.5))
                    .frame(maxWidth: .infinity).padding(.top, 13)
            }
        }
        .foregroundStyle(ink)
        .padding(.vertical, 36)
        .padding(.horizontal, 37)
        .frame(width: 260, height: 397)
        .background(paper)
    }
}

/// Arc's two-option setup pages share one centered card inside the Space color.
struct SetupChoicePage: View {
    @Bindable var model: ImportFlowModel
    @Environment(\.colorScheme) private var scheme
    private var blocker: Bool { model.step == .privacy }
    private var yes: Bool { blocker ? model.blockAds : model.setAsDefault }
    private var theme: SpaceTheme { model.setupTheme }
    private var ink: Color { scheme == .dark ? .white : .black }
    private var accent: Color { scheme == .dark ? Color(theme.tintedLight) : Color(theme.shaded) }

    var body: some View {
        ZStack {
            Color(hex: theme.paletteSource ?? "#5666F2")
            HStack(spacing: 0) {
                SetupInstructions(
                    title: blocker ? "No more ads or trackers." : "Go steady with Arc?",
                    subtitle: blocker
                        ? "We can include our built-in ad blocker so you don’t need to worry about invasive trackers or intrusive pop-ups."
                        : "Make Arc your default browser so links open here. We’ll treat your links nicely — you won’t regret it, we promise!",
                    accent: accent,
                    back: { model.go(blocker ? (model.offersPinnedTabs ? .pinnedTabs : .personalization) : .max) },
                    next: { if blocker { model.continueFromPrivacy() } else { model.continueFromDefaultBrowser() } }
                )
                VStack(spacing: 15) {
                    choice(true, detail: blocker ? ", block away!" : ", make Arc default.")
                    choice(false, detail: blocker ? ", I was looking for new socks." : ", still exploring my options.")
                }
                .frame(width: 440, height: 397)
                .background {
                    ZStack {
                        let base = NSColor(hex: theme.paletteSource ?? "#5666F2")
                        if scheme == .dark {
                            Color(hue: base.hueComponent, saturation: min(1, base.saturationComponent * 2.1),
                                  brightness: base.brightnessComponent * 0.2)
                        } else {
                            Color(nsColor: base).blendedToward(.white, 0.75)
                        }
                        Image(nsImage: ImportColors.artwork?.image(forResource: "grain") ?? NoiseTexture.image)
                            .resizable(resizingMode: .tile).blendMode(.softLight)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .disabled(model.applyingSystemOptions)
        }
    }

    private func choice(_ value: Bool, detail: String) -> some View {
        let selected = yes == value
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button {
            if blocker { model.blockAds = value } else { model.setAsDefault = value }
        } label: {
            HStack(spacing: 13) {
                ZStack {
                    Circle().fill(ink.opacity(selected ? 0 : 0.14))
                    if selected {
                        Circle().strokeBorder(accent, lineWidth: 1.5)
                        Circle().fill(accent).padding(3)
                    }
                }
                .frame(width: 16, height: 16)
                (Text(value ? "YES" : "NO").bold() + Text(detail))
                    .font(.system(size: 12)).fixedSize()
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 17)
            .frame(width: 248, height: 50)
            .foregroundStyle(ink)
            .background(shape.fill(ink.opacity(0.10)))
            .overlay { if selected { shape.strokeBorder(accent, lineWidth: 1) } }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct SetupWelcomeBackdrop: View {
    var showsSetupCard = false
    private static let backdrop = ImportColors.artwork?.url(forResource: "static-bg", withExtension: "png")
        .flatMap(NSImage.init(contentsOf:))

    var body: some View {
        ZStack {
            if #available(macOS 15, *) {
                let columns: [Float] = [0, 0.25, 0.5, 0.75, 1]
                let rows: [Float] = [0, 0.33, 0.67, 1]
                let colors = showsSetupCard
                    ? ["#3938B7", "#484EED", "#4B53EE", "#656CE9", "#3835DF",
                       "#302FCA", "#4144E5", "#5159EE", "#626CEB", "#454DEA",
                       "#3038D9", "#343BDD", "#4348E2", "#4655E2", "#597BEF",
                       "#3230D8", "#3332D4", "#3938D8", "#3231D0", "#3854BE"]
                    : ["#2C34AF", "#424AE6", "#4A52F0", "#4C51E8", "#333AE0",
                                      "#313CDA", "#536EEB", "#4950E8", "#4345E5", "#3937DE",
                                      "#5079F1", "#628FF2", "#3B48D7", "#3842D9", "#303EE3",
                                      "#5B8AE8", "#6199F2", "#4975ED", "#4369EA", "#3858B8"]
                MeshGradient(width: 5, height: 4,
                             points: rows.flatMap { y in columns.map { SIMD2($0, y) } },
                             colors: colors.map(Color.init(hex:)))
                if let backdrop = Self.backdrop {
                    Image(nsImage: backdrop).resizable().scaledToFill().blendMode(.softLight).opacity(0.08)
                }
            } else if let backdrop = Self.backdrop {
                Image(nsImage: backdrop).resizable().scaledToFill()
            } else {
                LinearGradient(colors: [Color(hex: "#4142CF"), Color(hex: "#658BF1")],
                               startPoint: .topTrailing, endPoint: .bottomLeading)
            }
        }
        .clipped()
    }
}

struct SetupWelcomePage: View {
    let start: () -> Void

    var body: some View {
        ZStack {
            SetupWelcomeBackdrop()
            VStack(spacing: 15) {
                Text("Meet the\ninternet, again.")
                    .multilineTextAlignment(.center)
                    .font(SetupTypography.heading(45))
                    .tracking(-1.6)
                    .lineSpacing(-4)
                    .foregroundStyle(.white)
                Button(action: start) {
                    Image(systemName: "arrow.right").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(hex: "#3737BC"))
                        .frame(width: 48, height: 29)
                        .background(.white.opacity(0.83), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Get Started")
                .keyboardShortcut(.defaultAction)
            }
        }
        .clipped()
    }
}
