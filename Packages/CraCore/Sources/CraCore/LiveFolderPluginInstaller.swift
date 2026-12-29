import Foundation

public enum LiveFolderPluginReplacementError: LocalizedError {
    case rollbackFailed(primary: (any Error)?, recovery: any Error, backup: URL)

    public var backup: URL {
        switch self {
        case .rollbackFailed(_, _, let backup): backup
        }
    }

    public var errorDescription: String? {
        switch self {
        case .rollbackFailed(let primary, let recovery, let backup):
            if let primary {
                return L10n.tr("The update failed (\(primary.localizedDescription)), and the old plugin could not be restored (\(recovery.localizedDescription)). The backup remains at \(backup.path).")
            }
            return L10n.tr("The old plugin could not be restored (\(recovery.localizedDescription)). The backup remains at \(backup.path).")
        }
    }
}

/// A live folder plugin replacement whose old version remains available until the update is committed.
public final class LiveFolderPluginReplacement {
    public let installed: URL
    public let backup: URL
    public let marker: URL

    private enum State {
        case committed
        case pending
        case rolledBack
    }

    private let staged: URL
    private let move: (URL, URL) throws -> Void
    private var state = State.pending

    fileprivate init(
        installed: URL,
        backup: URL,
        marker: URL,
        staged: URL,
        move: @escaping (URL, URL) throws -> Void
    ) {
        self.installed = installed
        self.backup = backup
        self.marker = marker
        self.staged = staged
        self.move = move
    }

    /// Makes the installed version permanent and removes the recovery files.
    public func commit() {
        guard state == .pending else { return }
        state = .committed
        try? FileManager.default.removeItem(at: backup)
        if !FileManager.default.fileExists(atPath: backup.path) {
            try? FileManager.default.removeItem(at: marker)
        }
    }

    /// Restores the old version and removes the recovery files. Repeated terminal operations have no effect.
    public func rollback() throws {
        guard state == .pending else { return }
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: marker.path), fileManager.fileExists(atPath: backup.path) else { return }
        do {
            if fileManager.fileExists(atPath: installed.path) {
                try fileManager.removeItem(at: installed)
            }
            try move(backup, installed)
        } catch {
            throw LiveFolderPluginReplacementError.rollbackFailed(primary: nil, recovery: error, backup: backup)
        }
        state = .rolledBack
        try? fileManager.removeItem(at: staged)
        try fileManager.removeItem(at: marker)
    }
}

/// Replaces installed live folder plugin directories while keeping enough state to recover interrupted updates.
public enum LiveFolderPluginInstaller {
    private struct Marker: Codable {
        let backup: String
        let installed: String
        let staged: String
    }

    private struct RecoveryPaths {
        let backup: URL
        let installed: URL
        let staged: URL
    }

    private static let markerPrefix = ".replacement-"
    private static let markerSuffix = ".json"

    private static func child(named name: String, in parent: URL, prefix: String? = nil) throws -> URL {
        guard !name.isEmpty,
              name != ".",
              name != "..",
              !(name as NSString).isAbsolutePath,
              (name as NSString).lastPathComponent == name,
              prefix.map({ name.hasPrefix($0) }) ?? true
        else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return parent.appendingPathComponent(name)
    }

