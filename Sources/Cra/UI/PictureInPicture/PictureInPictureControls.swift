import AppKit
import Carbon.HIToolbox

/// Arc's Picture in Picture hover controls, drawn over the video.
///
/// Invisible until the pointer enters the window, then fades in one even dark
/// layer with the controls: back-to-tab (top-left), the page's address (centred)
/// and minimize and close (top-right, minimize at every size, #434, #462), play/pause
/// in the middle between ±15 s skips, as in Arc (#246), sized by Arc's size classes, without the skips in a tiny window (#262), and Arc's
/// scrubber along the bottom for a video with an end. Fades out when the pointer leaves or rests for a while, and the window
/// is the bare video again. Only the buttons and the shown scrubber take clicks; everything else passes
/// through to the overlay, which drags and resizes the window.
@MainActor
final class PictureInPictureControlsView: NSView {
    var isPlaying = false { didSet { playButton.symbol = isPlaying ? "pause.fill" : "play.fill"; playButton.tip = isPlaying ? L10n.tr("Pause") : L10n.tr("Play") } }

    var address = "" { didSet { addressLabel.stringValue = address; needsLayout = true } }

    private var site = PictureInPictureSite.other

    func setSource(_ url: String) {
        site = PictureInPictureSite(url: url)
        address = PictureInPictureLayout.address(of: url)
        scrubber.allowsSeeking = site.showsSeekControls
        needsLayout = true
    }

    /// Where the video is and how long it is, in seconds (0 long: a stream, no scrubber).
    func setTime(position: Double, duration: Double) {
        let had = scrubber.isHidden
        scrubber.setTime(position: position, duration: duration)
        if had != scrubber.isHidden { needsLayout = true }
    }

    private let precisionLabel = NSTextField(labelWithString: "")
    private let scrubber = PictureInPictureScrubberView()
    private let scrim = CALayer()
    private let addressLabel = NSTextField(labelWithString: "")
    private static let topButtonSize: CGFloat = 26
    private let closeButton = PictureInPictureButton(symbol: "xmark", pointSize: 12, diameter: topButtonSize, tip: L10n.tr("Close"))
    private let backButton = PictureInPictureButton(symbol: "pip.exit", pointSize: 13, diameter: topButtonSize, tip: L10n.tr("Back to Tab"))
    // Arc's `minus` with "Minimize" (Arc 1.173 binary).
    private let minimizeButton = PictureInPictureButton(symbol: "minus", pointSize: 12, diameter: topButtonSize, tip: L10n.tr("Minimize"))
    // Sized in layout() from PictureInPictureLayout.centreControls.
    private let playButton = PictureInPictureButton(symbol: "play.fill", pointSize: 28, diameter: 52, tip: L10n.tr("Play"))
    private let skipBackButton = PictureInPictureButton(symbol: "gobackward.15", pointSize: 28, diameter: 46, tip: L10n.tr("Skip back 15 seconds"))
    private let skipAheadButton = PictureInPictureButton(symbol: "goforward.15", pointSize: 28, diameter: 46, tip: L10n.tr("Skip ahead 15 seconds"))
    private var buttons: [PictureInPictureButton] { [backButton, minimizeButton, closeButton, playButton, skipBackButton, skipAheadButton] }
    private var centreButtons: [PictureInPictureButton] { [playButton, skipBackButton, skipAheadButton] }
    private var pinchControlsSuppressed = false
    private var pointerAtPinchEnd: NSPoint?
    var pointerLocationOnScreen: () -> NSPoint = { NSEvent.mouseLocation }

    func setPinchControlsSuppressed(_ suppressed: Bool) {
        guard suppressed != pinchControlsSuppressed else { return }
        pinchControlsSuppressed = suppressed
        if suppressed {
            pointerAtPinchEnd = nil
            hideTimer?.invalidate()
            hideTimer = nil
            shown = false
            for button in buttons { button.withdrawTip() }
            refreshCentreHover(atWindowPoint: nil)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.removeAnimation(forKey: "fade")
            layer?.opacity = 0
            CATransaction.commit()
        } else {
            // Moving or resizing the window can itself produce enter/move events.
            // Don't reveal until the pointer physically moves in screen coordinates.
            pointerAtPinchEnd = pointerLocationOnScreen()
        }
    }

    var playbackControlsVisible: Bool { shown }

