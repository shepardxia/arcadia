import AppKit
import SwiftUI

/// Semantic colors in Arc 1.174's ARC_CommandBar asset catalog. Alpha is applied
/// over the current panel material so rows respond to the content behind the bar.
private struct CommandBarInk {
    let foreground: NSColor
    let accessoryForeground: NSColor
    var primary: NSColor { foreground.withAlphaComponent(0.80) }
    var secondary: NSColor { foreground.withAlphaComponent(0.33) }
    var accessoryBackground: NSColor { foreground.withAlphaComponent(0.05) }
    var divider: NSColor { foreground.withAlphaComponent(0.10) }

    init(dark: Bool) {
        foreground = dark ? .white : .black
        accessoryForeground = foreground.withAlphaComponent(dark ? 0.66 : 0.50)
    }
}

/// Arc's command bar: a wide translucent panel, input row with the top match's favicon,
/// single-line rows "Title — url", the selected row tinted with the space color, "Switch to
/// Tab" + arrow for open tabs. AppKit: the rows are reused views that change only what changed,
/// so a keystroke costs the search and a few labels, not a SwiftUI pass over the bar.
@MainActor
final class CommandBarView: NSView {
    fileprivate static let chatGPTMark: NSImage? = {
        guard let url = Bundle.main.url(forResource: "OpenAIIconTemplate", withExtension: "tiff", subdirectory: "brand"),
              let image = NSImage(contentsOf: url) else { return nil }
        image.isTemplate = true
        return image
    }()

    static let rowHeight: CGFloat = 46
    static let fieldHeight: CGFloat = 64
    static func height(forRows n: Int) -> CGFloat { fieldHeight + (n == 0 ? 0 : CGFloat(n) * rowHeight + CGFloat(n - 1) * 4 + 18) }

    private let controller: CommandBarController
    private let favicons: FaviconCache
    private let material = NSVisualEffectView()
    private let tint = NSView()
    private let border = CAShapeLayer()
    private let outerEdge = CAShapeLayer()
    private let shape = CAShapeLayer()
    private let leadingIcon = NSImageView()
    var closable = false
    func takeKeys() { text.takeKeys() }
    private let text: CommandTextField
    /// Arc's (i) at the field's end: it opens the search-suggestions notice (#314).
    private let info = CommandBarBadge()
    /// Arc's SearchSuggestionsPrivacyView, in the bottom row's place.
    private let notice = SearchSuggestionsBannerView()
    /// Scoped search: the scope's pill before the field, and "Search YouTube  Tab" at the end of
    /// the row while the typed text would enter it (Arc 1.170, measured at 2x).
    private let pill = NSView()
    private let pillLabel = NSTextField.sidebarLabel(size: 13, weight: .semibold)
    private let hint = NSTextField.sidebarLabel(size: 13, weight: .semibold)
    private let keycap = NSView()
    private let keycapLabel = NSTextField.sidebarLabel(size: 13, weight: .semibold)
    private let divider = NSView()
    private var rows: [CommandBarRowView] = []
    /// The rows' clip: five in view (four over the banner), the rest scroll behind them (#805).
    private let list = CommandBarList()
    /// Where the list is scrolled to, in points (CraCore CommandBarRowWindow.Offset, #1333).
    private var offset: CGFloat = 0
    /// The first row in view (CraCore CommandBarRowWindow), and the one the rows were last laid out for.
    private var wheelFirstRow: Int?
    private var wheelRemainder: CGFloat = 0
    private var previousQuery = ""
    private var previousSelection = 0
    private var previousFieldVersion = 0
    private var previousPreviewVersion = 0
    private var firstRow = 0

    /// The selection and list the offset was last lined up for: a later pass (a favicon arriving) leaves a
    /// row cut by the trackpad alone, and so does a hover on it.
    private var alignedFor: (selected: Int, listed: Int, query: String)?
    /// A wheel's notches not yet a whole row (#1333).
    private var wheel = CommandBarRowWindow.Wheel()
    static let pitch = rowHeight + 4
    private var shownRows = 0
    /// cra://debug?commandBarIcon (#755): the n-th row's favicon as it is drawn.
    func debugRowIcon(_ i: Int) -> String { rows.indices.contains(i) && !rows[i].isHidden ? rows[i].debugIcon : "none" }
    /// The selected row's colour as last drawn, which the field's selection takes too (#1759).
    private var shownHighlight: NSColor?
    /// cra://debug?commandBarType (#1759): the field's type and selection, and the n-th row's type and arrow, as drawn.
    func debugType(_ i: Int) -> String {
        let field = text.field.font.map(Self.describe) ?? "none"
        let selection = shownHighlight.map { text.debugSelection(row: $0) } ?? "none"
        let row = rows.indices.contains(i) && !rows[i].isHidden ? rows[i].debugType : "none"
        return "field=\(field) selection=\(selection) \(row)"
    }

    var debugCursor: String { text.debugCursor }
    /// "13 medium": a font's size and weight, as the type rules name them.
    static func describe(_ font: NSFont) -> String {
        let traits = font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
        let w = (traits?[.weight] as? CGFloat) ?? 0
        let names: [(NSFont.Weight, String)] = [(.regular, "regular"), (.medium, "medium"), (.semibold, "semibold"), (.bold, "bold")]
        let name = names.min { abs($0.0.rawValue - w) < abs($1.0.rawValue - w) }?.1 ?? "?"
        return "\(Int(font.pointSize)) \(name)"
    }
    /// cra://debug?commandBarPill: the n-th row's space pill as it is drawn (CommandBarSpaceRow).
    func debugRowPill(_ i: Int) -> String { rows.indices.contains(i) && !rows[i].isHidden ? rows[i].debugPill : "none" }
    /// cra://debug?commandBarShown (#805): the rows in view, as drawn: listed, first in view, and each row
    /// showing inside the clip, top down. `sliding` counts the rows still on their way (#1236): showing but not
    /// wholly inside the clip, or with a move running on their layer.
    var debugShown: String {
        let inView = rows.indices.filter { !rows[$0].isHidden && rows[$0].frame.intersects(list.bounds) }
            .sorted { rows[$0].frame.minY < rows[$1].frame.minY }
        // A row the trackpad left cut at either end is in its place, not on its way.
        let placed = rowsInView
        let sliding = rows.indices.filter { i in
            let r = rows[i]
            return !r.isHidden && ((!list.bounds.contains(r.frame) && !placed.contains(i)) || r.layer?.animationKeys()?.isEmpty == false)
        }.count
        return "listed=\(controller.result.items.count) first=\(firstRow) inView=\(inView.map(String.init).joined(separator: ",")) selected=\(controller.selectedIndex) height=\(Int(list.frame.height)) sliding=\(sliding) offset=\(Int(offset.rounded()))"
    }
    /// cra://debug?commandBarMove=<n>&commandBarShown (#1236): the rows as the step leaves them, on the turn it
    /// was taken: the controller's change applied and laid out now, not on the next pass of the run loop.
    var debugShownNow: String {
        sync()
        layoutSubtreeIfNeeded()
        return debugShown
    }
    /// cra://debug?commandBarOpen (#1442): the bar's outline as the panel's first frame draws it, laid out as the
    /// display at the end of the opening turn lays it out: the layout it is drawn in and the one the bar is opened in
    /// ("compact" from the sidebar's address, "centred" otherwise), and how many animations move its mask and border.
    var outlineReadout: String {
        layoutSubtreeIfNeeded()
        let moving = [shape, border].reduce(0) { $0 + ($1.animationKeys()?.count ?? 0) }
        let fits = shape.frame == bounds && border.frame == bounds
        return "drawn=\(compact ? "compact" : "centred") opened=\(controller.compact && card == nil ? "compact" : "centred") "
            + "moving=\(moving) fits=\(fits ? "yes" : "no")"
    }
    /// ⌥⌘⌫ in the bar's panel (#779): the selected row, when it is a visited page's.
    func deleteSelectedSuggestion() { controller.delete() }
    /// cra://debug?commandBarDelete (#779): the n-th row's ✕ in screen points.
    func debugDeletePoint(_ i: Int) -> NSPoint? { rows.indices.contains(i) ? rows[i].deletePoint : nil }
    private let observation = ObservationGate()
    private var attached = false
    /// Arc's address panel from the sidebar (#663): a 45 pt input row, 13 pt type, titles only.
    private var compact = false
    /// Arc's panel over the developer bar (#663 follow-up).
    private var developer: CommandBarDeveloperInput?
    /// The card ⌥⌘N opens (#337): the bar is the whole Little Window, with a ✕ at the field's end.
    var card: CommandBarCard? { didSet { scheduleSync(); needsLayout = true } }
    /// The card's ✕: closes the bar, and with it the card.
    private let closeTile = CommandBarBadge()
    /// The scope shown last, to bounce when Tab enters one or Backspace leaves it.
    private var shownScope: CommandBarScope?
    private var splash: NSPanel?
    private var innerSplash: NSView?
    /// Arc's shadow round the bar (#1049), in a panel of its own below the bar's: it spreads ~130 pt past the bar.
    private var shadowPanel: NSPanel?
    private let shadowLayer = CALayer()
    private let shadowCut = CAShapeLayer()
    nonisolated(unsafe) private var keyObserver: NSObjectProtocol?
    /// The site's colour the bar holds while its search is on (#457), nil while it keeps its own.
    private var shownFill: RGB?

