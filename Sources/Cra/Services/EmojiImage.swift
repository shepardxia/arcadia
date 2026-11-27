import AppKit

extension NSImage {
    /// A centered emoji at the same scale in a menu or a sidebar favicon.
    convenience init(emoji: String, pointSize: CGFloat) {
        let text = NSAttributedString(string: emoji, attributes: [.font: NSFont.systemFont(ofSize: pointSize)])
        let side = ceil(pointSize * 16 / 13)
        self.init(size: NSSize(width: side, height: side), flipped: false) { rect in
            let s = text.size()
            text.draw(at: NSPoint(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2))
            return true
        }
    }
}