    /// Check the current frames, not AppKit's enter/exit history: during a resize
    /// the tracking rectangles move even when the pointer does not.
    func refreshCentreHover(atWindowPoint point: NSPoint?) {
        let local = pinchControlsSuppressed || pointerAtPinchEnd != nil ? nil : point.map { convert($0, from: nil) }
        let hovered = local.flatMap { p in
            bounds.contains(p) ? centreButtons.first { !$0.isHidden && $0.frame.contains(p) } : nil
        }
        for button in centreButtons { button.setHovered(button === hovered) }
    }

    var centreHoverCount: Int { centreButtons.filter(\.isHovered).count }
    private var hideTimer: Timer?
    private var shown = false {
        didSet { if shown != oldValue { onShownChange?(shown) } }
    }
    var onShownChange: ((Bool) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.opacity = 0
        // The overlay window is a plain rectangle over Chromium's rounded one: clipped to the same
        // corners, the dark layer and the buttons stay inside them (#463).
        layer?.cornerRadius = PictureInPictureLayout.cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        // Arc dims the whole frame evenly, from the top bar to the bottom edge; Cra's gradient
        // darkened the top and bottom and left the middle almost clear (#246).
        scrim.backgroundColor = NSColor.black.withAlphaComponent(PictureInPictureLayout.scrimAlpha).cgColor
        layer?.addSublayer(scrim)
        addressLabel.font = .systemFont(ofSize: PictureInPictureLayout.addressFontSize, weight: .medium)
        addressLabel.textColor = .white
        addressLabel.alignment = .center
        addressLabel.lineBreakMode = .byTruncatingMiddle
        addressLabel.maximumNumberOfLines = 1
        addSubview(addressLabel)
        for b in centreButtons { b.managesOwnHover = false }
        for b in buttons {
            addSubview(b)
            b.onPress = { [weak self] in self?.show() }
            b.allowTip { [weak self] in self?.playbackControlsVisible == true }
        }
        closeButton.onClick = { PictureInPictureChrome.shared.actions?.close() }
        backButton.onClick = { PictureInPictureChrome.shared.backToTab() }
        minimizeButton.onClick = { PictureInPictureChrome.shared.actions?.minimize() }
        playButton.onClick = { [weak self] in
            PictureInPictureChrome.shared.actions?.togglePlayback()
            self?.isPlaying.toggle()   // optimistic; the page confirms through didChangePictureInPicturePlayback
        }
        skipBackButton.onClick = { PictureInPictureChrome.shared.actions?.skip(-15) }
        skipAheadButton.onClick = { PictureInPictureChrome.shared.actions?.skip(15) }
        precisionLabel.alignment = .center
        precisionLabel.font = .preferredFont(forTextStyle: .headline)
        precisionLabel.textColor = .white
        precisionLabel.lineBreakMode = .byTruncatingTail
        precisionLabel.isHidden = true
        addSubview(precisionLabel)
        addSubview(scrubber)
        scrubber.onPrecision = { [weak self] multiplier in
            guard let label = self?.precisionLabel else { return }
            if let multiplier {
                label.stringValue = multiplier == 1 ? "Drag upwards to seek precisely" : "Seeking at \(multiplier)× precision"
            }
            label.isHidden = multiplier == nil
        }
        scrubber.onPress = { [weak self] in self?.show() }
        scrubber.onSeek = { PictureInPictureChrome.shared.actions?.seek($0) }
        scrubber.isPlaying = { PictureInPictureChrome.shared.isPlaying }
        scrubber.togglePlayback = { PictureInPictureChrome.shared.actions?.togglePlayback() }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func handlePlaybackKey(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty else { return false }
        switch Int(event.keyCode) {
        case kVK_LeftArrow: skipBackButton.onClick()
        case kVK_RightArrow: skipAheadButton.onClick()
        case kVK_Space: playButton.onClick()
        default: return false
        }
        return true
    }

    /// The dimmer must cover the whole video even while the two windows resize.
    var dimmerFrame: CGRect { scrim.frame }

    /// The centre cluster as laid out, for `cra://debug?pip`.
    var readout: String {
        layoutSubtreeIfNeeded()
        return "play=\(Int(playButton.frame.width)) min=\(minimizeButton.isHidden ? 0 : 1) skips=\(skipBackButton.isHidden ? 0 : 1) scrub=\(scrubber.isHidden ? 0 : 1) at=\(scrubber.percent)"
    }

    /// `cra://debug?pipSeek=<0…1>`: the scrubber pressed and let go that far along.
    func debugScrub(_ fraction: CGFloat) {
        layoutSubtreeIfNeeded()
        let track = PictureInPictureScrubber.track(in: bounds.size)
        scrubber.press(at: CGPoint(x: track.minX + track.width * fraction, y: track.midY), in: bounds.size)
        scrubber.release()
    }

    /// `cra://debug?pipShow=1`: shown as on hover, without the timer that fades them out again.
    func debugShow() {
        show()
        hideTimer?.invalidate()
    }

    /// `cra://debug?pipButton=back|minimize|close`: that button clicked.
    func debugPress(_ name: String) {
        layoutSubtreeIfNeeded()
        let button = ["back": backButton, "minimize": minimizeButton, "close": closeButton][name]
        guard let button, !button.isHidden else { return CraLog.note("pip: no \(name) button") }
        button.onClick()
    }

    /// The middle of the Minimize or Close button, in the window, for `click pip minimize|close`.
    func debugMiddle(_ name: String) -> NSPoint? {
        layoutSubtreeIfNeeded()
        guard let button = ["minimize": minimizeButton, "close": closeButton][name] else { return nil }
        return button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
    }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        scrim.frame = bounds
        CATransaction.commit()
        // Back to Tab shows its words from 400 pt wide, as in Arc.
        backButton.label = PictureInPictureLayout.labelsBackToTab(width: bounds.width) ? L10n.tr("Back to Tab") : nil
        let bar = PictureInPictureLayout.topBar(width: bounds.width, buttonSize: Self.topButtonSize, backWidth: backButton.fittingWidth,
                                                addressWidth: addressLabel.stringValue.isEmpty ? 0 : PictureInPictureButton.textWidth(addressLabel),
                                                showsClose: site.showsClose)
        backButton.frame = bar.back
        closeButton.isHidden = !site.showsClose
        closeButton.frame = bar.close
        minimizeButton.isHidden = bar.minimize == nil
        if let frame = bar.minimize { minimizeButton.frame = frame }
        addressLabel.isHidden = bar.address == nil
        if let a = bar.address {
            let h = ceil(addressLabel.intrinsicContentSize.height)
            addressLabel.frame = NSRect(x: a.minX, y: a.midY - h / 2, width: a.width, height: h)
        }
        // The centre grows with the window as Arc's does; a window taller than 16:9 sizes it by its
        // height, so it stays clear of the top bar.
        let centre = PictureInPictureLayout.centreControls(width: min(bounds.width, bounds.height * 16 / 9))
        playButton.resize(pointSize: centre.playPointSize, diameter: centre.playDiameter)
        skipBackButton.resize(pointSize: centre.skipPointSize, diameter: centre.skipDiameter)
        skipAheadButton.resize(pointSize: centre.skipPointSize, diameter: centre.skipDiameter)
        playButton.isHidden = !site.showsPlay
        skipBackButton.isHidden = !centre.showsSkips || !site.showsSeekControls
        skipAheadButton.isHidden = skipBackButton.isHidden
        let c = NSPoint(x: bounds.midX, y: bounds.midY)
        playButton.setFrameOrigin(NSPoint(x: c.x - playButton.frame.width / 2, y: c.y - playButton.frame.height / 2))
        skipBackButton.setFrameOrigin(NSPoint(x: playButton.frame.minX - centre.gap - skipBackButton.frame.width, y: c.y - skipBackButton.frame.height / 2))
        skipAheadButton.setFrameOrigin(NSPoint(x: playButton.frame.maxX + centre.gap, y: c.y - skipAheadButton.frame.height / 2))
        // The scrubber's view is the band that takes the pointer; its capsule is drawn inside.
        let area = PictureInPictureScrubber.dragArea(in: bounds.size)
        scrubber.frame = NSRect(x: area.minX, y: bounds.height - area.maxY, width: area.width, height: area.height)
        let labelHeight = ceil(precisionLabel.font?.boundingRectForFont.height ?? 18)
        precisionLabel.frame = NSRect(x: area.minX, y: scrubber.frame.minY - labelHeight - 4,
                                       width: area.width, height: labelHeight)
        scrubber.track = PictureInPictureScrubber.track(in: bounds.size).offsetBy(dx: -area.minX, dy: -area.minY)
        if !pinchControlsSuppressed { refreshCentreHover(atWindowPoint: window?.mouseLocationOutsideOfEventStream) }
    }

