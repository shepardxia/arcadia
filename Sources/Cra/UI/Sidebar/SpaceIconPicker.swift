import AppKit
import SwiftUI

/// The space icon picker: Emoji, Icon (every SF Symbol, Arc's 56 first), and Image (a PNG or SVG with a live
/// Closed/Open dock preview). Opens in an `NSPopover` anchored to the icon; when `palette` is supplied (Change
/// Space Icon…), it uses a slightly roomier 288 × 272 pt popover (`spaceSize`) and paints the Image studio stage in
/// the window's active space palette. Wider than that only when translated tabs or a footer need more room
/// (`IconPickerWidth`).
struct SpaceIconPicker: View {
    let current: String
    let currentSymbol: String?
    var currentImage: Data? = nil
    /// The Image tab (the user's own picture, not in Arc). A folder's picker has Arc's two tabs.
    var showsImage: Bool = true
    let onPick: (String) -> Void
    let onPickSymbol: (String) -> Void
    var onPickImage: (Data) -> Void = { _ in }
    /// Called around the modal `NSOpenPanel` so a transient `NSPopover` can hold itself open while choosing a file.
    var onChoosingImage: ((Bool) -> Void)? = nil
    let onRemove: () -> Void
    /// Return in the Icon tab's search, after its pick: the user is done, where a click may be one of several tries.
    var onReturn: () -> Void = {}
    /// False when the space currently has no icon, dimming the Remove button.
    var canRemove: Bool = true
    /// When set (Change Space Icon…), uses `spaceSize` and paints the Image preview stage in the window's currently
    /// active space palette so the preview harmonizes with the sidebar beneath the popover.
    var palette: SpacePalette? = nil
    /// Settings ▸ Design ▸ Pages ▸ Normalize space icon sizes: reflected in the Image studio's dock preview.
    var normalizeImageSize: Bool = false
    /// The Icon tab's grid before anything is typed, and what draws a cell that isn't an SF Symbol: a folder's opens on
    /// Arc's folder glyphs (FolderIconPick.pickerSuggestions), as Arc's folder picker does.
    var symbolSuggestions: [String] = SpaceSymbolGrid.symbols
    var symbolArtwork: (String) -> (image: NSImage, title: String)? = { _ in nil }
    /// More folder icons' Apple Intelligence row over the Icon tab's grid, for a folder or a group
    /// (FolderIconSuggestionService).
    var suggested: FolderIconSuggestions? = nil
    /// Under both tabs: a folder's Inside Folder | Replace Folder (More folder icons).
    var footer: AnyView? = nil
    /// The width the footer's control needs.
    var footerWidth: CGFloat = 0
    /// Whether the Image tab shows the picture as the dock does, Closed and Open: only a space's icon has those two. A
    /// tab's, a group's or a split's shows once, as it is.
    var showsDockStates: Bool = true

    /// Compact popover size (tabs, folders, splits, dialogs).
    static let size = NSSize(width: 272, height: 272)
    /// Space icon popover size (Change Space Icon…): 8 × 32 pt cells + 16 pt margins, Arc's 272 pt height.
    static let spaceSize = NSSize(width: 288, height: 272)
    /// The picker's height with a footer under it.
    static let footerHeight: CGFloat = 40

    private static let trashGap: CGFloat = 8
    private static let removeSize: CGFloat = 28

    /// The picker's size, for the popover it opens in. Wider than `size` / `spaceSize` only for tabs or a footer that
    /// need it (`IconPickerWidth`).
    var size: NSSize {
        Self.preferredSize(showsImage: showsImage, isSpace: isSpace, footerWidth: footerWidth, hasFooter: footer != nil)
    }

    static func preferredSize(showsImage: Bool = true, isSpace: Bool = false, footerWidth: CGFloat = 0, hasFooter: Bool = false) -> NSSize {
        let base = isSpace ? spaceSize : size
        let width = max(isSpace ? spaceSize.width : 0,
                        IconPickerWidth.fitting(header: tabsWidth(showsImage: showsImage) + trashGap + removeSize,
                                                footer: footerWidth))
        return NSSize(width: width, height: base.height + (hasFooter ? footerHeight : 0))
    }

    private static func tabTitles(showsImage: Bool) -> [String] {
        [L10n.tr("Emoji"), L10n.tr("Icon")] + (showsImage ? [L10n.tr("Image")] : [])
    }

    private static func tabsWidth(showsImage: Bool) -> CGFloat {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        return IconPickerWidth.tabs(labels: tabTitles(showsImage: showsImage).map { ($0 as NSString).size(withAttributes: [.font: font]).width },
                                    standard: showsImage ? 160 : 108)
    }

    @State private var tab = 0
    @State private var query = ""
    @State private var symbolQuery = ""
    /// The emoji whose skin tones are open under it.
    @State private var tonesOf: EmojiCatalog.Entry?
    /// What was picked here, highlighted instead of the icon it opened with: a space's picker stays open after a pick (#2320).
    @State private var picked: SpaceIcon?

    private var isSpace: Bool { palette != nil }
    private var cellPitch: CGFloat { isSpace ? 32 : 31 }
    private var gridInset: CGFloat { isSpace ? 16 : 12 }
    private var barInset: CGFloat { isSpace ? 14 : 11 }
    private var width: CGFloat { size.width }
    private var columnCount: Int {
        isSpace ? max(8, Int((width - 2 * gridInset) / cellPitch)) : IconPickerWidth.columns(in: width)
    }
    private var columns: [GridItem] { Array(repeating: GridItem(.fixed(cellPitch), spacing: 0), count: columnCount) }

    private var shownEmoji: String { picked.map(\.emoji) ?? current }
    private var shownSymbol: String? { picked.map(\.symbol) ?? currentSymbol }
    private var shownImage: Data? { picked.map(\.image) ?? currentImage }

