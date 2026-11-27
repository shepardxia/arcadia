import SwiftUI

struct SetupFavoritesPage: View {
    let model: ImportFlowModel
    @Environment(\.colorScheme) private var scheme
    private let blue = Color(hex: "#3937EC")

    var body: some View {
        ZStack {
            SetupWelcomeBackdrop(showsSetupCard: true)
            HStack(spacing: 0) {
                SetupInstructions(title: "Choose the\napps you use\nmost.",
                                  subtitle: "Select your favorite apps to keep them handy in your sidebar.",
                                  accent: blue, buttonText: .white,
                                  back: { model.go(.personalization) },
                                  next: { model.continueFromPinnedTabs() },
                                  skip: { model.continueFromPinnedTabs(skipping: true) })
                ZStack(alignment: .topLeading) {
                    Color(hex: "#9797AB")
                    Image(nsImage: ImportColors.artwork?.image(forResource: "grain") ?? NoiseTexture.image)
                        .resizable(resizingMode: .tile).blendMode(.softLight)
                    mockBrowser.offset(x: 98, y: 24)
                }
                .frame(width: 440, height: 397)
                .clipped()
                .overlay(alignment: .leading) {
                    Canvas { context, size in
                        var edge = Path()
                        edge.move(to: .zero)
                        for y in stride(from: CGFloat.zero, to: size.height, by: 10) {
                            edge.addQuadCurve(to: CGPoint(x: 2, y: y + 5), control: CGPoint(x: 4, y: y + 2))
                            edge.addQuadCurve(to: CGPoint(x: 0, y: y + 10), control: CGPoint(x: -1, y: y + 8))
                        }
                        edge.closeSubpath()
                        context.fill(edge, with: .color(scheme == .dark ? Color(white: 0.118) : .white))
                    }
                    .frame(width: 4).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .onAppear { model.loadPinCandidates() }
    }

    private var mockBrowser: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    ForEach(0..<3) { _ in Circle().fill(Color(white: 0.94)).frame(width: 18, height: 18) }
                }
                .accessibilityHidden(true)
                .padding(.top, 30)
                .padding(.bottom, 20)
                ScrollView {
                    VStack(spacing: 20) {
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(68), spacing: 9), count: 3), spacing: 9) {
                            ForEach(model.pinCandidates) { pin in
                                SetupFavoriteTile(name: pin.name, icon: model.pinIcons[pin.host],
                                                  selected: model.selectedPins.contains(pin.host)) {
                                    model.togglePin(pin.host)
                                }
                            }
                        }
                        VStack(spacing: 8) {
                            ForEach(0..<3) { _ in
                                RoundedRectangle(cornerRadius: 14)
                                    .fill(Color(white: 0.94)).frame(height: 42)
                            }
                        }
                        .accessibilityHidden(true)
                    }
                    .padding(.bottom, 22)
                }
                .scrollIndicators(.never)
            }
            .padding(.horizontal, 22)
            .frame(width: 273, height: 373, alignment: .topLeading)
            .background(.white)
            Color(white: 0.95).frame(width: 100, height: 373)
        }
        .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
    }
}

private struct SetupFavoriteTile: View {
    let name: String
    let icon: NSImage?
    let selected: Bool
    let toggle: () -> Void
    @State private var palette: [Color] = [.blue]

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let gradient = AngularGradient(colors: palette + palette.prefix(1), center: .center)
        Button(action: toggle) {
            ZStack {
                shape.fill(selected ? Color.white : Color(white: 0.94))
                if selected {
                    shape.fill(gradient).opacity(0.13)
                    shape.strokeBorder(gradient, lineWidth: 2).opacity(0.55)
                }
                if let icon {
                    Image(nsImage: icon).resizable().scaledToFit().frame(width: 30, height: 30)
                } else {
                    Text(name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.black)
                        .multilineTextAlignment(.center).lineLimit(2).padding(3)
                }
            }
            .frame(width: 68, height: 68)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(name)
        .task(id: icon) {
            if let icon, let colors = FaviconCache.selectionColors(in: icon), !colors.isEmpty {
                palette = colors.map(Color.init(hex:))
            } else { palette = [.blue] }
        }
    }
}
