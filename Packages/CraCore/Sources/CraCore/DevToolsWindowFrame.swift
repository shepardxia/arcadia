import CoreGraphics
import Foundation

/// Where DevTools undocked into a window of their own open: where the last such window was left and at its size, one
/// place for the whole app, as Chrome keeps its DevTools window's.
public enum DevToolsWindowFrame {
    public static let savedKey = "devToolsWindowFrame"
    /// A test copy's own file, in its data folder.
    public static let savedFile = "devtools-window-frame.txt"

    /// The first one ever: a little off the centre of `parent`, the window whose page it inspects.
    public static func first(over parent: CGRect) -> CGRect {
        let size = CGSize(width: min(1100, parent.width * 0.8), height: min(760, parent.height * 0.8))
        return CGRect(x: parent.midX - size.width / 2 + 40, y: parent.midY - size.height / 2 - 20, width: size.width, height: size.height)
    }

    /// `saved`, made to fit the screen it is mostly on, as Chrome does with a window partly off it. When its screen is
    /// gone it keeps its size over `parent`, on the screen that one is on.
    /// - Parameter screens: the visible frame of each screen.
    public static func opening(saved: CGRect?, over parent: CGRect, screens: [CGRect]) -> CGRect {
        guard let saved else { return first(over: parent) }
        if let screen = screen(mostlyUnder: saved, of: screens) { return fitted(saved, to: screen) }
        let moved = CGRect(x: parent.midX - saved.width / 2, y: parent.midY - saved.height / 2, width: saved.width, height: saved.height)
        return screen(mostlyUnder: parent, of: screens).map { fitted(moved, to: $0) } ?? moved
    }

    private static func screen(mostlyUnder frame: CGRect, of screens: [CGRect]) -> CGRect? {
        func shown(_ screen: CGRect) -> CGFloat {
            let part = screen.intersection(frame)
            return part.width * part.height
        }
        return screens.max { shown($0) < shown($1) }.flatMap { shown($0) > 0 ? $0 : nil }
    }

    private static func fitted(_ frame: CGRect, to screen: CGRect) -> CGRect {
        let width = min(frame.width, screen.width), height = min(frame.height, screen.height)
        return CGRect(x: min(max(frame.minX, screen.minX), screen.maxX - width),
                      y: min(max(frame.minY, screen.minY), screen.maxY - height), width: width, height: height)
    }

    /// "x y width height", as saved.
    public static func text(_ frame: CGRect) -> String {
        [frame.minX, frame.minY, frame.width, frame.height].map { String(Double($0)) }.joined(separator: " ")
    }

    /// nil for anything that isn't a window's frame.
    public static func frame(_ text: String) -> CGRect? {
        let n = text.split(whereSeparator: \.isWhitespace).compactMap { Double($0) }.filter(\.isFinite)
        guard n.count == 4, n[2] >= 1, n[3] >= 1 else { return nil }
        return CGRect(x: n[0], y: n[1], width: n[2], height: n[3])
    }
}