    private func pick(_ icon: SpaceIcon) {
        picked = icon
        switch icon {
        case .emoji(let emoji): onPick(emoji)
        case .symbol(let name): onPickSymbol(name)
        case .image(let data): onPickImage(data)
        case .none: break
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Self.trashGap) {
                IconPickerTabBar(tab: $tab, showsImage: showsImage, stage: stageShown)
                IconPickerRemoveButton(enabled: canRemove, action: onRemove)
            }
            .padding(.horizontal, barInset)
            .padding(.top, isSpace ? 14 : 12)
            if tab == 0 {
                IconPickerSearchField(text: $query)
                    .padding(.horizontal, barInset)
                    .padding(.top, 10)
                emojiGrid
            } else if tab == 1 {
                SpaceSymbolGrid(current: shownSymbol, query: $symbolQuery,
                                suggestions: symbolSuggestions, artwork: symbolArtwork, suggested: suggested,
                                columnCount: columnCount, cellPitch: cellPitch, gridInset: gridInset, barInset: barInset,
                                onPick: { pick(.symbol($0)) }, onReturn: onReturn)
            } else {
                SpaceImageTab(current: shownImage, palette: palette,
                              normalizeSize: normalizeImageSize, showsDockStates: showsDockStates, inset: barInset,
                              onPick: { pick(.image($0)) }, onChoosing: onChoosingImage)
            }
            if let footer {
                Rectangle().fill(Color.primary.opacity(0.10)).frame(height: 0.5)
                footer.frame(height: Self.footerHeight - 1)
            }
        }
        .frame(width: size.width, height: size.height)
        .background(IconPickerEscapeWatch(searchText: tab == 0 ? query : tab == 1 ? symbolQuery : "", clearSearch: {
            query = ""
            symbolQuery = ""
        }, showsTones: tonesOf != nil, closeTones: { tonesOf = nil }))
        .onAppear { tab = currentImage != nil ? 2 : (currentSymbol == nil ? 0 : 1) }
        .onChange(of: tab) { tonesOf = nil }
        .onChange(of: picked, initial: true) { Self.chosenShown = shownSymbol ?? (shownEmoji.isEmpty ? "none" : shownEmoji) }
    }

    /// What the Image tab shows: the drop pad, a space's picture Closed and Open, or another's once.
    private var stageShown: String { tab != 2 ? "none" : shownImage == nil ? "drop" : showsDockStates ? "closed and open" : "picture" }

    /// `cra://debug?spaceIconPick=`: the icon highlighted in the open picker, or "closed", and a click on one in its grid.
    static var chosenReadout: String { IconPickerEscapeView.shownWindow == nil ? "closed" : chosenShown }
    private static var chosenShown = "none"
    static func debugPick(_ name: String) {
        if EmojiCatalog.all.contains(where: { $0.emoji == name }) { debugClick?(name) } else { SpaceSymbolGrid.debugClick?(name) }
    }

    /// `cra://debug?emojiPicker=`: what the Emoji tab's grid shows for what is typed, nil when no picker is on screen.
    /// As SpaceSymbolGrid.readout, the open window decides: a popover's onDisappear comes late.
    static var emojiReadout: String? { IconPickerEscapeView.shownWindow == nil ? nil : emojiShown }
    private static var emojiShown: String?

    /// `cra://debug?emojiTones=`: the skin tones open over the picker, and a click on an emoji in the strip or the grid.
    static var tonesReadout: String {
        IconPickerEscapeView.shownWindow == nil ? "closed" : tonesShown.isEmpty ? "none" : tonesShown.joined(separator: ",")
    }
    private static var tonesShown: [String] = []
    private(set) static var debugClick: ((String) -> Void)?

    private func click(_ emoji: String) {
        if tonesOf?.tones.contains(emoji) == true { return pickTone(emoji) }
        if let entry = EmojiCatalog.all.first(where: { $0.emoji == emoji }) { click(entry) }
    }

    /// Arc's: an emoji that comes in skin tones opens them, any other is picked.
    private func click(_ e: EmojiCatalog.Entry) {
        if e.hasTones { tonesOf = e } else { pick(.emoji(e.emoji)) }
    }

    private func pickTone(_ emoji: String) {
        tonesOf = nil
        pick(.emoji(emoji))
    }

    private var emojiGrid: some View {
        let found = query.isEmpty ? [] : EmojiCatalog.search(query)
        return VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 0) {
                        if query.isEmpty {
                            // One run across the categories, as in Arc (its 🐦 opens in the second column).
                            ForEach(EmojiCatalog.all, id: \.self) { e in cell(e).id(e.emoji) }
                        } else {
                            ForEach(found, id: \.self) { e in cell(e) }
                        }
                    }
                    .padding(.horizontal, gridInset)
                    .padding(.top, 6)
                    .padding(.bottom, 6)
                }
                .padding(.top, 4)
                .overlay {
                    if !query.isEmpty, found.isEmpty {
                        Text(L10n.tr("No Emoji")).font(.system(size: Design.TypeSize.body)).foregroundStyle(Color.primary.opacity(0.45))
                    }
                }
                .onAppear {
                    proxy.scrollTo(rowAnchor(shownEmoji), anchor: .top)
                    Self.debugClick = { click($0) }
                }
                .onChange(of: tonesOf, initial: true) { _, entry in Self.tonesShown = entry?.tones ?? [] }
                .onChange(of: query, initial: true) { _, query in
                    tonesOf = nil
                    Self.emojiShown = "search=\(query) count=\(found.count) first=\(found.first?.emoji ?? "none")"
                }
                Rectangle().fill(Color.primary.opacity(0.10)).frame(height: 0.5).padding(.horizontal, barInset)
                EmojiCategoryBar(inset: gridInset) { category in
                    query = ""
                    proxy.scrollTo(category.entries.first?.emoji, anchor: .top)
                }
            }
        }
    }

    private func cell(_ e: EmojiCatalog.Entry) -> some View {
        EmojiGridCell(emoji: e.emoji, help: e.name, width: cellPitch, height: cellPitch, tile: cellPitch - 3,
                      isCurrent: e.isShown(by: shownEmoji)) { click(e) }
            // Only the clicked cell carries a popover, not every one of the grid's.
            .overlay {
                if tonesOf == e {
                    Color.clear.allowsHitTesting(false)
                        .popover(isPresented: Binding { tonesOf == e } set: { if !$0, tonesOf == e { tonesOf = nil } }, arrowEdge: .bottom) {
                            EmojiToneStrip(tones: e.tones, current: shownEmoji, onPick: pickTone)
                        }
                }
            }
    }

    /// The grid opens with the current emoji's row at the top; `columnCount` wide, so that is the first emoji of its row.
    private func rowAnchor(_ emoji: String) -> String? {
        guard let i = EmojiCatalog.all.firstIndex(where: { $0.isShown(by: emoji) }) else { return nil }
        return EmojiCatalog.all[i - i % columnCount].emoji
    }
}

