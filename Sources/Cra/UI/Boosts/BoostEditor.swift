import AppKit
import SwiftUI

/// Arc's Boost editor (Arc 1.172.1, captured 7 Nov 2026; docs/screenshots/arc-boost-*.png): a
/// 183 × 588 pt floating panel 10 pt in from the window's right edge and 215 pt down. Header: a grey
/// ✕ (Done), "My Boost ⌄" (Rename this Boost…, Shuffle, Reset all Edits, Delete this Boost, All
/// Boosts…), Undo. Then a 147 pt colour wheel, three 42 × 38 buttons (Invert lightness, Advanced
/// colour controls: Contrast, Brightness, Original Saturation; Reset to original colours), a white
/// card of 20 "Aa" fonts, Size and Case, Zap ⚡ and Code {} (which widens the panel to 480 pt with a
/// CSS / JS switch; under the code, the eyedropper (Show Selector Picker), the hammer (Show
/// Developer Tools) and, for JavaScript, Refresh this Page). Every change shows on the page at once.
@MainActor
final class BoostEditorController {
    static let shared = BoostEditorController()
    private(set) var panel: NSPanel?
    private var model: BoostEditorModel?
    private var dialog: AppDialog?

    /// What the editor does to the page beside it.
    struct PageActions {
        var zap: (Bool) -> Void
        /// A shelf cell under the pointer dims the page (BoostZap).
        var dim: (Bool) -> Void
        var pick: (Bool) -> Void
        var toggleDevTools: () -> Void
        var devToolsOpen: () -> Bool
        var reload: () -> Void
        var showLibrary: () -> Void
    }

    func open(_ boost: Boost, over window: NSWindow, page: PageActions) {
        // Opening the same Boost again (after a drag) isn't closing it.
        close(finished: model?.boost.id != boost.id)
        let m = BoostEditorModel(boost: boost)
        m.page = page
        m.devToolsOpen = page.devToolsOpen()
        m.onClose = { [weak self] in self?.close() }
        m.onWidth = { [weak self] w in self?.resize(width: w) }
        m.onDragPanel = { [weak self] at in self?.dragPanel(at) }
        let p = BoostEditorPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.level = .floating
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isOpaque = false
        p.becomesKeyOnlyIfNeeded = true
        let host = FirstClickHostingView(rootView: BoostEditorView(model: m))
        host.sizingOptions = []
        p.contentView = host
        let f = window.frame
        p.setFrame(NSRect(x: f.maxX - 10 - 183, y: f.maxY - 215 - 588, width: 183, height: 588), display: false)
        window.addChildWindow(p, ordered: .above)
        p.orderFront(nil)
        panel = p
        model = m
        growIn(p, host)
    }

    /// Where the drag that moves the panel started: the pointer on screen and the panel's origin then (#1045).
    private var panelDrag: (pointer: NSPoint, origin: NSPoint)?

    private func dragPanel(_ drag: (from: CGPoint, to: CGPoint)?) {
        guard let panel, let drag else { panelDrag = nil; return }
        func onScreen(_ p: CGPoint) -> NSPoint { NSPoint(x: panel.frame.minX + p.x, y: panel.frame.maxY - p.y) }
        // The gesture's places are in the panel, which the drag moves; with the panel's frame now they are the
        // pointer's places on screen, so the panel follows the pointer without feeding back on itself, and from the
        // press rather than from where the gesture began 2 pt later.
        let pointer = onScreen(drag.to)
        let start = panelDrag ?? (onScreen(drag.from), panel.frame.origin)
        panelDrag = start
        panel.setFrameOrigin(NSPoint(x: start.origin.x + pointer.x - start.pointer.x, y: start.origin.y + pointer.y - start.pointer.y))
    }

    /// cra://debug?boostDrag=x,y: a press at x,y in the panel (points from its top left), dragged 40 right and 30
    /// down in steps, then released, as a real drag would be. Logs how far the panel moved, and where it sits from
    /// the window's top right after the editor is closed and opened again (#1045).
    func debugDrag(x: CGFloat, y: CGFloat) {
        guard let panel, let parent = panel.parent else { return CraLog.note("boost drag: no editor") }
        let before = panel.frame
        let n = panel.windowNumber
        func post(_ type: NSEvent.EventType, _ dx: CGFloat, _ dy: CGFloat) {
            // The pointer's screen position, given in the panel's coordinates as they are now (it moves).
            let screen = NSPoint(x: before.minX + x + dx, y: before.maxY - y - dy)
            let local = NSPoint(x: screen.x - panel.frame.minX, y: screen.y - panel.frame.minY)
            guard let e = NSEvent.mouseEvent(with: type, location: local, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: n, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
            else { return }
            panel.sendEvent(e)
        }
        // A step every 30 ms, as a hand's drag arrives: SwiftUI reads a gesture between turns of the run loop.
        typealias Step = (NSEvent.EventType, CGFloat, CGFloat)
        let down: Step = (.leftMouseDown, 0, 0)
        let drags: [Step] = (1...8).map { (i: Int) -> Step in
            let k = CGFloat(i)
            return (NSEvent.EventType.leftMouseDragged, 5 * k, 3.75 * k)
        }
        let up: Step = (.leftMouseUp, 40, 30)
        let steps = [down] + drags + [up]
        for (i, step) in steps.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03 * Double(i)) { post(step.0, step.1, step.2) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03 * Double(steps.count) + 0.3) { [weak self] in
            let moved = "\(Int((panel.frame.minX - before.minX).rounded())),\(Int((before.maxY - panel.frame.maxY).rounded()))"
            guard let self, let boost = self.model?.boost, let page = self.model?.page else { return CraLog.note("boost drag \(Int(x)),\(Int(y)): moved \(moved)") }
            self.open(boost, over: parent, page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                let f = self?.panel?.frame ?? .zero, w = parent.frame
                CraLog.note("boost drag \(Int(x)),\(Int(y)): moved \(moved) reopened at \(Int(w.maxX - f.maxX)),\(Int(w.maxY - f.maxY))")
            }
        }
    }

