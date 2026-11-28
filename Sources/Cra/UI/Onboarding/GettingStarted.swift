import AppKit
import AVKit
import CraCEF
import CoreText
import SwiftUI

final class GettingStartedBrowser: NativeBrowser {
    static let address = ArcBasicsPage.guide.rawValue

    static func recognizes(_ value: String) -> Bool {
        if value == "about:arc101" { return true }
        guard let url = URL(string: value), url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "arc.net", url.port == nil || url.port == 443 else { return false }
        return url.path == "/welcome-to-arc" || url.path == "/welcome-to-arc/"
    }
    static let title = ArcBasicsPage.guide.title

    @MainActor
    init(frame: NSRect, delegate: CraBrowserDelegate?, shortcuts: @escaping () -> Void, help: @escaping () -> Void) {
        let playlist = LessonPlaylist()
        let host = LessonHostingView(rootView: ArcBasics(playlist: playlist, shortcuts: shortcuts, help: help))
        host.safeAreaRegions = []
        host.frame = frame
        super.init(content: host, address: Self.address, delegate: delegate)
    }

    override var currentTitle: String { Self.title }

    @MainActor static func open(in store: SidebarStore, space: UUID, window: UUID, firstRun: Bool = false, selectGuide: Bool = true) {
        let existing = store.allTabs().first { $0.tab.map { recognizes($0.url) } == true && store.isInSpace($0.id, space) }
        guard firstRun, let destination = store.space(space) else {
            if let existing { store.selectTab(existing.id, window: window) }
            else { store.createTab(url: address, title: title, in: space, window: window) }
            return
        }
        let parent = destination.pinnedContainerID
        let priorFolder = store.children(of: parent).first { $0.isFolder && $0.displayTitle == "Arc Basics" }
        if let existing, existing.parentID != priorFolder?.id {
            if selectGuide { store.selectTab(existing.id, window: window) }
            return
        }
        let folder = priorFolder ?? store.createFolder(named: "Arc Basics", in: parent, index: 0, window: window)
        func pin(_ page: ArcBasicsPage) -> SidebarItem {
            if let tab = store.children(of: folder.id).first(where: { $0.tab?.savedURL == page.rawValue }) { return tab }
            let tab = store.createTab(url: page.rawValue, title: page.title, in: space, pinned: true,
                                      select: false, parent: folder.id, index: page == .guide ? 0 : nil, window: window)
            store.markUnread(tab.id, false)
            return tab
        }
        let guide = existing ?? pin(.guide)
        for page: ArcBasicsPage in [.resources, .importHelp, .videos] { _ = pin(page) }
        let hasSplit = store.children(of: folder.id).contains { item in
            item.isSplit && store.children(of: item.id).compactMap { $0.tab?.savedURL } ==
                [ArcBasicsPage.newsletter.rawValue, ArcBasicsPage.social.rawValue]
        }
        if !hasSplit {
            let newsletter = pin(.newsletter), social = pin(.social)
            store.createSplit(with: [newsletter.id, social.id], inPlace: true, window: window)
        }
        store.setExpanded(folder.id, true, window: window)
        if selectGuide { store.selectTab(guide.id, window: window) }
    }
}

private final class LessonHostingView: NSHostingView<ArcBasics> {
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let window {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(windowVisibilityChanged(_:)),
                                                   name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        updatePlayback()
    }

    override func viewDidHide() {
        super.viewDidHide()
        rootView.playlist.setVisible(false)
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        updatePlayback()
    }

    @objc private func windowVisibilityChanged(_ notification: Notification) { updatePlayback() }

    private func updatePlayback() {
        rootView.playlist.setVisible(window?.occlusionState.contains(.visible) == true && !isHiddenOrHasHiddenAncestor)
    }
}

private enum ArcLesson: String, CaseIterable, Identifiable {
    case pinning, spaces = "space_swiping", split = "split_view", newTab = "new_tab"
    var id: Self { self }
    var title: String {
        switch self {
        case .newTab: return "Open your first tab"
        case .pinning: return "Pin tabs to save for later"
        case .spaces: return "Spaces for work and life"
        case .split: return "Multitask with Split View"
        }
    }
    var symbol: String {
        switch self {
        case .pinning: return "pin"
        case .spaces: return "square.grid.2x2"
        case .split: return "rectangle.split.2x1"
        case .newTab: return "plus"
        }
    }

