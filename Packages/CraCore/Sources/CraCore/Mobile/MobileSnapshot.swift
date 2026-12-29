import CoreGraphics
import Foundation

/// The pictures that stand in for tabs: in the tab button, and on a flick's cards.
public enum MobileSnapshot {
    /// How long the tab row, a pinch and a summary wait for the page's picture before they open without it (#2864). An
    /// ordinary page gives its picture in well under this.
    public static let longestWait: TimeInterval = 0.4

    /// Whether a picture whose average colour is this is a capture that failed rather than a page.
    /// A web view caught before it draws, or while it is hidden, comes back all black; a dark page
    /// still has text, images and its own grey, which lift the average well clear of this.
    public static func looksBlank(red: CGFloat, green: CGFloat, blue: CGFloat) -> Bool {
        red + green + blue < 0.06
    }
}