    // Only the buttons are hit; drags anywhere else reach the overlay view below. A button takes
    // its click while the controls are faded out too (the pointer was already in the window when
    // it opened, or rested there): fading is drawing, and a click on a hidden play button still
    // means play, not a drag (#134).
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !pinchControlsSuppressed else { return nil }
        let p = convert(point, from: superview)
        if let b = buttons.first(where: { !$0.isHidden && $0.frame.contains(p) }) { return b }
        // The scrubber only while it shows: a press on the bare video's bottom moves the window.
        return shown && !scrubber.isHidden && scrubber.frame.contains(p) ? scrubber : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        guard pointerAtPinchEnd == nil else { return }
        mouseMoved(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        pointerMoved(atWindowPoint: event.locationInWindow, onScreen: pointerLocationOnScreen())
    }

    func pointerMoved(atWindowPoint point: NSPoint, onScreen screenPoint: NSPoint) {
        guard !pinchControlsSuppressed, bounds.contains(convert(point, from: nil)) else { return }
        if let end = pointerAtPinchEnd, hypot(screenPoint.x - end.x, screenPoint.y - end.y) < 1 { return }
        pointerAtPinchEnd = nil
        refreshCentreHover(atWindowPoint: point)
        show()
    }
    override func mouseExited(with event: NSEvent) {
        refreshCentreHover(atWindowPoint: nil)
        hide(after: 0)
    }