    private static var easeOut: CAMediaTimingFunction {
        let (x1, y1, x2, y2) = BoostEditorMotion.easeOut
        return CAMediaTimingFunction(controlPoints: Float(x1), Float(y1), Float(x2), Float(y2))
    }

    /// Arc's opening (BoostEditorMotion): drawn at 85 % and grown to full size about the middle of
    /// its right edge. The window's shadow can't scale, so the content carries one meanwhile.
    private func growIn(_ panel: NSPanel, _ view: NSView) {
        view.wantsLayer = true
        guard let layer = view.layer, !ReduceMotion.isOn else { return }
        let b = view.bounds
        let s = BoostEditorMotion.openScale
        // The layer scales about its anchor point; move the pivot to the right edge's middle.
        let dx = b.width * (BoostEditorMotion.openAnchor.x - layer.anchorPoint.x)
        let dy = b.height * (BoostEditorMotion.openAnchor.y - layer.anchorPoint.y)
        var t = CATransform3DMakeTranslation(dx, dy, 0)
        t = CATransform3DScale(t, s, s, 1)
        t = CATransform3DTranslate(t, -dx, -dy, 0)
        panel.hasShadow = false
        layer.shadowPath = CGPath(roundedRect: b, cornerWidth: 12, cornerHeight: 12, transform: nil)
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = 0.25
        layer.shadowRadius = 10
        layer.shadowOffset = CGSize(width: 0, height: -3)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak panel, weak layer] in
            layer?.shadowOpacity = 0
            panel?.hasShadow = true
            panel?.invalidateShadow()
        }
        let a = CABasicAnimation(keyPath: "transform")
        a.fromValue = NSValue(caTransform3D: t)
        a.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        a.duration = BoostEditorMotion.openDuration
        a.timingFunction = Self.easeOut
        layer.add(a, forKey: "craBoostGrow")
        CATransaction.commit()
    }

    func close() { close(finished: true) }

    private func close(finished: Bool) {
        dialog?.close()
        dialog = nil
        model?.finishZap()
        model?.finishPicking()
        if finished, let id = model?.boost.id { BoostStore.shared.editorClosed(id) }
        if let panel { panel.parent?.removeChildWindow(panel); panel.orderOut(nil) }
        panel = nil
        model = nil
        panelDrag = nil
    }

    /// Anchor the native menu at the bottom of the title ink. The editor's 40 pt header
    /// extends below it. AppKit keeps the menu inside the screen at the right edge.
    func showTitleMenu(below title: CGRect) {
        guard let panel, let model else { return }
        let menu = NSMenu()
        menu.appearance = NSAppearance(named: .aqua)
        MenuItems.add(menu, "Rename this Boost…") { [weak self] in self?.rename() }
        MenuItems.add(menu, "Shuffle") { model.shuffle() }
        MenuItems.add(menu, "Reset all Edits") { model.resetAll() }
        MenuItems.add(menu, "Delete this Boost") { [weak self] in self?.confirmDeletion() }
        menu.addItem(.separator())
        MenuItems.add(menu, "All Boosts…", model.page.showLibrary)
        let point = panel.convertPoint(toScreen: NSPoint(x: title.minX, y: panel.frame.height - title.maxY - 5))
        menu.popUp(positioning: nil, at: point, in: nil)
    }

    private func rename() {
        guard let model, let owner = panel?.parent, dialog == nil else { return }
        let prompt = AppDialog(title: "Rename Boost?", actions: [DialogAction("Done"), .cancel],
                               input: model.boost.name, requiresInput: true)
        dialog = prompt
        prompt.present(over: owner) { [weak self, weak prompt, weak model] response in
            guard let self, let prompt, self.dialog === prompt else { return }
            self.dialog = nil
            if response == .alertFirstButtonReturn, let name = prompt.input { model?.change { $0.name = name } }
        }
    }

    private func confirmDeletion() {
        guard let model, let owner = panel?.parent, dialog == nil else { return }
        let prompt = AppDialog.boostDeletion()
        dialog = prompt
        prompt.present(over: owner) { [weak self, weak prompt] response in
            guard let self, let prompt, self.dialog === prompt else { return }
            self.dialog = nil
            if response == .alertFirstButtonReturn {
                BoostStore.shared.delete(model.boost.id)
                self.close()
            }
        }
    }

    var isOpen: Bool { panel != nil }

    /// cra://debug?boostType=<text>: the Code panel's editor clicked and typed into the way a person
    /// does it: a click, then text sent to whatever has the keyboard (#478: the panel never took it, so
    /// nothing typed reached the CSS). Logs "boost type: key=… css=…".
    func debugType(_ text: String) {
        guard let model else { return CraLog.note("boost type: no editor") }
        if !model.showingCode { model.setCode(true) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self, let panel = self.panel, let model = self.model,
                  let tv = panel.contentView.flatMap(Self.textView(in:)) else { return CraLog.note("boost type: no code editor") }
            let p = tv.convert(NSPoint(x: 30, y: 20), to: nil), n = panel.windowNumber
            func mouse(_ type: NSEvent.EventType) -> NSEvent? {
                NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: n, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            }
            // The text view tracks the click until the button comes up: queue the up first.
            if let up = mouse(.leftMouseUp) { NSApp.postEvent(up, atStart: false) }
            if let down = mouse(.leftMouseDown) { NSApp.sendEvent(down) }
            // Typing goes to the key window's first responder. (Posted key events would also need the
            // app's input context, which a scenario's background copy doesn't have.)
            for c in text.map(String.init) { NSApp.sendAction(#selector(NSResponder.insertText(_:)), to: nil, from: c) }
            CraLog.note("boost type: key=\(panel.isKeyWindow) first=\(panel.firstResponder === tv) css=\(model.boost.css)")
        }
    }

    /// cra://debug?boostAdvanced=1|0: the Advanced color controls popover open or shut (#478).
    /// With `dark`, the app is in Dark Mode meanwhile. Logs "boost advanced: <appearance> below=<bool>".
    func debugAdvanced(_ on: Bool, dark: Bool) {
        let before = NSApp.appearance
        if dark { NSApp.appearance = NSAppearance(named: .darkAqua) }
        if model?.showingCode == true { model?.setCode(false) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.model?.showingColors = on }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in
            let pop = NSApp.windows.first { String(describing: type(of: $0)).contains("Popover") && $0.isVisible }
            let look = pop?.contentView?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])?.rawValue ?? "none"
            let below = pop.map { p in self?.panel.map { p.frame.maxY < $0.frame.maxY - 200 } ?? false } ?? false
            CraLog.note("boost advanced: \(look) below=\(below)")
            if dark { NSApp.appearance = before }
        }
    }

    /// cra://debug?boostHeader=<name>: the boost renamed to <name>, then where the header's Done and Undo
    /// buttons sit, from the panel's left and right edges (negative: pushed out of the panel). Logs
    /// "boost header: done=<x> undo=<x>". A long name pushed both out, so neither could be clicked.
    func debugHeader(name: String) {
        guard let model else { return CraLog.note("boost header: no editor") }
        if model.showingCode { model.setCode(false) }
        model.change { $0.name = name }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let root = self?.panel?.contentView else { return CraLog.note("boost header: no editor") }
            guard let done = DialogClick.frames["Boost Done"], let undo = DialogClick.frames["Boost Undo"] else {
                return CraLog.note("boost header: buttons not drawn")
            }
            CraLog.note("boost header: done=\(Int(done.minX.rounded())) undo=\(Int((root.bounds.width - undo.maxX).rounded()))")
        }
    }

    private static func textView(in view: NSView) -> NSTextView? {
        if let tv = view as? NSTextView { return tv }
        for v in view.subviews { if let tv = textView(in: v) { return tv } }
        return nil
    }

    /// The boost being edited, for the Zap shelf.
    var editing: BoostEditorModel? { model }

    /// Zap ends (its page went to the back).
    func stopZapping() { model?.finishZap() }

    /// The picker ends (its page went to the back).
    func stopPicking() { model?.finishPicking() }

    /// DevTools opened or closed (the hammer, ⌥⌘I or their own close button).
    func devToolsChanged() { if let model { model.devToolsOpen = model.page.devToolsOpen() } }

    /// What Zap hid, into the boost being edited.
    func addZapped(_ selectors: [String]) {
        CraLog.note("zap kept \(selectors.count) selector\(selectors.count == 1 ? "" : "s")")
        guard let model, !selectors.isEmpty else { return }
        model.change { b in for s in selectors { b.zap(s) } }
    }

    private func resize(width: CGFloat) {
        guard let panel else { return }
        var f = panel.frame
        let duration = BoostEditorMotion.resizeDuration(fromWidth: f.width, to: width)
        f.origin.x = f.maxX - width
        f.size.width = width
        // Arc: Code widens the panel in 0.35 s, Back narrows it in 0.13 s, both easing out.
        guard duration > 0, !ReduceMotion.isOn else { panel.setFrame(f, display: true); return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = Self.easeOut
            panel.animator().setFrame(f, display: true)
        }
    }
}

