import CraCore
import Foundation
import Testing

/// #3051: a download Chromium holds as insecure or dangerous was listed as one that never finished.
struct DownloadHoldTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func held(_ hold: DownloadHold, path: String = "/tmp/held.zip") -> DownloadList.Live {
        var l = DownloadList.Live(id: 7, name: "held.zip", path: path, started: now, received: 500, total: 500, percent: 100, updated: now)
        l.hold = hold
        return l
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/3051")) func theRowSaysWhyInPlaceOfTheBytes() {
        #expect(DownloadRow.subtitle(held(.insecure).row, now: now) == "Insecure download")
        #expect(DownloadRow.subtitle(held(.dangerous).row, now: now) == "Dangerous download")
        #expect(DownloadRow.subtitle(held(.blocked).row, now: now) == "Blocked download")
    }

    /// Not running: no ring, nothing for ⌘Q to ask about, and the bin over the Library button doesn't wait for it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/3051")) func itIsNoRunningDownload() {
        let l = held(.insecure)
        #expect(!l.running)
        #expect(DownloadList.progress([l]) == nil)
        #expect(!DownloadList.holdsBin([l], now: now))
        #expect(DownloadsTrayRow.picture(finished: false, running: l.running, held: true) == .typeIcon)
        var kept = l
        kept.hold = nil
        #expect(kept.running)
    }

    /// One that ended says so, whatever held it before.
    @Test(.bug("https://github.com/crabrowser/cra/issues/3051")) func anEndGoesBeforeTheHold() {
        var l = held(.dangerous)
        l.cancelled = true
        #expect(l.row == .cancelled)
        #expect(DownloadMenu.sections(for: .live(l), fileExists: { _ in true }) == [[.hide]])
    }

    /// Keep is in the row for an insecure file alone; a dangerous one's is in the menu, and a policy's block has none.
    @Test(.bug("https://github.com/crabrowser/cra/issues/3051"), arguments: [
        (DownloadHold.insecure, [DownloadHold.Answer.keep, .discard], [DownloadMenu.Action.keep, .discard], false),
        (.dangerous, [.discard], [.keep, .discard], true),
        (.blocked, [.discard], [.discard], false),
    ])
    func whereKeepAndDiscardAre(hold: DownloadHold, row: [DownloadHold.Answer], menu: [DownloadMenu.Action], more: Bool) {
        #expect(hold.rowAnswers == row)
        #expect(hold.showsMore == more)
        // Also when a file already stands at its path: that is another one.
        #expect(DownloadMenu.sections(for: .live(held(hold)), fileExists: { _ in true }) == [menu])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/3051")) func theWords() {
        #expect([DownloadHold.Answer.keep, .discard].map(\.title) == ["Keep", "Discard"])
        #expect([DownloadHold.Answer.keep, .discard].map { DownloadMenu.title($0.menuAction, kind: .zip, fileName: "held.zip") }
            == ["Keep Download", "Discard Download"])
    }

    /// A reason a later engine adds is treated as the strictest one: no Keep.
    @Test(.bug("https://github.com/crabrowser/cra/issues/3051")) func theEnginesReasons() {
        #expect((1 ... 3).map(DownloadHold.init(reason:)) == [.insecure, .dangerous, .blocked])
        #expect(DownloadHold(reason: 9) == .blocked)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/3051")) func theButtonsShade() {
        for light in [true, false] {
            let rest = DownloadHoldButtons.fill(hovered: false, light: light), hover = DownloadHoldButtons.fill(hovered: true, light: light)
            #expect(rest == Design.Ink.rowHover(light: light))
            #expect(hover.white == rest.white && hover.alpha > rest.alpha)
        }
    }

    /// An agent is told why its download failed.
    @Test(.bug("https://github.com/crabrowser/cra/issues/3051")) func whatAnAgentIsTold() {
        #expect(MCPDownloadFailure.held(.insecure).message.contains("insecure"))
        #expect(MCPDownloadFailure.held(.dangerous).message.contains("dangerous"))
        #expect(MCPDownloadFailure.held(.blocked).message.contains("dangerous"))
    }

    /// An automatic update restart can come while no one is at the Mac, and would drop a held file nobody has answered.
    @Test(.bug("https://github.com/crabrowser/cra/issues/3051"))
    func anUpdateRestartWaitsForTheAnswer() {
        var row = DownloadList.Live(id: 1, name: "pack.zip", path: "/tmp/pack.zip", started: .now, received: 5, total: 5, percent: 100, updated: .now)
        #expect(DownloadList.updateBlocker([]) == nil)
        #expect(DownloadList.updateBlocker([row]) == "a download is in progress")
        for hold in DownloadHold.allCases {
            row.hold = hold
            #expect(DownloadList.updateBlocker([row]) == "a download waits for Keep or Discard")
        }
        row.cancelled = true
        #expect(DownloadList.updateBlocker([row]) == nil, "discarded: nothing is left to answer")
        row.cancelled = false
        row.failed = true
        #expect(DownloadList.updateBlocker([row]) == nil)
    }
}
