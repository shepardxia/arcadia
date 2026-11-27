import SwiftUI

struct SetupImportPage: View {
    let model: ImportFlowModel
    let sources: [ImportSource]
    @State private var selected: ImportSource?
    private let blue = Color(hex: "#3937EC")

    init(model: ImportFlowModel, sources: [ImportSource]) {
        self.model = model
        self.sources = sources
        _selected = State(initialValue: model.source)
    }

    var body: some View {
        let waitingForAccess = selected != nil && selected == model.source && model.needsFullDiskAccess
        let error = selected == model.source ? model.loadError : nil
        let detail = waitingForAccess
            ? "macOS keeps this browser’s data private. Allow access in System Settings, then return here."
            : error ?? "78% of people import from their ex-browser, too."
        SetupPanel(backdrop: .source, instructions: SetupInstructions(
            title: "Get us up\nto speed.",
            subtitle: "It’s a bold new internet. Hit the ground running and bring your most important tabs, passwords, history, and bookmarks with you.",
            detail: detail, boldDetail: error == nil && !waitingForAccess,
            accent: blue, buttonText: .white, buttonTitle: waitingForAccess ? "Open Full Disk Access" : "Next",
            next: { model.startSetupImport(from: selected) }
        )) {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 16) {
                        ForEach(sources) { source in
                            row(source).id(source.id)
                        }
                        row(nil).id("skip")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 12)
                }
                .frame(width: 426, height: 304)
                .offset(x: -6)
                .onAppear { scroll.scrollTo(selected?.id ?? "skip", anchor: .center) }
            }
        }
    }

    private func row(_ source: ImportSource?) -> some View {
        let active = source == selected
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let name = source?.name ?? "No, I want to type in all my passwords again."
        return Button { selected = source } label: {
            HStack(spacing: 0) {
                ZStack {
                    Circle().strokeBorder(active ? blue : .gray.opacity(0.5), lineWidth: 1.2)
                    if active { Circle().fill(blue).padding(3) }
                }
                .frame(width: 16, height: 16)
                .padding(.leading, 16)
                Text(name).font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color(white: 0.31))
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 13)
                Spacer(minLength: 0)
                if let source {
                    let catalogName = Self.logos[source.id]
                    let icon = catalogName.flatMap { ImportColors.artwork?.image(forResource: $0) } ?? source.icon
                    ZStack {
                        Color(hex: Self.plates[source.id] ?? "#E6E8F0")
                        Image(nsImage: icon).renderingMode(.original).resizable().scaledToFit()
                            .frame(width: 34, height: 34)
                    }
                    .frame(width: 66)
                }
            }
            .frame(width: 200, height: 66)
            .background(.white)
            .clipShape(shape)
            .overlay { if active { shape.strokeBorder(blue, lineWidth: 1.5) } }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private static let logos = ["brave": "Brave", "chrome": "ChromeLogo", "safari": "SafariLogo",
                                "edge": "Edge", "firefox": "FirefoxLogo", "opera": "Opera", "vivaldi": "Vivaldi"]
    private static let plates = ["brave": "#FFC2A0", "chrome": "#EAE2B8", "safari": "#D7E4F5",
                                 "edge": "#C5E9E6", "firefox": "#FFE3BD", "opera": "#FADEE2", "vivaldi": "#FFDCDD"]
}