/// Custom sliding capsule tab bar (`Emoji` · `Icon` · `Image`) matching `SpaceStyleEditor`'s ink hierarchy instead of
/// a system-blue segmented control.
private struct IconPickerTabBar: View {
    @Binding var tab: Int
    let showsImage: Bool
    /// For `IconPickerEscapeView.stageReadout`.
    let stage: String
    private let ink = Color.primary
    @Namespace private var ns
    @State private var hovered: Int?

    private var tabs: [(Int, String)] {
        showsImage
            ? [(0, L10n.tr("Emoji")), (1, L10n.tr("Icon")), (2, L10n.tr("Image"))]
            : [(0, L10n.tr("Emoji")), (1, L10n.tr("Icon"))]
    }

    var body: some View {
        IconPickerTabLayout(spacing: 2) {
            ForEach(tabs, id: \.0) { id, label in
                let selected = tab == id
                let hot = hovered == id
                Text(label)
                    .lineLimit(1)
                    .font(.system(size: Design.TypeSize.tooltip, weight: selected ? .semibold : .medium))
                    .foregroundStyle(ink.opacity(selected ? 0.94 : hot ? 0.80 : 0.54))
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background {
                        if selected {
                            Capsule()
                                .fill(ink.opacity(0.15))
                                .overlay(Capsule().strokeBorder(ink.opacity(0.10), lineWidth: 0.5))
                                .matchedGeometryEffect(id: "tabPill", in: ns)
                        } else if hot {
                            Capsule().fill(ink.opacity(0.06))
                        }
                    }
                    .contentShape(Capsule())
                    .onHover { inside in hovered = inside ? id : (hovered == id ? nil : hovered) }
                    .onTapGesture {
                        if ReduceMotion.isOn {
                            tab = id
                        } else {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) { tab = id }
                        }
                    }
                    .editorPointer(.link)
                    .accessibilityElement()
                    .accessibilityLabel(label)
                    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { tab = id }
            }
        }
        .padding(3)
        .frame(height: 28)
        .background(Capsule().fill(ink.opacity(0.07)))
        .background(IconPickerTabsMarker(count: tabs.count, stage: stage) { tab = $0 })
        .animation(ReduceMotion.isOn ? nil : .easeOut(duration: Design.Motion.hover), value: hovered)
    }
}

/// The tabs side by side in the bar, each as wide as `IconPickerWidth.segments` gives it.
private struct IconPickerTabLayout: Layout {
    var spacing: CGFloat = 2

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let idealWidth = sizes.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(0, subviews.count - 1))
        let maxHeight = sizes.map(\.height).max() ?? 0
        return CGSize(width: proposal.width ?? idealWidth, height: proposal.height ?? maxHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let widths = IconPickerWidth.segments(ideals: subviews.map { $0.sizeThatFits(.unspecified).width }, total: bounds.width, gap: spacing)
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths) {
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }
}

/// Where the tab bar is, for `IconPickerEscapeView`'s readouts: SwiftUI draws the capsules, so there is no view of theirs to find.
private struct IconPickerTabsMarker: NSViewRepresentable {
    let count: Int
    let stage: String
    let pick: (Int) -> Void

    func makeNSView(context: Context) -> IconPickerTabsMarkerView { IconPickerTabsMarkerView() }

    func updateNSView(_ view: IconPickerTabsMarkerView, context: Context) {
        view.count = count
        view.stage = stage
        view.pick = pick
    }
}

final class IconPickerTabsMarkerView: NSView {
    var count = 0
    var stage = ""
    var pick: (Int) -> Void = { _ in }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Quiet rounded remove tile beside the tab bar, dimmed when the space has no icon to remove.
private struct IconPickerRemoveButton: View {
    let enabled: Bool
    let action: () -> Void
    private let ink = Color.primary
    @State private var hovered = false

    var body: some View {
        let hot = enabled && hovered
        Image(systemName: "trash")
            .font(.system(size: Design.TypeSize.tooltip, weight: .medium))
            .foregroundStyle(ink.opacity(enabled ? (hot ? 0.92 : 0.56) : 0.22))
            .frame(width: 28, height: 28)
            .background(
                RoundedRectangle(cornerRadius: Design.Radius.dialogButton, style: .continuous)
                    .fill(ink.opacity(enabled ? (hot ? 0.14 : 0.07) : 0.04))
            )
            .contentShape(RoundedRectangle(cornerRadius: Design.Radius.dialogButton, style: .continuous))
            .animation(ReduceMotion.isOn ? nil : .easeOut(duration: Design.Motion.hover), value: hot)
            .onHover { hovered = $0 }
            .onTapGesture { if enabled { action() } }
            .editorPointer(enabled ? .link : nil)
            .help(L10n.tr("Remove Icon"))
            .accessibilityElement()
            .accessibilityLabel(L10n.tr("Remove Icon"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if enabled { action() } }
    }
}

/// A single emoji cell in the grid or skin-tone strip. Kept lightweight (no per-cell Environment or pointer-style
/// tracking bridges) so opening the picker over 1,800+ catalog entries stays free of main-thread stalls.
private struct EmojiGridCell: View {
    let emoji: String
    var help: String? = nil
    let width: CGFloat
    let height: CGFloat
    let tile: CGFloat
    let isCurrent: Bool
    let pick: () -> Void
    @State private var hovered = false