@MainActor
@Observable
final class BoostEditorModel {
    var boost: Boost { didSet { if boost != oldValue { BoostStore.shared.update(boost) } } }
    var history: [Boost] = []
    @ObservationIgnored private var interactionStart: Boost?
    var showingCode = false
    var codeIsJS = false
    var zapping = false
    /// The shelf cell under the pointer: the page dims and the hint offers to restore it.
    var hoveredZap: Int? { didSet { if (hoveredZap == nil) != (oldValue == nil) { page.dim(hoveredZap != nil) } } }
    var picking = false
    var devToolsOpen = false
    /// The Advanced color controls popover.
    var showingColors = false
    /// A drag on the panel's header or background (no control under it) moves the panel, as Arc's (#1045): the
    /// press and the pointer now in the panel's top-left coordinates, `nil` when the drag ends.
    @ObservationIgnored var onDragPanel: ((from: CGPoint, to: CGPoint)?) -> Void = { _ in }
    @ObservationIgnored var page = BoostEditorController.PageActions(zap: { _ in }, dim: { _ in }, pick: { _ in }, toggleDevTools: {}, devToolsOpen: { false }, reload: {}, showLibrary: {})
    @ObservationIgnored var onClose: () -> Void = {}
    @ObservationIgnored var onWidth: (CGFloat) -> Void = { _ in }

    init(boost: Boost) { self.boost = boost }

    /// One step of the editor, undoable.
    func change(_ edit: (inout Boost) -> Void) {
        var b = boost
        edit(&b)
        guard b != boost else { return }
        if interactionStart == nil { history.append(boost) }
        boost = b
    }

