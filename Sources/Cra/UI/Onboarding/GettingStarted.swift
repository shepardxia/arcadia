import AppKit
import AVKit
import SwiftUI

/// Help's offline tour can be opened on an existing workspace without running setup again.
@MainActor
final class GettingStartedWindow: NSObject, NSWindowDelegate {
    static let shared = GettingStartedWindow()
    private var window: NSWindow?

    func show(shortcuts: @escaping () -> Void, help: @escaping () -> Void) {
        if let window { window.makeKeyAndOrderFront(nil); return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 580),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Getting Started"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 560, height: 460)
        window.contentViewController = NSHostingController(rootView: ArcBasics(shortcuts: shortcuts, help: help))
        window.delegate = self
        self.window = window
        window.centerOnTestScreen()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window?.contentViewController = nil
        window = nil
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
    var video: URL? { Bundle.main.url(forResource: rawValue, withExtension: "mp4", subdirectory: "arc-basics") }
}

private struct ArcBasics: View {
    let shortcuts: () -> Void
    let help: () -> Void
    @State private var lesson = ArcLesson.newTab

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Here are the basics.").font(.largeTitle.bold())
                Picker("Lesson", selection: $lesson) {
                    ForEach(ArcLesson.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
                Text(lesson.detail).font(.body)
                if let url = lesson.video {
                    LessonPlayer(url: url)
                        .aspectRatio(16 / 10, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .accessibilityLabel(lesson.title)
                }
                HStack(spacing: 16) {
                    Button("Learn Essential Shortcuts", action: shortcuts)
                    Button("Help & Resources", action: help)
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct LessonPlayer: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.videoGravity = .resizeAspect
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if let asset = view.player?.currentItem?.asset as? AVURLAsset, asset.url == url { return }
        view.player?.pause()
        let player = AVPlayer(url: url)
        player.isMuted = true
        view.player = player
        player.play()
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
        view.player = nil
    }
}
