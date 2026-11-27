import SwiftUI

struct UpdateNoticePill: View {
    static let headerHeight: CGFloat = 24
    static let expandedHeight: CGFloat = 88

    let notice: UpdateNotice
    let dark: Bool
    let expandedChanged: (Bool) -> Void
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var ink: Color { dark ? .white : .black }
    private var actionTitle: String {
        switch notice {
        case .ready: "Restart and Update"
        case .available: "Update"
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(spacing: 0) {
            Button { expand(!expanded) } label: {
                Text("New Arc Version Available")
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: Self.headerHeight)
                    .contentShape(Rectangle())
            }
            if expanded {
                VStack(spacing: 0) {
                    Button {
                        SoftwareUpdater.shared.automaticallyUpdates.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: SoftwareUpdater.shared.automaticallyUpdates ? "checkmark.square" : "square")
                            Text("Automatic Updates")
                        }
                        .foregroundStyle(ink.opacity(0.75))
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .contentShape(Rectangle())
                    }
                    .accessibilityValue(SoftwareUpdater.shared.automaticallyUpdates ? "On" : "Off")
                    Button {
                        if SoftwareUpdater.shared.notice == notice { SoftwareUpdater.shared.act(on: notice) }
                    } label: {
                        Text(actionTitle)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 24)
                            .background {
                                let blue = Color(.sRGB, red: 0.12, green: 0.165, blue: 1)
                                let violet = Color(.sRGB, red: 0.34, green: 0.11, blue: 1)
                                LinearGradient(stops: [.init(color: blue, location: 0.20),
                                                       .init(color: violet, location: 0.50),
                                                       .init(color: blue, location: 0.86)],
                                               startPoint: .leading, endPoint: .trailing)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay { RoundedRectangle(cornerRadius: 6).stroke(.white.opacity(0.25), lineWidth: 0.75) }
                    }
                    .padding([.horizontal, .bottom], 8)
                }
                .overlay(alignment: .top) { Rectangle().fill(ink.opacity(0.15)).frame(height: 1) }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(ink)
        .font(.system(size: 12))
        .background(expanded ? (dark ? Color.black : .white).opacity(0.90) : ink.opacity(0.10), in: shape)
        .overlay { shape.stroke(ink.opacity(expanded ? 0.10 : 0.17), lineWidth: 1).allowsHitTesting(false) }
        .contentShape(shape)
        .onHover { expand($0) }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    private func expand(_ value: Bool) {
        guard value != expanded else { return }
        expandedChanged(value)
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { expanded = value }
    }
}