    init(controller: CommandBarController, favicons: FaviconCache) {
        self.controller = controller
        self.favicons = favicons
        text = CommandTextField(controller: controller)
        super.init(frame: .zero)
        wantsLayer = true
        material.blendingMode = .behindWindow
        material.state = .active
        tint.wantsLayer = true
        layer?.mask = shape
        outerEdge.fillColor = nil
        outerEdge.strokeColor = NSColor.black.withAlphaComponent(0.90).cgColor
        outerEdge.lineWidth = 1
        border.fillColor = nil
        border.lineWidth = 1
        leadingIcon.imageScaling = .scaleProportionallyUpOrDown
        leadingIcon.wantsLayer = true
        leadingIcon.layer?.cornerCurve = .continuous
        info.image = SidebarSymbols.image("info.circle", size: 15, weight: .medium)
        info.wantsLayer = true
        info.layer?.cornerRadius = 12
        info.imageScaling = .scaleNone
        info.contentTintColor = .secondaryLabelColor
        info.onPress = { [weak controller] in controller?.showNotice() }
        closeTile.image = SidebarSymbols.image("xmark", size: 11, weight: .semibold)
        closeTile.label = "Close"
        closeTile.wantsLayer = true
        closeTile.layer?.cornerRadius = LittleCard.closeRadius
        closeTile.layer?.cornerCurve = .continuous
        closeTile.imageScaling = .scaleNone
        closeTile.isHidden = true
        closeTile.onPress = { [weak controller] in controller?.close() }
        notice.onSettings = { [weak controller] in controller?.openNoticeSettings() }
        notice.onDismiss = { [weak controller] in controller?.dismissNotice() }
        notice.onLearnMore = { [weak controller] in controller?.openNoticeLearnMore() }
        divider.wantsLayer = true
        pill.wantsLayer = true
        pill.layer?.cornerCurve = .continuous
        pill.layer?.shadowOpacity = 0.3
        pill.layer?.shadowRadius = 8
        pill.layer?.shadowOffset = .zero
        pillLabel.textColor = .white
        pill.addSubview(pillLabel)
        keycap.wantsLayer = true
        keycap.layer?.cornerRadius = 6
        keycap.layer?.cornerCurve = .continuous
        keycapLabel.stringValue = "Tab"
        keycap.addSubview(keycapLabel)
        list.wantsLayer = true
        list.layer?.masksToBounds = true
        for v in [material, tint, leadingIcon, text.field, info, closeTile, pill, hint, keycap, divider, list, notice] as [NSView] { addSubview(v) }
        layer?.addSublayer(outerEdge)
        outerEdge.zPosition = 9
        layer?.addSublayer(border)
        border.zPosition = 10
        shadowLayer.shadowColor = NSColor.black.cgColor
        shadowLayer.shadowOpacity = Float(CommandBarShadow.layerOpacity)
        shadowLayer.shadowRadius = CGFloat(CommandBarShadow.layerRadius)
        shadowLayer.shadowOffset = CGSize(width: 0, height: -CGFloat(CommandBarShadow.drop))
        shadowCut.fillRule = .evenOdd
        sync()
    }

    required init?(coder: NSCoder) { fatalError() }

    private var centeredBrowser: Bool { controller.window == .browser && !compact && developer == nil && card == nil }
    private var shownTones: (SpaceTheme?, Bool, Bool, CommandBarTones)?

    /// The space's palette in the bar's own appearance (CraCore CommandBarTones), worked out once per
    /// theme and appearance rather than on every keystroke.
    private func tones(dark: Bool) -> CommandBarTones {
        if let t = shownTones, t.0 == controller.theme, t.1 == dark, t.2 == centeredBrowser { return t.3 }
        let tones = CommandBarTones(theme: controller.theme ?? SpaceTheme(colors: ["#010220"], intensity: 1, noise: 0, appearance: "dark"), dark: dark, centeredBrowser: centeredBrowser)
        shownTones = (controller.theme, dark, centeredBrowser, tones)
        return tones
    }

    static func ink(_ c: RGB, _ alpha: Double = 1) -> NSColor { NSColor(red: c.r, green: c.g, blue: c.b, alpha: alpha) }