    var body: some View {
        Text(emoji)
            .font(.system(size: 20))
            .frame(width: width, height: height)
            .background(
                RoundedRectangle(cornerRadius: Design.Radius.glyphButton, style: .continuous)
                    .fill(Color.primary.opacity(isCurrent ? 0.17 : hovered ? 0.09 : 0))
                    .frame(width: tile, height: tile)
            )
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .onTapGesture(perform: pick)
            .help(help ?? "")
    }
}

/// An emoji's skin tones, the default first, in a popover under it. Arc's, measured in #2320's picture against its 272 pt
/// picker: 198 × 37 pt, six cells on a 32 pt pitch, the grid's emoji and hover tile.
private struct EmojiToneStrip: View {
    let tones: [String]
    let current: String
    let onPick: (String) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(tones, id: \.self) { tone in
                EmojiGridCell(emoji: tone, width: 32, height: 37, tile: 28, isCurrent: tone == current) { onPick(tone) }
            }
        }
        .padding(.horizontal, 3)
        .fixedSize()
    }
}

/// Emoji category bar at the foot of the Emoji tab with subtle hover pills.
private struct EmojiCategoryBar: View {
    let inset: CGFloat
    let onSelect: (EmojiCatalog.Category) -> Void
    private let ink = Color.primary
    @State private var hovered: String?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(EmojiCatalog.categories) { c in
                let hot = hovered == c.id
                let title = categoryTitle(c.id)
                Image(systemName: c.symbol)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(ink.opacity(hot ? 0.90 : 0.48))
                    .frame(maxWidth: .infinity)
                    .frame(height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(ink.opacity(hot ? 0.10 : 0))
                            .padding(.horizontal, 2)
                            .padding(.vertical, 2)
                    )
                    .contentShape(Rectangle())
                    .onHover { inside in hovered = inside ? c.id : (hovered == c.id ? nil : hovered) }
                    .onTapGesture { onSelect(c) }
                    .editorPointer(.link)
                    .help(title)
                    .accessibilityElement()
                    .accessibilityLabel(title)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { onSelect(c) }
            }
        }
        .padding(.horizontal, inset - 2)
        .padding(.vertical, 4)
        .animation(ReduceMotion.isOn ? nil : .easeOut(duration: Design.Motion.hover), value: hovered)
    }

    private func categoryTitle(_ id: String) -> String {
        switch id {
        case "smileys": L10n.tr("Smileys")
        case "nature": L10n.tr("Nature")
        case "food": L10n.tr("Food")
        case "activities": L10n.tr("Activities")
        case "travel": L10n.tr("Travel")
        case "objects": L10n.tr("Objects")
        case "symbols": L10n.tr("Symbols")
        case "flags": L10n.tr("Flags")
        default: id.capitalized
        }
    }
}

/// Esc closes the icon picker it sits in, as Arc's does (IconPickerEscape): a space's, a split's, a tab's or a folder's.
struct IconPickerEscapeWatch: NSViewRepresentable {
    /// What the search field shows: "" on the Image tab, which has none.
    var searchText = ""
    /// No default: with one, a trailing closure meant for it went to `closeTones`, and Esc left a folder's search as it was.
    var clearSearch: () -> Void
    var showsTones = false
    var closeTones: () -> Void = {}

    func makeNSView(context: Context) -> IconPickerEscapeView { IconPickerEscapeView() }

    func updateNSView(_ view: IconPickerEscapeView, context: Context) {
        view.searchText = searchText
        view.clearSearch = clearSearch
        view.showsTones = showsTones
        view.closeTones = closeTones
    }
}

/// NSPopover makes its own window key only when the window it hangs from can't become key (AppKit's
/// showRelativeToRect:ofView:preferredEdge:, read on macOS 26). A browser window can, so it stays key under the picker
/// and Esc is that window's press: it never reached the popover's window, whose cancelOperation: is what closes a
/// popover on Esc. While this view is in a picker's window it sees the app's key presses first, and takes an Esc pressed
/// there or in a window the picker hangs from.
final class IconPickerEscapeView: NSView {
    var searchText = ""
    var clearSearch: () -> Void = {}
    var showsTones = false
    var closeTones: () -> Void = {}
    private var monitor: Any?
    /// Every picker made: the one whose window is on screen is open (`cra://debug?iconPicker=`).
    private static let all = NSHashTable<IconPickerEscapeView>.weakObjects()

