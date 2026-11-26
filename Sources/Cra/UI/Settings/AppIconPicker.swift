import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The Icon tab uses Arc's seven picker previews. The fork's other options live in Additional Settings.
struct IconPane: View {
    var additional = false
    private let icons = AppIconManager.shared
    @State private var error: String?

    var body: some View {
        let options = additional ? AppIconManager.additionalPresets : AppIconManager.presets
        SettingsCardPane {
            SettingsCard {
                ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                    if index > 0 { divider }
                    let preview = icons.preview(for: option.id)
                    IconRow(name: option.name, credit: option.id == "candy" ? "by Dmitry Novikov" : nil,
                            image: preview ?? icons.image(for: option.id), isPickerArtwork: preview != nil,
                            selected: icons.selectedID == option.id) {
                        icons.select(option.id)
                    } trailing: { EmptyView() }
                }
                if additional {
                    divider
                    IconRow(name: "Your own icon", image: icons.customImage, selected: icons.selectedID == AppIconManager.customID) {
                        if icons.customImage == nil { chooseImage() } else { icons.select(AppIconManager.customID) }
                    } trailing: {
                        if icons.customImage != nil {
                            Button("Remove") { icons.removeCustom(); error = nil }
                        }
                        Button("Choose Image…") { chooseImage() }
                    }
                    .dropDestination(for: URL.self) { urls, _ in
                        guard let url = urls.first else { return false }
                        use(url)
                        return true
                    }
                }
            }
            if additional {
                SettingsFootnote("Pick any image or drop one on “Your own icon”.")
                if let error { SettingsFootnote(error).foregroundStyle(.red) }
            }
        }
    }

    private var divider: some View {
        SettingsCardDivider().padding(.horizontal, 30)
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Choose an image for Cra’s icon"
        panel.prompt = "Use as Icon"
        let done: (NSApplication.ModalResponse) -> Void = { response in
            if response == .OK, let url = panel.url { use(url) }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: done) } else { panel.begin(completionHandler: done) }
    }

    private func use(_ url: URL) {
        do {
            try icons.setCustom(from: url)
            error = nil
        } catch {
            self.error = "“\(url.lastPathComponent)” isn’t an image Cra can read."
        }
    }
}

/// The icon on its row: the images carry Apple's grid margin around the tile, as in the Dock.
private let iconRowSize: CGFloat = 64
private let iconRowCanvas = iconRowSize / AppIconManager.gridBody
private let iconRowCorner = iconRowSize * 14.3 / 64

/// One row of the list: the radio, the 64 pt icon, its name (14 pt semibold) and "CURRENT ICON" under the chosen one.
private struct IconRow<Trailing: View>: View {
    let name: String
    var credit: String? = nil
    let image: NSImage?
    var isPickerArtwork = false
    let selected: Bool
    let action: () -> Void
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 0) {
                    radio.padding(.leading, 16)
                    icon.frame(width: isPickerArtwork ? iconRowSize : iconRowCanvas, height: isPickerArtwork ? iconRowSize : iconRowCanvas).frame(width: iconRowSize, height: iconRowSize).padding(.leading, 20)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(name).font(.system(size: 14, weight: .semibold))
                        if let credit { Text(credit).font(.system(size: 11)).foregroundStyle(.secondary) }
                        if selected {
                            Text("CURRENT ICON").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.settingsBlue)
                        }
                    }
                    .padding(.leading, 8)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            HStack(spacing: 8) { trailing }.padding(.trailing, 16)
        }
        .frame(height: 81)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(name) app icon")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var radio: some View {
        Circle()
            .fill(selected ? Color.settingsBlue : Color.white)
            .overlay(Circle().strokeBorder(selected ? Color.white : Color.clear, lineWidth: 2).padding(1.5))
            .overlay(Circle().strokeBorder(Color.settingsBlue.opacity(selected ? 1 : 0), lineWidth: 1))
            .frame(width: 22, height: 22)
    }

    @ViewBuilder private var icon: some View {
        if let image {
            Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
        } else {
            RoundedRectangle(cornerRadius: iconRowCorner, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                .overlay(Image(systemName: "plus").font(.system(size: 18, weight: .medium)).foregroundStyle(.secondary))
                .frame(width: iconRowSize, height: iconRowSize)
        }
    }
}
