import CraCore
import Testing

/// Who may touch the note that brings the "Cra updated!" card, and which launch it is for (UpdateMarker).
struct UpdateMarkerTests {
    /// Victor's own Cra came up without its card on 1.0.7's release day: a scenario's copy had started in between.
    @Test func aCopyOnItsOwnDataFolderLeavesTheInstalledCrasNoteAlone() {
        #expect(!UpdateMarker.isOurs(dataFolder: "/tmp/cra-scenario.x", bundleID: "dk.kildahl.cra"))
        #expect(UpdateMarker.isOurs(dataFolder: nil, bundleID: "dk.kildahl.cra"), "the installed Cra")
        #expect(UpdateMarker.isOurs(dataFolder: "", bundleID: "dk.kildahl.cra"), "an empty CRA_DATA_DIR is the default folder")
        #expect(UpdateMarker.isOurs(dataFolder: "/tmp/data", bundleID: "dk.kildahl.cra.updatetest"), "defaults of its own")
        #expect(UpdateMarker.isOurs(dataFolder: "/tmp/data", bundleID: nil))
    }

    @Test func onlyTheBuildTheNoteNamesIsAfterAnUpdate() {
        #expect(UpdateMarker.isFirstLaunch(noted: "202612282025", running: "202612282025"))
        #expect(!UpdateMarker.isFirstLaunch(noted: "202612282025", running: "202612262240"))
        #expect(!UpdateMarker.isFirstLaunch(noted: "202612282025", running: nil))
        #expect(!UpdateMarker.isFirstLaunch(noted: nil, running: "202612282025"))
        #expect(!UpdateMarker.isFirstLaunch(noted: nil, running: nil))
        #expect(!UpdateMarker.isFirstLaunch(noted: "", running: ""))
    }
}
