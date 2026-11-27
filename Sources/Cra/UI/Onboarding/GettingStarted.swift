import AppKit
import AVKit
import CraCEF
import SwiftUI

final class GettingStartedBrowser: NativeBrowser {
    static let address = "about:arc101"
    static let title = "Getting Started"

    @MainActor
    init(frame: NSRect, delegate: CraBrowserDelegate?, shortcuts: @escaping () -> Void, help: @escaping () -> Void) {
        let playlist = LessonPlaylist()
        let host = LessonHostingView(rootView: ArcBasics(playlist: playlist, shortcuts: shortcuts, help: help))
        host.frame = frame
        super.init(content: host, address: Self.address, delegate: delegate)
    }

    override var currentTitle: String { Self.title }
}

private final class LessonHostingView: NSHostingView<ArcBasics> {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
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

    private func updatePlayback() {
        rootView.playlist.setVisible(window != nil && !isHiddenOrHasHiddenAncestor)
    }
}

private enum ArcLesson: String, CaseIterable, Identifiable {
    case newTab = "new_tab", pinning, spaces = "space_swiping", split = "split_view"
    var id: Self { self }
    var title: String {
        switch self {
        case .newTab: return "Open your first tab"
        case .pinning: return "Pin tabs to save for later"
        case .spaces: return "Spaces for work and life"
        case .split: return "Multitask with Split View"
        }
    }
    @MainActor var detail: String {
        switch self {
        case .newTab:
            let key = KeyBindingRegistry.shared.action("newTab")?.primary?.display
            return "Start browsing by clicking New Tab in your sidebar" + (key.map { " or typing \($0)." } ?? ".")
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
    @Published private(set) var lesson = ArcLesson.newTab
    @Published private(set) var playing = false
    @Published private(set) var finished = false
    private var visible = false
    private var pausedByUser = false
    private var endObserver: NSObjectProtocol?

    init() {
        player.isMuted = true
        player.actionAtItemEnd = .pause
        select(.newTab)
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
        if finished { select(.newTab); return }
        pausedByUser.toggle()
        updatePlayback()
    }

    func setVisible(_ visible: Bool) {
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

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Let’s settle in!").font(.title3.weight(.medium))
                        Text("Here are the basics.").font(.largeTitle.bold())
                    }
                    if geometry.size.width >= 790 {
                        HStack(alignment: .center, spacing: 24) {
                            steps.frame(width: 270)
                            film
                        }
                    } else {
                        film
                        steps
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 16) { resources }
                        VStack(alignment: .leading, spacing: 12) { resources }
                    }
                }
                .frame(maxWidth: 1100, alignment: .leading)
                .padding(geometry.size.width < 480 ? 16 : 32)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
        }
        .background {
            Color(nsColor: .windowBackgroundColor)
            if let glow = ArcLesson.artwork?.image(forResource: "glow") {
                Image(nsImage: glow).resizable().scaledToFill().clipped().accessibilityHidden(true)
            }
        }
        .clipped()
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(ArcLesson.allCases.enumerated()), id: \.element) { index, lesson in
                let active = lesson == playlist.lesson
                Button {
                    playlist.select(lesson)
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "\(index + 1).circle.fill")
                        VStack(alignment: .leading, spacing: 5) {
                            Text(lesson.title).font(.headline)
                            if active {
                                Text(lesson.detail).font(.subheadline).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .background(.primary.opacity(active ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 10))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private var film: some View {
        if playlist.lesson.video != nil {
            LessonPlayer(player: playlist.player)
                .aspectRatio(16 / 10, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .accessibilityLabel(playlist.lesson.title)
                .overlay(alignment: playlist.finished ? .center : .bottomTrailing) {
                    Button(action: playlist.toggle) {
                        Image(systemName: playlist.finished ? "arrow.counterclockwise" : playlist.playing ? "pause.fill" : "play.fill")
                            .font(.headline).padding(10).background(.regularMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(8)
                    .accessibilityLabel(playlist.finished ? "Restart lessons" : playlist.playing ? "Pause" : "Play")
                }
                .background {
                    if let glow = ArcLesson.artwork?.image(forResource: "glow-video") {
                        Image(nsImage: glow).resizable().accessibilityHidden(true)
                    }
                }
        }
    }

    @ViewBuilder private var resources: some View {
        Button(action: shortcuts) { Label("Learn Essential Shortcuts", systemImage: "keyboard") }
        Button(action: help) { Label("Help & Resources", systemImage: "questionmark.circle") }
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
