import AppKit
import CoreImage

/// AppTray composites a filtered copy of each pane's favicon behind the foreground icons.
@MainActor
final class FavoritePaneGlow {
    let layer = CALayer()
    private var source: NSImage?
    private var render: Task<Void, Never>?

    func show(_ icon: NSImage?) {
        guard source !== icon else { return }
        render?.cancel()
        source = icon
        layer.contents = nil
        guard let icon else { return }
        var rect = CGRect(origin: .zero, size: icon.size)
        guard let image = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return }
        render = Task { [weak self] in
            let result = await FavoriteIconFilter.shared.render(image)
            guard !Task.isCancelled else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self?.layer.contents = result
            CATransaction.commit()
        }
    }

    func place(in cell: CGRect, tile: CGSize, iconSide: CGFloat, single: Bool) {
        // Arc stretches the single-icon square canvas to the tile. Split tiles are drawn at their actual size.
        let factor = iconSide / 5
        layer.bounds.size = CGSize(width: tile.width * factor, height: (single ? tile.height : tile.width) * factor)
        layer.position = CGPoint(x: cell.midX, y: cell.midY)
    }
}

private actor FavoriteIconFilter {
    static let shared = FavoriteIconFilter()
    private let context = CIContext()

    func render(_ image: CGImage) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let glow = CIImage(cgImage: image)
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 5])
            .applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 1.5, kCIInputBrightnessKey: 0.05, kCIInputContrastKey: 0.85
            ])
        return context.createCGImage(glow, from: glow.extent)
    }
}