    private func show() {
        guard !pinchControlsSuppressed else { return }
        pointerAtPinchEnd = nil
        if !shown {
            shown = true
            fade(to: 1, duration: PictureInPictureLayout.fadeDuration)
        }
        hide(after: 2.5)
    }

    private func hide(after delay: TimeInterval) {
        hideTimer?.invalidate()
        let pointerInside = { [weak self] () -> Bool in
            guard let self, let w = self.window else { return false }
            return w.frame.contains(NSEvent.mouseLocation)
        }
        let action = { [weak self] in
            guard let self, self.shown else { return }
            // Keep the controls while the pointer rests on a button.
            if self.scrubber.isDragging { self.hide(after: 2.5); return }
            if pointerInside(), self.scrubber.isHovering || self.buttons.contains(where: { $0.isHovered && !$0.isHidden }) { self.hide(after: 2.5); return }
            self.shown = false
            for button in self.buttons { button.withdrawTip() }
            self.fade(to: 0, duration: PictureInPictureLayout.fadeDuration)
        }
        if delay == 0 { action(); return }
        hideTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { _ in Task { @MainActor in action() } }
    }

    private func fade(to opacity: Float, duration: TimeInterval) {
        guard let layer else { return }
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = layer.presentation()?.opacity ?? layer.opacity
        anim.toValue = opacity
        anim.duration = duration
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)   // Arc: .easeInOut(duration: 0.2)
        layer.opacity = opacity
        layer.add(anim, forKey: "fade")
    }
}

/// Arc's scrubber: a white capsule filling over white 30 %. A press goes to that spot and a drag
/// seeks, slower the higher the pointer is (`PictureInPictureScrubber` in CraCore). Hidden for a
/// video with no end.
@MainActor
final class PictureInPictureScrubberView: NSView {
    var onSeek: (Double) -> Void = { _ in }
    var onPrecision: (Int?) -> Void = { _ in }
    private(set) var isHovering = false

    private func updatePrecision() {
        guard !isHidden, drag != nil || isHovering else { return onPrecision(nil) }
        onPrecision(Int(1 / (drag?.rate ?? 1)))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isHovering = true; updatePrecision() }
    override func mouseExited(with event: NSEvent) { isHovering = false; updatePrecision() }
    var onPress: () -> Void = {}
    /// Whether the video plays now, and the way to pause or play it: a playing video holds while
    /// the scrubber is held and plays on when it is let go, as Arc's (`wasPlayingAtDragBegin`).
    var isPlaying: () -> Bool = { false }
    var togglePlayback: () -> Void = {}
    /// The capsule in this view's coordinates.
    var track: CGRect = .zero { didSet { redraw() } }
    private var position = 0.0
    private var duration = 0.0
    var allowsSeeking = true {
        didSet { updateVisibility() }
    }

