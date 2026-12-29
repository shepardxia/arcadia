/// Arc's recording dot on a tab whose page uses the camera or microphone (ARCUI.RecordingDotIndicator,
/// TabCellView.hasLeadingRecordingIndicator), measured from a recording of Arc 1.173 in a Google Meet call
/// (X DM 19 Nov 2026, 1.22 pt to a pixel by the rows' 36 pt fill and 41 pt pitch):
/// - it leads the row: a 7 pt dot where the favicon would start, and the favicon, with the name after it,
///   moves 14 pt right (the dot and 7 pt of air);
/// - it pulses, its size unchanged.
///
/// What it draws is Arc 1.178.2's own (27 Dec 2026, disassembly of RecordingDotIndicatorAppKit and of the
/// configuration TabCellView gives it): `NSColor.red` on a white disc of 8 pt, 1 pt of the white showing round it, no
/// shadow, 3 pt of air on every side (so 14 pt in all, the shift above). The red's opacity goes between 0.4 and 1 in
/// 0.75 s each way, ease-in-ease-out, forever, and rests at 1 under Reduce Motion.
public enum RecordingDot {
    /// The dot's room in the row.
    public static let diameter: Double = 7
    /// From the dot's trailing edge to the favicon.
    public static let gap: Double = 7
    /// How far the favicon, and everything after it, moves for the dot.
    public static var shift: Double { diameter + gap }
    /// The white disc behind the red, centred on the dot's room.
    public static let discDiameter: Double = 8
    /// The white showing round the red.
    public static let border: Double = 1
    public static var redDiameter: Double { discDiameter - 2 * border }
    /// The red's opacity where the pulse starts, over the white disc; it goes up to 1.
    public static let pulseOpacity: Double = 0.4
    /// One way of the pulse; it comes back the same way and repeats.
    public static let pulseHalfPeriod: Double = 0.75

    /// Where a tab row's dot (nil without one) and favicon go, from `iconX`, the favicon's place without a dot.
    public static func leading(iconX: Double, recording: Bool) -> (dotX: Double?, iconX: Double) {
        recording ? (iconX, iconX + shift) : (nil, iconX)
    }
}
