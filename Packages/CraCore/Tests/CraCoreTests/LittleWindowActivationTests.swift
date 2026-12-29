import CraCore
import Testing

/// GitHub #581: a Little Window on a desktop is an ordinary panel, so picking it in Mission Control keeps Cra in front.
struct LittleWindowActivationTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/581")) func onADesktopItActivatesCra() {
        #expect(LittleWindowActivation.space(types: [0]) == .desktop)
        #expect(!LittleWindowActivation.staysNonActivating(on: .desktop))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/186")) func overAnotherAppsFullScreenItStaysNonActivating() {
        #expect(LittleWindowActivation.space(types: [4]) == .fullScreen)
        #expect(LittleWindowActivation.staysNonActivating(on: .fullScreen))
    }

    /// Beside another app on Stage Manager's stage, Cra's browser window in the strip (SARRAF on Discord, 23 Dec 2026): made
    /// an ordinary panel there, the Little Window went to a stage of its own with the browser window under it, and the app
    /// the link came from into the strip (measured on macOS 27.0.1).
    @Test(.bug("https://github.com/crabrowser/cra/issues/607")) func besideAnotherAppInStageManagerItStaysNonActivating() {
        #expect(LittleWindowActivation.staysNonActivating(on: .desktop, browserWindowInStrip: true))
        #expect(!LittleWindowActivation.staysNonActivating(on: .desktop, browserWindowInStrip: false))
        #expect(LittleWindowActivation.staysNonActivating(on: .fullScreen, browserWindowInStrip: false))
        // Picked in Mission Control it keeps Cra in front, with Stage Manager on too (#581).
        #expect(!LittleWindowActivation.staysNonActivating(on: .desktop, browserWindowInStrip: true, missionControl: true))
    }

    @Test func whenTheWindowServerDoesntSayItStaysAsItOpened() {
        #expect(LittleWindowActivation.space(types: []) == .unknown)
        #expect(LittleWindowActivation.space(types: [0, 0]) == .unknown)
        #expect(LittleWindowActivation.space(types: [2]) == .unknown)
        #expect(LittleWindowActivation.staysNonActivating(on: .unknown))
    }
}
