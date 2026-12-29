import Foundation

/// The build an update was about to start, noted in the app's defaults just before the old Cra quits. The first launch of
/// that build shows the "Cra updated!" card and clears the note.
///
/// Every copy of Cra with the installed one's bundle ID shares those defaults, so a copy that starts between the quit and
/// the new version's first launch could clear the note, and the card never came (a scenario's copy did, on 1.0.7's
/// release day).
public enum UpdateMarker {
    /// The installed Cra's bundle ID, whose defaults the note is in.
    public static let installedBundleID = "dk.kildahl.cra"

    /// Whether this copy may read, write or clear the note. One on a data folder of its own (CRA_DATA_DIR: a scenario, a
    /// test copy, another session's build) leaves the installed Cra's alone; with a bundle ID of its own too
    /// (scripts/test-update.sh) the defaults are its own, and so is the note.
    public static func isOurs(dataFolder: String?, bundleID: String?) -> Bool {
        (dataFolder ?? "").isEmpty || bundleID != installedBundleID
    }

    /// Whether this launch is the first of the build the note names. Any other build leaves the note where it is, for the
    /// one it names.
    public static func isFirstLaunch(noted: String?, running: String?) -> Bool {
        guard let noted, !noted.isEmpty else { return false }
        return noted == running
    }
}
