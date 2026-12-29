import CoreGraphics

/// When a page is told its size again after the room it is shown in changed: the phone was turned, a Duo opened
/// or closed, an iPad window made smaller.
///
/// WebKit first lays such a page out at the larger of the old and the new size on each side: 402 × 736 turned to
/// 874 × 340 is 874 × 736 for a moment. That is when the page gets its `resize` event. The right size follows a frame
/// or two later, without another event. A game that draws at the size of its canvas on `resize` alone kept drawing
/// 874 × 736 squeezed into 874 × 340, and 874 × 736 squeezed into 402 × 736 once turned back. Safari turns its pages
/// in one step (WebKit's animated resize, which apps don't have), so there the event comes with the right size.
public enum MobilePageRoom {
    /// How long after the room changed the page is told, in seconds: past the turn's own animation, and past the frames
    /// WebKit needs to come to the right size. A window whose edge is dragged is told once, when it rests.
    public static let settles: Double = 0.35

    /// Whether a page laid out in `old` is told its size again once it is laid out in `new`: when a side got shorter.
    /// A room that only grew is right at once, and a page that had none yet has nothing to put right.
    public static func tellsSizeAgain(from old: CGSize?, to new: CGSize) -> Bool {
        guard let old, old.width > 0, old.height > 0, new.width > 0, new.height > 0 else { return false }
        return old.width - new.width >= 0.5 || old.height - new.height >= 0.5
    }

    /// Sends the page `resize` once more, after two frames: by then what WebKit still had to lay out is.
    public static let script = """
    requestAnimationFrame(() => requestAnimationFrame(() => window.dispatchEvent(new Event('resize'))));
    """
}
