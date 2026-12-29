import AppKit

/// Scenario readouts for the Picture in Picture window's cursor (#1883), apart from PictureInPictureChrome.swift, which
/// scripts/test-pip-overlay.sh compiles on its own.
enum PictureInPictureCursorReadouts {
    /// `cra://debug?pipEdgePoint=inside|outside`: where scenario.sh's `click pip-edge` moves the pointer, top-left screen
    /// points: on the window's bottom edge zone (the resize grip), or the middle of Cra's browser window, where the
    /// report's cursor stayed a resize cursor (the PiP window may be on another display, over other apps).
    static func edgePoint(_ which: String) -> String {
        guard let o = NSApp.windows.first(where: { $0 is PictureInPictureOverlay && $0.isVisible }),
              let top = NSScreen.screens.first?.frame.maxY else { return "none" }
        if which == "outside" {
            guard let main = NSApp.orderedWindows.first(where: { $0.windowController is MainWindowController && $0.isVisible })
            else { return "none" }
            return "\(Int(main.frame.midX)) \(Int(top - main.frame.midY))"
        }
        return "\(Int(o.frame.midX)) \(Int(top - (o.frame.minY + PictureInPictureGesture.grip / 2)))"
    }

    /// `cra://debug?cursorRead=1`: the cursor the Mac shows now, "arrow", "resize" (any of the frame-resize ones) or
    /// "other", by its hot spot and image against AppKit's.
    static func cursorRead() -> String {
        guard let now = NSCursor.currentSystem else { return "none" }
        func same(_ c: NSCursor) -> Bool { c.hotSpot == now.hotSpot && c.image.size == now.image.size && c.image.tiffRepresentation == now.image.tiffRepresentation }
        if same(.arrow) { return "arrow" }
        var resize: [NSCursor] = [.resizeUpDown, .resizeLeftRight]
        if #available(macOS 15.0, *) {
            for p in [NSCursor.FrameResizePosition.top, .bottom, .left, .right, .topLeft, .topRight, .bottomLeft, .bottomRight] {
                resize.append(.frameResize(position: p, directions: .all))
            }
        }
        return resize.contains(where: same) ? "resize" : "other"
    }

    /// `cra://debug?pipResize=<label>&edge=<edge>&by=<dx>,<dy>;<dx>,<dy>…`: the video's window pressed on that edge or corner
    /// ("bottomLeft") and dragged to each point in turn, a refresh apart, y going up, then let go. Each logs "pip drag
    /// <label> <n>: <width>x<height> wider=<by, since the press> together=<1 where the overlay is on the video's frame>" (#2894).
    @MainActor
    static func resize(_ label: String, edge: String, by steps: [CGPoint]) {
        guard let o = NSApp.windows.first(where: { $0 is PictureInPictureOverlay && $0.isVisible }), let target = o.parent,
              let view = o.contentView as? PictureInPictureOverlayView, let top = NSScreen.screens.first?.frame.maxY else {
            return CraLog.note("pip drag \(label): no window")
        }
        let f = target.frame, name = edge.lowercased()
        let start = NSPoint(x: name.contains("left") ? f.minX + 2 : name.contains("right") ? f.maxX - 2 : f.midX,
                            y: name.contains("bottom") ? f.minY + 2 : name.contains("top") ? f.maxY - 2 : f.midY)
        func event(_ type: CGEventType, _ p: NSPoint) -> NSEvent? {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: p.x, y: top - p.y), mouseButton: .left)
                .flatMap(NSEvent.init(cgEvent:))
        }
        guard let down = event(.leftMouseDown, start) else { return }
        view.mouseDown(with: down)
        Task { @MainActor in
            for (n, by) in steps.enumerated() {
                view.dragged(to: NSPoint(x: start.x + by.x, y: start.y + by.y))
                let now = target.frame
                CraLog.note("pip drag \(label) \(n): \(Int(now.width))x\(Int(now.height)) wider=\(Int(now.width - f.width)) together=\(o.frame == now ? 1 : 0)")
                try? await Task.sleep(for: .milliseconds(16))
            }
            if let last = steps.last, let up = event(.leftMouseUp, NSPoint(x: start.x + last.x, y: start.y + last.y)) { view.mouseUp(with: up) }
        }
    }
}
