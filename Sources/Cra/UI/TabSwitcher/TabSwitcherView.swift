import AppKit
import SwiftUI

/// Arc 1.174's switcher uses contiguous cards, a 12 pt inset around each preview,
/// and 16 pt of padding around the whole row.
enum TabSwitcherMetrics {
    static let maxItems = 5
    /// ⌃Tab to panel: Arc showed it 0.18–0.26 s after the key; a 0.13 s tap never showed it.
    static let showDelay: TimeInterval = 0.15
    static let thumbnail = CGSize(width: 157.5, height: 105)
    static let thumbnailOrigin = CGPoint(x: 12, y: 12)
    static let card = CGSize(width: thumbnail.width + 2 * thumbnailOrigin.x, height: 158)
    static let padding: CGFloat = 16
    static let cornerRadius: CGFloat = 24
    static let cardCornerRadius: CGFloat = 8
    static let thumbnailCornerRadius: CGFloat = 6
    static let favicon: CGFloat = 16
    /// A split's card (#554, Arc 1.172): its frame fills the thumbnail's place, the panes' own
    /// thumbnails inside it (SwitcherSplitLayout) have these corners.
    static let paneCornerRadius: CGFloat = 4.5
    static func panelSize(count: Int) -> CGSize {
        let n = CGFloat(max(count, 1))
        return CGSize(width: ceil(padding * 2 + n * card.width), height: padding * 2 + card.height)
    }

}

/// The switcher panel: a dark rounded slab of cards, each a page thumbnail over its favicon
/// and title, the selected one on the space's highlight.
@MainActor
final class TabSwitcherView: NSView {
    private typealias M = TabSwitcherMetrics
    private let switcher: TabSwitcher
    private let favicons: FaviconCache
    private let panel = NSView()
    private let innerLine = CALayer()
    private var cards: [TabSwitcherCardView] = []