    var debugBadgeShown: Bool { !info.isHidden }
    var debugNoticeShown: Bool { !notice.isHidden }
    func debugPressBadge() -> Bool { info.accessibilityPerformPress() }
    func debugPressNotice(_ button: String) -> Bool { notice.debugPress(button) }
    /// "#RRGGBB" for the site's fill (#457), "default" for the bar's own.
    var debugRowFill: String {
        guard let c = shownHighlight?.usingColorSpace(.sRGB) else { return "none" }
        return String(format: "#%02X%02X%02X at %.2f", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()),
                      Int((c.blueComponent * 255).rounded()), c.alphaComponent)
    }

    var debugCloseShown: Bool { !closeTile.isHidden }
    func debugPressClose() -> Bool { closeTile.isHidden ? false : closeTile.accessibilityPerformPress() }

    var debugGround: String { debugPanel }
    var debugGlass: String { "effect=\(material.material.rawValue) material=\(material.isHidden ? "hidden" : "shown")" }
    var debugScopeHint: String {
        guard !hint.isHidden, !keycap.isHidden else { return "-" }
        return "\(hint.stringValue) \(keycapLabel.stringValue)"
    }
    func debugDeleteLook(_ i: Int, hover: Bool) -> String? {
        guard rows.indices.contains(i) else { return nil }
        return rows[i].debugDeleteLook(hover: hover)
    }

    var debugFill: String {
        guard let f = shownFill else { return "default" }
        return String(format: "#%02X%02X%02X", Int((f.r * 255).rounded()), Int((f.g * 255).rounded()), Int((f.b * 255).rounded()))
    }
    /// The tint as drawn over the material, "#RRGGBB at <alpha>" in sRGB (#502).
    var debugPanel: String {
        guard let c = tint.layer?.backgroundColor.flatMap(NSColor.init(cgColor:))?.usingColorSpace(.sRGB) else { return "none" }
        return String(format: "#%02X%02X%02X at %.2f", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()),
                      Int((c.blueComponent * 255).rounded()), c.alphaComponent)
    }

    override var isFlipped: Bool { true }

    private var dark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        sync()
    }

    private var rowsInView: Range<Int> {
        CommandBarRowWindow.Offset.rowsInView(Double(offset), count: controller.result.items.count, shown: shownRows,
                                              pitch: Double(Self.pitch), rowHeight: Double(Self.rowHeight))
    }

    private func scheduleSync() {
        observation.schedule { [weak self] in self?.sync() }
    }

    private func sync() {
        observation.track({ apply() }) { [weak self] in self?.sync() }
    }

    /// Colours turned into CGColors resolve against the current drawing appearance, which is the
    /// app's (macOS') unless set: a light bar on a dark Mac got white fills and hints.
    private func apply() {
        effectiveAppearance.performAsCurrentDrawingAppearance { applyResolved() }
    }

    private func applyResolved() {
        let c = controller
        let items = c.result.items
        let dark = self.dark
        let inks = CommandBarInk(dark: dark)
        text.update()
        attached = c.attached
        compact = c.compact && card == nil
        developer = card == nil && !compact ? c.developer : nil
        defer { syncShadow() }
        text.setCompact(compact, barFont: developer?.font)
        material.material = dark ? .hudWindow : .popover
        let panel = CommandBarTones.panel(dark: dark, centeredBrowser: centeredBrowser)
        tint.layer?.backgroundColor = Self.ink(panel.rgb, panel.alpha).cgColor
        // Arc 1.172.1 live: the badge is the space's backgroundExtra, its glyph (148,146,140) on a gold space.
        let tones = self.tones(dark: dark)
        info.layer?.backgroundColor = Self.ink(tones.badge).cgColor
        info.contentTintColor = dark ? NSColor.white.withAlphaComponent(0.55) : NSColor.labelColor.withAlphaComponent(0.55)
        border.strokeColor = NSColor.labelColor.withAlphaComponent(dark ? (centeredBrowser ? 0.23 : 0.12) : 0.08).cgColor
        divider.layer?.backgroundColor = inks.divider.cgColor
        // The card's bar is Little Arc's own: opaque, a light hairline round it, a ✕ tile (Arc 1.172.1, #337).
        material.isHidden = card != nil
        closeTile.isHidden = card == nil && !closable
        if card != nil {
            let fixed = LittleFixedTones.arc.tinted(by: card?.tint)
            tint.layer?.backgroundColor = NSColor(fixed.cardBar).cgColor
            border.strokeColor = NSColor(fixed.cardBarBorder).cgColor
            divider.layer?.backgroundColor = NSColor(fixed.cardDivider).cgColor
            closeTile.layer?.backgroundColor = NSColor(fixed.cardClose).cgColor
            closeTile.contentTintColor = NSColor(fixed.cardCloseGlyph)
        }
        let scope = c.scope
        let siteColor: String?
        if c.isOpen, case .site(let site) = scope {
            if let preset = site.color {
                siteColor = preset
            } else {
                let url = site.searchURL("")
                let key = FaviconKey.key(for: url)
                siteColor = favicons.dominantColor(forKey: key)
                if favicons.image(forKey: key) == nil {
                    SiteIconLoader.shared.want(.init(url: url, iconKey: key, incognito: c.engine.incognito), into: favicons)
                }
            }
        } else {
            siteColor = nil
        }
        let brand = siteColor.map { NSColor(hex: $0) }
        if c.isOpen, (scope == nil) != (shownScope == nil) {
            scopeChanged(color: brand)
        }
        shownScope = c.isOpen ? scope : nil
        let highlight = brand ?? Self.ink(tones.selection.rgb, tones.selection.alpha)
        shownHighlight = highlight
        text.setCursor(CommandBarTones.cursor(dark: dark, glass: c.liquidGlass && card == nil).map { Self.ink($0) })
        text.setSelectionFill(highlight)
        shownFill = if c.isOpen, case .site = scope {
            ScopedSearchFill.fill(enabled: c.fillsSiteScope, siteColor: siteColor, space: tones.selection.rgb, dark: dark)
        } else { nil }
        if let fill = shownFill { tint.layer?.backgroundColor = Self.ink(fill, 0.97).cgColor }
        // Arc's address panel has no line under its field (#663).
        divider.isHidden = compact || (items.isEmpty && !c.showsNoticeBanner)
        pill.isHidden = scope == nil
        if let scope {
            let color = highlight.withAlphaComponent(1)
            pill.layer?.backgroundColor = color.cgColor
            pill.layer?.shadowColor = color.cgColor
            pillLabel.stringValue = scope.name
        }
        // Arc shows no hint for the actions Tab offers on the empty field.
        let offered = scope == nil && c.previewText == nil && c.result.scope != .actions ? c.result.scope : nil
        hint.isHidden = offered == nil
        // Arc keeps the badge while typing ("alpha", "golf"); a site's "Search …  Tab" takes its place,
        // and so does the banner it opens (CraCore SearchSuggestionsNotice).
        info.isHidden = !c.showsNoticeBadge
        // Arc's developer panel has no ⓘ at the field's end.
        if developer != nil { info.isHidden = true }
        notice.isHidden = !c.showsNoticeBanner
        if !notice.isHidden { notice.apply(tones: tones) }
        keycap.isHidden = offered == nil
        if let offered {
            hint.stringValue = "Search \(offered.name)"
            hint.textColor = inks.secondary
            keycapLabel.textColor = inks.accessoryForeground
            keycap.layer?.backgroundColor = inks.accessoryBackground.cgColor
        }

        // Search results are indexed when the bar opens. A visible tab can change
        // its artwork while the same results are still on screen.
        func iconKey(for suggestion: Suggestion) -> String? {
            if let id = suggestion.tabID, let tab = c.store.item(id)?.tab {
                return tab.iconKey
            }
            return suggestion.faviconKey
        }

        // Follows the row the arrows moved to; otherwise the top one.
        let previewing = c.previewText != nil && items.indices.contains(c.selectedIndex)
        let row = previewing ? items[c.selectedIndex] : items.first
        let typed = c.query.trimmingCharacters(in: .whitespaces)
        let glyph = CommandBarGlyph.resolve(
            editingURL: c.mode == .editURL && scope == nil, untouched: !previewing && (typed.isEmpty || typed == c.openedPrefill),
            // Actions run the row, not a search: Arc shows the row's glyph once something is typed.
            scoped: scope != nil && scope != .actions, pageFaviconKey: c.openedPrefill.flatMap(FaviconKey.sectionKey(for:)),
            row: row.map { (iconKey(for: $0), $0.symbol) }, hasFavicon: { [favicons] in favicons.image(forKey: $0) != nil })
        if let developer {
            // The developer bar's own glyph, where the bar draws it: the address is edited in place (#663 follow-up).
            leadingIcon.imageScaling = .scaleNone
            leadingIcon.image = developer.glyph
            leadingIcon.contentTintColor = developer.glyphTint
            leadingIcon.layer?.masksToBounds = false
            leadingIcon.frame.size = NSSize(width: 22, height: 22)
        } else if row?.kind == .askChatGPT, let mark = Self.chatGPTMark {
            leadingIcon.image = mark
            leadingIcon.imageScaling = .scaleProportionallyUpOrDown
            leadingIcon.contentTintColor = inks.primary
            leadingIcon.layer?.masksToBounds = false
            leadingIcon.frame.size = NSSize(width: 16, height: 16)
        } else if case .favicon(let key) = glyph, let img = favicons.image(forKey: key) {
            leadingIcon.imageScaling = .scaleProportionallyUpOrDown
            leadingIcon.image = img
            leadingIcon.contentTintColor = nil
            leadingIcon.layer?.cornerRadius = 5
            leadingIcon.layer?.masksToBounds = true
            leadingIcon.frame.size = NSSize(width: 20, height: 20)
        } else {
            leadingIcon.imageScaling = .scaleNone
            if case .symbol(let name) = glyph {
                leadingIcon.image = (centeredBrowser ? IcoMoonSymbols.commandBarImage(name) : nil)
                    ?? SidebarSymbols.image(name, size: centeredBrowser ? 12.5 : 12, weight: centeredBrowser ? .semibold : .medium)
            }
            leadingIcon.contentTintColor = centeredBrowser && dark ? .white : NSColor.labelColor.withAlphaComponent(0.85)
            leadingIcon.layer?.masksToBounds = false
            leadingIcon.frame.size = NSSize(width: 22, height: 22)
        }

        while rows.count < items.count {
            let r = CommandBarRowView()
            r.onHover = { [weak self, weak r] inside in
                guard let self, let r, let i = self.rows.firstIndex(where: { $0 === r }) else { return }
                self.controller.hover(row: i, inside: inside)
                // A hover selects the row where it is, a cut one included: the list doesn't move under the pointer.
                self.alignedFor = (self.controller.selectedIndex, self.controller.result.items.count, self.controller.query)
            }
            r.onClick = { [weak self] shown in
                guard let controller = self?.controller, controller.isOpen,
                      controller.result.items.contains(where: { $0.id == shown.id && $0.kind == shown.kind && $0.url == shown.url }) else { return }
                controller.commit(shown)
            }
            r.onDelete = { [weak self] id in
                guard let controller = self?.controller, controller.isOpen,
                      let index = controller.result.items.firstIndex(where: { $0.id == id }) else { return }
                controller.delete(row: index)
            }
            rows.append(r)
            list.addSubview(r)
        }
        // The rows in view: the selected one always is, the list moving a row at a time (#805).
        shownRows = CommandBarRowWindow.shown(count: items.count, banner: c.showsNoticeBanner)
        if previousQuery != c.query || previousSelection != c.selectedIndex ||
            previousFieldVersion != c.fieldTextVersion || previousPreviewVersion != c.previewVersion {
            wheelFirstRow = nil
            wheelRemainder = 0
        }
        previousQuery = c.query
        previousSelection = c.selectedIndex
        previousFieldVersion = c.fieldTextVersion
        previousPreviewVersion = c.previewVersion
        let first = wheelFirstRow.map { min($0, max(0, items.count - shownRows)) } ?? CommandBarRowWindow.first(selected: c.selectedIndex, count: items.count, shown: shownRows, previous: firstRow)
        if first != firstRow { c.listScrolled() }
        firstRow = first
        let inView = rowsInView
        for (i, r) in rows.enumerated() {
            // Out of view: hidden, so its hover area can't sit over the field.
            guard i < items.count, inView.contains(i) else { r.isHidden = true; continue }
            r.isHidden = false
            let s = items[i]
            let key = iconKey(for: s)
            let icon = favicons.image(forKey: key)
            // No icon, or only its host's, which another app on the host may have left (#909): ask for its section's.
            if !favicons.hasOwnImage(forKey: s.faviconKey), s.kind != .askChatGPT, let url = s.url {
                let incognito = c.engine.incognito || s.tabID.map(c.store.isIncognito(item:)) == true
                SiteIconLoader.shared.want(.init(url: url, iconKey: key, preset: s.isPresetSite, incognito: incognito), into: favicons)
            }
            let space: Space?
            switch s.kind {
            case .switchSpace(let id), .moveToSpace(let id): space = c.store.space(id)
            case .switchToTab where s.spaceID != c.focusedSpaceID, .moveToFolder, .archived where !compact:
                space = s.spaceID.flatMap(c.store.space)
            default: space = nil
            }
            r.show(s, icon: icon, selected: i == c.selectedIndex, hovered: i == c.hoveredIndex, highlight: highlight,
                   space: space,
                   dark: dark, compact: compact, centeredBrowser: centeredBrowser, deletable: c.canDelete(row: i))
        }
        needsLayout = true
    }

    override func scrollWheel(with event: NSEvent) {
        let last = controller.result.items.count - shownRows
        guard last > 0, list.frame.contains(convert(event.locationInWindow, from: nil)),
              abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) else {
            super.scrollWheel(with: event)
            return
        }
        if event.phase == .began { wheelRemainder = 0 }
        let delta = event.scrollingDeltaY
        let steps: Int
        if event.hasPreciseScrollingDeltas {
            let pitch = Self.rowHeight + 4
            wheelRemainder -= delta
            steps = Int(wheelRemainder / pitch)
            wheelRemainder -= CGFloat(steps) * pitch
        } else {
            steps = delta < 0 ? 1 : -1
        }
        let next = min(last, max(0, firstRow + steps))
        guard next != firstRow else { return }
        wheelFirstRow = next
        apply()
    }


    func scrollList(_ event: NSEvent) {
        let count = controller.result.items.count
        guard shownRows > 0, count > shownRows else { return }
        let pitch = Double(Self.pitch)
        let before = offset
        if event.hasPreciseScrollingDeltas {
            offset = CGFloat(CommandBarRowWindow.Offset.scrolled(Double(offset), deltaY: Double(event.scrollingDeltaY),
                                                                 count: count, shown: shownRows, pitch: pitch))
        } else {
            let n = wheel.rows(deltaY: Double(event.scrollingDeltaY), precise: false, pitch: pitch)
            offset = CGFloat(CommandBarRowWindow.Offset.scrolled(Double(offset), rows: n, count: count, shown: shownRows, pitch: pitch))
        }
        guard offset != before else { return }
        controller.listScrolled()
        // The offset is the scroll's: the next pass doesn't bring the selected row back into view.
        alignedFor = (controller.selectedIndex, count, controller.query)
        // The rows move on this event, not on the next pass of the run loop: they follow the fingers, and a row
        // coming into view is filled in on the same event.
        sync()
        layoutRows()
    }

    /// Each row at its place in the whole list, less the offset (#1333); the clip shows the ones in view.
    private func layoutRows() {
        let w = list.bounds.width
        for (i, r) in rows.enumerated() {
            r.frame = NSRect(x: 10, y: CGFloat(i) * Self.pitch - offset, width: w - 20, height: Self.rowHeight)
        }
    }

    /// cra://debug?commandBarScroll (#1333): a scroll event over the list as the trackpad (`precise`, in points)
    /// or a wheel (in lines) sends it, laid out on its own turn.
    func debugScroll(deltaY: Int32, precise: Bool) -> String {
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: precise ? .pixel : .line, wheelCount: 1,
                               wheel1: deltaY, wheel2: 0, wheel3: 0),
              let event = NSEvent(cgEvent: cg) else { return "no event" }
        scrollList(event)
        return debugShownNow
    }

    /// The bar as the controller holds it now, before its panel orders in (#1442): left to the next turn, the panel's
    /// first frame drew the layout it last had, the sidebar's address panel in the centred bar's place or the reverse.
    func applyBeforeShowing() {
        sync()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        // The outline's mask and border are layers of their own, which Core Animation moves to a new size over a quarter
        // second unless told not to: the first bar, and the first after a switch between the sidebar's panel and the
        // centred bar, played that move as it appeared (#1442). The bar is laid out where it is, at once.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let b = bounds
        // Tab into a scope empties the list and the panel shrinks to the field after the glow
        // started: the glow follows, or it stays centred on the old list below the bar.
        if let splash, let window { splash.setFrame(window.frame.insetBy(dx: -Self.splashMargin, dy: -Self.splashMargin), display: false) }
        material.frame = b
        tint.frame = b
        defer { syncShadow() }
        let radius = CGFloat(SidebarAddressPanel.cornerRadius)
        let top: CGFloat = card?.top ?? developer?.topRadius ?? (compact ? radius : attached ? 10 : 12)
        let path = Self.path(b, top: top, bottom: card?.bottom ?? (developer != nil ? CGFloat(DeveloperBarPanel.bottomRadius) : compact ? radius : 12))
        shape.frame = b
        shape.path = path
        outerEdge.isHidden = !centeredBrowser || !dark
        outerEdge.frame = b
        // The shadow panel draws the top hairline just outside this window.
        let outerRect = CGRect(x: b.minX, y: b.minY - 0.5, width: b.width, height: b.height + 0.5)
        outerEdge.path = Self.path(outerRect, top: top, bottom: 12)
        border.frame = b
        if centeredBrowser {
            let rim = CGRect(x: b.minX + 1, y: b.minY + 0.5, width: b.width - 2, height: b.height - 1.5)
            border.path = Self.path(rim, top: top - 1, bottom: 11)
        } else {
            border.path = path
        }
        // The magnifier and row favicons share a centre; input and result titles align.
        let fh = developer?.inputHeight ?? (compact ? CGFloat(SidebarAddressPanel.inputHeight) : Self.fieldHeight)
        // Arc's panel centres its glyph, address and ⓘ 24 pt down its 45 pt row (#663).
        let mid = compact ? 24 : fh / 2
        let icon = leadingIcon.frame.size
        let iconX = developer.map { $0.glyphCenterX - icon.width / 2 } ?? 21 + (22 - icon.width) / 2
        leadingIcon.frame = NSRect(x: iconX, y: mid - icon.height / 2 - (centeredBrowser ? 0.5 : 0), width: icon.width, height: icon.height)
        let browserField = centeredBrowser
        var right = b.width - (browserField ? 14 : 22)
        var end = b.width
        if let card {
            let s = LittleCard.closeSize
            closeTile.frame = NSRect(x: b.width - card.closeTrailing - s, y: (fh - s) / 2, width: s, height: s)
            right = closeTile.frame.minX - 8
            end = closeTile.frame.minX - 8 + 21
        }
        if !info.isHidden {
            // Arc: a 24 pt circle 21 pt from the edge (in a card, 8 pt before the ✕).
            info.frame = NSRect(x: end - 21 - 24, y: mid - 12, width: 24, height: 24)
            right = info.frame.minX - 14
        }
        var x: CGFloat = developer?.textX ?? (10 + 10 + 24 + 8)
        if !keycap.isHidden {
            // Key cap 23 tall, 4 pt around "Tab", 10 pt after the hint.
            let kw = ceil(keycapLabel.attributedStringValue.size().width), kh = keycapLabel.intrinsicContentSize.height
            keycap.frame = NSRect(x: right - kw - 8, y: (fh - 23) / 2, width: kw + 8, height: 23)
            keycapLabel.frame = NSRect(x: 4 - SidebarText.inset, y: (23 - kh) / 2, width: kw + 2 * SidebarText.inset, height: kh)
            right = keycap.frame.minX - 10
            let hw = min(ceil(hint.attributedStringValue.size().width), max(0, (right - x) / 2))
            let hh = hint.intrinsicContentSize.height
            hint.frame = NSRect(x: right - hw - SidebarText.inset, y: (fh - hh) / 2, width: hw + 2 * SidebarText.inset, height: hh)
            right -= hw + 14
        }
        if !pill.isHidden {
            // 23 tall, fully round, 10.5 pt around the name; the field starts 11 pt after it.
            let lw = min(ceil(pillLabel.attributedStringValue.size().width), max(0, (right - x) / 2 - 21))
            let lh = pillLabel.intrinsicContentSize.height
            pill.frame = NSRect(x: x, y: (fh - 23) / 2, width: lw + 21, height: 23)
            pill.layer?.cornerRadius = 11.5
            pillLabel.frame = NSRect(x: 10.5 - SidebarText.inset, y: (23 - lh) / 2, width: lw + 2 * SidebarText.inset, height: lh)
            x = pill.frame.maxX + 11
        }
        if developer != nil {
            // Align with the toolbar address, or start after the active search scope.
            let th = ceil(text.field.intrinsicContentSize.height)
            text.field.frame = NSRect(x: x - 2, y: mid - th / 2, width: max(0, right - x), height: th)
        } else if compact {
            let th = ceil(text.field.intrinsicContentSize.height)
            text.field.frame = NSRect(x: x - 1.5, y: mid - th / 2, width: max(0, right - x), height: th)
        } else if card != nil {
            text.field.frame = NSRect(x: x - 1, y: mid - 11.5, width: max(0, right - x + 0.5), height: 21)
        } else if browserField {
            text.field.frame = NSRect(x: x, y: mid - 11, width: max(0, right - x), height: 21)
        } else {
            text.field.frame = NSRect(x: x - 1.5, y: (fh - 30) / 2 + 3, width: max(0, right - x), height: 30)
        }
        let pixel = 1 / (window?.backingScaleFactor ?? 2)
        if let card {
            divider.frame = NSRect(x: card.dividerInset, y: fh - pixel, width: max(0, b.width - 2 * card.dividerInset), height: pixel)
        } else if developer != nil {
            // Arc: a hairline the panel's whole width under the bar's row.
            divider.frame = NSRect(x: 0, y: fh - pixel, width: b.width, height: pixel)
        } else if browserField {
            divider.frame = NSRect(x: 12, y: fh - pixel, width: max(0, b.width - 24), height: pixel)
        } else {
            divider.frame = NSRect(x: 16, y: fh, width: max(0, b.width - 32), height: 1)
        }
        // The rows' clip spans the rows in view; each row sits at its place in the whole list, offset by the
        // first one in view. A step that scrolls moves them a whole row at once, as Arc's list does (#1236): a
        // slide left the selected row below the clip while it ran, and ↓ held kept it there.
        list.frame = NSRect(x: 0, y: fh + 6, width: b.width, height: CGFloat(shownRows) * Self.pitch)
        layoutRows()
        // Arc: 60 pt at the bottom, edge to edge under the outline, in the last row's place.
        let nh = CGFloat(SearchSuggestionsNotice.bannerHeight)
        notice.frame = NSRect(x: 0, y: b.height - nh, width: b.width, height: nh)
    }

    // MARK: Shadow (Arc 1.175, #1049)

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let o = keyObserver { NotificationCenter.default.removeObserver(o) }
        keyObserver = window.map { w in
            // The panel is ordered in by makeKeyAndOrderFront, after its layout: the shadow comes with the keys.
            NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncShadow() }
            }
        }
    }

    deinit {
        if let o = keyObserver { NotificationCenter.default.removeObserver(o) }
    }

    /// The ⌘T bar in the middle of the window casts Arc's shadow (CraCore CommandBarShadow): black at 41 %, σ 44 pt,
    /// 24 pt down, cut out under the bar so its glass stays clear. The address panel from the sidebar, the bar
    /// hanging from the toolbar, the developer bar and the Little Window's card keep the system's shadow alone.
    private func syncShadow() {
        guard let window, window.isVisible, controller.isOpen, card == nil, developer == nil, !compact, !attached else {
            if let p = shadowPanel {
                p.parent?.removeChildWindow(p)
                p.orderOut(nil)
                shadowPanel = nil
            }
            return
        }
        let m = CGFloat(CommandBarShadow.margin)
        let frame = window.frame.insetBy(dx: -m, dy: -m)
        let panel = shadowPanel ?? {
            let p = SplashPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = false
            p.ignoresMouseEvents = true
            p.collectionBehavior = window.collectionBehavior
            let host = NSView()
            host.wantsLayer = true
            host.layer?.addSublayer(shadowLayer)
            host.layer?.mask = shadowCut
            p.contentView = host
            window.addChildWindow(p, ordered: .below)
            shadowPanel = p
            return p
        }()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        let bounds = CGRect(origin: .zero, size: frame.size)
        let bar = CGRect(x: m, y: m, width: window.frame.width, height: window.frame.height)
        // The bar's own shape: its 12 pt corners (the plain bar's, top and bottom).
        let shape = CGPath(roundedRect: bar, cornerWidth: 12, cornerHeight: 12, transform: nil)
        shadowLayer.frame = bounds
        shadowLayer.shadowPath = shape
        let cut = CGMutablePath()
        cut.addRect(bounds)
        cut.addPath(shape)
        shadowCut.frame = bounds
        shadowCut.path = cut
        CATransaction.commit()
    }

    /// cra://debug?commandBarShadow= (#1049): the shadow panel round the open bar, nil without one.
    var shadowReadout: String? {
        guard let p = shadowPanel, p.isVisible, let w = window else { return nil }
        return String(format: "margin=%.0f,%.0f,%.0f,%.0f opacity=%.2f radius=%.0f drop=%.0f below=%d",
                      w.frame.minX - p.frame.minX, p.frame.maxX - w.frame.maxX, w.frame.minY - p.frame.minY, p.frame.maxY - w.frame.maxY,
                      shadowLayer.shadowOpacity, shadowLayer.shadowRadius, -shadowLayer.shadowOffset.height,
                      Self.isBehind(p.windowNumber, w.windowNumber) ? 1 : 0)
    }

    /// The window server's front-to-back order: `a` on screen, somewhere behind `b`.
    private static func isBehind(_ a: Int, _ b: Int) -> Bool {
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
            .compactMap { $0[kCGWindowNumber as String] as? Int }
        guard let ia = list.firstIndex(of: a), let ib = list.firstIndex(of: b) else { return false }
        return ia > ib
    }

    // MARK: Entering a scope (Arc's CommandBarContainer, 1.171)

    /// Tab into a scope and Backspace out of it: the bar bounces, and a site's colour washes
    /// through it (Arc's arc_commandBarBounce and SplashView, read from its binary).
    private func scopeChanged(color: NSColor?) {
        bounce()
        splash?.parent?.removeChildWindow(splash!)
        splash?.orderOut(nil)
        splash = nil
        innerSplash?.removeFromSuperview()
        innerSplash = nil
        if let color { showSplash(color) }
    }

    /// A spring toward 0.95 (damping ratio 0.9, response 0.7) cut off after 0.1 s and played
    /// back: the bar dips about 1% and returns within 0.2 s.
    private func bounce() {
        guard let layer else { return }
        layer.add(Self.bounceAnimation(layer), forKey: "arc_commandBarBounce")
        var moved = ["bar"]
        // Arc's shadow round the ⌘T bar is cut out under the bar at the bar's size: it dips with the bar, about the bar's
        // centre (its panel has the same room all round), or the cut-out's edge stays at the full size round the smaller
        // bar, a second frame of the bar (#1302).
        if shadowPanel != nil {
            for l in [shadowLayer, shadowCut] { l.add(Self.bounceAnimation(l), forKey: "arc_commandBarBounce") }
            moved.append("shadow")
        }
        // The window's own shadow is the shape the panel shows when it is asked for: asked each frame of the bounce,
        // it dips with the bar too instead of keeping the bar's full outline.
        if let window {
            let until = Date().addingTimeInterval(2 * Self.bounceDuration + 0.05)
            shadowFollower?.invalidate()
            shadowFollower = Timer.scheduledTimer(withTimeInterval: 1.0 / 120, repeats: true) { [weak self, weak window] t in
                MainActor.assumeIsolated {
                    window?.invalidateShadow()
                    if Date().isAtOrAfter(until) { t.invalidate(); self?.shadowFollower = nil }
                }
            }
            RunLoop.main.add(shadowFollower!, forMode: .common)
            moved.append("windowShadow")
        }
        bounceReadout = moved.joined(separator: ",")
    }

    private static let bounceDuration = 0.1
    private var shadowFollower: Timer?
    /// cra://debug?commandBarBounce (#1302): what the last Tab into a scope (or Backspace out) dipped with the bar.
    private(set) var bounceReadout = "none"

    /// Arc's arc_commandBarBounce on `layer`, about the layer's centre whatever anchor it has.
    private static func bounceAnimation(_ layer: CALayer) -> CASpringAnimation {
        let w = layer.bounds.width, h = layer.bounds.height
        let dx = (0.5 - layer.anchorPoint.x) * w, dy = (0.5 - layer.anchorPoint.y) * h
        let scaled = CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(dx, dy, 0), 0.95, 0.95, 1), -dx, -dy, 0)
        let a = CASpringAnimation(keyPath: "transform")
        a.mass = 1
        a.stiffness = pow(2 * .pi / 0.7, 2)
        a.damping = 4 * .pi * 0.9 / 0.7
        a.fromValue = layer.presentation()?.transform ?? CATransform3DIdentity
        a.toValue = scaled
        a.autoreverses = true
        a.repeatCount = 1
        a.fillMode = .forwards
        a.duration = bounceDuration
        return a
    }

    /// The site's colour as a 12 pt rounded rectangle under the bar, blurring to 150 and fading
    /// out over 1.2 s (ease-out). It spreads past the bar, so it gets a panel of its own below the
    /// bar's. Arc's sits under the bar's background in the same window and shows through it: the
    /// inside turns dark red at once ((47, 20, 19) over (26, 26, 26) for YouTube), holds for 0.17 s
    /// and is gone after a second (measured at 100 fps, 3 Nov). The bar's material can't see the
    /// panel below, so the inside is the colour under the bar's tint, following that curve.
    private func showSplash(_ color: NSColor) {
        guard let window else { return }
        let inner = NSView(frame: bounds)
        inner.autoresizingMask = [.width, .height]
        inner.wantsLayer = true
        inner.layer?.backgroundColor = color.cgColor
        inner.layer?.opacity = 0
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.keyTimes = Self.innerSplashCurve.map { NSNumber(value: $0.time) }
        fade.values = Self.innerSplashCurve.map { 0.42 * $0.level }
        fade.duration = 1
        inner.layer?.add(fade, forKey: "splash")
        addSubview(inner, positioned: .above, relativeTo: material)
        innerSplash = inner
        let margin = Self.splashMargin
        let panel = SplashPanel(contentRect: window.frame.insetBy(dx: -margin, dy: -margin), styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = window.collectionBehavior
        panel.contentView = NSHostingView(rootView: CommandBarSplash(color: Color(nsColor: color), margin: margin))
        window.addChildWindow(panel, ordered: .below)
        splash = panel
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self, weak panel] in
            guard let self, let panel, self.splash === panel else { return }
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
            self.splash = nil
            self.innerSplash?.removeFromSuperview()
            self.innerSplash = nil
        }
    }

    /// Room around the bar for the glow's blur.
    private static let splashMargin: CGFloat = 420

    /// How much of the site's colour shows inside Arc's bar after Tab, relative to the start (red
    /// over green, sampled off a 100 fps recording of Arc 1.171).
    private static let innerSplashCurve: [(time: Double, level: Double)] = [
        (0, 1), (0.17, 1), (0.21, 0.89), (0.27, 0.67), (0.33, 0.52), (0.39, 0.36), (0.45, 0.30), (0.51, 0.23),
        (0.57, 0.185), (0.69, 0.107), (0.75, 0.078), (0.87, 0.06), (0.93, 0.026), (1, 0),
    ]

    /// UnevenRoundedRectangle: smaller top corners while the bar hangs from the toolbar.
    private static func path(_ r: CGRect, top: CGFloat, bottom: CGFloat) -> CGPath {
        let p = CGMutablePath()
        // Flipped view: minY is the top edge.
        p.move(to: CGPoint(x: r.minX + top, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - top, y: r.minY))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY + top), radius: top)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - bottom))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.maxX - bottom, y: r.maxY), radius: bottom)
        p.addLine(to: CGPoint(x: r.minX + bottom, y: r.maxY))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY - bottom), radius: bottom)
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + top))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX + top, y: r.minY), radius: top)
        p.closeSubpath()
        return p
    }
}