    override init(frame: NSRect) {
        super.init(frame: frame)
        Self.all.add(self)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handle(event)
        }
    }

    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard let picker = window, picker.isVisible, let pressedIn = event.window,
              sequence(first: picker, next: { $0.parent }).contains(where: { $0 === pressedIn }) else { return event }
        let hasMarkedText = (pressedIn.firstResponder as? NSTextInputClient)?.hasMarkedText() == true
        guard let outcome = IconPickerEscape.outcome(keyCode: event.keyCode, modifiers: event.modifierFlags.rawValue,
                                                     isRepeat: event.isARepeat, searchText: searchText,
                                                     hasMarkedText: hasMarkedText, showsTones: showsTones) else { return event }
        let place = pressedIn === picker ? "in the picker" : "in the window under it"
        switch outcome {
        case .close:
            CraLog.note("icon picker escape \(place): closes it")
            // The popover's window closes its popover (performClose:) on cancelOperation:, as a transient one does on Esc.
            picker.cancelOperation(nil)
        case .clearSearch:
            CraLog.note("icon picker escape \(place): clears the search")
            clearSearch()
        case .closeTones:
            CraLog.note("icon picker escape \(place): closes the skin tones")
            closeTones()
        }
        return nil
    }

    /// `cra://debug?iconPicker=`: "shown search=<text>" while a picker is on screen, else "closed".
    static var readout: String {
        guard let open = shownPicker else { return "closed" }
        return "shown search=\(open.searchText)"
    }

    /// `cra://debug?iconPickerSize=`: the open popover's content size, the picker's in it, and the first and last point
    /// across that Emoji | Icon | Image takes.
    static var sizeReadout: String {
        guard let open = shownPicker else { return "closed" }
        func size(_ view: NSView) -> String { "\(Int(view.bounds.width.rounded()))x\(Int(view.bounds.height.rounded()))" }
        guard let (content, tabs) = parts(of: open) else { return "no tabs" }
        let across = tabs.convert(tabs.bounds, to: open)
        return "popover=\(size(content)) picker=\(size(open)) tabs=\(Int(across.minX.rounded()))-\(Int(across.maxX.rounded()))"
    }

    /// `cra://debug?iconPickerKeys=`: whether the open picker's search field has the keyboard, so letters land in it (#3049).
    static var searchHasKeys: Bool { ((shownWindow?.firstResponder as? NSTextView)?.isFieldEditor) == true }

    /// `cra://debug?iconPickerStage=`: what the open picker's Image tab shows (SpaceIconPicker.stageShown).
    static var stageReadout: String { shownPicker.flatMap(parts(of:))?.tabs.stage ?? "closed" }

    /// `cra://debug?iconPickerTab=<n>`: the nth of Emoji | Icon | Image, as picked there.
    static func pickTab(_ n: Int) -> Bool {
        guard let tabs = shownPicker.flatMap(parts(of:))?.tabs, (0..<tabs.count).contains(n) else { return false }
        tabs.pick(n)
        return true
    }

    private static var shownPicker: IconPickerEscapeView? { all.allObjects.first { $0.window?.isVisible == true } }

    private static func parts(of open: IconPickerEscapeView) -> (content: NSView, tabs: IconPickerTabsMarkerView)? {
        func tabs(under view: NSView) -> IconPickerTabsMarkerView? {
            (view as? IconPickerTabsMarkerView) ?? view.subviews.lazy.compactMap { tabs(under: $0) }.first
        }
        guard let content = sequence(first: open as NSView, next: \.superview).first(where: { $0.nextResponder is NSViewController }),
              let tabs = tabs(under: content) else { return nil }
        return (content, tabs)
    }

    /// The open picker's window: `cra://debug?key=…&target=iconPicker` types into its search field.
    static var shownWindow: NSWindow? { all.allObjects.lazy.compactMap(\.window).first { $0.isVisible } }
}

/// The Emoji and Icon tabs' search field, in `SpaceStyleEditor`'s `HexField` ink (no heavy blue ring). It takes the keyboard
/// as its tab is shown (IconPickerTextField).
struct IconPickerSearchField: View {
    @Binding var text: String
    var onSubmit: () -> Void = {}
    @State private var focused = false
    private let ink = Color.primary

    var body: some View {
        let active = focused
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: Design.TypeSize.tooltip, weight: .medium))
                .foregroundStyle(ink.opacity(active ? 0.72 : 0.44))
            IconPickerSearchText(text: $text, focused: $focused, onSubmit: onSubmit)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: Design.TypeSize.tooltip))
                        .foregroundStyle(ink.opacity(0.45))
                }
                .buttonStyle(.plain)
                .editorPointer(.link)
                .accessibilityLabel(L10n.lookup(L10n.key("Clear search"), english: L10n.tr("Clear")))
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(ink.opacity(active ? 0.11 : 0.07)))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(ink.opacity(active ? 0.26 : 0.07), lineWidth: 1)
        )
        .animation(ReduceMotion.isOn ? nil : .easeOut(duration: Design.Motion.hover), value: active)
    }
}

private struct IconPickerSearchText: NSViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    let onSubmit: () -> Void

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: IconPickerSearchText
        init(_ parent: IconPickerSearchText) { self.parent = parent }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField, parent.text != field.stringValue else { return }
            parent.text = field.stringValue
        }

        func controlTextDidEndEditing(_ note: Notification) { parent.focused = false }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            parent.onSubmit()
            return true
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> IconPickerTextField {
        let field = IconPickerTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: Design.TypeSize.body)
        field.textColor = .labelColor
        field.placeholderString = L10n.tr("Search")
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.stringValue = text
        field.delegate = context.coordinator
        field.onFocus = { [weak coordinator = context.coordinator] in coordinator?.parent.focused = true }
        return field
    }

    func updateNSView(_ field: IconPickerTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }
}

/// AppKit's own field, not SwiftUI's with a FocusState: switching from Emoji to Icon swaps one field for another, and the
/// flag, still on from the first, moved nothing. Letters typed on the Icon tab went nowhere until its field was clicked, so
/// its search was easy to miss (#3049). Setting the flag again later, or a flag per field, only worked some of the time.
final class IconPickerTextField: NSTextField {
    var onFocus: () -> Void = {}

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Next turn: SwiftUI takes the other tab's field out in this one.
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeFirstResponder(self)
        }
    }

    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took { onFocus() }
        return took
    }
}

/// Arc's seven rows of eight icons, on the same 31 pt pitch as the emoji grid.
struct SpaceSymbolGrid: View {
    let current: String?
    @Binding var query: String
    /// The grid before anything is typed. Search results are always SF Symbols.
    let suggestions: [String]
    /// What draws a suggestion that isn't an SF Symbol (Arc's folder glyphs), and its name.
    let artwork: (String) -> (image: NSImage, title: String)?
    /// More folder icons' Apple Intelligence row, at the top while nothing is typed (FolderIconSuggestionService).
    let suggested: FolderIconSuggestions?
    var columnCount: Int = 8
    var cellPitch: CGFloat = 31
    var gridInset: CGFloat = 12
    var barInset: CGFloat = 8
    let onPick: (String) -> Void
    let onReturn: () -> Void
    private let ink = Color.primary
    @State private var scope: SFSymbolCatalog.Scope
    @State private var scopeHovered = false
    /// A click on a symbol of the grid on screen (SpaceIconPicker.debugPick).
    fileprivate(set) static var debugClick: ((String) -> Void)?

