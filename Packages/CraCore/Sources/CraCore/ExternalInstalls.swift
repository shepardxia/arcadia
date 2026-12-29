import Foundation

/// Extensions Chromium installs by itself from a descriptor in the data folder's "External Extensions" (`<id>.json`,
/// as an app that ships an extension leaves one). Such an install outranks the profile's own, so a Web Store install
/// the descriptor also names goes from location 1 to 6 at the next launch. They are the person's extensions: Cra
/// lists them as it lists a profile's own installs.
public enum ExternalInstalls {
    /// Locations 2 and 6 in Chromium's extensions.settings: EXTERNAL_PREF (the descriptor names a .crx) and
    /// EXTERNAL_PREF_DOWNLOAD (an update URL). Chromium's own component extensions (5, 10) are not the person's.
    public static let locations: Set<Int> = [2, 6]

    /// Whether a profile's extensions.settings entry is an external install of an extension the Web Store has, which
    /// Cra can get there for another profile as it does a store install.
    public static func isFromWebStore(settings entry: [String: Any]?) -> Bool {
        guard let entry, let location = entry["location"] as? Int else { return false }
        return locations.contains(location) && (entry["from_webstore"] as? Bool) == true
    }
}