/// The card ⌥⌘N opens (#337), as the Little Window lays it out: the bar's corners (the window's at
/// the top, and at the bottom while the bar fills the card), and where the ✕ and the divider go, from
/// the bar's own edges.
struct CommandBarCard: Equatable {
    var top: CGFloat
    var bottom: CGFloat
    var closeTrailing: CGFloat
    var dividerInset: CGFloat
    /// The space's colour with "Little Window in the space’s color" on (#3059), nil for Arc's own card.
    var tint: RGB?
}

/// The glow's panel reaches 420 pt past the bar, so near the top of the screen it crosses the
/// menu bar, and AppKit moves a window that does down below it: the glow sat under the bar, not
/// around it (a Little Window's bar is a third of the way down a small window). Its frame is
/// left as asked.
private final class SplashPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Arc's SplashView: `Color(nsColor:)` clipped to a 12 pt continuous rounded rectangle, blurred and
/// faded by one ease-out animation of 1.2 s that starts as it appears.
private struct CommandBarSplash: View {
    let color: Color
    /// The bar is the panel less this on every side.
    let margin: CGFloat
    @State private var blurRadius: CGFloat = 0
    @State private var opacity: Double = 1

    var body: some View {
        color
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(margin)
            .blur(radius: blurRadius, opaque: false)
            .opacity(opacity)
            .animation(.easeOut(duration: 1.2), value: blurRadius)
            .onAppear {
                blurRadius = 150
                opacity = 0
            }
    }
}