    func interacting(_ active: Bool) {
        if active {
            if interactionStart == nil { interactionStart = boost }
        } else if let start = interactionStart {
            if boost != start { history.append(start) }
            interactionStart = nil
        }
    }

    func undo() {
        interacting(false)
        if let last = history.popLast() { boost = last }
    }

    func shuffle() {
        change {
            $0.hue = Double.random(in: 0..<1)
            $0.strength = Double.random(in: 0.3...0.8)
            $0.font = Boost.pickerIndices.randomElement()
        }
    }

    func resetAll() {
        change { b in
            let fresh = Boost(id: b.id, host: b.host, name: b.name)
            b = fresh
        }
    }

    func toggleZap() {
        finishPicking()
        zapping.toggle()
        page.zap(zapping)
    }

    func finishZap() { if zapping { hoveredZap = nil; zapping = false; page.zap(false) } }

    /// A shelf cell's click (Arc: at once, no question).
    func unzap(_ selector: String) {
        hoveredZap = nil
        change { $0.unzap(selector) }
    }

    /// The eyedropper: outline elements on the page; a click offers their selectors.
    func togglePicker() {
        finishZap()
        picking.toggle()
        page.pick(picking)
    }

    func finishPicking() { if picking { picking = false; page.pick(false) } }

    func toggleDevTools() {
        page.toggleDevTools()
        devToolsOpen.toggle()
    }

    func setCode(_ on: Bool) {
        if on { showingColors = false } else { finishPicking() }
        showingCode = on
        onWidth(on ? 480 : 183)
    }
}

private enum BoostStyle {
    static let artwork = Bundle.main.url(forResource: "BoostArtwork", withExtension: "bundle").flatMap(Bundle.init(url:))
    /// Arc's measured editor colours (CraCore BoostEditorLook, #1045).
    static func color(_ s: BoostEditorLook.Shade) -> Color { Color(.sRGB, red: Double(s.r) / 255, green: Double(s.g) / 255, blue: Double(s.b) / 255) }
    static let panel = Color(.displayP3, red: 253 / 255, green: 253 / 255, blue: 1)

    static let header = Color(.displayP3, red: 245 / 255, green: 245 / 255, blue: 247 / 255)

    static let button = Color(.displayP3, red: 235 / 255, green: 235 / 255, blue: 237 / 255)

    static let ink = Color(white: 0.227)
    static let secondary = Color(white: 0.60)
}

private struct BoostEditorView: View {
    @Bindable var model: BoostEditorModel
    @State private var titleFrame = CGRect.zero

