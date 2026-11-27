import SwiftUI

/// Little Arc's toolbar lists the current profile's extensions in 40 pt rows.
struct LittleExtensionsList: View {
    let entries: [ExtensionStore.Entry]
    let select: (ExtensionStore.Entry) -> Void
    @State private var hovered: String?

    var body: some View {
        Group {
            if entries.isEmpty {
                Text("No Extensions").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 40)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(entries, id: \.extensionID) { entry in
                            Button {
                                select(entry)
                            } label: {
                                HStack(spacing: 12) {
                                    Group {
                                        if let icon = entry.icon { Image(nsImage: icon).resizable() }
                                        else { Image(systemName: "puzzlepiece.extension") }
                                    }
                                    .scaledToFit().frame(width: 20, height: 20)
                                    Text(entry.name).lineLimit(1)
                                        .font(.system(size: 13, weight: .medium))
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 8)
                                .frame(height: 40)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .background(hovered == entry.extensionID ? Color.primary.opacity(0.08) : .clear,
                                        in: RoundedRectangle(cornerRadius: 6))
                            .onHover { over in hovered = over ? entry.extensionID : nil }
                        }
                    }
                }
                .frame(height: CGFloat(min(10, entries.count)) * 40)
            }
        }
        .padding(8)
        .frame(width: 250)
    }
}