    private func updateVisibility() {
        isHidden = !allowsSeeking || !PictureInPictureScrubber.shows(duration: duration)
        if isHidden {
            isHovering = false
            release()
            updatePrecision()
        }
    }
    private var drag: PictureInPictureScrubber?
    private let rail = CALayer()
    private let fill = CALayer()

    var isDragging: Bool { drag != nil }
    /// How far the fill is, 0…100, for `cra://debug?pip`.
    var percent: Int { Int((PictureInPictureScrubber.fraction(position: position, duration: duration) * 100).rounded()) }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        isHidden = true
        rail.backgroundColor = NSColor.white.withAlphaComponent(0.3).cgColor
        fill.backgroundColor = NSColor.white.cgColor
        for l in [rail, fill] {
            l.cornerRadius = PictureInPictureScrubber.thickness / 2
            layer?.addSublayer(l)
        }
        setAccessibilityRole(.slider)
        setAccessibilityLabel(L10n.tr("Time"))
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The page's word on where the video is. A drag in progress knows better until it ends.
    func setTime(position: Double, duration: Double) {
        self.duration = duration
        updateVisibility()
        guard drag == nil else { return }
        self.position = position
        redraw()
    }

    private func redraw() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        rail.frame = track
        fill.frame = CGRect(x: track.minX, y: track.minY, width: track.width * PictureInPictureScrubber.fraction(position: position, duration: duration), height: track.height)
        CATransaction.commit()
    }

    /// A press at `point` in a window of `size` (origin bottom left): the video goes there.
    func press(at point: CGPoint, in size: CGSize) {
        guard !isHidden, drag == nil, let d = PictureInPictureScrubber(press: point, in: size, duration: duration, playing: isPlaying()) else { return }
        drag = d
        updatePrecision()
        if d.wasPlaying { togglePlayback() }
        seek(to: d.position)
    }

    func release() {
        guard let d = drag else { return }
        drag = nil
        updatePrecision()
        if d.wasPlaying { togglePlayback() }
    }

    private func seek(to seconds: Double) {
        position = seconds
        redraw()
        onSeek(seconds)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    // The overlay window is as large as the video, so a point in it is a point in the window.
    override func mouseDown(with event: NSEvent) {
        guard let size = window?.frame.size else { return }
        onPress()
        press(at: event.locationInWindow, in: size)
    }
    override func mouseDragged(with event: NSEvent) {
        guard drag != nil else { return }
        onPress()
        move(to: event.locationInWindow)
    }
    func move(to point: CGPoint) {
        guard let position = drag?.move(to: point) else { return }
        seek(to: position)
        updatePrecision()
    }

    override func mouseUp(with event: NSEvent) { release() }
}

/// A round, borderless control: white SF Symbol, translucent disc on hover,
/// darker while pressed.
@MainActor
final class PictureInPictureButton: NSView {
    var onClick: () -> Void = {}
    var onPress: () -> Void = {}
    var symbol: String { didSet { image.image = Self.image(symbol, pointSize) } }
    private(set) var isHovered = false { didSet { updateBackground() } }
    var managesOwnHover = true
    func setHovered(_ hovered: Bool) {
        if isHovered != hovered { isHovered = hovered }
    }
    private var isPressed = false { didSet { updateBackground() } }
    private var pointSize: CGFloat
    private var diameter: CGFloat
    private let face = NSView()
    private let image = NSImageView()
    private let text = NSTextField(labelWithString: "")
    /// Words after the glyph: the button becomes a pill (Arc's Back to Tab on a wide window,
    /// 12 pt medium, 6 pt continuous corners, 10 pt padding).
    var label: String? {
        didSet {
            guard label != oldValue else { return }
            text.stringValue = label ?? ""
            text.isHidden = label == nil
            face.layer?.cornerRadius = label == nil ? diameter / 2 : 6
            needsLayout = true
        }
    }
    /// The width the button wants: its disc, or the glyph and its words.
    var fittingWidth: CGFloat {
        guard label != nil else { return diameter }
        return (10 + (image.image?.size.width ?? 14) + 5 + Self.textWidth(text) + 10).rounded(.up)
    }
    private var tipAnchor: ArcTooltipAnchorView?
    /// Arc-style hover tip (ArcTooltip), not AppKit's yellow one.
    var tip: String { didSet { tipAnchor?.text = tip; setAccessibilityLabel(tip) } }
    func allowTip(_ condition: @escaping () -> Bool) { tipAnchor?.allowsPresentation = condition }
    func withdrawTip() { tipAnchor?.withdrawTip() }