    private static func markerURLs(in parent: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(
            at: parent,
            includingPropertiesForKeys: nil,
            options: [.skipsSubdirectoryDescendants]
        )
        .filter {
            $0.lastPathComponent.hasPrefix(markerPrefix)
                && $0.lastPathComponent.hasSuffix(markerSuffix)
        }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func paths(from markerURL: URL, in parent: URL) throws -> RecoveryPaths {
        let markerName = markerURL.lastPathComponent
        let identifierStart = markerName.index(markerName.startIndex, offsetBy: markerPrefix.count)
        let identifierEnd = markerName.index(markerName.endIndex, offsetBy: -markerSuffix.count)
        let identifier = String(markerName[identifierStart..<identifierEnd])
        guard UUID(uuidString: identifier) != nil else {
            throw CocoaError(.fileReadCorruptFile)
        }

        let marker = try JSONDecoder().decode(Marker.self, from: Data(contentsOf: markerURL))
        let expectedBackup = ".replaced-\(identifier)"
        let expectedStaged = ".install-\(identifier)"
        guard marker.backup == expectedBackup,
              marker.staged == expectedStaged,
              marker.installed != marker.backup,
              marker.installed != marker.staged,
              !marker.installed.hasPrefix(".install-"),
              !marker.installed.hasPrefix(".replaced-"),
              !marker.installed.hasPrefix(markerPrefix)
        else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return try RecoveryPaths(
            backup: child(named: marker.backup, in: parent),
            installed: child(named: marker.installed, in: parent),
            staged: child(named: marker.staged, in: parent)
        )
    }

    /// Starts replacing `installed` with a copy of `source`, retaining the old version until commit or rollback.
    public static func beginReplacing(
        installed: URL,
        with source: URL,
        move: @escaping (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) }
    ) throws -> LiveFolderPluginReplacement {
        let fileManager = FileManager.default
        let parent = installed.deletingLastPathComponent()
        for markerURL in try markerURLs(in: parent) {
            let recovery = try paths(from: markerURL, in: parent)
            if recovery.installed.standardizedFileURL.path == installed.standardizedFileURL.path {
                throw CocoaError(.fileWriteFileExists)
            }
        }
        let identifier = UUID().uuidString
        let staged = parent.appendingPathComponent(".install-\(identifier)")
        let backup = parent.appendingPathComponent(".replaced-\(identifier)")
        let marker = parent.appendingPathComponent("\(markerPrefix)\(identifier)\(markerSuffix)")
        let record = Marker(
            backup: backup.lastPathComponent,
            installed: installed.lastPathComponent,
            staged: staged.lastPathComponent
        )

        try fileManager.copyItem(at: source, to: staged)
        do {
            try JSONEncoder().encode(record).write(to: marker, options: .atomic)
        } catch {
            try? fileManager.removeItem(at: staged)
            throw error
        }

        do {
            try move(installed, backup)
        } catch {
            try? fileManager.removeItem(at: staged)
            try? fileManager.removeItem(at: marker)
            throw error
        }

        do {
            try move(staged, installed)
        } catch {
            let primary = error
            do {
                try move(backup, installed)
            } catch {
                try? fileManager.removeItem(at: staged)
                throw LiveFolderPluginReplacementError.rollbackFailed(
                    primary: primary,
                    recovery: error,
                    backup: backup
                )
            }
            try? fileManager.removeItem(at: staged)
            try? fileManager.removeItem(at: marker)
            throw primary
        }

        return LiveFolderPluginReplacement(
            installed: installed,
            backup: backup,
            marker: marker,
            staged: staged,
            move: move
        )
    }

    /// Restores the backup recorded for `installed` after an interrupted update.
    public static func rollbackPending(installed: URL) throws {
        let fileManager = FileManager.default
        let parent = installed.deletingLastPathComponent()
        var firstError: (any Error)?

        for markerURL in try markerURLs(in: parent) {
            do {
                let recovery = try paths(from: markerURL, in: parent)
                guard recovery.installed.standardizedFileURL.path == installed.standardizedFileURL.path else { continue }
                try? fileManager.removeItem(at: recovery.staged)
                guard fileManager.fileExists(atPath: recovery.backup.path) else {
                    guard fileManager.fileExists(atPath: installed.path) else {
                        throw LiveFolderPluginReplacementError.rollbackFailed(
                            primary: nil,
                            recovery: CocoaError(.fileNoSuchFile),
                            backup: recovery.backup
                        )
                    }
                    try fileManager.removeItem(at: markerURL)
                    continue
                }
                do {
                    if fileManager.fileExists(atPath: installed.path) {
                        try fileManager.removeItem(at: installed)
                    }
                    try fileManager.moveItem(at: recovery.backup, to: installed)
                    try fileManager.removeItem(at: markerURL)
                } catch {
                    throw LiveFolderPluginReplacementError.rollbackFailed(
                        primary: nil,
                        recovery: error,
                        backup: recovery.backup
                    )
                }
            } catch {
                if firstError == nil { firstError = error }
            }
        }

        if let firstError { throw firstError }
    }

    /// Resolves replacement markers after the app-level update journal has been committed.
    public static func recover(in parent: URL) throws {
        let fileManager = FileManager.default
        var firstError: (any Error)?

        for markerURL in try markerURLs(in: parent) {
            do {
                let recovery = try paths(from: markerURL, in: parent)
                if fileManager.fileExists(atPath: recovery.staged.path) {
                    try fileManager.removeItem(at: recovery.staged)
                }
                let installedExists = fileManager.fileExists(atPath: recovery.installed.path)
                let backupExists = fileManager.fileExists(atPath: recovery.backup.path)

                if !installedExists && backupExists {
                    try fileManager.moveItem(at: recovery.backup, to: recovery.installed)
                } else if installedExists && backupExists {
                    try fileManager.removeItem(at: recovery.backup)
                } else if !installedExists {
                    throw CocoaError(.fileNoSuchFile)
                }
                try fileManager.removeItem(at: markerURL)
            } catch {
                if firstError == nil { firstError = error }
            }
        }

        if let entries = try? fileManager.contentsOfDirectory(
            at: parent,
            includingPropertiesForKeys: nil,
            options: [.skipsSubdirectoryDescendants]
        ) {
            for staged in entries where staged.lastPathComponent.hasPrefix(".install-") {
                do {
                    try fileManager.removeItem(at: staged)
                } catch {
                    if firstError == nil { firstError = error }
                }
            }
        }

        if let firstError { throw firstError }
    }
}
