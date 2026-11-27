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
                                .scaleEffect(1.10)
                                .offset(x: 0.5)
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
                            .background { UpdateButtonHighlight() }
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay { RoundedRectangle(cornerRadius: 6).stroke(.white.opacity(0.25), lineWidth: 0.75) }
                    }
                    .padding([.horizontal, .bottom], 8)
                }
                .overlay(alignment: .top) { Rectangle().fill(ink.opacity(0.15)).frame(height: 1).offset(y: -0.5) }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(ink)
        .font(.system(size: 12))
        .background(expanded ? (dark ? Color.black : .white).opacity(0.90) : ink.opacity(dark ? 0.10 : 0.03), in: shape)
        .overlay {
            Group {
                if !dark && !expanded {
                    shape.strokeBorder(ink.opacity(0.085), lineWidth: 0.5)
                } else {
                    shape.stroke(ink.opacity(expanded ? 0.10 : 0.17), lineWidth: 1)
                        .padding(.vertical, expanded ? -0.5 : 0)
                }
            }
            .allowsHitTesting(false)
        }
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

/// Two soft bands cross at the top center of the update button. Their widths scale with
/// its height while the rest of the button stays blue as the sidebar gets wider.
private struct UpdateButtonHighlight: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()

    private static let base = Color(.sRGB, red: 31 / 255, green: 43 / 255, blue: 1)
    private static let violet = band(Color(.sRGB, red: 122 / 255, green: 38 / 255, blue: 1), opacity: 1)
    private static let blue = band(Color(.sRGB, red: 2 / 255, green: 4 / 255, blue: 1), opacity: 0.30)

    private static func band(_ color: Color, opacity: Double) -> Gradient {
        Gradient(stops: (-8...8).map { i in
            let distance = Double(i) / 2
            return .init(color: color.opacity(opacity * exp(-distance * distance / 2)), location: Double(i + 8) / 16)
        })
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30.0, paused: reduceMotion)) { tick in
            Canvas { context, size in
                let t = reduceMotion ? 0 : tick.date.timeIntervalSince(start)
                let bounds = Path(CGRect(origin: .zero, size: size))
                context.fill(bounds, with: .color(Self.base))
                func draw(_ band: Gradient, width: Double, angle: Double) {
                    let extent = 4 * width * size.height
                    let dx = cos(angle) * extent, dy = sin(angle) * extent
                    context.fill(bounds, with: .linearGradient(band,
                        startPoint: CGPoint(x: size.width / 2 - dx, y: -dy),
                        endPoint: CGPoint(x: size.width / 2 + dx, y: dy)))
                }
                draw(Self.violet, width: 1.18, angle: t * .pi / 4 - 0.50)
                draw(Self.blue, width: 0.84, angle: 1.15 - t * .pi / 10)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