    init(symbol: String, pointSize: CGFloat, diameter: CGFloat, tip: String) {
        self.symbol = symbol
        self.pointSize = pointSize
        self.diameter = diameter
        self.tip = tip
        super.init(frame: NSRect(x: 0, y: 0, width: diameter, height: diameter))
        face.wantsLayer = true
        face.frame = bounds
        addSubview(face)
        face.layer?.cornerRadius = diameter / 2
        image.image = Self.image(symbol, pointSize)
        image.contentTintColor = .white
        image.imageScaling = .scaleNone
        image.frame = bounds
        face.addSubview(image)
        text.font = .systemFont(ofSize: 12, weight: .medium)
        text.textColor = .white
        text.isHidden = true
        face.addSubview(text)
        face.layer?.cornerCurve = .continuous
        tipAnchor = ArcTooltipAnchorView.attach(to: self, help: tip)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(tip)
        updateBackground()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// A new glyph size and disc for a round button (the centre ones grow with the window, #262).
    func resize(pointSize: CGFloat, diameter: CGFloat) {
        guard pointSize != self.pointSize || diameter != self.diameter else { return }
        self.pointSize = pointSize
        self.diameter = diameter
        image.image = Self.image(symbol, pointSize)
        if label == nil { face.layer?.cornerRadius = diameter / 2 }
        setFrameSize(NSSize(width: diameter, height: diameter))
    }

    override func layout() {
        super.layout()
        // Shrink the artwork around its centre while the button keeps its full hit area.
        face.frame = isPressed ? bounds.insetBy(dx: bounds.width * 0.025, dy: bounds.height * 0.025) : bounds
        face.bounds = bounds
        guard label != nil else { image.frame = bounds; return }
        let g = image.image?.size.width ?? 14
        image.frame = NSRect(x: 10, y: 0, width: g, height: bounds.height)
        let h = ceil(text.intrinsicContentSize.height)
        text.frame = NSRect(x: 10 + g + 5, y: (bounds.height - h) / 2, width: Self.textWidth(text), height: h)
    }

    /// What a one-line label needs to show all of its text: its cell's size, which adds the cell's
    /// and the line fragment's padding to the string (4 pt a side). The intrinsic width came out
    /// 4 pt short, and the address and "Back to Tab" were cut.
    static func textWidth(_ field: NSTextField) -> CGFloat {
        ceil(field.cell?.cellSize.width ?? field.intrinsicContentSize.width)
    }

    private static let artwork = Bundle.main.url(forResource: "ARC_PictureInPicture", withExtension: "bundle")
        .flatMap { Bundle(url: $0) }

    private static func image(_ name: String, _ size: CGFloat) -> NSImage? {
        let skips = ["gobackward.15": "GoBack", "goforward.15": "GoForward"]
        if let asset = skips[name], let image = artwork?.image(forResource: asset)?.copy() as? NSImage {
            // The 54 pt rendition has 43 pt of horizontal ink. Arc's visible circle is about 31 pt.
            image.size = NSSize(width: 39, height: 39)
            image.isTemplate = true
            return image
        }
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
    }

    private func updateBackground() {
        let alpha: CGFloat = isPressed ? 0.32 : (isHovered ? 0.2 : 0)
        needsLayout = true
        face.layer?.backgroundColor = NSColor.white.withAlphaComponent(alpha).cgColor
    }

    override func accessibilityPerformPress() -> Bool {
        guard !isHiddenOrHasHiddenAncestor else { return false }
        onPress()
        onClick()
        return true
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        if managesOwnHover {
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }
    }

    override func mouseEntered(with event: NSEvent) { if managesOwnHover { setHovered(true) } }
    override func mouseExited(with event: NSEvent) { if managesOwnHover { setHovered(false) } }
    override func mouseDown(with event: NSEvent) { isPressed = true; onPress() }
    override func mouseUp(with event: NSEvent) {
        isPressed = false
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick() }
    }
}