/// One suggestion: icon, "Title — detail", and "Switch to Tab" + arrow for open tabs.
/// Favicons measured once (CraCore FaviconInk) and their template copies, kept as long as the image is.
@MainActor
enum FaviconMarks {
    private static let marks = NSMapTable<NSImage, NSNumber>.weakToStrongObjects()
    private static let templates = NSMapTable<NSImage, NSImage>.weakToStrongObjects()

    static func isLightMark(_ image: NSImage) -> Bool {
        if let known = marks.object(forKey: image) { return known.boolValue }
        let answer = measure(image)?.isLightMark ?? false
        marks.setObject(NSNumber(value: answer), forKey: image)
        return answer
    }

    /// The image drawn by its shape only, in the view's tint.
    static func template(of image: NSImage) -> NSImage {
        if let t = templates.object(forKey: image) { return t }
        let t = (image.copy() as? NSImage) ?? image
        t.isTemplate = true
        templates.setObject(t, forKey: image)
        return t
    }

    private static func measure(_ image: NSImage) -> FaviconInk? {
        let side = 24
        var rect = NSRect(x: 0, y: 0, width: side, height: side)
        guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? FaviconInk(rgbaPremultiplied: pixels) : nil
    }
}

final class CommandBarRowView: NSView {
    var onHover: (Bool) -> Void = { _ in }
    private var pressedSuggestion: Suggestion?
    var onClick: (Suggestion) -> Void = { _ in }
    /// Arc's ✕ on a visited page's row (#779).
    var onDelete: (String) -> Void = { _ in }
    private let iconBox = NSView()
    private let icon = NSImageView()
    private let emoji = NSTextField.sidebarLabel(size: 16)
    private let label = NSTextField.sidebarLabel(size: 13, weight: .medium)
    private let destination = NSTextField.sidebarLabel(size: 13, weight: .semibold)
    private let destinationBox = NSView()
    private let trailing = NSTextField.sidebarLabel(size: 13, weight: .medium)
    private let arrowBox = NSView()
    private let arrow = NSImageView()
    /// Arc's Delete Suggestion (#779): a 24 pt ✕ tile where the arrow goes, on the row the pointer is on.
    private let deleteTile = CommandBarDeleteTile()
    /// A space's row: the space in a pill after "Focus on", its icon then its name (CommandBarSpaceRow).
    private let pill = NSView()
    private let spaceIcon = NSImageView()
    private let pillName = NSTextField.sidebarLabel(size: 14, weight: .semibold)
    private var rowHovered = false
    private var browserLiteral = false
    private var shown: (Suggestion, NSImage?, Bool, NSColor, Space?, Bool, Bool, Bool)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityEnabled(true)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous
        iconBox.wantsLayer = true
        iconBox.layer?.cornerRadius = 4
        iconBox.layer?.cornerCurve = .continuous
        icon.imageScaling = .scaleProportionallyUpOrDown
        arrowBox.wantsLayer = true
        arrowBox.layer?.cornerRadius = 4
        arrowBox.layer?.cornerCurve = .continuous
        arrow.image = ArcArrowImage.image
        arrow.imageScaling = .scaleNone
        label.lineBreakMode = .byTruncatingTail
        trailing.textColor = .secondaryLabelColor
        deleteTile.wantsLayer = true
        deleteTile.layer?.cornerRadius = 4
        deleteTile.layer?.cornerCurve = .continuous
        deleteTile.imageScaling = .scaleNone
        deleteTile.image = SidebarSymbols.image("xmark", size: 11, weight: .semibold)
        deleteTile.isHidden = true
        deleteTile.onPress = { [weak self] id in self?.onDelete(id) }
        _ = ArcTooltipAnchorView.attach(to: deleteTile, help: SuggestionDeletion.tooltip)
        destination.lineBreakMode = .byTruncatingTail
        destinationBox.wantsLayer = true
        destinationBox.layer?.cornerRadius = 5
        destinationBox.layer?.cornerCurve = .continuous
        destinationBox.addSubview(destination)
        pill.wantsLayer = true
        pill.layer?.cornerRadius = CommandBarSpaceRow.pillCorner
        pill.layer?.cornerCurve = .continuous
        pillName.lineBreakMode = .byTruncatingTail
        for v in [iconBox, icon, emoji, label, destinationBox, trailing, arrowBox, arrow, deleteTile, pill, spaceIcon, pillName] as [NSView] { addSubview(v) }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// cra://debug?commandBarIcon (#755): "tile=<0|1> tinted=<0|1>", whether the favicon sits on the white tile
    /// and is drawn in the row's colour.
    /// cra://debug?commandBarPill: "lead=<title> tile=<0|1> pill=<emoji> <name> gap=<pt> height=<pt>", or "pill=-".
    var debugPill: String {
        let tile = iconBox.isHidden || icon.isHidden ? 0 : 1
        guard !pill.isHidden else { return "lead=\(label.stringValue) tile=\(tile) pill=-" }
        let titleEnd = label.frame.minX + SidebarText.inset + ceil(label.attributedStringValue.size().width)
        let glyph: String
        if spaceIcon.isHidden { glyph = "" }
        else if case .emoji(let emoji) = shown?.4?.icon { glyph = emoji }
        else { glyph = "[icon]" }
        return "lead=\(label.stringValue) tile=\(tile) pill=\(glyph) \(pillName.stringValue) gap=\(pill.frame.minX - titleEnd) height=\(pill.frame.height)"
    }