    var body: some View {
        VStack(spacing: 0) {
            header.background(model.showingCode ? Color(white: 247 / 255) : BoostStyle.header)
            Rectangle().fill(Color.black.opacity(0.06)).frame(height: 0.5)
            if model.showingCode { code } else { controls }
        }
        // Arc lays the panel out at its final width and keeps it centred while the window
        // widens or narrows, so both sides are clipped meanwhile.
        .frame(width: model.showingCode ? 480 : 183)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(BoostStyle.panel).gesture(movesPanel))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .environment(\.colorScheme, .light)
    }

    /// Where no control takes the press, on the header or the background, a drag moves the panel, as Arc's does (#1045).
    private var movesPanel: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global).onChanged { model.onDragPanel(($0.startLocation, $0.location)) }.onEnded { _ in model.onDragPanel(nil) }
    }

    /// The code panel's header is only Back and the CSS / JS switch, centred (Arc 1.172.1).
    @ViewBuilder private var header: some View {
        if model.showingCode {
            ZStack {
                HStack(spacing: 0) {
                    ForEach([false, true], id: \.self) { js in
                        let selected = model.codeIsJS == js
                        Button { model.codeIsJS = js } label: {
                            Text(js ? "JS" : "CSS")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color(white: 0.12))
                                .frame(width: 46, height: 24)
                                .background {
                                    if selected { RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.12)) }
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.07)))
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Code language")
                HStack {
                    Button { model.setCode(false) } label: {
                        Label("Back", systemImage: "arrow.left").font(.system(size: 13, weight: .semibold))
                    }
                    .buttonStyle(.plain).foregroundStyle(BoostStyle.ink).padding(.leading, 10)
                    Spacer()
                }
            }
            .frame(height: 40)
        } else {
            boostHeader
        }
    }

    private var boostHeader: some View {
        HStack(spacing: 0) {
            Button { model.onClose() } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 16)).foregroundStyle(Color(white: 0.67))
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain).help("Done").clickTarget("Boost Done")
            Spacer(minLength: 0)
            Button { BoostEditorController.shared.showTitleMenu(below: titleFrame) } label: {
                HStack(spacing: 10) {
                    Text(model.boost.name).font(.system(size: 13, weight: .semibold)).tracking(-0.12)
                        .foregroundStyle(BoostStyle.ink).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color(white: 0.57)).offset(x: -0.75, y: 0.5)
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the Boost menu")
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { titleFrame = $0 }
            Spacer(minLength: 0)
            Button { model.undo() } label: {
                Image(systemName: "arrow.counterclockwise").font(.system(size: 14, weight: .semibold)).frame(width: 40, height: 40)
            }
            .buttonStyle(.plain).foregroundStyle(model.history.isEmpty ? Color(white: 0.4) : BoostStyle.ink).disabled(model.history.isEmpty).help("Undo")
        }
        .frame(height: 40)
        // Arc's header is a shade darker than the panel under it (#1045).
        .background(UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12, style: .continuous).fill(BoostStyle.header).gesture(movesPanel))
    }

    private var controls: some View {
        VStack(spacing: 15) {
            ColorWheel(hue: model.boost.hue, strength: model.boost.strength, offset: model.boost.accentOffset,
                       interacting: model.interacting) { hue, strength, offset in
                model.change {
                    $0.hue = hue
                    $0.strength = strength
                    $0.secondaryHueOffset = offset == BoostWheel.accentOffset ? nil : offset
                }
            }
            .frame(width: 147, height: 147)
            .shadow(color: .black.opacity(0.20), radius: 5, y: 1.5)
            .padding(.top, 18)
            HStack(spacing: 10) {
                square("lightbulb", on: model.boost.invert, help: "Invert lightness") { model.change { $0.invert.toggle() } }
                square("slider.horizontal.3", on: model.showingColors, help: "Advanced color controls") { model.showingColors.toggle() }
                    .background(BoostColorsPopover(model: model))
                square("nosign", on: false, help: "Reset to original colors", dim: model.boost.colorsUntouched) {
                    model.change { $0.hue = 0; $0.strength = 0; $0.secondaryHueOffset = nil; $0.darkHue = BoostWheel.accentOffset; $0.invert = false; $0.contrast = 50; $0.brightness = 50; $0.saturation = 50 }
                }
                .allowsHitTesting(!model.boost.colorsUntouched)
            }
            fonts
            HStack(spacing: 9) {
                Menu {
                    ForEach([0.8, 0.9, 1, 1.1, 1.25, 1.5], id: \.self) { s in
                        Button(s == 1 ? "Original" : "\(Int(s * 100)) %") { model.change { $0.textScale = s } }
                    }
                } label: { wide("Size", trailing: nil) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).help("Change text size")
                Menu {
                    ForEach(Boost.TextCase.allCases, id: \.self) { c in Button(c.title) { model.change { $0.textCase = c } } }
                } label: { wide("Case", trailing: nil) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).help("Change text case")
            }
            .frame(width: 147)
            // Arc 1.172.2: with something zapped the bolt gives way to the count.
            Button { model.toggleZap() } label: {
                wide("Zap", trailing: "bolt.fill", count: model.boost.zapped.count, on: model.zapping)
            }
            .buttonStyle(.plain).accessibilityLabel(model.boost.zapped.isEmpty ? "Zap" : "Zap, \(model.boost.zapped.count)")
                .help("Click things on the page to hide them")
            Button { model.setCode(true) } label: { wide("Code", trailing: "curlybraces") }.buttonStyle(.plain)
            Spacer(minLength: 0)
        }
        .frame(width: 183)
    }

    private var fonts: some View {
        let columns = Array(repeating: GridItem(.fixed(26), spacing: 1.5), count: 5)
        return LazyVGrid(columns: columns, spacing: 0) {
            ForEach(Boost.pickerIndices, id: \.self) { i in
                Button { model.change { $0.font = $0.font == i ? nil : i } } label: {
                    Hovering { hovered in BoostFontCell(index: i, selected: model.boost.font == i, hovered: hovered) }
                }
                .buttonStyle(.plain).help(BoostFontCell.name(i))
            }
        }
        .padding(.vertical, 8).padding(.horizontal, 5)
        .frame(width: 147)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white).shadow(color: .black.opacity(0.15), radius: 5, y: 1.5))
    }

    private func square(_ symbol: String, on: Bool, help: String, size: CGFloat = 42, dim: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15))
                .foregroundStyle(on ? .white : BoostStyle.ink.opacity(dim ? 0.3 : 1))
                .frame(width: size, height: 38)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? BoostStyle.ink : BoostStyle.button))
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }

    private func wide(_ title: String, trailing: String?, count: Int = 0, on: Bool = false) -> some View {
        HStack {
            Text(title).font(.system(size: 14, weight: .medium))
            if count > 0 { Spacer(); Text("\(count)").font(.system(size: 13, weight: .semibold)).monospacedDigit() }
            else if let trailing { Spacer(); Image(systemName: trailing).font(.system(size: 13, weight: .semibold)) }
        }
        .foregroundStyle(on ? .white : BoostStyle.ink)
        .padding(.horizontal, 12)
        .frame(maxWidth: trailing == nil ? .infinity : 147, minHeight: 38)
        .frame(width: trailing == nil ? nil : 147)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? BoostStyle.ink : BoostStyle.button))
    }

    private func wideLabel(_ title: String, trailing: String?, count: Int, on: Bool, hovered: Bool) -> some View {
        HStack {
            Text(title).font(.system(size: 14, weight: .semibold))
            if count > 0 { Spacer(); Text("\(count)").font(.system(size: 13, weight: .semibold)).monospacedDigit() }
            else if let trailing { Spacer(); Image(systemName: trailing).font(.system(size: 13, weight: .semibold)) }
        }
        .foregroundStyle(on ? .white : BoostStyle.ink)
        .padding(.horizontal, 12)
        .frame(maxWidth: trailing == nil ? .infinity : 147, minHeight: 38)
        .frame(width: trailing == nil ? nil : 147)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(on ? BoostStyle.ink : BoostStyle.color(BoostEditorLook.buttonFill(hovered: hovered))))
        .contentShape(Rectangle())
    }

    private var code: some View {
        VStack(spacing: 0) {
            CodeEditor(text: Binding(get: { model.codeIsJS ? model.boost.js : model.boost.css },
                                     set: { v in if model.codeIsJS { model.boost.js = v } else { model.boost.css = v } }))
            // Arc: 38 pt squares 15 pt in, in a 69 pt strip under the 479 pt editor.
            HStack(spacing: 10) {
                square("eyedropper", on: model.picking, help: model.picking ? "Hide Selector Picker" : "Show Selector Picker", size: 38) {
                    model.togglePicker()
                }
                square("hammer", on: model.devToolsOpen, help: model.devToolsOpen ? "Hide Developer Tools" : "Show Developer Tools", size: 38) {
                    model.toggleDevTools()
                }
                if model.codeIsJS {
                    square("arrow.clockwise", on: false, help: "Refresh this Page", size: 38) { model.page.reload() }
                }
                Spacer()
            }
            .padding(.horizontal, 15)
            .frame(height: 69).background(.white)
        }
        .frame(width: 480)
    }
}

