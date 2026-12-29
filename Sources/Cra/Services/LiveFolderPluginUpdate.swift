import Foundation
import CraCore

@MainActor
protocol LiveFolderPluginSidebar: AnyObject {
    func applyLiveFolderPluginSessionOrigins(_ origins: [UUID: [String]])
    func liveFolderPluginConfigurations() -> [UUID: LiveFolderPluginConfiguration]
    func saveSidebarNow() -> Bool
}

struct LiveFolderPluginInstallConfirmation: Equatable {
    let decision: LiveFolderPluginInstallPlan
    let installing: LiveFolderPluginPackage
    let installed: LiveFolderPluginPackage?

    init(
        installingAt installingDirectory: URL,
        installedAt installedDirectory: URL?,
        installedIsBuiltIn: Bool,
        folders: [UUID: LiveFolderPluginConfiguration]
    ) throws {
        installing = try LiveFolderPluginPackage(directory: installingDirectory)
        installed = try installedDirectory.map(LiveFolderPluginPackage.init(directory:))
        decision = LiveFolderPluginInstallPlan(
            installing: installing.manifest,
            installed: installed?.manifest,
            installedIsBuiltIn: installedIsBuiltIn,
            folders: folders
        )
    }
}

struct LiveFolderPluginUpdateJournal: Codable, Equatable {
    let pluginID: String
    let installedDirectory: URL
    let oldSessionOrigins: [UUID: [String]]
}

enum LiveFolderPluginUpdateError: LocalizedError {
    case cleanupFailed(primary: any Error, cleanup: any Error, recoveryURL: URL)
    case recoveryFailed(primary: any Error, recovery: any Error, recoveryURL: URL)

    var errorDescription: String? {
        switch self {
        case .cleanupFailed(let primary, let cleanup, let recoveryURL):
            return L10n.tr("The update failed (\(primary.localizedDescription)), and its recovery information could not be removed (\(cleanup.localizedDescription)). Recovery information remains at \(recoveryURL.path).")
        case .recoveryFailed(let primary, let recovery, let recoveryURL):
            return L10n.tr("The update failed (\(primary.localizedDescription)), and the old plugin could not be restored (\(recovery.localizedDescription)). Recovery information remains at \(recoveryURL.path).")
        }
    }
}

struct LiveFolderPluginPreparedUpdate {
    fileprivate let oldOrigins: [UUID: [String]]
    fileprivate let replacement: LiveFolderPluginReplacement
}

final class LiveFolderPluginUpdateOperation {
    typealias Origins = [UUID: [String]]
    typealias ApplyOrigins = (Origins) -> Void
    typealias BeginReplacement = (URL, URL) throws -> LiveFolderPluginReplacement
    typealias Load = () async throws -> Void
    typealias ReadOrigins = () -> Origins
    typealias SaveOrigins = () throws -> Void

    private let applyOrigins: ApplyOrigins
    private let beginReplacement: BeginReplacement
    private let installed: URL
    private let journalURL: URL
    private let loadNew: Load
    private let loadOld: Load
    private let pluginID: String
    private let readOrigins: ReadOrigins
    private let saveOrigins: SaveOrigins
    private let source: URL

    init(
        pluginID: String,
        installed: URL,
        source: URL,
        journalURL: URL,
        readOrigins: @escaping ReadOrigins,
        applyOrigins: @escaping ApplyOrigins,
        saveOrigins: @escaping SaveOrigins,
        loadNew: @escaping Load,
        loadOld: @escaping Load,
        beginReplacement: @escaping BeginReplacement = {
            try LiveFolderPluginInstaller.beginReplacing(installed: $0, with: $1)
        }
    ) {
        self.applyOrigins = applyOrigins
        self.beginReplacement = beginReplacement
        self.installed = installed
        self.journalURL = journalURL
        self.loadNew = loadNew
        self.loadOld = loadOld
        self.pluginID = pluginID
        self.readOrigins = readOrigins
        self.saveOrigins = saveOrigins
        self.source = source
    }

    func run(newOrigins: Origins) async throws {
        let prepared = try prepare(oldOrigins: readOrigins())
        try await finish(prepared, newOrigins: newOrigins)
    }

    /// Writes the recovery journal and starts replacement without suspending the caller's actor.
    func prepare(oldOrigins: Origins) throws -> LiveFolderPluginPreparedUpdate {
        let journal = LiveFolderPluginUpdateJournal(
            pluginID: pluginID,
            installedDirectory: installed,
            oldSessionOrigins: oldOrigins
        )
        try JSONEncoder().encode(journal).write(to: journalURL, options: .atomic)

        do {
            return LiveFolderPluginPreparedUpdate(
                oldOrigins: oldOrigins,
                replacement: try beginReplacement(installed, source)
            )
        } catch {
            let primary = error
            do {
                try FileManager.default.removeItem(at: journalURL)
            } catch {
                throw LiveFolderPluginUpdateError.cleanupFailed(
                    primary: primary,
                    cleanup: error,
                    recoveryURL: journalURL
                )
            }
            if case .rollbackFailed(let replacementPrimary, let recovery, let backup) = primary as? LiveFolderPluginReplacementError {
                throw LiveFolderPluginUpdateError.recoveryFailed(
                    primary: replacementPrimary ?? primary,
                    recovery: recovery,
                    recoveryURL: backup
                )
            }
            throw primary
        }
    }

    func finish(_ prepared: LiveFolderPluginPreparedUpdate, newOrigins: Origins) async throws {
        do {
            try await loadNew()
            applyOrigins(newOrigins)
            try saveOrigins()
            try FileManager.default.removeItem(at: journalURL)
            prepared.replacement.commit()
        } catch {
            let primary = error
            applyOrigins(prepared.oldOrigins)

            var recoveryError: (any Error)?
            do {
                try saveOrigins()
            } catch {
                recoveryError = error
            }

            var filesRestored = false
            do {
                try prepared.replacement.rollback()
                filesRestored = true
            } catch {
                if recoveryError == nil { recoveryError = error }
            }

            if filesRestored {
                do {
                    try await loadOld()
                } catch {
                    if recoveryError == nil { recoveryError = error }
                }
            }

            if let recoveryError {
                let recoveryURL: URL
                if let replacementError = recoveryError as? LiveFolderPluginReplacementError {
                    recoveryURL = replacementError.backup
                } else {
                    recoveryURL = journalURL
                }
                throw LiveFolderPluginUpdateError.recoveryFailed(
                    primary: primary,
                    recovery: recoveryError,
                    recoveryURL: recoveryURL
                )
            }

            do {
                try FileManager.default.removeItem(at: journalURL)
            } catch {
                throw LiveFolderPluginUpdateError.cleanupFailed(
                    primary: primary,
                    cleanup: error,
                    recoveryURL: journalURL
                )
            }
            throw primary
        }
    }

    func recoverIfNeeded() async throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: journalURL.path) else {
            try LiveFolderPluginInstaller.recover(in: installed.deletingLastPathComponent())
            return
        }

        let journal = try JSONDecoder().decode(
            LiveFolderPluginUpdateJournal.self,
            from: Data(contentsOf: journalURL)
        )
        guard journal.pluginID == pluginID,
              journal.installedDirectory.standardizedFileURL.path == installed.standardizedFileURL.path
        else {
            throw CocoaError(.fileReadCorruptFile)
        }

        try LiveFolderPluginInstaller.rollbackPending(installed: installed)
        applyOrigins(journal.oldSessionOrigins)
        try saveOrigins()
        try await loadOld()
        try fileManager.removeItem(at: journalURL)
    }
}