    /// cra://debug?commandBarType (#1759): the title's and the trailing words' type, and the tile's arrow.
    var debugType: String {
        let title = label.attributedStringValue.length > 0
            ? (label.attributedStringValue.attribute(.font, at: 0, effectiveRange: nil) as? NSFont).map(CommandBarView.describe) ?? "none" : "none"
        let end = trailing.stringValue.isEmpty ? "none" : trailing.font.map(CommandBarView.describe) ?? "none"
        let ink = CommandBarType.Arrow.inkSize
        let tile = arrow.isHidden ? "none" : arrow.image === ArcArrowImage.image
            ? String(format: "arc %.1fx%.1f", ink.width, ink.height) : "symbol"
        return "title=\(title) trailing=\(end) arrow=\(tile)"
    }

    var debugIcon: String { "tile=\(iconBox.isHidden || icon.isHidden ? 0 : 1) tinted=\(icon.contentTintColor != nil && icon.image?.isTemplate == true ? 1 : 0)" }

    /// `compact`: Arc's address panel from the sidebar (#663), 13 pt titles without their address.
    /// `deletable`: a visited page's row, which shows Arc's ✕ while selected (#779).
    func show(_ s: Suggestion, icon image: NSImage?, selected: Bool, hovered: Bool = false, highlight: NSColor, space: Space?, dark: Bool, compact: Bool = false,
              centeredBrowser: Bool = false, deletable: Bool = false) {
        let literalRow = centeredBrowser && (s.kind == .search || s.kind == .navigate)
        if rowHovered == hovered, browserLiteral == literalRow, let o = shown, o.0 == s, o.1 === image, o.2 == selected, o.3 == highlight, o.4 == space, o.5 == dark, o.6 == compact,
           o.7 == deletable { return }
        rowHovered = hovered
        browserLiteral = literalRow
        shown = (s, image, selected, highlight, space, dark, compact, deletable)
        let hoverFill = (dark ? NSColor.white : .black).withAlphaComponent(0.05)
        layer?.backgroundColor = (selected ? highlight : hovered ? hoverFill : .clear).cgColor
        // Selection changes all foregrounds too, including when reusable rows keep their content.
        // Arc 1.172.1 live (dark): titles (214,214,214), "Switch to Tab" and URLs (117,117,117), white when selected.
        let inks = CommandBarInk(dark: dark)
        let ink: NSColor = selected ? .white : inks.primary
        let secondaryInk = selected ? NSColor.white.withAlphaComponent(0.85) : inks.secondary
        if s.kind == .askChatGPT, let mark = CommandBarView.chatGPTMark {
            iconBox.isHidden = true
            emoji.isHidden = true
            icon.isHidden = false
            icon.image = mark
            icon.imageScaling = .scaleProportionallyUpOrDown
            icon.contentTintColor = ink
        } else if let image {
            icon.isHidden = false
            emoji.isHidden = true
            iconBox.isHidden = !selected
            // A light, colourless mark (GitHub's white octocat on a dark page) in the row's colour on the white
            // tile, as the arrow is: white on white it was a plain square (#755).
            let mark = selected && FaviconMarks.isLightMark(image)
            icon.image = mark ? FaviconMarks.template(of: image) : image
            icon.imageScaling = .scaleProportionallyUpOrDown
            icon.contentTintColor = mark ? highlight.withAlphaComponent(1) : nil
            iconBox.layer?.backgroundColor = NSColor.white.cgColor
        } else if case .switchSpace = s.kind, s.pillName != nil {
            // Arc's "Focus on <space>": the arrow tile where a row's icon goes, the arrow's look on the trailing tile.
            emoji.isHidden = true
            icon.isHidden = false
            iconBox.isHidden = false
            icon.image = ArcArrowImage.image
            icon.imageScaling = .scaleNone
            icon.contentTintColor = selected ? highlight.withAlphaComponent(1) : (dark ? NSColor.white.withAlphaComponent(0.72) : NSColor.labelColor.withAlphaComponent(0.65))
            iconBox.layer?.backgroundColor = (selected ? NSColor.white : NSColor.labelColor.withAlphaComponent(0.05)).cgColor
        } else {
            if case .command = s.kind {
                iconBox.isHidden = false
                iconBox.layer?.backgroundColor = inks.accessoryBackground.cgColor
            } else {
                iconBox.isHidden = true
            }
            emoji.isHidden = true
            icon.isHidden = false
            let symbol = s.symbol ?? "globe"
            icon.image = (browserLiteral ? IcoMoonSymbols.commandBarImage(symbol) : nil)
                ?? SidebarSymbols.image(symbol, size: browserLiteral ? 13 : 14, weight: .medium)
            icon.imageScaling = .scaleNone
            icon.contentTintColor = !selected && browserLiteral ? inks.foreground.withAlphaComponent(0.70) : ink
        }
        let title = s.destinationName.map { String(s.title.dropLast($0.count)).trimmingCharacters(in: .whitespaces) } ?? s.title
        destinationBox.isHidden = s.destinationName == nil
        destinationBox.layer?.backgroundColor = (selected ? NSColor.white : inks.accessoryBackground).cgColor
        destination.textColor = selected ? highlight.withAlphaComponent(1) : ink
        destination.stringValue = s.destinationName ?? ""
        let size = compact ? CGFloat(SidebarAddressPanel.fontSize) : CommandBarType.titleSize
        let rowFont = NSFont.systemFont(ofSize: size, weight: NSFont.Weight(CommandBarType.titleWeight))
        destination.font = rowFont
        let spaceName = s.pillName
        spaceIcon.image = (spaceName == nil ? nil : space).flatMap { SpaceMenuIcon.image(for: $0, size: 11) }
        spaceIcon.contentTintColor = spaceIcon.image?.isTemplate == true ? ink : nil
        if let spaceName {
            // White at 13 % on the selected row (measured); unselected, the tiles' faint fill (not measured).
            pill.layer?.backgroundColor = (selected ? NSColor.white.withAlphaComponent(CommandBarSpaceRow.selectedPillWhite)
                                                    : NSColor.labelColor.withAlphaComponent(0.07)).cgColor
            pillName.font = rowFont
            pillName.textColor = ink
            pillName.stringValue = spaceName
        }
        let t = NSMutableAttributedString(string: spaceName == nil ? title : CommandBarSpaceRow.words.lead, attributes: [.font: rowFont, .foregroundColor: ink])
        if !compact {
            t.append(NSAttributedString(string: Self.detail(s), attributes: [.font: NSFont.systemFont(ofSize: rowFont.pointSize), .foregroundColor: secondaryInk]))
        }
        label.attributedStringValue = t
        let hasArrow = s.tabID != nil || s.kind == .askChatGPT
        trailing.font = .systemFont(ofSize: CommandBarType.trailingSize, weight: NSFont.Weight(CommandBarType.trailingWeight))
        if hasArrow {
            trailing.stringValue = s.kind == .askChatGPT ? s.trailing ?? "" : space?.title ?? "Switch to Tab"
        } else {
            trailing.stringValue = s.pillName == nil ? s.trailing ?? "" : ""
        }
        arrowBox.isHidden = !hasArrow
        arrow.isHidden = !hasArrow
        trailing.textColor = selected ? .white : secondaryInk
        // Arc: the arrow (189,189,189) on a white-5 % tile; selected, the row's colour on a white tile.
        arrow.contentTintColor = selected ? highlight.withAlphaComponent(1) : inks.accessoryForeground
        arrowBox.layer?.backgroundColor = (selected ? NSColor.white : inks.accessoryBackground).cgColor
        deleteTile.suggestionID = s.id
        deleteTile.isHidden = !(deletable && (selected || hovered) && !hasArrow)
        // Arc's ✕ is the arrow's tile (the reporter's Arc 1.172 capture: same 24 pt tile, same place, the arrow's
        // unselected look on a hovered row), so on the selected row it takes the arrow's selected look.
        deleteTile.contentTintColor = arrow.contentTintColor
        deleteTile.layer?.backgroundColor = arrowBox.layer?.backgroundColor
        setAccessibilityLabel([s.destinationName == nil && spaceName == nil ? label.stringValue : s.title, trailing.stringValue].filter { !$0.isEmpty }.joined(separator: ", "))
        setAccessibilitySelected(selected)

        needsLayout = true
    }