    static var symbols: [String] { SpaceIcon.pickerSymbols }


    /// `cra://debug?symbolPicker=`: what the grid shows while the Icon tab is on screen, nil when no
    /// picker is. A popover's onDisappear comes late, after its window has closed or even after the
    /// next picker's grid has appeared, so the open window decides, and a grid only clears its own. A grid with More
    /// folder icons' Apple Intelligence row ends in "intelligence=<asking|none|symbols>", read when asked, as the model
    /// answers later.
    static var readout: String? {
        guard IconPickerEscapeView.shownWindow != nil, let shown else { return nil }
        return shown.text + (shown.suggested.map { " intelligence=" + $0.readout } ?? "")
    }
    private static var shown: (grid: UUID, text: String, suggested: FolderIconSuggestions?)?
    @State private var id = UUID()

    private var catalog: SFSymbolCatalog { .mac }

    init(current: String?, query: Binding<String>,
         suggestions: [String] = SpaceSymbolGrid.symbols, artwork: @escaping (String) -> (image: NSImage, title: String)? = { _ in nil },
         suggested: FolderIconSuggestions? = nil, columnCount: Int = 8, cellPitch: CGFloat = 31, gridInset: CGFloat = 12,
         barInset: CGFloat = 8, onPick: @escaping (String) -> Void, onReturn: @escaping () -> Void = {}) {
        self.current = current
        _query = query
        self.suggestions = suggestions
        self.artwork = artwork
        self.suggested = suggested
        self.columnCount = columnCount
        self.cellPitch = cellPitch
        self.gridInset = gridInset
        self.barInset = barInset
        self.onPick = onPick
        self.onReturn = onReturn
        // Set here, not in onAppear: a scope set after the first frame counts as a change, and a
        // change scrolls the grid to the top, away from the current symbol.
        _scope = State(initialValue: SFSymbolCatalog.mac.openingScope(current: current, suggestions: suggestions))
    }

    var body: some View {
        let results = catalog.pickerResults(query: query, scope: scope, suggestions: suggestions)
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                // Return picks the first match of a search.
                IconPickerSearchField(text: $query) {
                    guard let pick = catalog.returnPick(query: query, scope: scope, suggestions: suggestions) else { return }
                    onPick(pick)
                    onReturn()
                }
                scopeMenu
            }
            .padding(.horizontal, barInset)
            .padding(.top, 10)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(cellPitch), spacing: 0), count: columnCount), spacing: 0) {
                        if let row = suggestedRow {
                            Section {
                                // Ids of their own, so scrolling to the current symbol finds its cell in the grid.
                                ForEach(Array(row.enumerated()), id: \.offset) { _, name in
                                    SpaceSymbolCell(name: name, artwork: nil, isCurrent: name == current, pitch: cellPitch) { onPick(name) }
                                }
                            } header: {
                                AppleIntelligenceSymbolsHeader(asking: suggested?.state == .asking)
                            } footer: {
                                Rectangle().fill(ink.opacity(0.10)).frame(height: 0.5).padding(.vertical, 6)
                            }
                        }
                        ForEach(results, id: \.self) { name in
                            SpaceSymbolCell(name: name, artwork: artwork(name), isCurrent: name == current, pitch: cellPitch) { onPick(name) }
                        }
                    }
                    .padding(.horizontal, gridInset)
                    .padding(.top, 8)
                    .padding(.bottom, 10)
                }
                // The scroller flashes once as the tab opens, so it shows there is more below the
                // first rows (Victor, 20 Nov 2026, PR #638).
                .scrollIndicatorsFlash(onAppear: true)
                .overlay {
                    if results.isEmpty { Text(L10n.tr("No Symbols")).font(.system(size: Design.TypeSize.body)).foregroundStyle(ink.opacity(0.45)) }
                }
                .onAppear {
                    Self.debugClick = { name in if results.contains(name) { onPick(name) } }
                    if let symbol = FolderIconSuggestion.gridOpensOn(current: current, rowShown: suggestedRow != nil) {
                        proxy.scrollTo(symbol, anchor: .center)
                    }
                }
                .onChange(of: query) { scrollToTop(proxy, of: results) }
                .onChange(of: scope) { scrollToTop(proxy, of: results) }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onChange(of: results, initial: true) {
            Self.shown = (id, "scope=\(scopeName) search=\(query) count=\(results.count) first=\(results.first ?? "none")",
                          searching ? nil : suggested)
        }
        .onDisappear { if Self.shown?.grid == id { Self.shown = nil } }
    }

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    /// The Apple Intelligence row's symbols while nothing is typed: empty while the model thinks, nil with no row.
    private var suggestedRow: [String]? {
        guard !searching, let state = suggested?.state else { return nil }
        switch state {
        case .asking: return []
        case .ready(let symbols): return symbols
        case .none: return nil
        }
    }

    private var scopeMenu: some View {
        Menu {
            Picker(L10n.tr("Symbols"), selection: $scope) {
                Label(L10n.tr("Suggested"), systemImage: "star").tag(SFSymbolCatalog.Scope.suggested)
                Label(L10n.tr("All Symbols"), systemImage: "square.grid.2x2").tag(SFSymbolCatalog.Scope.all)
                Divider()
                ForEach(catalog.categories) { c in
                    Label(c.title, systemImage: c.icon).tag(SFSymbolCatalog.Scope.category(c.id))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Image(systemName: scopeIcon).font(.system(size: 12.5, weight: .medium))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: 28, height: 28)
        .foregroundStyle(ink.opacity(scopeHovered ? 0.90 : 0.56))
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(ink.opacity(scopeHovered ? 0.14 : 0.07))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(ink.opacity(0.07), lineWidth: 1)
                )
        )
        .onHover { scopeHovered = $0 }
        .editorPointer(.link)
        .help(L10n.tr("Symbol Category"))
    }

    private var scopeIcon: String {
        switch scope {
        case .suggested: "star"
        case .all: "square.grid.2x2"
        case .category(let id): catalog.categories.first { $0.id == id }?.icon ?? "square.grid.2x2"
        }
    }

    private var scopeName: String {
        switch scope {
        case .suggested: "suggested"
        case .all: "all"
        case .category(let id): id
        }
    }

    private func scrollToTop(_ proxy: ScrollViewProxy, of results: [String]) {
        if let first = results.first { proxy.scrollTo(first, anchor: .top) }
    }
    @State private var hovered: String?
}

