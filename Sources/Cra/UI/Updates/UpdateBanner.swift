import AppKit

import SwiftUI

/// The update notice sits above the space dock. Arc 1.174 expands it upward on hover
/// to show Automatic Updates and the action for the release. Update summaries and the
/// sharing prompt use their own cards.
@MainActor
final class UpdateBannerView: NSView {
    private enum Kind: Equatable {
        case update(UpdateNotice)
        case updated(rows: [UpdatedCardRow])
        case sharing
        case iconUnlocked
    }

    /// What the banner says, or nil when there is nothing to say.
    static var isShown: Bool { kind != nil }

    /// Room the sidebar gives the banner (8 pt above the card).
    static var preferredHeight: CGFloat {
        switch kind {
        case .update?: return 8 + UpdateNoticePill.headerHeight + 8
        case .updated(let rows)?: return 8 + UpdatedCard.height(rows: rows.count)
        case .iconUnlocked?: return IconUnlockedNotice.height
        case .sharing?: return 8 + SharingCard.height
        case nil: return 0
        }
    }

    private static var kind: Kind? {
        let u = SoftwareUpdater.shared
        if let notice = u.notice { return .update(notice) }
        if u.updatedTo != nil { return .updated(rows: u.updatedRows) }
        if let app = NSApp.delegate as? AppDelegate, app.store.settings.showUnlockedIconBanner { return .iconUnlocked }
        if let app = NSApp.delegate as? AppDelegate,
           SharingPrompt.shows(app.store.settings, mayReport: SharingService.shared.mayReport, onboarding: app.isOnboarding) {
            return .sharing
        }
        return nil
    }

    var colors = SidebarColors() { didSet { if colors != oldValue { refresh() } } }
    /// The space's colour (its accent), for the icons and sparkles.
    var themeColor: String? { didSet { if themeColor != oldValue { refresh() } } }
    private var shown: Kind?
    private var card: BannerCard?
    private var pill: NSHostingView<UpdateNoticePill>?
    private var iconNotice: NSHostingView<IconUnlockedNotice>?
    private var expanded = false
    /// The expanded panel overlays the list without moving its tabs.
    static var overhang: CGFloat {
        if case .update? = kind { return UpdateNoticePill.expandedHeight - UpdateNoticePill.headerHeight }
        return 0
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        observe()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private func observe() {
        let kind = withObservationTracking { Self.kind } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        guard kind != shown else { return }
        let wasShown = shown != nil
        shown = kind
        card?.removeFromSuperview()
        card = nil
        pill?.removeFromSuperview()
        pill = nil
        iconNotice?.removeFromSuperview()
        iconNotice = nil
        expanded = false
        guard let kind else { return }
        let c: BannerCard
        switch kind {
        case let .update(notice):
            let host = NSHostingView(rootView: updatePill(notice))
            pill = host
            addSubview(host)
            needsLayout = true
            return
        case .iconUnlocked:
            let host = NSHostingView(rootView: unlockedNotice())
            host.sizingOptions = []
            iconNotice = host
            addSubview(host)
            needsLayout = true
            return
        case .updated(let rows): c = UpdatedCard(rows: rows)
        case .sharing: c = SharingCard()
        }
        c.onClose = kind == .sharing ? { SharingCard.answer(share: false) } : { SoftwareUpdater.shared.dismissBanner() }
        addSubview(c)
        card = c
        refresh()
        needsLayout = true
        layoutSubtreeIfNeeded()
        if !wasShown { c.appear() }
    }

    private func updatePill(_ notice: UpdateNotice) -> UpdateNoticePill {
        UpdateNoticePill(notice: notice, dark: colors.isDark, expandedChanged: { [weak self] in self?.expanded = $0 })
    }

    private func unlockedNotice() -> IconUnlockedNotice {
        IconUnlockedNotice(palette: BannerPalette(colors: colors, themeColor: themeColor)) { viewIcon in
            guard let app = NSApp.delegate as? AppDelegate else { return }
            app.store.settings.showUnlockedIconBanner = false
            if viewIcon { app.showSettingsWindow(on: SettingsPlace(.appIcon)) }
        }
    }

    private func refresh() {
        if let iconNotice { iconNotice.rootView = unlockedNotice() }
        if case let .update(notice)? = shown { pill?.rootView = updatePill(notice) }
        card?.apply(BannerPalette(colors: colors, themeColor: themeColor))
    }

    override func layout() {
        super.layout()
        iconNotice?.frame = bounds
        if let pill {
            pill.frame = NSRect(x: 8, y: 8, width: max(0, bounds.width - 16), height: UpdateNoticePill.expandedHeight)
        }
        guard let card else { return }
        let h = (card as? UpdatedCard)?.height ?? (SharingCard.height)
        card.frame = NSRect(x: 8, y: 8, width: max(0, bounds.width - 16), height: h)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if iconNotice != nil { return super.hitTest(point) }
        if let pill {
            var area = pill.frame
            if !expanded { area.origin.y = area.maxY - UpdateNoticePill.headerHeight; area.size.height = UpdateNoticePill.headerHeight }
            return area.contains(local) ? super.hitTest(point) : nil
        }
        guard let card, card.frame.contains(local) else { return nil }
        return super.hitTest(point)
    }
}

/// The first-run sidebar card sits eight points above the dock. The dismiss button straddles its top edge.
struct IconUnlockedNotice: View {
    static let height: CGFloat = 68
    private static let artwork = Bundle.main.url(forResource: "ARC_SidebarBanner", withExtension: "bundle")
        .flatMap(Bundle.init(url:))?.image(forResource: "newArcIconUnlockedIcon")
    let palette: BannerPalette
    let answer: (Bool) -> Void
    @State private var hovered = false

