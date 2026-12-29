import CraCore
import Foundation
import Testing

struct SidebarNavigationGlassTests {
    @Test("Tinted or Clear leaves the buttons as they were until their own switch is on, off by default", arguments: [GlassControlsChoice.tinted, .clear])
    func theButtonsHaveASwitchOfTheirOwn(_ choice: GlassControlsChoice) throws {
        var settings = choice.applied(to: AppSettings())
        #expect(!settings.liquidGlassSidebarButtons)
        #expect(SidebarHeaderLayout.Glass(settings: settings, supported: true, reduceTransparency: false) == nil)
        settings.liquidGlassSidebarButtons = true
        #expect(SidebarHeaderLayout.Glass(settings: settings, supported: true, reduceTransparency: false) != nil)
        // The switch alone does nothing, and is saved.
        settings = GlassControlsChoice.off.applied(to: settings)
        #expect(settings.liquidGlassSidebarButtons)
        #expect(SidebarHeaderLayout.Glass(settings: settings, supported: true, reduceTransparency: false) == nil)
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)).liquidGlassSidebarButtons)
        #expect(try !JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).liquidGlassSidebarButtons)
    }

    @Test(arguments: [GlassStyle.tinted, .clear])
    func offAndReducedTransparencyKeepTheClassicControls(_ style: GlassStyle) {
        var settings = AppSettings()
        settings.liquidGlassSidebarButtons = true
        settings.glassStyle = style
        settings.liquidGlassSidebarControls = false
        #expect(SidebarHeaderLayout.Glass(settings: settings, supported: true, reduceTransparency: false) == nil)

        settings.liquidGlassSidebarControls = true
        #expect(SidebarHeaderLayout.Glass(settings: settings, supported: false, reduceTransparency: false) == nil)
        #expect(SidebarHeaderLayout.Glass(settings: settings, supported: true, reduceTransparency: true) == nil)
        let restored = SidebarHeaderLayout.Glass(settings: settings, supported: true, reduceTransparency: false)
        #expect(restored?.style == style)
    }

    @Test func onlyTintedUsesTheSidebarOpacitySlider() {
        var settings = GlassControlsChoice.tinted.applied(to: AppSettings())
        settings.liquidGlassSidebarButtons = true
        settings.sidebarGlassOpacity = 35
        let tinted = SidebarHeaderLayout.Glass(settings: settings, supported: true, reduceTransparency: false)
        #expect(tinted?.opacity == 0.35)
        settings.sidebarGlassOpacity = 0
        #expect(SidebarHeaderLayout.Glass(settings: settings, supported: true, reduceTransparency: false) == nil)

        settings = GlassControlsChoice.clear.applied(to: settings)
        let clear = SidebarHeaderLayout.Glass(settings: settings, supported: true, reduceTransparency: false)
        #expect(clear?.style == .clear)
        #expect(clear?.opacity == ClearGlass.controlStrength)
    }

    @Test func unifiedToolbarGeometryKeepsTheLightsOnTheButtonsCentreLine() {
        let glass = SidebarHeaderLayout.Glass.self
        #expect(glass.height == 52)
        #expect(glass.centre == 26)
        #expect(glass.centre - glass.size / 2 == 8)
        let boxes = glass.navButtons(width: 328, canGoForward: true)
        #expect(boxes.map { $0.size } == [36, 36, 36])
        #expect(boxes.map { $0.x } == [206, 242, 284])
        #expect(glass.toggleX == 81)
        let first = glass.navButtons(width: glass.narrowBelow, canGoForward: true)[0]
        #expect(first.x == glass.toggleX + glass.size + glass.gap)
    }

    @Test(arguments: [164.0, 187, 208, 212, 244, 245, 328])
    func narrowControlsAvoidTheTrafficLights(_ width: Double) {
        let boxes = SidebarHeaderLayout.Glass.navButtons(width: width, canGoForward: true)
        #expect(boxes[0].x >= SidebarHeaderLayout.Glass.toggleX)
        let single = SidebarHeaderLayout.Glass.navButtons(width: width, canGoForward: false)
        #expect(single[0].x == boxes[1].x)
        #expect(single[0].size == boxes[0].size)
        #expect(single[2].x == boxes[2].x)
        #expect(boxes[0].size > 0)
        #expect(boxes[0].x + boxes[0].size == boxes[1].x)
        #expect(boxes[1].x + boxes[1].size + SidebarHeaderLayout.Glass.gap == boxes[2].x)
        #expect(boxes[2].x + boxes[2].size == width - SidebarHeaderLayout.Glass.inset)
    }

    @Test(arguments: [263.0, 328.0])
    func developerMenuSharesReloadWithoutOverlappingHistory(_ width: Double) {
        let glass = SidebarHeaderLayout.Glass.self
        let boxes = glass.navButtons(width: width, canGoForward: true, developer: true)
        #expect(boxes[0].x >= glass.toggleX + glass.size + glass.gap)
        #expect(boxes[0].x + glass.size == boxes[1].x)
        #expect(boxes[1].x + glass.size + glass.gap == boxes[2].x)
        #expect(boxes[2].x + boxes[2].size + glass.menuWidth == width - glass.inset)
    }

    @Test("Full screen has no traffic lights to avoid, so the toggle and Reload stay in a sidebar that is narrow in a window",
          .bug("https://github.com/crabrowser/cra/issues/3056"), arguments: [177.0, 212, 228, 244])
    func fullScreenKeepsTheToggleAndReload(_ width: Double) {
        let glass = SidebarHeaderLayout.Glass.self
        #expect(glass.isNarrow(width: width, fullscreen: false))
        #expect(!glass.isNarrow(width: width, fullscreen: true))
        let boxes = glass.navButtons(width: width, canGoForward: true, fullscreen: true)
        #expect(boxes.map { $0.size } == [36, 36, 36])
        #expect(boxes[0].x >= glass.toggleX(fullscreen: true) + glass.size + glass.gap)
        #expect(boxes[2].x + boxes[2].size == width - glass.inset)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/3056"))
    func theDeveloperMenuStillNeedsItsRoomInFullScreen() {
        let glass = SidebarHeaderLayout.Glass.self
        #expect(glass.isNarrow(width: 176, fullscreen: true))
        #expect(glass.isNarrow(width: 194, fullscreen: true, developer: true))
        #expect(!glass.isNarrow(width: 195, fullscreen: true, developer: true))
        #expect(!glass.isNarrow(width: 245, fullscreen: false))
        #expect(glass.isNarrow(width: 262, fullscreen: false, developer: true))
        #expect(!glass.isNarrow(width: 263, fullscreen: false, developer: true))
        #expect(glass.toggleX(fullscreen: false) == glass.toggleX)
    }

    @Test("On a dark theme a Tinted button wears the address field's fill, on a light one macOS' glass; Clear has neither",
          .bug("https://github.com/crabrowser/cra/issues/3056"))
    func darkThemesFillTheButtonsLikeTheField() throws {
        var settings = GlassControlsChoice.tinted.applied(to: AppSettings())
        settings.liquidGlassSidebarButtons = true
        let tinted = try #require(SidebarHeaderLayout.Glass(settings: settings, supported: true, reduceTransparency: false))
        #expect(tinted.usesFieldFill(dark: true) && !tinted.usesMacOSGlass(dark: true))
        #expect(!tinted.usesFieldFill(dark: false) && tinted.usesMacOSGlass(dark: false))
        settings = GlassControlsChoice.clear.applied(to: settings)
        let clear = try #require(SidebarHeaderLayout.Glass(settings: settings, supported: true, reduceTransparency: false))
        #expect(!clear.usesFieldFill(dark: true) && !clear.usesMacOSGlass(dark: false))
    }
}