/// The Apple Intelligence row's title, with its sparkles and a spinner while the model thinks (Discussion #915's
/// mockup). Not "Suggested": that is the scope menu's default, with its star, in the same tab.
private struct AppleIntelligenceSymbolsHeader: View {
    let asking: Bool
    private let ink = Color.primary

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "sparkles").font(.system(size: Design.TypeSize.badge, weight: .semibold)).foregroundStyle(.purple)
            Text(L10n.tr("Apple Intelligence")).font(.system(size: Design.TypeSize.caption, weight: .semibold)).foregroundStyle(ink.opacity(0.58))
            if asking { ProgressView().controlSize(.mini) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .frame(height: 22)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(asking ? L10n.tr("Apple Intelligence, loading") : L10n.tr("Apple Intelligence"))
    }
}

/// A cell of the Icon tab's grid. Hover is the cell's own state: in the grid it would rerun the
/// search for every cell the pointer crosses. Kept lightweight so large symbol grids open without stalling.
private struct SpaceSymbolCell: View {
    let name: String
    let artwork: (image: NSImage, title: String)?
    let isCurrent: Bool
    let pitch: CGFloat
    let pick: () -> Void
    @State private var hovered = false

    var body: some View {
        let tile = pitch - 3
        glyph
            .foregroundStyle(Color.primary.opacity(isCurrent || hovered ? 0.94 : 0.78))
            .frame(width: pitch, height: pitch)
            .background(
                RoundedRectangle(cornerRadius: Design.Radius.glyphButton, style: .continuous)
                    .fill(Color.primary.opacity(isCurrent ? 0.17 : hovered ? 0.09 : 0))
                    .frame(width: tile, height: tile)
            )
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .onTapGesture(perform: pick)
            .help(label)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { pick() }
    }

    /// Arc's name for a glyph of its own ("shapes"), not the SF Symbol it is stored under.
    private var label: String { artwork?.title ?? ArcSpaceIcon.ionicon(forSymbol: name) ?? name }

    @ViewBuilder private var glyph: some View {
        if let artwork {
            // Arc's folder glyphs, at the size Arc's folder picker drew them.
            Image(nsImage: artwork.image).resizable().scaledToFit().frame(width: 14, height: 14)
        } else {
            SpaceSymbolImage(name: name, size: 13.5, weight: .medium)
        }
    }
}

extension SFSymbolCatalog {
    /// The symbols this Mac can draw. Built the first time the Icon tab opens.
    static let mac = SFSymbolCatalog(platform: .macOS, version: ProcessInfo.processInfo.operatingSystemVersion)
}



