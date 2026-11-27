import AppKit
import SwiftUI

/// Arc's developer-bar portrait popover. The image in the preview and the exported
/// PNG use the same drawing, with the original viewport at its captured resolution.
@MainActor
enum PortraitCapture {
    private static var popover: NSPopover?
    private static let artwork = Bundle.main.url(forResource: "CaptureArtwork", withExtension: "bundle").flatMap(Bundle.init(url:))
    static let toolbarIcon = icon(size: NSSize(width: 18, height: 14))
    static let siteControlIcon = icon(size: NSSize(width: 22, height: 17))

    private static func icon(size: NSSize) -> NSImage? {
        let icon = artwork?.image(forResource: "window-screenshot-icon")?.copy() as? NSImage
        icon?.size = size
        icon?.isTemplate = true
        return icon
    }
    fileprivate static let marks = ["off", "on"].map { artwork?.image(forResource: "window-screenshot-watermark-" + $0) }

    static func show(_ pageImage: CGImage, in window: NSWindow, anchor: NSView?, page: NSRect?,
                     quick: Bool, deliver: @escaping (Data) -> Void) {
        popover?.performClose(nil)
        guard let content = window.contentView else { return }
        let wallpaper = window.screen.flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }.flatMap { NSImage(contentsOf: $0) }
        let pageSize = CGSize(width: pageImage.width, height: pageImage.height)
        let image = NSImage(cgImage: pageImage, size: pageSize)
        let pop = NSPopover()
        let picker = PortraitPicker(image: image, wallpaper: wallpaper, website: websiteColor(pageImage)) { [weak pop, weak window] scene in
            guard let window else { return }
            pop?.performClose(nil)
            let renderer = ImageRenderer(content: scene.frame(width: 240, height: 128))
            let fit = min(144 / pageSize.width, 80 / pageSize.height)
            renderer.scale = min(1 / fit, 8192 / 240)
            guard let cg = renderer.cgImage else { return }
            Task {
                let png = await Task.detached(priority: .userInitiated) {
                    NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
                }.value
                if let png, window.isVisible { deliver(png) }
            }
        }
        if quick {
            picker.take()
            return
        }
        pop.behavior = .transient
        pop.contentViewController = NSHostingController(rootView: picker)
        pop.contentSize = NSSize(width: 260, height: 218)
        self.popover = pop
        if let anchor, anchor.window === window {
            pop.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        } else {
            let rect = page.map { content.convert(window.convertFromScreen($0), from: nil) } ?? content.bounds
            let top = content.isFlipped ? rect.minY : rect.maxY
            pop.show(relativeTo: NSRect(x: max(rect.minX, rect.maxX - 200), y: top, width: 1, height: 1),
                     of: content, preferredEdge: .minY)
        }
    }

    private static func websiteColor(_ page: CGImage) -> Color {
        guard let top = page.cropping(to: CGRect(x: 0, y: 0, width: page.width, height: max(1, page.height / 40))),
              let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return .white }
        ctx.interpolationQuality = .medium
        ctx.draw(top, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Color(.sRGB, red: Double(bytes[0]) / 255, green: Double(bytes[1]) / 255, blue: Double(bytes[2]) / 255)
    }
}

private enum PortraitBackground: String { case website, color, wallpaper }

private struct PortraitScene: View {
    let image: NSImage
    let wallpaper: NSImage?
    let website: Color
    let background: PortraitBackground
    let hue: Double
    let watermark: Bool