    var body: some View {
        let fill = hovered ? palette.hoverFill : palette.fill
        Button { answer(true) } label: {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("New Arc Icon Unlocked").font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color(nsColor: palette.iconNoticeTitle))
                    Text("Click to view").font(.system(size: 11))
                        .foregroundStyle(Color(nsColor: palette.iconNoticeTitle).opacity(0.76))
                }
                .lineLimit(1)
                Spacer(minLength: 4)
                Group {
                    if let artwork = Self.artwork {
                        Image(nsImage: artwork).renderingMode(.template).resizable()
                    } else {
                        Image(nsImage: NSApp.applicationIconImage).resizable()
                    }
                }
                .scaledToFit().frame(width: 40, height: 40)
                .foregroundStyle(Color(nsColor: palette.icon).opacity(0.50))
                .accessibilityHidden(true)
            }
            .padding(.leading, 10).padding(.trailing, 8)
            .frame(height: 52)
            .background {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(LinearGradient(colors: [Color(nsColor: fill.0), Color(nsColor: fill.1)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .shadow(color: .black.opacity(0.13), radius: 3, y: 1)
            }
            .contentShape(Rectangle())
        }
        .onHover { hovered = $0 }
        .accessibilityLabel("New Arc Icon Unlocked")
        .accessibilityHint("View app icons")
        .overlay(alignment: .topTrailing) {
            Button { answer(false) } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color(nsColor: palette.iconNoticeDismiss))
                    .frame(width: 20, height: 20)
                    .background(Color(nsColor: palette.dark ? palette.hoverFill.0 : .white.withAlphaComponent(0.78)), in: Circle())
                    .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                    .contentShape(Circle())
            }
            .accessibilityLabel("Dismiss")
            .offset(x: 6, y: -8)
        }
        .padding(8)
        .buttonStyle(.plain)
    }
}

/// Colours a banner card takes from its space.
struct BannerPalette {
    /// The card's fill at its top-left and bottom-right ends.
    let fill: (NSColor, NSColor)
    let hoverFill: (NSColor, NSColor)
    let title: NSColor
    let secondary: NSColor
    let tertiary: NSColor
    let accent: NSColor
    let icon: NSColor
    let hoverIcon: NSColor
    let tile: NSColor
    let iconNoticeTitle: NSColor
    let iconNoticeDismiss: NSColor
    let dark: Bool

