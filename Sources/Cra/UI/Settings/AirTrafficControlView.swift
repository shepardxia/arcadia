import SwiftUI

/// Arc's Air Traffic Control sheet (Settings ▸ Links, Arc 1.170), measured from window
/// captures and the accessibility tree: title and "New Route" over a hairline, one
/// two-line route per entry ("🔗 URL [Contains ⌃⌄] [text] ⊖" / "↳ Open in [Space ⌃⌄]",
/// 52 pt tall on a 76 pt pitch), then "Default" below a second hairline.
struct AirTrafficControlView: View {
    static let size = CGSize(width: 508, height: 500)
    var showsLittleArcSpaces = false
    @Environment(SidebarStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedRoute: UUID?

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("Air Traffic Control").font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
                Spacer(minLength: 8)
                HStack(spacing: 24) {
                    Button { addRoute() } label: { Text("New Route").frame(width: 94) }
                        .controlSize(.large)
                        .buttonBorderShape(.roundedRectangle(radius: 6))
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 16, weight: .regular)).frame(width: 32, height: 32).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white.opacity(0.7))
                    .help("Close")
                    .keyboardShortcut(.cancelAction)
                }
                .offset(y: 0.5)
            }
            .frame(height: 76)
            .padding(.top, 8)
            Divider()
            routes
            Divider()
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text("Default").font(.system(size: 13))
                    .frame(width: 104, alignment: .leading)
                destinationPicker($store.settings.defaultLinkDestination)
                Spacer(minLength: 0)
            }
            .padding(.leading, 36)
            .padding(.top, 24)
            .frame(height: 89.5, alignment: .top)
        }
        .padding(.horizontal, 24)
        .frame(width: Self.size.width, height: Self.size.height)
        .modifier(DialogSurface(fill: Color(hex: "#161C2F")))
        // Arc opens the sheet with nothing focused; AppKit would select the first route's text.
        .onAppear { DispatchQueue.main.async { NSApp.keyWindow?.makeFirstResponder(nil) } }
    }

    private var routes: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(spacing: 24) {
                    ForEach(store.settings.linkRoutes) { route in
                        routeRow(route.id).id(route.id)
                    }
                }
                .padding(.top, 23.5)
                .padding(.bottom, 16)
                .padding(.leading, 31)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .overlay {
                if store.settings.linkRoutes.isEmpty {
                    Text("Add a route to open matching links from other apps in a chosen space.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 300)
                }
            }
            .onChange(of: store.settings.linkRoutes.last?.id) { _, id in
                guard let id, focusedRoute == id else { return }
                withAnimation { proxy.scrollTo(id, anchor: .bottom) }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func routeRow(_ id: UUID) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Label("URL", systemImage: "link")
                    .labelStyle(RouteLabelStyle())
                    .fixedSize()
                    .frame(width: 49, alignment: .leading)
                    .offset(x: 0.5)
                    .accessibilityLabel("Link URL")
                Picker("Match", selection: binding(id, \.match)) {
                    ForEach(LinkMatchStyle.allCases) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .frame(width: 110)
                TextField("URL", text: binding(id, \.text), prompt: Text("arc.net"))
                    .textFieldStyle(.roundedBorder)
                    .focused($focusedRoute, equals: id)
                    .frame(width: 210)
                    .overlay {
                        // A faint warm tint over the native field in Arc's dark sheet.
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color(red: 1, green: 0.85, blue: 0.75).opacity(0.08))
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                Button { removeRoute(id) } label: {
                    Image(systemName: "minus.circle.fill").font(.system(size: 13))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color(hex: "#161C2F"), .white.opacity(0.5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove")
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label("Open in", systemImage: "arrow.turn.down.right")
                    .labelStyle(RouteLabelStyle())
                    .fixedSize()
                    .frame(width: 70, alignment: .leading)
                    .offset(x: 0.5, y: 0.5)
                destinationPicker(binding(id, \.destination))
            }
            .padding(.leading, 74)
        }
    }

    /// Arc's destination menu: an "Open in Space" header over Most Recent Space and
    /// Additional Settings also exposes the Space for a Little Arc destination.
    private func destinationPicker(_ selection: Binding<LinkDestination>) -> some View {
        let spaces = store.orderedSpaces
        func known(_ id: UUID?) -> UUID? { id.flatMap { id in spaces.contains { $0.id == id } ? id : nil } }
        // A route to a deleted space opens in the most recent one; show it that way. The first
        // popup shows any Little Window as "Little Window", and choosing it again keeps the space.
        let shown = Binding<LinkDestination>(
            get: {
                switch selection.wrappedValue {
                case .space(let sid) where known(sid) == nil: return .mostRecentSpace
                case .littleWindow: return .littleWindowInUse
                default: return selection.wrappedValue
                }
            },
            set: { new in
                if new.isLittleWindow, selection.wrappedValue.isLittleWindow { return }
                selection.wrappedValue = new
            })
        let littleSpace = Binding<UUID?>(
            get: { if case .littleWindow(let sid) = selection.wrappedValue { return known(sid) } else { return nil } },
            set: { selection.wrappedValue = .littleWindow(space: $0) })
        return VStack(alignment: .leading, spacing: 4) {
            Picker("Open in", selection: shown) {
                Section("Open in Space") {
                    Text("Most Recent Space").tag(LinkDestination.mostRecentSpace)
                    ForEach(spaces) { space in
                        spaceChoice(space).tag(LinkDestination.space(space.id))
                    }
                }
                Divider()
                Text("Little Arc").tag(LinkDestination.littleWindowInUse)
            }
            .labelsHidden()
            .frame(width: 165)
            .offset(x: 0.5)
            if showsLittleArcSpaces && selection.wrappedValue.isLittleWindow {
                Picker("Little Arc Space", selection: littleSpace) {
                    Section("Little Arc in") {
                        Text("Most Recent Space").tag(UUID?.none)
                        ForEach(spaces) { space in
                            spaceChoice(space).tag(UUID?.some(space.id))
                        }
                    }
                }
                .labelsHidden()
                .frame(width: 165)
                .help("The space the Little Window opens in: the page loads with its sign-ins, and ⌘O moves it there")
            }
        }
    }

    @ViewBuilder
    private func spaceChoice(_ space: Space) -> some View {
        let title = SpaceMenuTitle.plain(space.title)
        if let image = SpaceMenuIcon.image(for: space) {
            Label { Text(title.title) } icon: { Image(nsImage: image) }
                .help(title.fullTitle)
        } else {
            Text(title.title).help(title.fullTitle)
        }
    }

    private func binding<T>(_ id: UUID, _ key: WritableKeyPath<LinkRoute, T>) -> Binding<T> {
        Binding(
            get: { store.settings.linkRoutes.first { $0.id == id }.map { $0[keyPath: key] } ?? LinkRoute()[keyPath: key] },
            set: { value in
                guard let i = store.settings.linkRoutes.firstIndex(where: { $0.id == id }) else { return }
                store.settings.linkRoutes[i][keyPath: key] = value
            })
    }

    private func addRoute() {
        let route = LinkRoute()
        store.settings.linkRoutes.append(route)
        focusedRoute = route.id
    }

    private func removeRoute(_ id: UUID) {
        if focusedRoute == id { focusedRoute = nil }
        store.settings.linkRoutes.removeAll { $0.id == id }
    }
}

/// Secondary 14 pt label with its symbol in front ("🔗 URL", "↳ Open in").
private struct RouteLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 14))
            configuration.title.font(.system(size: 14))
        }
        .foregroundStyle(.white.opacity(0.5))
    }
}