    private static let colors: [NSColor] = ["FBDCE6", "F37CBA", "FC465A", "FF7516", "FFDA08", "69ED40", "43CBEB", "5877CC"].map { NSColor(hex: $0) }
    static let stops = colors.map(Color.init(nsColor:))
    private var gradient: LinearGradient {
        let position = min(1, max(0, hue)) * Double(Self.colors.count - 1)
        let index = min(Self.colors.count - 2, Int(position))
        let color = Self.colors[index].blended(withFraction: position - Double(index), of: Self.colors[index + 1]) ?? Self.colors[index]
        let light = color.blended(withFraction: 0.38, of: .white) ?? color
        let dark = color.blended(withFraction: 0.12, of: .black) ?? color
        return LinearGradient(colors: [light, color, dark].map(Color.init(nsColor:)),
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var body: some View {
        ZStack {
            switch background {
            case .website: website
            case .color: gradient
            case .wallpaper:
                if let wallpaper {
                    Image(nsImage: wallpaper).resizable().scaledToFill().frame(width: 240, height: 128).clipped()
                } else { website }
            }
            Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .shadow(color: .black.opacity(0.24), radius: 3, y: 1)
                .frame(width: 144, height: 80)
        }
        .frame(width: 240, height: 128)
        .overlay(alignment: .bottomLeading) {
            if watermark, let mark = PortraitCapture.marks[1] {
                Image(nsImage: mark).resizable().frame(width: 24, height: 24).padding(6)
            }
        }
    }
}

private struct PortraitPicker: View {
    let image: NSImage
    let wallpaper: NSImage?
    let website: Color
    let complete: (PortraitScene) -> Void
    @AppStorage("portraitCaptureBackground") private var background = PortraitBackground.website
    @AppStorage("portraitCaptureColorPercentage") private var hue = 0.5
    @AppStorage("portraitCaptureHidesWatermark") private var hidesWatermark = false

    init(image: NSImage, wallpaper: NSImage?, website: Color, complete: @escaping (PortraitScene) -> Void) {
        self.image = image
        self.wallpaper = wallpaper
        self.website = website
        self.complete = complete
    }

    private var scene: PortraitScene {
        PortraitScene(image: image, wallpaper: wallpaper, website: website, background: background,
                      hue: hue, watermark: !hidesWatermark)
    }

    func take() { complete(scene) }

    var body: some View {
        VStack(spacing: 8) {
            Button(action: take) {
                Text("Capture in Portrait Mode")
                    .frame(width: 240, height: 32)
                    .background(.background, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.18)))
                    .contentShape(Rectangle())
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.plain)
            scene.clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay(alignment: .bottomLeading) {
                    Button { hidesWatermark.toggle() } label: {
                        Group {
                            if hidesWatermark, let mark = PortraitCapture.marks[0] {
                                Image(nsImage: mark).resizable()
                            } else { Color.clear }
                        }.frame(width: 24, height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).padding(6)
                    .accessibilityLabel(hidesWatermark ? "Show Watermark" : "Hide Watermark")
                }
            HStack(spacing: 10) {
                Button { background = .website } label: {
                    Circle().fill(website).overlay(Circle().strokeBorder(.primary.opacity(0.18)))
                }.accessibilityLabel("Use Website Color")
                GeometryReader { geo in
                    let w = geo.size.width
                    ZStack(alignment: .leading) {
                        Capsule().fill(LinearGradient(colors: PortraitScene.stops, startPoint: .leading, endPoint: .trailing)).frame(height: 12)
                        Circle().fill(.white).shadow(color: .black.opacity(0.18), radius: 2)
                            .frame(width: 22, height: 22).offset(x: max(0, w - 22) * hue)
                    }
                    .frame(height: 24).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                        hue = min(1, max(0, (drag.location.x - 11) / max(1, w - 22)))
                        background = .color
                    })
                    .accessibilityRepresentation {
                        Slider(value: Binding(get: { hue }, set: { hue = $0; background = .color }), in: 0...1) {
                            Text("Background Color")
                        }
                    }
                }.frame(width: 178, height: 24)
                Button { background = .wallpaper } label: {
                    if let wallpaper {
                        Image(nsImage: wallpaper).resizable().scaledToFill().frame(width: 16, height: 16).clipShape(Circle())
                    } else { Circle().fill(.secondary.opacity(0.3)) }
                }.disabled(wallpaper == nil).accessibilityLabel("Use Desktop Wallpaper")
            }
            .frame(height: 24).buttonStyle(PortraitSwatchStyle())
        }
        .padding(10)
    }
}

private struct PortraitSwatchStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.frame(width: 18, height: 18).opacity(configuration.isPressed ? 0.6 : 1)
    }
}