    /// cra://debug?commandBarDelete (#779): the ✕'s centre in screen points, nil when the row shows none.
    func debugDeleteLook(hover: Bool) -> String? {
        guard !isHidden, !deleteTile.isHidden else { return nil }
        return "fill=\(String(describing: deleteTile.layer?.backgroundColor)) glyph=\(String(describing: deleteTile.contentTintColor))"
    }

    var deletePoint: NSPoint? {
        guard !isHidden, !deleteTile.isHidden, let window else { return nil }
        let r = window.convertToScreen(deleteTile.convert(deleteTile.bounds, to: nil))
        return NSPoint(x: r.midX, y: r.midY)
    }

    private static func detail(_ s: Suggestion) -> String {
        switch s.kind {
        case .switchToTab, .search, .askChatGPT, .command, .switchSpace, .moveToSpace, .moveToFolder: return ""
        default:
            guard let url = s.url else { return "" }
            let human = SuggestionEngine.humanURL(url)
            return human.lowercased() == s.title.lowercased() ? "" : " — \(human)"
        }
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        // 10 pt padding, a 24 pt favicon tile, 8 pt to the title, and a 24 pt arrow tile.
        iconBox.frame = NSRect(x: 10, y: (h - 24) / 2, width: 24, height: 24)
        icon.frame = iconBox.frame.insetBy(dx: 4, dy: 4)
        let es = emoji.intrinsicContentSize
        emoji.frame = NSRect(x: 10 + (24 - es.width) / 2, y: (h - es.height) / 2, width: es.width, height: es.height)
        var right = bounds.width - 12
        if !arrowBox.isHidden {
            arrowBox.frame = NSRect(x: right - 24, y: (h - 24) / 2, width: 24, height: 24)
            arrow.frame = arrowBox.frame
            right -= 24 + 10
        }
        if !deleteTile.isHidden {
            deleteTile.frame = NSRect(x: right - 24, y: (h - 24) / 2, width: 24, height: 24)
            right -= 24 + 10
        }
        let x: CGFloat = 10 + 24 + 8
        let ls = label.intrinsicContentSize
        if !trailing.stringValue.isEmpty {
            // A long Space name shares the row with the page title. A short title
            // gives its unused room back to the Space name.
            let textRoom = max(0, right - x - 14 - 8)
            let titleRoom = min(ls.width, textRoom / 2)
            let tw = min(ceil(trailing.attributedStringValue.size().width), textRoom - titleRoom)
            let th = trailing.intrinsicContentSize.height
            trailing.frame = NSRect(x: right - tw - SidebarText.inset, y: (h - th) / 2, width: tw + 2 * SidebarText.inset, height: th)
            right -= tw + (spaceIcon.image == nil ? 14 : 4)
        } else if !arrowBox.isHidden {
            // The empty label still takes its spacing in the HStack.
            right -= 14
        }
        let available = max(0, right - 8 - x)
        let width = destinationBox.isHidden ? available : min(ls.width, available * 0.65)
        label.frame = NSRect(x: x - SidebarText.inset, y: (h - ls.height) / 2 - (browserLiteral ? 1 : 0), width: width + 2 * SidebarText.inset, height: ls.height)
        if !destinationBox.isHidden {
            let chipWidth = min(ceil(destination.intrinsicContentSize.width) + 12, max(0, available - width - 5))
            destinationBox.frame = NSRect(x: x + width + 5, y: (h - 22) / 2, width: chipWidth, height: 22)
            let height = destination.intrinsicContentSize.height
            destination.frame = NSRect(x: 6 - SidebarText.inset, y: (22 - height) / 2,
                                       width: max(0, chipWidth - 12 + 2 * SidebarText.inset), height: height)
        }
        // A space's pill, when the row is wide enough for its name's first point (layout runs again on a resize).
        var frames: CommandBarSpaceRow.Frames?
        if shown?.0.pillName != nil {
            let lead = ceil(label.attributedStringValue.size().width)
            // Drawn widths, as the trailing label is measured; the labels' own height.
            let iconSize = spaceIcon.image?.size ?? .zero
            let nameSize = CGSize(width: ceil(pillName.attributedStringValue.size().width), height: pillName.intrinsicContentSize.height)
            frames = CommandBarSpaceRow.frames(titleEnd: x + lead, iconSize: iconSize, nameSize: nameSize, height: h, maxX: right - 8)
            if let f = frames {
                label.frame.size.width = lead + 2 * SidebarText.inset
                pill.frame = f.pill
                spaceIcon.frame = f.icon
                pillName.frame = f.name.insetBy(dx: -SidebarText.inset, dy: 0)
            }
        }
        spaceIcon.isHidden = spaceIcon.image == nil || (shown?.0.pillName != nil && frames == nil)
        for v in [pill, pillName] as [NSView] { v.isHidden = frames == nil }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func accessibilityPerformPress() -> Bool {
        guard !isHidden, let suggestion = shown?.0 else { return false }
        onClick(suggestion)
        return true
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction] {
        guard !deleteTile.isHidden else { return [] }
        return [NSAccessibilityCustomAction(name: "Delete Suggestion") { [weak self] in
            guard let self, !isHidden, !deleteTile.isHidden, let id = shown?.0.id else { return false }
            onDelete(id)
            return true
        }]
    }

    override func mouseEntered(with event: NSEvent) { onHover(true) }
    override func mouseMoved(with event: NSEvent) { onHover(true) }
    override func mouseExited(with event: NSEvent) { onHover(false) }
    override func mouseDown(with event: NSEvent) { pressedSuggestion = shown?.0 }
    override func mouseUp(with event: NSEvent) {
        defer { pressedSuggestion = nil }
        guard let pressedSuggestion, let current = shown?.0, current.id == pressedSuggestion.id,
              current.url == pressedSuggestion.url, current.kind == pressedSuggestion.kind, !isHidden,
              visibleRect.contains(convert(event.locationInWindow, from: nil)) else { return }
        onClick(current)
    }
}

/// Arc's ✕ on a visited page's row (#779): a click (or an accessibility press) deletes the suggestion; the row
/// under it isn't clicked.
final class CommandBarDeleteTile: NSImageView {
    var suggestionID: String?
    private var pressedID: String?
    var onPress: (String) -> Void = { _ in }

