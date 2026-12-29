import Foundation

public struct LiveFolderPluginUpdate: Equatable, Sendable {
    public let addedOrigins: [String]
    public let sessionOrigins: [UUID: [String]]
    public let installedManifest: LiveFolderPluginManifest
    public let installingManifest: LiveFolderPluginManifest

    public init(addedOrigins: [String], sessionOrigins: [UUID: [String]],
                installedManifest: LiveFolderPluginManifest, installingManifest: LiveFolderPluginManifest) {
        self.addedOrigins = addedOrigins
        self.sessionOrigins = sessionOrigins
        self.installedManifest = installedManifest
        self.installingManifest = installingManifest
    }
}

/// What adding a plugin ZIP does when a plugin with the same `id` may already be installed.
public enum LiveFolderPluginInstallPlan: Equatable, Sendable {
    /// No plugin with this `id` is installed.
    case install
    /// The ZIP is a newer version of the installed plugin.
    case update(LiveFolderPluginUpdate)
    /// The installed plugin ships with Cra.
    case builtIn
    case sameVersion
    case olderVersion
    /// One of the two versions isn't dot-separated numbers, so neither is newer.
    case incomparable
    /// The new version asks for a setup value the installed one doesn't, so the folders made from the installed one
    /// have no value for it.
    case setupChanged
    /// At least one existing folder has no valid value for the setup address the new version requires.
    case folderSetupInvalid

    public init(installing new: LiveFolderPluginManifest, installed: LiveFolderPluginManifest?,
                installedIsBuiltIn: Bool, folders: [UUID: LiveFolderPluginConfiguration] = [:]) {
        guard let installed else {
            self = .install
            return
        }
        if installedIsBuiltIn {
            self = .builtIn
            return
        }
        switch Self.compareVersions(new.version, installed.version) {
        case nil: self = .incomparable
        case .orderedSame: self = .sameVersion
        case .orderedAscending: self = .olderVersion
        case .orderedDescending:
            if new.sessionSetting != nil, new.sessionSetting != installed.sessionSetting {
                self = .setupChanged
            } else {
                self = Self.updatePlan(installing: new, installed: installed, folders: folders)
            }
        }
    }

    /// Compares two versions written as numbers joined by `.` (`1.10` is newer than `1.9`, `1.2` equals `1.2.0`).
    /// Returns nil when either one is written any other way.
    public static func compareVersions(_ a: String, _ b: String) -> ComparisonResult? {
        guard var left = digits(of: a), var right = digits(of: b) else { return nil }
        let count = max(left.count, right.count)
        left += Array(repeating: "0", count: count - left.count)
        right += Array(repeating: "0", count: count - right.count)
        for (x, y) in zip(left, right) where x != y {
            // Both have no leading zero, so the longer one is the larger number.
            if x.count != y.count { return x.count < y.count ? .orderedAscending : .orderedDescending }
            return x < y ? .orderedAscending : .orderedDescending
        }
        return .orderedSame
    }

    /// The title and message to show instead of installing, or nil when the ZIP installs or updates the plugin.
    public func refusal(name: String, version: String, installedVersion: String) -> (title: String, message: String)? {
        let title = L10n.tr("Can’t update “\(name)”")
        switch self {
        case .install, .update:
            return nil
        case .builtIn:
            return (title, L10n.tr("“\(name)” comes with Cra and can’t be replaced."))
        case .sameVersion:
            return (title, L10n.tr("Version \(version) of “\(name)” is already installed."))
        case .olderVersion:
            return (title, L10n.tr("Version \(installedVersion) of “\(name)” is already installed, which is newer. To use version \(version) instead, remove the plugin, then add this version."))
        case .incomparable:
            return (title, L10n.tr("Cra can’t tell whether version \(version) of “\(name)” is newer than the installed \(installedVersion). To use it anyway, remove the plugin, then add this version."))
        case .setupChanged:
            return (title, L10n.tr("Version \(version) sets up its folders differently, so your current “\(name)” folders wouldn’t work with it. To use it, delete those folders, remove the plugin, add version \(version), and create the folders again."))
        case .folderSetupInvalid:
            return (title, L10n.tr("Version \(version) can’t use one or more current “\(name)” folders because their setup address is missing or invalid. Fix or delete those folders, then add the plugin again."))
        }
    }

    /// The numbers of a version, each as text (`0` or digits with no leading zero), or nil for any other form.
    private static func digits(of version: String) -> [String]? {
        let numbers = version.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard numbers.allSatisfy({ part in
            !part.isEmpty && part.utf8.allSatisfy { (48...57).contains($0) } && (part == "0" || !part.hasPrefix("0"))
        }) else { return nil }
        return numbers
    }

    private static func updatePlan(installing new: LiveFolderPluginManifest, installed: LiveFolderPluginManifest,
                                   folders: [UUID: LiveFolderPluginConfiguration]) -> Self {
        let matching = folders.filter { $0.value.id == new.id }
        guard !matching.isEmpty else {
            return .update(LiveFolderPluginUpdate(
                addedOrigins: addedOrigins(new: new.sessionOrigins, installed: installed.sessionOrigins),
                sessionOrigins: [:], installedManifest: installed, installingManifest: new))
        }

        var targetOrigins: [UUID: [String]] = [:]
        for (id, folder) in matching {
            guard let origins = try? LiveFolderPluginConfiguration.origins(for: new, settings: folder.settings) else {
                return .folderSetupInvalid
            }
            targetOrigins[id] = origins
        }

        let manifestOrigins = uniqueOrigins(new.sessionOrigins)
        let manifestSet = Set(manifestOrigins.compactMap { try? LiveFolderSessionOrigin($0) })
        let settingOrigins = uniqueOrigins(targetOrigins.values.flatMap { $0 }.filter {
            guard let origin = try? LiveFolderSessionOrigin($0) else { return false }
            return !manifestSet.contains(origin)
        }).compactMap { LiveFolderPluginConfiguration.normalizedAddress($0) }.sorted()
        let candidates = manifestOrigins + settingOrigins
        let added = candidates.filter { candidate in
            guard let origin = try? LiveFolderSessionOrigin(candidate) else { return false }
            return matching.values.contains { folder in
                !Set(folder.sessionOrigins.compactMap { try? LiveFolderSessionOrigin($0) }).contains(origin)
            }
        }
        return .update(LiveFolderPluginUpdate(addedOrigins: added, sessionOrigins: targetOrigins,
                                              installedManifest: installed, installingManifest: new))
    }

    private static func addedOrigins(new: [String], installed: [String]) -> [String] {
        var known = Set(installed.compactMap { try? LiveFolderSessionOrigin($0) })
        var added: [String] = []
        for origin in new {
            guard let normalized = try? LiveFolderSessionOrigin(origin), known.insert(normalized).inserted else { continue }
            added.append(origin)
        }
        return added
    }

    private static func uniqueOrigins(_ origins: [String]) -> [String] {
        var known = Set<LiveFolderSessionOrigin>()
        return origins.filter { origin in
            guard let normalized = try? LiveFolderSessionOrigin(origin) else { return false }
            return known.insert(normalized).inserted
        }
    }
}