    init(colors: SidebarColors, themeColor: String?) {
        dark = colors.isDark
        let c = HexColor.components(themeColor ?? "") ?? (0.55, 0.45, 0.75)
        let (h, s, measured) = SpaceTheme.hsb(c.r, c.g, c.b)
        func hsb(_ s: Double, _ v: Double, _ a: CGFloat = 1) -> NSColor {
            let o = SpaceTheme.rgb(h: h, s: max(0, min(1, s)), v: max(0, min(1, v)))
            return NSColor(srgbRed: o.0, green: o.1, blue: o.2, alpha: a)
        }
        // Arc's purple space (#9E6EC4): the card fades from white 94 % at its top-left to 58 %
        // toward the bottom right; text is a dark tint of the space (secondary 70 %, the ✕ 36 %);
        // icons the space colour, darker on hover;
        // sparkles a lighter, greyer tone.
        // On a pale space (a light grey, a yellow) those tones would vanish into the white card, so
        // the brightness they're built from is capped where the icon reaches the purple space's
        // contrast (luminance 0.21, about 4:1 on white). Arc's purple is untouched.
        func lin(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        func iconLuminance(_ v: Double) -> Double {
            let o = SpaceTheme.rgb(h: h, s: max(0, min(1, s * 0.89)), v: max(0, min(1, v * 0.913)))
            return 0.2126 * lin(o.0) + 0.7152 * lin(o.1) + 0.0722 * lin(o.2)
        }
        var v = measured
        if !dark, iconLuminance(v) > 0.21 {
            var lo = 0.0, hi = v
            for _ in 0..<20 {
                let m = (lo + hi) / 2
                if iconLuminance(m) > 0.21 { hi = m } else { lo = m }
            }
            v = lo
        }
        let white = NSColor.white
        fill = dark ? (white.withAlphaComponent(0.12), white.withAlphaComponent(0.07)) : (white.withAlphaComponent(0.94), white.withAlphaComponent(0.58))
        hoverFill = dark ? (white.withAlphaComponent(0.16), white.withAlphaComponent(0.11)) : (white.withAlphaComponent(0.96), white.withAlphaComponent(0.66))
        let ink = hsb(s * 1.2, 0.216)
        iconNoticeTitle = dark ? colors.textPrimary : hsb(s * 2, 0.11)
        iconNoticeDismiss = dark ? colors.textPrimary : hsb(s * 1.85, 0.70)
        title = dark ? colors.textPrimary : ink
        secondary = dark ? colors.textSecondary : ink.withAlphaComponent(0.7)
        tertiary = dark ? colors.textTertiary : ink.withAlphaComponent(0.36)
        accent = dark ? hsb(s * 0.55, 0.95) : hsb(s * 0.9, min(1, max(v, 0.55) * 1.04))
        icon = dark ? accent : hsb(s * 0.89, v * 0.913)
        hoverIcon = dark ? hsb(s * 0.4, 1) : hsb(s * 1.28, v * 0.78)
        tile = dark ? NSColor.white.withAlphaComponent(0.03) : NSColor.black.withAlphaComponent(0.015)
    }
}

/// A banner card: hover, the ✕, and its entrance.
@MainActor
class BannerCard: NSView {
    var onClose: () -> Void = {}
    fileprivate var palette: BannerPalette?
    var hovering = false { didSet { if hovering != oldValue { hoverChanged() } } }
    let close = NSImageView()
    private let backdrop = CAGradientLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        backdrop.actions = ["colors": NSNull(), "bounds": NSNull(), "position": NSNull(), "startPoint": NSNull(), "endPoint": NSNull()]
        layer?.addSublayer(backdrop)
        close.image = SidebarSymbols.image("xmark", size: 10, weight: .medium)
        close.imageScaling = .scaleNone
        _ = ArcTooltipAnchorView.attach(to: close, help: "Dismiss")
        addSubview(close)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func apply(_ p: BannerPalette) {
        palette = p
        let f = hovering ? p.hoverFill : p.fill
        backdrop.colors = [f.0.cgColor, f.1.cgColor]
        close.contentTintColor = p.tertiary
    }

    override func layout() {
        super.layout()
        // Arc's fill falls 0.15 % per point across and 0.05 % per point down from the top-left
        // corner. The layer grades along its end point in unit space, so the slopes are scaled
        // into that space first.
        backdrop.frame = bounds
        let span: CGFloat = 0.94 - 0.58
        let a = 0.0015 * bounds.width / span, b = 0.0005 * bounds.height / span
        let n = max(0.0001, a * a + b * b)
        backdrop.startPoint = CGPoint(x: 0, y: 0)
        backdrop.endPoint = CGPoint(x: a / n, y: b / n)
    }

    func hoverChanged() { if let palette { apply(palette) } }