/// One of the font card's 26 pt cells: "Aa" in that font.
struct BoostFontCell: View {
    let index: Int
    var selected = false
    var hovered = false

    var body: some View {
        // The glyphs' own outline is centred, not the font's line box: Rockwell, Snell Roundhand
        // and the others with tall ascenders or deep descenders sat up to 2 pt off (#478).
        // Arc marks the picked font, and the one under the pointer, with a grey disc; the glyph stays grey (#1045).
        Image(nsImage: Self.glyphs[index]).renderingMode(.template)
            .foregroundStyle(BoostStyle.secondary)
            .frame(width: 26, height: 26)
            .background(Circle().fill(BoostEditorLook.fontDisc(picked: selected, hovered: hovered).map(BoostStyle.color) ?? .clear))
            .contentShape(Rectangle())
    }

    /// The tooltip over a font (Arc's says "System" over the first).
    static func name(_ index: Int) -> String {
        switch Boost.fonts[index] {
        case "-apple-system": return "System"
        case "ui-rounded": return "Rounded"
        case "ui-serif": return "Serif"
        case "ui-monospace": return "Monospace"
        case let family: return family
        }
    }

    /// "Aa" in each of the editor's fonts, cropped to its ink.
    private static let glyphs: [NSImage] = Boost.fonts.map { image(font(css: $0)) }

    /// The page's CSS family as a Mac font: the system's own designs for the ui-* names.
    static func font(css name: String, size: CGFloat = 12) -> NSFont {
        let system = NSFont.systemFont(ofSize: size)
        func design(_ d: NSFontDescriptor.SystemDesign) -> NSFont {
            system.fontDescriptor.withDesign(d).flatMap { NSFont(descriptor: $0, size: size) } ?? system
        }
        switch name {
        case "-apple-system": return system
        case "ui-rounded": return design(.rounded)
        case "ui-serif": return design(.serif)
        case "ui-monospace": return design(.monospaced)
        default: return NSFontManager.shared.font(withFamily: name, traits: [], weight: 5, size: size) ?? NSFont(name: name, size: size) ?? system
        }
    }

    private static func image(_ font: NSFont) -> NSImage {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Aa", attributes: [.font: font]))
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds).integral
        let img = NSImage(size: ink.size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.textPosition = CGPoint(x: -ink.minX, y: -ink.minY)
            CTLineDraw(line, ctx)
            return true
        }
        img.isTemplate = true
        return img
    }

    /// cra://debug?boostFonts=1 (#478): each cell drawn on its own, and how far its ink sits from
    /// the cell's middle. Logs "boost fonts: worst dx=… dy=… (<font>)".
    @MainActor static func debugMeasure() {
        var worst = (dx: 0.0, dy: 0.0, font: "")
        for i in Boost.pickerIndices {
            let r = ImageRenderer(content: BoostFontCell(index: i).environment(\.colorScheme, .light))
            r.scale = 2
            guard let cg = r.cgImage, let ink = inkBounds(cg) else { continue }
            let dx = (ink.midX - CGFloat(cg.width) / 2) / 2, dy = (ink.midY - CGFloat(cg.height) / 2) / 2
            if max(abs(dx), abs(dy)) > max(abs(worst.dx), abs(worst.dy)) { worst = (dx, dy, Boost.fonts[i]) }
        }
        CraLog.note("boost fonts: worst dx=\(String(format: "%.1f", worst.dx)) dy=\(String(format: "%.1f", worst.dy)) (\(worst.font))")
    }

    /// The box round the pixels that aren't see-through, in pixels from the top left.
    private static func inkBounds(_ image: CGImage) -> CGRect? {
        let w = image.width, h = image.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4 + 3] > 40 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        return maxX < 0 ? nil : CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }
}

/// Arc's colour wheel (BoostWheel, measured 17 Nov 2026, #478): a rounded square in a frame, dotted
/// inside. Both handles can be dragged: the big one is the tint (hue clockwise from 3 o'clock,
/// strength out from the middle) and the small one sets the hue dark pixels take, an eighth of a turn
/// from it until moved. A line joins them on the same circle. Untinted, the frame is brushed grey;
/// tinted, it is a ring of every hue in the wheel's order.
private struct ColorWheel: View {
    let hue: Double
    let strength: Double
    let offset: Double
    let interacting: (Bool) -> Void
    let set: (Double, Double, Double) -> Void

    @State private var dragging: BoostWheel.Handle?
    @State private var hovered: BoostWheel.Handle?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drag: BoostWheel.Drag?

    // Grays sampled clockwise around the neutral frame in Arc's editor.
    private static let metal: [Color] = [110, 125, 141, 158, 192, 228, 235, 226, 224, 223, 224, 226,
                                         224, 166, 109, 55, 62, 73, 86, 98, 103, 99, 101, 102, 110]
        .map { Color(white: Double($0) / 255) }
    private static func greyHandle(_ top: Double, _ bottom: Double) -> AnyShapeStyle {
        AnyShapeStyle(LinearGradient(colors: [Color(white: top / 255), Color(white: bottom / 255)],
                                     startPoint: .top, endPoint: .bottom))
    }

