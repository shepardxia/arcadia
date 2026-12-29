import AppKit
import SwiftUI

/// The glass and its hit targets scale together, even when two controls share a capsule.
@MainActor
protocol SidebarGlassButton: NSView {
    var pressGlass: SidebarControlGlass? { get set }
}

/// A decorative background. The host control owns input, accessibility and its content layers.
@MainActor
final class SidebarControlGlass {
    // Outline between the selection fill (-1) and glass (-0.5), with a lighter copy above the bezel.
    static let outlineZ: CGFloat = -0.75
    static let outlineAccent: Float = 0.52

    static var isSupported: Bool {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { return true }
        #endif
        return false
    }

    static func navigation(in settings: AppSettings) -> SidebarHeaderLayout.Glass? {
        SidebarHeaderLayout.Glass(settings: settings, supported: isSupported, reduceTransparency: ReduceTransparency.shared.isOn)
    }

    static func opacity(in settings: AppSettings) -> CGFloat? {
        let opacity = settings.effectiveSidebarGlassOpacity(supported: isSupported, reduceTransparency: ReduceTransparency.shared.isOn)
        return opacity.map { CGFloat($0) }
    }

    /// Glass style ▸ Clear (ClearGlass) is on and drawable.
    static func isClear(in settings: AppSettings) -> Bool {
        settings.clearGlass(supported: isSupported, reduceTransparency: ReduceTransparency.shared.isOn)
    }

    /// The open tab row's glass: none under Clear glass, where the rows stay rows (Selected tab glow lights them).
    static func rowOpacity(in settings: AppSettings) -> CGFloat? {
        isClear(in: settings) ? nil : opacity(in: settings)
    }

    private(set) var background: NSView?
    /// The address field's fill under a Tinted button's glass on a dark theme (#3056), so both read as one material.
    private(set) var fill: NSView?

    /// `regular`: macOS' blurred glass for behind text (the command bar, #2433), instead of the controls' clear one.
    func show(in host: NSView, opacity: CGFloat, dark: Bool, tint: NSColor? = nil, cornerRadius: CGFloat? = nil, regular: Bool = false) {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            let glass: GlassBackground
            if let existing = background as? GlassBackground {
                glass = existing
            } else {
                glass = GlassBackground(frame: host.bounds)
                glass.autoresizingMask = [.width, .height]
                glass.setAccessibilityElement(false)
                glass.wantsLayer = true
                // Below the host's badge, hover and magnifier layers as well as its subviews.
                glass.layer?.zPosition = -0.5
                background = glass
            }
            if glass.superview !== host {
                host.addSubview(glass, positioned: .below, relativeTo: nil)
                // A glass kept from another host, or from before this one was resized, comes back at its old size.
                glass.frame = host.bounds
            }
            let style: NSGlassEffectView.Style = regular ? .regular : .clear
            if glass.style != style { glass.style = style }
            let radius = cornerRadius ?? host.layer?.cornerRadius ?? 0
            if glass.cornerRadius != radius { glass.cornerRadius = radius }
            if glass.alphaValue != opacity { glass.alphaValue = opacity }
            let appearance: NSAppearance.Name = dark ? .darkAqua : .aqua
            if glass.appearance?.name != appearance { glass.appearance = NSAppearance(named: appearance) }
            if glass.tintColor != tint { glass.tintColor = tint }
        }
        #endif
    }

    /// "clear" or "regular" as drawn, "none" without glass (cra://debug?commandBarGlass).
    var styleReadout: String {
        #if compiler(>=6.2)
        if #available(macOS 26, *), let glass = background as? GlassBackground { return glass.style == .regular ? "regular" : "clear" }
        #endif
        return "none"
    }

    private weak var primary: (any SidebarGlassButton)?
    private weak var secondary: (any SidebarGlassButton)?

    /// Keep separate hit targets over one glass surface.
    func placeNavigation(in host: NSView, behind button: (any SidebarGlassButton)?,
                         pairedWith other: (any SidebarGlassButton)? = nil, material: SidebarHeaderLayout.Glass?, dark: Bool) {
        guard let button, let material else { remove(); return }
        bind(button, pairedWith: other)
        let frame = other.map { button.frame.union($0.frame) } ?? button.frame
        placeNavigation(in: host, behind: frame, material: material, dark: dark)
    }

    /// The Spaces rail is a backdrop only. The dock continues to own the cells and their gestures.
    func placeNavigation(in host: NSView, behind frame: NSRect, material: SidebarHeaderLayout.Glass, dark: Bool) {
        show(in: host, opacity: CGFloat(material.opacity), dark: dark, cornerRadius: frame.height / 2, regular: material.usesMacOSGlass(dark: dark))
        showFill(in: host, radius: frame.height / 2, color: material.usesFieldFill(dark: dark) ? NSColor(Color(SidebarTones.pill(dark: dark))) : nil)
        // The header places these controls. Stretching the glass with the sidebar also triggers the history animation.
        background?.autoresizingMask = []
        fit(to: frame)
    }

    private func showFill(in host: NSView, radius: CGFloat, color: NSColor?) {
        guard let color, let background else { fill?.removeFromSuperview(); fill = nil; return }
        let view = fill ?? SidebarGlassFill()
        view.wantsLayer = true
        if view.superview !== host { host.addSubview(view, positioned: .below, relativeTo: background) }
        view.layer?.zPosition = -0.6
        view.layer?.cornerRadius = radius
        view.layer?.cornerCurve = .continuous
        view.layer?.backgroundColor = color.cgColor
        fill = view
    }

    func bind(_ button: any SidebarGlassButton, pairedWith other: (any SidebarGlassButton)?) {
        guard primary !== button || secondary !== other else { return }
        unbind()
        primary = button
        secondary = other
        button.pressGlass = self
        other?.pressGlass = self
    }

    /// AppKit's glass NSButton adds 2.5 pt to its width, scaling both axes about the same centre.
    func setPressed(_ pressed: Bool, animated: Bool) {
        guard let glass = background, glass.frame.width > 0 else { return }
        let scale = pressed ? 1 + 2.5 / glass.frame.width : 1
        let spring = pressed ? CASpringAnimation(perceptualDuration: 0.21, bounce: 0.35) : nil
        let views: [NSView?] = [glass, fill, primary, secondary]
        for case let view? in views {
            guard let layer = view.layer else { continue }
            SidebarPressFill.scaleButton(layer, to: scale, animated: animated,
                                         centreOffset: glass.frame.midX - view.frame.midX, spring: spring)
        }
    }

    private func unbind() {
        guard primary != nil || secondary != nil else { return }
        setPressed(false, animated: false)
        primary?.pressGlass = nil
        secondary?.pressGlass = nil
        primary = nil
        secondary = nil
    }

    var navigationReadout: String {
        guard let frame = background?.frame else { return "none" }
        let filled = fill.map { $0.frame == frame ? "+filled" : "+misplaced" } ?? ""
        return "\(Int(frame.width))x\(Int(frame.height))@\(styleReadout)\(filled)"
    }

    func fit(to frame: CGRect) {
        guard let background, background.frame != frame || (fill.map { $0.frame != frame } ?? false) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        background.frame = frame
        fill?.frame = frame
        CATransaction.commit()
    }

    func remove() {
        unbind()
        background?.removeFromSuperview()
        background = nil
        fill?.removeFromSuperview()
        fill = nil
    }
}

/// Drawn only: the button above it takes the clicks.
private final class SidebarGlassFill: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

#if compiler(>=6.2)
@available(macOS 26, *)
private final class GlassBackground: NSGlassEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
#endif