    var tint: Color {
        switch self {
        case .pinning: return .pink
        case .spaces: return .orange
        case .split: return .blue
        case .newTab: return .purple
        }
    }

    @MainActor var detail: String {
        switch self {
        case .newTab:
            let hasShortcut = KeyBindingRegistry.shared.action("newTab")?.primary != nil
            return "Start browsing by clicking New Tab in your sidebar" + (hasShortcut ? " or typing" : ".")
        case .pinning: return "Like a bookmarks bar, your Pinned Tabs keep the things you need within reach."
        case .spaces: return "Spaces give you separate sidebars for projects, work, life, and hobbies."
        case .split: return "Drag a tab from your sidebar into the middle of the screen to create a Split View."
        }
    }
    static let artwork = Bundle.main.url(forResource: "ARC_WelcomeToArcFeature", withExtension: "bundle").flatMap(Bundle.init(url:))
    var video: URL? { Self.artwork?.url(forResource: rawValue, withExtension: "mp4") }
}

@MainActor
private final class LessonPlaylist: ObservableObject {
    let player = AVPlayer()
    @Published private(set) var lesson = ArcLesson.pinning
    @Published private(set) var playing = false
    @Published private(set) var finished = false
    private var visible = false
    private var pausedByUser = false
    private var endObserver: NSObjectProtocol?

    init() {
        player.isMuted = true
        player.actionAtItemEnd = .pause
        select(.pinning)
    }

    deinit {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    }

    func select(_ next: ArcLesson) {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        player.pause()
        lesson = next
        finished = false
        pausedByUser = false
        let item = next.video.map(AVPlayerItem.init(url:))
        player.replaceCurrentItem(with: item)
        if let item {
            endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self, weak item] _ in
                MainActor.assumeIsolated {
                    guard let self, let item, self.player.currentItem === item else { return }
                    self.advance()
                }
            }
        }
        updatePlayback()
    }

    private func advance() {
        let order = ArcLesson.allCases
        if let index = order.firstIndex(of: lesson), index + 1 < order.count {
            select(order[index + 1])
        } else {
            finished = true
            updatePlayback()
        }
    }

    func toggle() {
        if finished { select(.pinning); return }
        pausedByUser.toggle()
        updatePlayback()
    }

    func setVisible(_ visible: Bool) {
        guard self.visible != visible else { return }
        self.visible = visible
        updatePlayback()
    }

    private func updatePlayback() {
        let shouldPlay = visible && !pausedByUser && !finished && player.currentItem != nil
        if shouldPlay { player.play() } else { player.pause() }
        if playing != shouldPlay { playing = shouldPlay }
    }
}

private struct ArcBasics: View {
    @ObservedObject var playlist: LessonPlaylist
    let shortcuts: () -> Void
    let help: () -> Void