    override func mouseDown(with event: NSEvent) { pressedID = suggestionID }
    override func mouseUp(with event: NSEvent) {
        defer { pressedID = nil }
        if let pressedID, pressedID == suggestionID, !isHiddenOrHasHiddenAncestor, visibleRect.contains(convert(event.locationInWindow, from: nil)) { onPress(pressedID) }
    }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { "Delete Suggestion" }
    override func accessibilityPerformPress() -> Bool {
        guard let suggestionID, !isHiddenOrHasHiddenAncestor else { return false }
        onPress(suggestionID)
        return true
    }
}

/// The info badge: a click (or an accessibility press) runs `onPress`, as the bar's rows do.
final class CommandBarBadge: NSImageView {
    var onPress: () -> Void = {}
    var label = "About search suggestions"

    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onPress() }
    }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { label }
    override func accessibilityPerformPress() -> Bool {
        onPress()
        return true
    }
}

/// Arc's search-suggestions banner (CommandBar.SearchSuggestionsPrivacyView, Arc 1.172.1 at 2x, #314): black,
/// a 13 pt (i) centred 24 pt in, "We talk to your search engine to help us suggest results." in 13 pt bold
/// from 46.5 pt with "Learn more about your data on … here." under it in 12 pt grey, and Search Settings…
/// (130.5 pt) and Dismiss (71 pt), 37 pt tall, 10 pt apart and 10 pt from the edge.
final class SearchSuggestionsBannerView: NSView {
    var onSettings: () -> Void = {}
    var onDismiss: () -> Void = {}
    var onLearnMore: () -> Void = {}

    private let icon = NSImageView()
    private let title = NSTextField.sidebarLabel(size: 13, weight: .bold)
    private let subtitle = NSTextField.sidebarLabel(size: 12, weight: .regular)
    private let link = NoticeLinkLabel()
    private let settings = NoticeButton(title: "Search Settings…")
    private let dismiss = NoticeButton(title: "Dismiss")

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        icon.image = SidebarSymbols.image("info.circle", size: 13, weight: .regular)
        icon.imageScaling = .scaleNone
        icon.contentTintColor = NSColor(white: 115 / 255, alpha: 1)
        title.stringValue = "We talk to your search engine to help us suggest results."
        title.textColor = NSColor(white: 237 / 255, alpha: 1)
        let ink = NSColor(white: 126 / 255, alpha: 1), font = NSFont.systemFont(ofSize: 12)
        let text = NSMutableAttributedString(string: Self.lead, attributes: [.font: font, .foregroundColor: ink])
        text.append(NSAttributedString(string: "here", attributes: [.font: font, .foregroundColor: ink, .underlineStyle: NSUnderlineStyle.single.rawValue]))
        text.append(NSAttributedString(string: ".", attributes: [.font: font, .foregroundColor: ink]))
        subtitle.attributedStringValue = text
        link.onClick = { [weak self] in self?.onLearnMore() }
        settings.onClick = { [weak self] in self?.onSettings() }
        dismiss.onClick = { [weak self] in self?.onDismiss() }
        for v in [icon, title, subtitle, link, settings, dismiss] as [NSView] { addSubview(v) }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(title.stringValue)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func apply(tones: CommandBarTones) {
        for b in [settings, dismiss] { b.set(fill: CommandBarView.ink(tones.noticeButtonFill), outline: CommandBarView.ink(tones.noticeButtonOutline)) }
    }

    private static let lead = "Learn more about your data on Cra "

    func debugPress(_ name: String) -> Bool {
        switch name {
        case "settings": return settings.accessibilityPerformPress()
        case "dismiss": return dismiss.accessibilityPerformPress()
        case "learnMore": return link.accessibilityPerformPress()
        default: return false
        }
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        icon.frame = NSRect(x: 24 - 8, y: (h - 16) / 2, width: 16, height: 16)
        let dw: CGFloat = 71, sw: CGFloat = 130.5, bh: CGFloat = 37
        dismiss.frame = NSRect(x: bounds.width - 10 - dw, y: (h - bh) / 2, width: dw, height: bh)
        settings.frame = NSRect(x: dismiss.frame.minX - 10 - sw, y: (h - bh) / 2, width: sw, height: bh)
        let x: CGFloat = 46.5 - SidebarText.inset
        let maxW = max(0, settings.frame.minX - 12 - x)
        let th = title.intrinsicContentSize.height, sh = subtitle.intrinsicContentSize.height
        let top = (h - th - sh - 1) / 2
        title.frame = NSRect(x: x, y: top, width: maxW, height: th)
        subtitle.frame = NSRect(x: x, y: top + th + 1, width: maxW, height: sh)
        // The click target over "here".
        let font = NSFont.systemFont(ofSize: 12)
        let lead = ceil((Self.lead as NSString).size(withAttributes: [.font: font]).width)
        let here = ceil(("here" as NSString).size(withAttributes: [.font: font]).width)
        link.frame = NSRect(x: x + SidebarText.inset + lead - 1, y: subtitle.frame.minY, width: here + 2, height: sh)
    }
}

/// The click target over the subtitle's "here": it opens Cra's privacy page.
private final class NoticeLinkLabel: NSView {
    var onClick: () -> Void = {}

    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick() }
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .link }
    override func accessibilityLabel() -> String? { "here" }
    override func accessibilityPerformPress() -> Bool {
        onClick()
        return true
    }
}

/// The banner's buttons: the space's focus colour over black, a 1 pt outline, 5 pt corners, 13 pt white.
private final class NoticeButton: NSView {
    var onClick: () -> Void = {}
    private let label = NSTextField.sidebarLabel(size: 13, weight: .medium)

    init(title: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        label.stringValue = title
        label.textColor = NSColor(srgbRed: 235 / 255, green: 235 / 255, blue: 239 / 255, alpha: 1)
        label.alignment = .center
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    func set(fill: NSColor, outline: NSColor) {
        layer?.backgroundColor = fill.cgColor
        layer?.borderColor = outline.cgColor
    }

    override func layout() {
        super.layout()
        let h = label.intrinsicContentSize.height
        label.frame = NSRect(x: 0, y: (bounds.height - h) / 2, width: bounds.width, height: h)
    }

    override var isFlipped: Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick() }
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { label.stringValue }
    override func accessibilityPerformPress() -> Bool {
        onClick()
        return true
    }
}

/// The command bar's rows, top down, clipped to the ones in view (#805).
private final class CommandBarList: NSView {
    override var isFlipped: Bool { true }
}