    init(switcher: TabSwitcher, favicons: FaviconCache) {
        self.switcher = switcher
        self.favicons = favicons
        super.init(frame: .zero)
        wantsLayer = true
        panel.wantsLayer = true
        if let l = panel.layer {
            l.cornerRadius = M.cornerRadius
            l.cornerCurve = .continuous
            l.borderWidth = 1
            innerLine.borderWidth = 1
            innerLine.cornerRadius = M.cornerRadius - 1
            innerLine.cornerCurve = .continuous
            l.addSublayer(innerLine)
        }
        addSubview(panel)
        switcher.onSlide = { [weak self] in self?.slide($0) }
        observe()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Moves what is on the cards from `places` places to the right into their own, as Arc does when one closes (#2473). The
    /// cards themselves, and so the highlight, stay. A second close during a slide adds to it.
    private func slide(_ places: [Int]) {
        // The cards as they are now, in the frame that starts the slide, not a turn later (observe).
        observe()
        layoutSubtreeIfNeeded()
        guard !ReduceMotion.isOn else { lastSlide = "none"; return }
        for (card, places) in zip(cards, places) where places > 0 { card.slide(from: CGFloat(places) * M.card.width) }
        // A card that cuts its contents off at its own edge doesn't show them coming from the next place.
        let moving = cards.map { card in
            card.layer.map { Set($0.movingKeyPaths) == ["position.x"] && !$0.masksToBounds } == true ? "1" : "0"
        }.joined()
        lastSlide = "\(places.map(String.init).joined()) moving=\(moving)"
    }

    /// cra://debug?switcher=slide: the places the cards slid after the last close, and which of them moved ("0111 moving=0111").
    private(set) var lastSlide = "none"

    private func observe() {
        let (items, selected, dark, highlight, showsIcons) = withObservationTracking {
            let items = switcher.items
            let showsIcons = switcher.palette != nil
            // A restored tab can receive its favicon while the switcher is already on screen.
            if switcher.isOpen && showsIcons { _ = favicons.images }
            return (items, switcher.selectedIndex, switcher.isDark, switcher.highlight, showsIcons)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        if let l = panel.layer {
            // The native dark card has a neutral #1B1B1B panel below its two rims.
            l.backgroundColor = NSColor(white: dark ? 27.0 / 255 : 0.97, alpha: 1).cgColor
            l.borderColor = NSColor.black.withAlphaComponent(dark ? 0.90 : 0.12).cgColor
            innerLine.borderColor = NSColor.white.withAlphaComponent(dark ? 0.23 : 0.8).cgColor
        }
        while cards.count < items.count {
            let c = TabSwitcherCardView()
            c.onHover = { [weak self, weak c] in
                guard let self, let c, let i = self.cards.firstIndex(where: { $0 === c }) else { return }
                self.switcher.hover(i)
            }
            c.onClick = { [weak self, weak c] in
                guard let self, let c, let i = self.cards.firstIndex(where: { $0 === c }) else { return }
                self.switcher.click(i)
            }
            cards.append(c)
            panel.addSubview(c)
        }
        while cards.count > items.count { cards.removeLast().removeFromSuperview() }
        let fill = NSColor(highlight)
        let look: (String?) -> TabSwitcherCardView.Icon = { [favicons] key in
            let icon = key.flatMap { favicons.image(forKey: $0) }
            let flip = icon != nil && favicons.glyphIsDark(forKey: key) == dark
            return TabSwitcherCardView.Icon(image: showsIcons ? icon : nil, flip: flip)
        }
        for (i, (c, item)) in zip(cards, items).enumerated() {
            c.show(item, icon: look(item.iconKey), paneIcons: item.panes.map { look($0.iconKey) }, selected: i == selected, highlight: fill, dark: dark)
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        panel.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.layer?.borderWidth = 1 / (window?.backingScaleFactor ?? 2)
        innerLine.frame = panel.bounds.insetBy(dx: 1, dy: 1)
        CATransaction.commit()
        for (i, c) in cards.enumerated() {
            c.frame = NSRect(x: M.padding + CGFloat(i) * M.card.width, y: M.padding,
                             width: M.card.width, height: M.card.height)
        }
    }
}

private final class TabSwitcherCardView: NSView {
    private typealias M = TabSwitcherMetrics
    struct Icon {
        var image: NSImage?
        /// A dark glyph on a dark switcher (or light on light): drawn as a template in the ink.
        var flip: Bool
    }
    var onHover: () -> Void = {}
    var onClick: () -> Void = {}
    private let lift = CALayer()
    private let contactShadow = CALayer()
    private let thumb = CALayer()
    private let favicon = NSImageView()
    private let placeholder = NSView()
    private let title = NSTextField.sidebarLabel(size: 14, weight: .medium)
    /// ⌃⌥Tab's space name over the thumbnail's corner, in the pill of Arc's hover tooltips.
    private let spacePill = NSView()
    private let spaceIcon = NSImageView()
    private let spaceTitle = NSTextField.sidebarLabel(size: 11, weight: .medium)
    /// A split's panes (#554): a thumbnail each inside the frame, a favicon each under it.
    private var paneThumbs: [CALayer] = []
    private var paneIcons: [(icon: NSImageView, placeholder: NSView)] = []
    private var arrangement: SplitArrangement?
    private var paneIDs: [UUID] = []
    private var paneWidths: [CGFloat] = []
    private var orientation: SplitOrientation = .horizontal

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = M.cardCornerRadius
        layer?.cornerCurve = .continuous
        lift.shadowColor = NSColor.black.cgColor
        lift.shadowRadius = 9
        lift.shadowOpacity = 0.2
        lift.shadowOffset = CGSize(width: 0, height: -2)
        contactShadow.shadowColor = NSColor.black.cgColor
        contactShadow.shadowRadius = 2
        contactShadow.shadowOpacity = 0.06
        contactShadow.shadowOffset = lift.shadowOffset
        lift.addSublayer(contactShadow)
        lift.cornerRadius = M.thumbnailCornerRadius
        lift.cornerCurve = .continuous
        thumb.cornerRadius = M.thumbnailCornerRadius
        thumb.cornerCurve = .continuous
        thumb.masksToBounds = true
        thumb.contentsGravity = .resizeAspectFill
        lift.addSublayer(thumb)
        layer?.addSublayer(lift)
        Self.styleIcon(favicon, placeholder: placeholder)
        addSubview(favicon)
        addSubview(placeholder)
        addSubview(title)
        spacePill.wantsLayer = true
        spacePill.layer?.cornerRadius = 6
        spacePill.layer?.cornerCurve = .continuous
        spaceIcon.imageScaling = .scaleProportionallyUpOrDown
        spaceTitle.lineBreakMode = .byTruncatingTail
        spacePill.addSubview(spaceIcon)
        spacePill.addSubview(spaceTitle)
        addSubview(spacePill)
    }

    required init?(coder: NSCoder) { fatalError() }

    private var slides = 0
    func slide(from distance: CGFloat) {
        let curve = SwitcherCloseSlide.curve
        slides += 1
        for layer in layer?.sublayers ?? [] {
            let slide = CABasicAnimation(keyPath: "position.x")
            slide.fromValue = distance
            slide.toValue = 0
            slide.isAdditive = true
            slide.duration = SwitcherCloseSlide.duration
            slide.timingFunction = CAMediaTimingFunction(controlPoints: curve.x1, curve.y1, curve.x2, curve.y2)
            // A key of its own: a close during a slide adds to that one.
            layer.add(slide, forKey: "slide \(slides)")
        }
    }

    func show(_ item: TabSwitcher.Item, icon: Icon, paneIcons icons: [Icon], selected: Bool, highlight: NSColor, dark: Bool) {
        let split = !item.panes.isEmpty
        let scale = window?.backingScaleFactor ?? 2
        // A tab never seen since launch: Arc shows an empty #1C1C1C card.
        let empty = (dark ? NSColor(white: 28 / 255, alpha: 1) : NSColor(white: 0.9, alpha: 1)).cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = selected ? highlight.cgColor : nil
        if split {
            // Arc's split frame measured #161616 on the dark switcher, selected or not.
            thumb.contents = nil
            thumb.backgroundColor = (dark ? NSColor(white: 22 / 255, alpha: 1) : NSColor(white: 0.82, alpha: 1)).cgColor
        } else if let image = item.snapshot {
            thumb.contents = image.layerContents(forContentsScale: scale)
            thumb.backgroundColor = nil
        } else {
            thumb.contents = nil
            thumb.backgroundColor = empty
        }
        while paneThumbs.count < item.panes.count {
            let l = CALayer()
            l.cornerRadius = M.paneCornerRadius
            l.cornerCurve = .continuous
            l.masksToBounds = true
            l.contentsGravity = .resizeAspectFill
            thumb.addSublayer(l)
            paneThumbs.append(l)
        }
        while paneThumbs.count > item.panes.count { paneThumbs.removeLast().removeFromSuperlayer() }
        for (l, pane) in zip(paneThumbs, item.panes) {
            l.contents = pane.snapshot?.layerContents(forContentsScale: scale)
            l.backgroundColor = pane.snapshot == nil ? empty : nil
        }
        CATransaction.commit()
        arrangement = item.arrangement
        paneIDs = item.panes.map(\.id)
        orientation = item.orientation
        paneWidths = item.panes.map(\.width)
        while paneIcons.count < item.panes.count {
            let (i, p) = (NSImageView(), NSView())
            Self.styleIcon(i, placeholder: p)
            addSubview(i)
            addSubview(p)
            paneIcons.append((i, p))
        }
        while paneIcons.count > item.panes.count {
            let last = paneIcons.removeLast()
            last.icon.removeFromSuperview()
            last.placeholder.removeFromSuperview()
        }
        for (views, look) in zip(paneIcons, icons) { Self.apply(look, to: views.icon, placeholder: views.placeholder, dark: dark) }
        // A split's row is only its panes' favicons, no title (Arc).
        title.isHidden = split
        if split {
            favicon.isHidden = true
            placeholder.isHidden = true
        } else {
            Self.apply(icon, to: favicon, placeholder: placeholder, dark: dark)
        }
        // Arc's titles measure as SF 14 medium (ink width and cap height match).
        title.stringValue = item.title
        title.textColor = dark ? .white : NSColor.black.withAlphaComponent(0.85)
        spacePill.isHidden = item.space == nil
        if let space = item.space {
            let ink = dark ? NSColor.white.withAlphaComponent(0.92) : NSColor.black.withAlphaComponent(0.85)
            spacePill.layer?.backgroundColor = (dark ? NSColor(white: 0.1, alpha: 0.85) : NSColor(white: 1, alpha: 0.9)).cgColor
            spaceIcon.image = space.icon
            spaceIcon.isHidden = space.icon == nil
            spaceIcon.contentTintColor = ink
            spaceTitle.stringValue = space.title
            spaceTitle.textColor = ink
        }
        needsLayout = true
    }

    private static func styleIcon(_ icon: NSImageView, placeholder: NSView) {
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.wantsLayer = true
        icon.layer?.cornerRadius = M.favicon * 0.22
        icon.layer?.cornerCurve = .continuous
        icon.layer?.masksToBounds = true
        placeholder.wantsLayer = true
        placeholder.layer?.cornerRadius = 4.5
        placeholder.layer?.cornerCurve = .continuous
    }

    /// Arc's switcher draws a missing favicon as a faint rounded square, not a globe.
    private static func apply(_ look: Icon, to view: NSImageView, placeholder: NSView, dark: Bool) {
        if let icon = look.image {
            view.isHidden = false
            placeholder.isHidden = true
            if look.flip {
                let t = icon.copy() as! NSImage
                t.isTemplate = true
                view.image = t
                view.contentTintColor = dark ? NSColor.white.withAlphaComponent(0.92) : NSColor.black.withAlphaComponent(0.85)
            } else {
                view.image = icon
                view.contentTintColor = nil
            }
        } else {
            view.isHidden = true
            placeholder.isHidden = false
            placeholder.layer?.backgroundColor = (dark ? NSColor.white.withAlphaComponent(0.14) : NSColor.black.withAlphaComponent(0.1)).cgColor
        }
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lift.frame = NSRect(x: M.thumbnailOrigin.x, y: h - M.thumbnailOrigin.y - M.thumbnail.height,
                              width: M.thumbnail.width, height: M.thumbnail.height)
        lift.shadowPath = CGPath(roundedRect: lift.bounds, cornerWidth: M.thumbnailCornerRadius, cornerHeight: M.thumbnailCornerRadius, transform: nil)
        contactShadow.frame = lift.bounds
        contactShadow.shadowPath = lift.shadowPath
        thumb.frame = lift.bounds
        let panes = SwitcherSplitLayout.paneFrames(in: M.thumbnail, widths: paneWidths, orientation: orientation, arrangement: arrangement, ids: paneIDs)
        for (l, f) in zip(paneThumbs, panes) {
            l.frame = CGRect(x: f.minX, y: M.thumbnail.height - f.maxY, width: f.width, height: f.height)
        }
        CATransaction.commit()
        // The title row fills what is left under the thumbnail, centred.
        let rowTop = M.thumbnailOrigin.y + M.thumbnail.height
        let mid = h - (rowTop + (h - rowTop) / 2)
        let iconInset = M.thumbnailOrigin.x + 2
        let f = NSRect(x: iconInset, y: mid - M.favicon / 2, width: M.favicon, height: M.favicon)
        favicon.frame = f
        placeholder.frame = f
        // Favicons read left to right below the card, including for stacked pages.
        let iconsFit = CGFloat(panes.count) * M.favicon <= M.thumbnail.width - 2 * SwitcherSplitLayout.inset
        let iconColumns = arrangement == nil && orientation == .horizontal && iconsFit ? panes
            : SwitcherSplitLayout.paneFrames(in: M.thumbnail, widths: Array(repeating: 1, count: panes.count))
        for (views, p) in zip(paneIcons, iconColumns) {
            let side = iconsFit ? M.favicon : min(M.favicon, p.width)
            let r = NSRect(x: M.thumbnailOrigin.x + p.midX - side / 2, y: mid - side / 2, width: side, height: side)
            views.icon.frame = r
            views.placeholder.frame = r
        }
        let tx = f.maxX + 8
        title.frame = NSRect(x: tx - SidebarText.inset, y: mid - 17 / 2, width: bounds.width - tx - 10.5 + 2 * SidebarText.inset, height: 17)
        if !spacePill.isHidden {
            let pad: CGFloat = 6, icon: CGFloat = spaceIcon.isHidden ? 0 : 12, gap: CGFloat = spaceIcon.isHidden ? 0 : 4
            let maxText = M.thumbnail.width - 2 * pad - 2 * 7 - icon - gap
            let measured = (spaceTitle.stringValue as NSString).size(withAttributes: [.font: spaceTitle.font ?? .systemFont(ofSize: 11, weight: .medium)]).width
            let text = min(ceil(measured) + 1, maxText)
            let size = NSSize(width: 7 + icon + gap + text + 7, height: 20)
            spacePill.frame = NSRect(x: M.thumbnailOrigin.x + pad, y: h - M.thumbnailOrigin.y - pad - size.height, width: size.width, height: size.height)
            spaceIcon.frame = NSRect(x: 7, y: (size.height - icon) / 2, width: icon, height: icon)
            spaceTitle.frame = NSRect(x: 7 + icon + gap - SidebarText.inset, y: (size.height - 14) / 2, width: text + 2 * SidebarText.inset, height: 14)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { onHover() }
    override func mouseMoved(with event: NSEvent) { onHover() }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick() }
    }
}

extension SpaceTheme {
    /// The selected card uses the Space's hover color in the switcher's appearance.
    func switcherHighlight(dark: Bool) -> Color {
        let c = ArcThemeData.color(.hover, theme: resolved(systemDark: dark), dark: dark)
        return Color(NSColor(c.rgb, alpha: c.alpha))
    }

    var developerSecondaryColor: NSColor {
        NSColor(ArcThemeData.color(.foregroundSecondary, theme: self, dark: isDark).rgb)
    }

    /// The developer toolbar uses a faint accent on white in Light and focus over black in Dark.
    var developerBarColor: NSColor {
        if isDark {
            let focus = ArcThemeData.color(.focus, theme: self, dark: true)
            return NSColor(RGB.black.mixed(with: focus.rgb, focus.alpha))
        }
        let accent = ArcThemeData.color(.maxContrastColor, theme: self, dark: false)
        return NSColor(RGB.white.mixed(with: accent.rgb, 0.035))
    }
}

extension SpaceTheme {
    var developerDividerColor: NSColor {
        developerSecondaryColor.withAlphaComponent(0.45)
    }
}