    private static let heading: Font = {
        guard let url = Bundle.main.url(forResource: "MarlinSoftSQ-ExtraBold", withExtension: "otf"),
              let data = CGDataProvider(url: url as CFURL), let face = CGFont(data) else { return SetupTypography.heading(34) }
        return Font(CTFontCreateWithGraphicsFont(face, 34, nil, nil))
    }()
    private let ink = Color(hex: "#090A36")
    private let blue = Color(hex: "#3535F5")
    @State private var filmHovered = false

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            if size.width >= 780 && size.height >= 650 {
                VStack(spacing: 0) {
                    HStack(spacing: 10) { resources }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.horizontal, 24).padding(.top, 16)
                        .frame(height: 72)
                    let filmHeight = min(548, size.height - 116)
                    HStack(alignment: .bottom, spacing: 36) {
                        lessons.frame(width: min(388, size.width * 0.375))
                        film.frame(width: filmHeight * 1.6, height: filmHeight)
                    }
                    .padding(.leading, 36)
                    .frame(width: size.width, height: size.height - 72, alignment: .leading)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) { resources }
                            VStack(alignment: .leading, spacing: 8) { resources }
                        }
                        lessons
                        film.aspectRatio(1.6, contentMode: .fit)
                    }
                    .padding(size.width < 430 ? 16 : 28)
                }
            }
        }
        .foregroundStyle(ink)
        .background {
            GeometryReader { geometry in
                ZStack {
                    LinearGradient(colors: [Color(hex: "#9D9DBC"), Color(hex: "#8992B8")],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    if let glow = ArcLesson.artwork?.image(forResource: "glow") {
                        Image(nsImage: glow).resizable().offset(y: geometry.size.height * 0.32).opacity(0.66)
                    }
                    if let grain = ArcLesson.artwork?.image(forResource: "grain-no-blend") {
                        Image(nsImage: grain).resizable(resizingMode: .tile).opacity(0.45)
                    }
                }
            }
        }
        .clipped()
    }

    private var lessons: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let logo = ImportColors.artwork?.image(forResource: "WelcomeLogo") {
                Image(nsImage: logo).renderingMode(.template).resizable().scaledToFit()
                    .foregroundStyle(blue).frame(width: 57, height: 48).accessibilityHidden(true)
            }
            Text("Let’s settle in!\nHere are the basics.")
                .font(Self.heading).tracking(-1.0)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12).padding(.bottom, 24)
            VStack(spacing: 8) {
                ForEach(Array(ArcLesson.allCases.enumerated()), id: \.element) { index, lesson in
                    lessonRow(lesson, index: index)
                }
            }
        }
    }

    private func lessonRow(_ lesson: ArcLesson, index: Int) -> some View {
        let active = lesson == playlist.lesson
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button { playlist.select(lesson) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                if active {
                    Image(systemName: lesson.symbol).foregroundStyle(lesson.tint).frame(width: 18)
                } else {
                    Text(String(index + 1)).font(.system(size: 14, weight: .medium)).frame(width: 18)
                }
                VStack(alignment: .leading, spacing: 7) {
                    Text(lesson.title).font(.system(size: 20, weight: .bold)).tracking(-0.55)
                    if active {
                        Text(lesson.detail).font(.system(size: 16))
                            .fixedSize(horizontal: false, vertical: true)
                        if lesson == .newTab, let shortcut = KeyBindingRegistry.shared.action("newTab")?.primary {
                            HStack(spacing: 6) {
                                ForEach(Array(shortcut.caps.enumerated()), id: \.offset) { _, cap in
                                    Text(cap).font(.system(size: 22, weight: .bold))
                                        .foregroundStyle(blue)
                                        .padding(.horizontal, 6).frame(minWidth: 42, minHeight: 40)
                                        .background(blue.opacity(0.20), in: RoundedRectangle(cornerRadius: 8))
                                        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(blue.opacity(0.55), lineWidth: 1.5) }
                                }
                            }
                            .padding(.top, 6)
                            .accessibilityElement(children: .ignore).accessibilityLabel(shortcut.display)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18).padding(.vertical, 16)
            .frame(maxWidth: .infinity, minHeight: active ? 136 : 72, alignment: .leading)
            .background(Color.white.opacity(active ? 0.97 : 0.56))
            .overlay(alignment: .bottomLeading) {
                if active {
                    TimelineView(.animation(minimumInterval: 1.0 / 12, paused: !playlist.playing)) { _ in
                        GeometryReader { box in
                            let duration = playlist.player.currentItem?.duration.seconds ?? 0
                            let time = playlist.player.currentTime().seconds
                            let fraction = duration.isFinite && duration > 0 && time.isFinite ? min(1, max(0, time / duration)) : 0
                            Rectangle().fill(blue).frame(width: box.size.width * fraction)
                        }
                    }
                    .frame(height: 3).accessibilityHidden(true)
                }
            }
            .clipShape(shape).contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var film: some View {
        ZStack {
            if playlist.lesson.video != nil {
                LessonPlayer(player: playlist.player)
            } else {
                Color.white.opacity(0.55)
                Text(playlist.lesson.detail).padding()
            }
            if playlist.finished || filmHovered || !playlist.playing {
                Button(action: playlist.toggle) {
                    Image(systemName: playlist.finished ? "arrow.counterclockwise" : playlist.playing ? "pause.fill" : "play.fill")
                        .padding(12).background(.regularMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playlist.finished ? "Restart lessons" : playlist.playing ? "Pause" : "Play")
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .onHover { filmHovered = $0 }
        .accessibilityAction(named: playlist.playing ? "Pause" : "Play", playlist.toggle)
    }

    @ViewBuilder private var resources: some View {
        resource("Learn Essential Shortcuts", icon: "keyboard", action: shortcuts)
        resource("Help & Resources", icon: "questionmark.circle", action: help)
    }

    private func resource(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.system(size: 14, weight: .semibold))
                .padding(.horizontal, 17).frame(height: 41)
                .background(Color.white.opacity(0.64), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }
}

private struct LessonPlayer: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {}
}