    /// Slides up from under the dock and fades in (the ready card); the updated card overrides.
    func appear() {
        guard let layer else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        let move = CABasicAnimation(keyPath: "transform.translation.y")
        move.fromValue = 14
        move.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [fade, move]
        group.duration = 0.35
        group.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
        layer.add(group, forKey: "appear")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    /// After an automatic update Cra restarts in the background; the banner acts on the click
    /// that brings the window forward.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) {}

    /// True when the click was on the ✕ (and was handled).
    func handleClose(_ event: NSEvent) -> Bool {
        guard !close.isHidden, close.frame.insetBy(dx: -5, dy: -5).contains(convert(event.locationInWindow, from: nil)) else { return false }
        onClose()
        return true
    }
}

// MARK: - Updated

@MainActor
final class UpdatedCard: BannerCard {
    static func height(rows: Int) -> CGFloat { CGFloat(UpdatedCardRow.cardHeight(rows: rows)) }
    var height: CGFloat { Self.height(rows: rows.count) }
    private let title = NSTextField.sidebarLabel(size: 14, weight: .medium)
    private let sparkles = SparklesView()
    private let rows: [BannerRow]

    init(rows kinds: [UpdatedCardRow]) {
        rows = kinds.map { kind in
            BannerRow(symbol: kind.symbol, text: kind.title) {
                let u = SoftwareUpdater.shared
                switch kind {
                case .whatsNew: u.openReleaseNotes()
                case .star: u.openRepository()
                case .sponsor: u.openSponsors()
                }
            }
        }
        super.init(frame: .zero)
        title.stringValue = "Cra updated!"
        // Arc's ✕ here is larger and lighter than the ready card's hover one.
        close.image = SidebarSymbols.image("xmark", size: 12, weight: .regular)
        addSubview(title)
        addSubview(sparkles)
        for r in rows { addSubview(r) }
        addSubview(close, positioned: .above, relativeTo: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func apply(_ p: BannerPalette) {
        super.apply(p)
        title.textColor = p.title
        sparkles.color = p.accent
        for r in rows { r.apply(p) }
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let text = ceil(title.attributedStringValue.size().width)
        let tw = min(text, max(0, w - 12 - 34))
        title.frame = NSRect(x: 12 - SidebarText.inset, y: 18.5 - 9, width: tw + 2 * SidebarText.inset, height: 18)
        // The big sparkle's centre sits 6.4 pt past the title's last glyph, the small ones around it.
        let ink = min(tw, title.attributedStringValue.boundingRect(with: .zero, options: .usesDeviceMetrics).maxX)
        sparkles.frame = NSRect(x: 4, y: 2, width: min(w - 36, ink + 18.4), height: 36)
        close.frame = NSRect(x: w - 17 - 7, y: 19 - 7, width: 14, height: 14)
        for (i, r) in rows.enumerated() {
            r.frame = NSRect(x: 4, y: 49.4 + CGFloat(i) * 31.7 - 15, width: w - 8, height: 30)
        }
    }

    /// Pops in with a slight tilt that settles (Arc's banner is caught tilted mid-entrance).
    override func appear() {
        guard let layer else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.duration = 0.2
        let pop = CASpringAnimation(keyPath: "transform")
        var from = CATransform3DMakeScale(0.9, 0.9, 1)
        from = CATransform3DRotate(from, -0.05, 0, 0, 1)
        pop.fromValue = NSValue(caTransform3D: from)
        pop.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        pop.mass = 1
        pop.stiffness = 220
        pop.damping = 16
        pop.duration = pop.settlingDuration
        // Scale and turn about the card's centre.
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.position = CGPoint(x: frame.midX, y: frame.midY)
        layer.add(fade, forKey: "fade")
        layer.add(pop, forKey: "pop")
        sparkles.start()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { sparkles.start() } else { sparkles.stop() }
    }

    override func mouseUp(with event: NSEvent) { _ = handleClose(event) }
}

// MARK: - Help improve Cra

/// Asks a Mac that never answered onboarding's "Help improve Cra" row (one updated from before
/// 0.1.39) to share usage stats, in the updated card's style: a title, a line on what it means,
/// a row that turns stats on and one to the privacy page. Share or the ✕ answers it for good
/// (SharingPrompt); it waits behind the update banners.
@MainActor
final class SharingCard: BannerCard {
    static let height: CGFloat = 116
    private let title = NSTextField.sidebarLabel(size: 14, weight: .medium)
    private let subtitle = NSTextField.sidebarLabel(size: 11)
    private let rows: [BannerRow]

    /// The card's Share row (true) or ✕ (false); also cra://debug?sharing=card-share|card-close.
    static func answer(share: Bool) {
        guard let app = NSApp.delegate as? AppDelegate else { return }
        app.store.settings.answerSharingPrompt(share: share)
        CraLog.note("sharing: the sidebar card was answered, \(share ? "share" : "not now")")
        if share { app.main.showToast("Thanks! Usage stats are on") }
    }

    init() {
        rows = [BannerRow(symbol: "chart.bar", text: "Share usage stats") { SharingCard.answer(share: true) },
                BannerRow(symbol: "lock", text: "What’s sent") {
                    guard let app = NSApp.delegate as? AppDelegate else { return }
                    app.store.createTab(url: SiteLinks.tagged("https://crabrowser.app/privacy", from: .sharingCard), select: true)
                    app.main.showWindow(nil)
                }]
        super.init(frame: .zero)
        title.stringValue = "Help improve Cra"
        subtitle.stringValue = "Anonymous, never the sites you visit"
        subtitle.lineBreakMode = .byTruncatingTail
        close.image = SidebarSymbols.image("xmark", size: 12, weight: .regular)
        addSubview(title)
        addSubview(subtitle)
        for r in rows { addSubview(r) }
        addSubview(close, positioned: .above, relativeTo: nil)
        CraLog.note("sharing: the sidebar card asks")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func apply(_ p: BannerPalette) {
        super.apply(p)
        title.textColor = p.title
        subtitle.textColor = p.secondary
        for r in rows { r.apply(p) }
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let tw = max(0, w - 12 - 34)
        title.frame = NSRect(x: 12 - SidebarText.inset, y: 18.5 - 9, width: tw + 2 * SidebarText.inset, height: 18)
        subtitle.frame = NSRect(x: 12 - SidebarText.inset, y: 29, width: tw + 2 * SidebarText.inset, height: 15)
        close.frame = NSRect(x: w - 17 - 7, y: 19 - 7, width: 14, height: 14)
        for (i, r) in rows.enumerated() {
            r.frame = NSRect(x: 4, y: 63.4 + CGFloat(i) * 31.7 - 15, width: w - 8, height: 30)
        }
    }

    override func mouseUp(with event: NSEvent) { _ = handleClose(event) }
}

/// A row: an icon on a faint tile and a label with an arrow; the whole row is the link.
@MainActor
final class BannerRow: NSView {
    private let tile = NSView()
    private let icon = NSImageView()
    private let label = NSTextField.sidebarLabel(size: 13, weight: .medium)
    private let arrow = CAShapeLayer()
    private let action: () -> Void
    private var palette: BannerPalette?
    private var hovering = false { didSet { if hovering != oldValue, let palette { apply(palette) } } }

    init(symbol: String, text: String, action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        tile.wantsLayer = true
        tile.layer?.cornerRadius = 5
        tile.layer?.cornerCurve = .continuous
        icon.image = SidebarSymbols.image(symbol, size: 12.75, weight: .semibold)
        icon.imageScaling = .scaleNone
        label.stringValue = text
        // Arc's arrow is larger than the font's →: 12 × 10.25 pt with a 1.5 pt stroke.
        wantsLayer = true
        arrow.fillColor = nil
        arrow.lineWidth = 1.5
        arrow.lineCap = .round
        arrow.lineJoin = .round
        arrow.actions = ["position": NSNull(), "bounds": NSNull(), "strokeColor": NSNull()]
        let a = CGMutablePath(), c: CGFloat = 5.125, r: CGFloat = 4.375
        a.move(to: CGPoint(x: 0.75, y: c))
        a.addLine(to: CGPoint(x: 11.25, y: c))
        a.move(to: CGPoint(x: 11.25 - r, y: c - r))
        a.addLine(to: CGPoint(x: 11.25, y: c))
        a.addLine(to: CGPoint(x: 11.25 - r, y: c + r))
        arrow.path = a
        arrow.bounds = CGRect(x: 0, y: 0, width: 12, height: 10.25)
        addSubview(tile)
        addSubview(icon)
        addSubview(label)
        layer?.addSublayer(arrow)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func apply(_ p: BannerPalette) {
        palette = p
        tile.layer?.backgroundColor = p.tile.cgColor
        icon.contentTintColor = hovering ? p.hoverIcon : p.icon
        label.textColor = hovering ? p.title : p.secondary
        arrow.strokeColor = label.textColor?.cgColor
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        // A 21 pt tile 8.6 pt in, the symbol centred on it (its image draws a little left of centre).
        tile.frame = NSRect(x: 8.6, y: (h - 21) / 2, width: 21, height: 21)
        icon.frame = tile.frame.offsetBy(dx: 0.25, dy: 0)
        let lh = label.intrinsicContentSize.height
        let ink = label.attributedStringValue.boundingRect(with: .zero, options: .usesDeviceMetrics).maxX
        let lw = min(ceil(label.attributedStringValue.size().width), max(0, bounds.width - 38 - 18))
        label.frame = NSRect(x: 38 - SidebarText.inset, y: (h - lh) / 2, width: lw + 2 * SidebarText.inset, height: lh)
        // 5.5 pt after the last glyph, centred 0.2 pt below the row's middle.
        arrow.position = CGPoint(x: 38 + min(ink, lw) + 5.5 + 6, y: h / 2 + 0.2)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { action() }
    }
}

/// Four-point stars around the updated title that twinkle in turn (Arc's SparklesView: stars of
/// a few sizes, each pulsing scale and opacity on its own delay).
@MainActor
final class SparklesView: NSView {
    /// Position as a fraction of the view, size in points, delay in seconds.
    private static let stars: [(x: CGFloat, y: CGFloat, size: CGFloat, delay: CFTimeInterval)] = [
        (1.0, 0.2333, 8, 0), (0.06, 0.88, 2.5, 0.5), (0.42, 0.12, 2, 0.9), (0.62, 0.84, 1.8, 1.3), (0.24, 0.1, 1.6, 0.25)]
    private var layers: [CAShapeLayer] = []
    var color = NSColor.systemPurple { didSet { for l in layers { l.fillColor = color.cgColor } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for _ in Self.stars {
            let l = CAShapeLayer()
            l.actions = ["position": NSNull(), "bounds": NSNull(), "path": NSNull()]
            layer?.addSublayer(l)
            layers.append(l)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// A four-point star with concave sides.
    private static func star(_ s: CGFloat) -> CGPath {
        let p = CGMutablePath(), r = s / 2, k = r * 0.1
        p.move(to: CGPoint(x: r, y: 0))
        p.addQuadCurve(to: CGPoint(x: 2 * r, y: r), control: CGPoint(x: r + k, y: r - k))
        p.addQuadCurve(to: CGPoint(x: r, y: 2 * r), control: CGPoint(x: r + k, y: r + k))
        p.addQuadCurve(to: CGPoint(x: 0, y: r), control: CGPoint(x: r - k, y: r + k))
        p.addQuadCurve(to: CGPoint(x: r, y: 0), control: CGPoint(x: r - k, y: r - k))
        p.closeSubpath()
        return p
    }

    override func layout() {
        super.layout()
        for (l, s) in zip(layers, Self.stars) {
            l.bounds = CGRect(x: 0, y: 0, width: s.size, height: s.size)
            l.path = Self.star(s.size)
            l.fillColor = color.cgColor
            l.position = CGPoint(x: bounds.width * s.x - s.size / 2, y: bounds.height * s.y)
        }
    }

    func start() {
        layoutSubtreeIfNeeded()
        let now = CACurrentMediaTime()
        for (l, s) in zip(layers, Self.stars) where l.animation(forKey: "twinkle") == nil {
            let scale = CAKeyframeAnimation(keyPath: "transform.scale")
            scale.values = [0.75, 1, 0.75]
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0.55, 1, 0.55]
            let group = CAAnimationGroup()
            group.animations = [scale, fade]
            group.duration = 1.6
            group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            group.repeatCount = .infinity
            group.beginTime = now + s.delay
            group.fillMode = .backwards
            l.add(group, forKey: "twinkle")
        }
    }

    func stop() { for l in layers { l.removeAnimation(forKey: "twinkle") } }
}