    private func color(_ c: BoostWheel.HSB) -> Color { Color(hue: c.hue, saturation: c.saturation, brightness: c.brightness) }

    /// Three sizes: at rest, under the pointer, and under the pointer while held.
    private func scale(_ handle: BoostWheel.Handle) -> CGFloat {
        if dragging == handle, hovered == handle { return Self.draggedScale }
        if hovered == handle { return ColorPillButtonStyle.hovered }
        return 1
    }

    private static let draggedScale: CGFloat = 1.16

    /// Arc's hairline around each handle: the handle's own hue, washed almost to white.
    private func rim(_ c: BoostWheel.HSB) -> Color {
        color(BoostWheel.HSB(c.hue, c.saturation * 0.2, min(1, c.brightness + 0.65 * (1 - c.brightness))))
    }

    var body: some View {
        GeometryReader { geo in
            let c = geo.size.width / 2
            let h = BoostWheel.handles(hue: hue, strength: strength, offset: offset)
            let big = CGPoint(x: c + h.big.x, y: c + h.big.y), small = CGPoint(x: c + h.small.x, y: c + h.small.y)
            let accent = color(BoostWheel.accent(hue: hue, strength: strength, offset: offset))
            ZStack {
                ZStack {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .fill(Color.white)
                        .overlay(AngularGradient(stops: BoostWheel.ringGradient.map { .init(color: Color(red: $0.1, green: $0.2, blue: $0.3), location: $0.0) }, center: .center).opacity(0.06))
                    Canvas { ctx, s in
                        for x in stride(from: 3.0, to: s.width - 3, by: 4) {
                            for y in stride(from: 3.0, to: s.height - 3, by: 4) {
                                ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1, height: 1)), with: .color(.black.opacity(0.095)))
                            }
                        }
                        // The orbit both handles are on, and the arc from the big one to the small one.
                        let r = hypot(h.big.x, h.big.y)
                        ctx.stroke(Path(ellipseIn: CGRect(x: c - r, y: c - r, width: 2 * r, height: 2 * r)), with: .color(Color(white: 0.92)), lineWidth: 1.5)
                        let sweep = BoostWheel.connectorSweep(big: h.big, small: h.small)
                        if sweep > 0 {
                            var line = Path()
                            let start = atan2(h.big.y, h.big.x)
                            line.addArc(center: CGPoint(x: c, y: c), radius: r,
                                        startAngle: Angle(radians: start), endAngle: Angle(radians: start + sweep),
                                        clockwise: false)
                            ctx.stroke(line, with: .color(accent), lineWidth: 2)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                if strength > 0 {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .inset(by: 3.5)
                        .stroke(AngularGradient(stops: BoostWheel.ringGradient.map { .init(color: Color(red: $0.1, green: $0.2, blue: $0.3), location: $0.0) }, center: .center), lineWidth: 7)
                } else {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(AngularGradient(colors: Self.metal, center: .center))
                }
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.955), .white], startPoint: .top, endPoint: .bottom))
                    .overlay {
                        Image("DotGrid", bundle: BoostStyle.artwork).resizable(resizingMode: .tile).opacity(0.09)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .padding(7)
                if strength > 0 {
                    Canvas { ctx, _ in
                        // The orbit both handles are on, and the line between them.
                        let r = hypot(h.big.x, h.big.y)
                        ctx.stroke(Path(ellipseIn: CGRect(x: c - r, y: c - r, width: 2 * r, height: 2 * r)), with: .color(Color(white: 0.92)), lineWidth: 1.5)
                        var line = Path()
                        line.move(to: small)
                        line.addLine(to: big)
                        ctx.stroke(line, with: .color(accent), lineWidth: 2)
                    }
                }
                Circle().fill(strength > 0 ? AnyShapeStyle(accent) : Self.greyHandle(34, 66)).frame(width: 22, height: 22).overlay(Circle().stroke(.white, lineWidth: 3)).shadow(radius: 1.5)
                    .position(small)
                Circle().fill(strength > 0 ? AnyShapeStyle(color(BoostWheel.tint(hue: hue, strength: strength))) : Self.greyHandle(94, 124))
                    .frame(width: 32, height: 32).overlay(Circle().stroke(.white, lineWidth: 3)).shadow(radius: 2)
                    .position(big)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                if drag == nil {
                    drag = BoostWheel.Drag(start: CGPoint(x: g.startLocation.x - c, y: g.startLocation.y - c),
                                           hue: hue, strength: strength, offset: offset)
                    interacting(true)
                }
                if let value = drag?.value(at: CGPoint(x: g.location.x - c, y: g.location.y - c)) {
                    set(value.hue, value.strength, value.offset)
                }
            }.onEnded { _ in
                drag = nil
                interacting(false)
            })
            .onDisappear { if drag != nil { drag = nil; interacting(false) } }
        }
    }
}

private struct BoostColorControls: View {
    let model: BoostEditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            slider("Contrast", \.contrast)
            slider("Brightness", \.brightness)
            slider("Original Saturation", \.saturation)
        }
        .padding(.horizontal, 19).padding(.top, 28).padding(.bottom, 18)
        .frame(width: 224)
        .environment(\.colorScheme, .light)
    }

    private func slider(_ title: String, _ key: WritableKeyPath<Boost, Double>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 12, weight: .medium))
                .foregroundStyle(BoostStyle.ink).frame(height: 16, alignment: .leading)
            BoostAdjustmentSlider(title: title, value: model.boost[keyPath: key],
                                  change: { v in model.change { $0[keyPath: key] = v } },
                                  interacting: model.interacting)
                .frame(height: 20)
        }
    }
}