/// The Image tab (not in Arc): a PNG or SVG, or any picture, from a file chooser or dropped on the
/// stage. When a picture is set it shows a Closed / Open dock preview on the window's active theme
/// with bare icons (no tile boxes) and a quiet Replace button below.
struct SpaceImageTab: View {
    let current: Data?
    var palette: SpacePalette? = nil
    var normalizeSize: Bool = false
    var showsDockStates: Bool = true
    var inset: CGFloat = 14
    let onPick: (Data) -> Void
    var onChoosing: ((Bool) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var targeted = false
    @State private var stageHovered = false
    @State private var buttonHovered = false
    @State private var failed = false

    private var compact: Bool { palette == nil }
    private var stageInk: Color { palette?.textPrimary ?? .primary }

    var body: some View {
        VStack(spacing: compact ? 10 : 12) {
            if let current {
                previewStage(for: current)
                replaceButton
                if failed {
                    errorCaption
                }
            } else {
                emptyDropPad
                if failed {
                    errorCaption
                }
            }
        }
        .padding(.horizontal, inset)
        .padding(.top, compact ? 12 : 14)
        .padding(.bottom, compact ? 12 : 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(ReduceMotion.isOn ? nil : .easeOut(duration: Design.Motion.hover), value: current != nil)
    }

    /// Closed / Open dock preview on the window's currently active theme.
    private func previewStage(for data: Data) -> some View {
        let iconPoints: CGFloat = compact ? 24 : 26
        return ZStack {
            if let palette {
                SpaceBackground(palette: palette)
            } else {
                Color.primary.opacity(0.05)
            }
            if showsDockStates {
                HStack(spacing: 0) {
                    dockPreviewSide(data: data, open: false, points: iconPoints)
                    Rectangle()
                        .fill(stageInk.opacity(0.12))
                        .frame(width: 0.5, height: 56)
                    dockPreviewSide(data: data, open: true, points: iconPoints)
                }
            } else if let image = SpaceIconImage.picture(data, points: 64) {
                Image(nsImage: image).foregroundStyle(stageInk)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: Design.Radius.tile, style: .continuous))
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: Design.Radius.tile, style: .continuous)
                    .fill(.ultraThinMaterial.opacity(0.85))
                    .overlay(
                        Label(L10n.tr("Drop to replace"), systemImage: "arrow.down.circle.fill")
                            .font(.system(size: Design.TypeSize.tooltip, weight: .medium))
                            .foregroundStyle(.primary)
                    )
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: Design.Radius.tile, style: .continuous)
                .strokeBorder(stageInk.opacity(targeted ? 0.50 : stageHovered ? 0.24 : 0.14),
                              lineWidth: targeted ? 1.5 : 0.75)
        )
        .scaleEffect(targeted ? 1.015 : 1)
        .contentShape(RoundedRectangle(cornerRadius: Design.Radius.tile, style: .continuous))
        .animation(ReduceMotion.isOn ? nil : .easeOut(duration: Design.Motion.hover), value: stageHovered)
        .animation(ReduceMotion.isOn ? nil : .easeOut(duration: Design.Motion.hover), value: targeted)
        .onHover { stageHovered = $0 }
        .onTapGesture(perform: chooseImage)
        .onDrop(of: [.fileURL], isTargeted: $targeted, perform: handleDrop)
        .editorPointer(.link)
        .help(L10n.tr("Click or drop a PNG or SVG to replace"))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L10n.tr("Image preview. Click to replace."))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { chooseImage() }
    }

    /// Bare dock icon floating on the active theme (no tile box), matching `SpaceCellView.refreshInk`.
    private func dockPreviewSide(data: Data, open: Bool, points: CGFloat) -> some View {
        let dark = palette?.isDark ?? (colorScheme == .dark)
        let inkNS: NSColor = palette != nil ? NSColor(stageInk) : .labelColor
        return VStack(spacing: 12) {
            if let image = SpaceIconImage.picture(data, points: points, open: open, ink: inkNS, dark: dark,
                                                  normalized: normalizeSize) {
                Image(nsImage: image)
                    .foregroundStyle(stageInk)
                    .opacity(open ? 1 : 0.45)
                    .frame(width: 32, height: 32)
            }
            Text(open ? L10n.lookup(L10n.key("Open state"), english: "Open") : L10n.tr("Closed"))
                .font(.system(size: 10.5, weight: open ? .semibold : .medium))
                .foregroundStyle(stageInk.opacity(open ? 0.86 : 0.54))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Quiet custom pill button below the preview stage, keeping the preview uncluttered.
    private var replaceButton: some View {
        HStack(spacing: 5) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: Design.TypeSize.caption, weight: .medium))
            Text(L10n.tr("Choose Another…"))
                .font(.system(size: Design.TypeSize.tooltip, weight: .medium))
        }
        .foregroundStyle(Color.primary.opacity(buttonHovered ? 0.92 : 0.72))
        .frame(maxWidth: .infinity)
        .frame(height: 30)
        .background(
            Capsule()
                .fill(Color.primary.opacity(buttonHovered ? 0.14 : 0.08))
                .overlay(Capsule().strokeBorder(Color.primary.opacity(buttonHovered ? 0.14 : 0.07), lineWidth: 0.5))
        )
        .contentShape(Capsule())
        .animation(ReduceMotion.isOn ? nil : .easeOut(duration: Design.Motion.hover), value: buttonHovered)
        .onHover { buttonHovered = $0 }
        .onTapGesture(perform: chooseImage)
        .editorPointer(.link)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L10n.tr("Choose Another Image"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { chooseImage() }
    }

    /// Dotted drop pad echoing `SpaceStyleEditor`'s `ColorPad` when no picture is chosen yet.
    private var emptyDropPad: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Design.Radius.tile, style: .continuous)
                .fill(Color.primary.opacity(targeted ? 0.12 : stageHovered ? 0.08 : 0.04))
            DottedPadTexture(ink: .primary, opacity: 0.11)
                .clipShape(RoundedRectangle(cornerRadius: Design.Radius.tile, style: .continuous))
            RoundedRectangle(cornerRadius: Design.Radius.tile, style: .continuous)
                .strokeBorder(Color.primary.opacity(targeted ? 0.65 : stageHovered ? 0.34 : 0.20),
                              style: StrokeStyle(lineWidth: targeted ? 1.5 : 1, dash: [5, 4]))
            VStack(spacing: 8) {
                ZStack {
                    Circle().fill(Color.primary.opacity(stageHovered || targeted ? 0.14 : 0.08))
                    Image(systemName: "photo.badge.plus")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(Color.primary.opacity(stageHovered || targeted ? 0.92 : 0.72))
                }
                .frame(width: 44, height: 44)
                VStack(spacing: 3) {
                    Text(targeted ? L10n.tr("Drop to use as icon") : L10n.tr("Drop a PNG or SVG"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.primary.opacity(0.88))
                    Text(L10n.tr("or click to choose a file"))
                        .font(.system(size: Design.TypeSize.caption))
                        .foregroundStyle(Color.primary.opacity(0.46))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scaleEffect(targeted ? 1.015 : 1)
        .contentShape(RoundedRectangle(cornerRadius: Design.Radius.tile, style: .continuous))
        .animation(ReduceMotion.isOn ? nil : .easeOut(duration: Design.Motion.hover), value: stageHovered)
        .animation(ReduceMotion.isOn ? nil : .easeOut(duration: Design.Motion.hover), value: targeted)
        .onHover { stageHovered = $0 }
        .onTapGesture(perform: chooseImage)
        .onDrop(of: [.fileURL], isTargeted: $targeted, perform: handleDrop)
        .editorPointer(.link)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L10n.tr("Choose or drop an image"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { chooseImage() }
    }

    private var errorCaption: some View {
        Text(L10n.tr("That file isn't a picture Cra can read."))
            .font(.system(size: Design.TypeSize.caption))
            .foregroundStyle(Color.red)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }

    private func chooseImage() {
        failed = false
        onChoosing?(true)
        SpaceIconImage.choose(completion: onPick, onFailure: { failed = true })
        onChoosing?(false)
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            DispatchQueue.main.async {
                guard let url, let data = SpaceIconImage.normalized(from: url) else { failed = true; return }
                failed = false
                onPick(data)
            }
        }
        return true
    }
}

/// Subtle dotted grid echoing `SpaceStyleEditor`'s `ColorPad`.
private struct DottedPadTexture: View {
    let ink: Color
    let opacity: Double

    var body: some View {
        Canvas { ctx, s in
            var p = Path()
            for x in stride(from: 6.0, to: s.width, by: 6) {
                for y in stride(from: 6.0, to: s.height, by: 6) {
                    p.addEllipse(in: CGRect(x: x - 0.5, y: y - 0.5, width: 1, height: 1))
                }
            }
            ctx.fill(p, with: .color(ink.opacity(opacity)))
        }
        .allowsHitTesting(false)
    }
}