/// Arc keeps Advanced open while the title menu or another control in the editor is used.
private struct BoostColorsPopover: NSViewRepresentable {
    let model: BoostEditorModel

    final class Anchor: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    @MainActor final class Coordinator: NSObject, NSPopoverDelegate {
        let popover = NSPopover()
        let model: BoostEditorModel

        init(model: BoostEditorModel) {
            self.model = model
            super.init()
            popover.behavior = .semitransient
            popover.appearance = NSAppearance(named: .aqua)
            popover.contentViewController = NSHostingController(rootView: BoostColorControls(model: model))
            popover.delegate = self
        }

        func update(at anchor: Anchor) {
            if model.showingColors, !popover.isShown, let root = anchor.window?.contentView,
               let host = popover.contentViewController {
                host.preferredContentSize = host.view.fittingSize
                popover.contentSize = host.preferredContentSize
                popover.show(relativeTo: anchor.convert(anchor.bounds, to: root), of: root,
                             preferredEdge: root.isFlipped ? .maxY : .minY)
            } else if !model.showingColors, popover.isShown {
                popover.close()
            }
        }

        func popoverDidClose(_ notification: Notification) { model.showingColors = false }
    }

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }
    func makeNSView(context: Context) -> Anchor { Anchor() }

    func updateNSView(_ anchor: Anchor, context: Context) {
        let coordinator = context.coordinator
        guard model.showingColors != coordinator.popover.isShown else { return }
        // Measure the SwiftUI slider content after the editor finishes its own layout pass.
        DispatchQueue.main.async { [weak anchor, weak coordinator] in
            if let anchor { coordinator?.update(at: anchor) }
        }
    }

    static func dismantleNSView(_ anchor: Anchor, coordinator: Coordinator) {
        coordinator.popover.delegate = nil
        coordinator.popover.close()
    }
}

/// Native slider tracking and keyboard increments with the neutral track and white thumb
/// from Arc's Advanced controls. The whole pointer drag is one Undo step.
private struct BoostAdjustmentSlider: NSViewRepresentable {
    let title: String
    let value: Double
    let change: (Double) -> Void
    let interacting: (Bool) -> Void

    final class Control: NSSlider {
        var change: ((Double) -> Void)?
        var interacting: ((Bool) -> Void)?

        override func mouseDown(with event: NSEvent) {
            interacting?(true)
            defer { interacting?(false) }
            super.mouseDown(with: event)
        }

        @objc func changed() { change?(doubleValue) }

        override func draw(_ dirtyRect: NSRect) {
            let track = CGRect(x: 0, y: bounds.midY - 3, width: bounds.width, height: 6)
            let position = 10 + max(0, bounds.width - 20) * doubleValue / 100
            let path = NSBezierPath(roundedRect: track, xRadius: 3, yRadius: 3)
            NSColor.black.withAlphaComponent(0.09).setFill()
            path.fill()
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            NSColor.black.withAlphaComponent(0.16).setFill()
            CGRect(x: 0, y: track.minY, width: position, height: track.height).fill()
            NSGraphicsContext.restoreGraphicsState()

            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowOffset = CGSize(width: 0, height: -1)
            shadow.shadowBlurRadius = 3
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.18)
            shadow.set()
            NSColor.white.setFill()
            NSBezierPath(roundedRect: CGRect(x: position - 10, y: bounds.midY - 8, width: 20, height: 16),
                         xRadius: 8, yRadius: 8).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    func makeNSView(context: Context) -> Control {
        let slider = Control()
        slider.minValue = 0
        slider.maxValue = 100
        slider.isContinuous = true
        slider.target = slider
        slider.action = #selector(Control.changed)
        slider.setAccessibilityLabel(title)
        return slider
    }

    func updateNSView(_ control: Control, context: Context) {
        control.change = change
        control.interacting = interacting
        if control.doubleValue != value { control.doubleValue = value }
        control.needsDisplay = true
    }
}

/// The Code panel's editor: dark, monospaced, no smart quotes.
private struct CodeEditor: NSViewRepresentable {
    @Binding var text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        let background = NSColor(srgbRed: 32 / 255, green: 33 / 255, blue: 36 / 255, alpha: 1)
        scroll.drawsBackground = true
        scroll.backgroundColor = background
        let tv = FirstClickTextView(frame: .zero)
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        scroll.documentView = tv
        tv.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.backgroundColor = background
        tv.isRichText = false
        tv.importsGraphics = false
        tv.textColor = NSColor(white: 0.92, alpha: 1)
        tv.insertionPointColor = .white
        tv.textContainerInset = NSSize(width: 10, height: 10)
        tv.delegate = context.coordinator
        tv.string = text
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        let tv = view.documentView as! NSTextView
        if tv.string != text { tv.string = text }
        context.coordinator.text = $text
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func textDidChange(_ n: Notification) { if let tv = n.object as? NSTextView { text.wrappedValue = tv.string } }
    }
}

/// The panel isn't key while the page has the keyboard, and a text view ignores the click that makes
/// its window key, so the code took a second click before it could be typed in (#478).
private final class FirstClickTextView: NSTextView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A control's look with the pointer on it or not (#1045: Arc's buttons react to the pointer).
private struct Hovering<Content: View>: View {
    @ViewBuilder let content: (Bool) -> Content
    @State private var hovered = false
    var body: some View { content(hovered).onHover { hovered = $0 } }
}

/// The editor beside the page. A borderless window can't become key on its own, so the code editor
/// never got the keyboard (#478); with `becomesKeyOnlyIfNeeded` only a click in the text takes it,
/// and the page keeps it for everything else.
private final class BoostEditorPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// The editor sits beside the page, which keeps the keyboard: its first click acts, as Arc's does.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
