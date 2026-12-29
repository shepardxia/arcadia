import CraCore
import Foundation
import Testing

/// Replacing an installed plugin's folder with a new version, or putting the old one back.
struct LiveFolderPluginInstallerTests {
    /// A temporary folder holding `plugins/<id>` (main.js "old") and `new/<id>` (main.js "new").
    private struct Fixture {
        let root: URL
        let parent: URL
        let installed: URL
        let source: URL

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("cra-installer-\(UUID().uuidString)")
            parent = root.appendingPathComponent("plugins")
            installed = parent.appendingPathComponent("example")
            source = root.appendingPathComponent("new").appendingPathComponent("example")
            for (directory, text) in [(installed, "old"), (source, "new")] {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try text.write(to: directory.appendingPathComponent("main.js"), atomically: true, encoding: .utf8)
            }
        }

        func remove() { try? FileManager.default.removeItem(at: root) }

        func text(of directory: URL) throws -> String {
            try String(contentsOf: directory.appendingPathComponent("main.js"), encoding: .utf8)
        }

        /// The working copies and recovery markers the installer leaves next to the plugin.
        func leftovers() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: parent.path)
                .filter {
                    $0.hasPrefix(".install-") || $0.hasPrefix(".replaced-")
                        || $0.hasPrefix(".replacement-")
                }
                .sorted()
        }
    }

    @Test func keepsTheOldCopyUntilCommit() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }

        let replacement = try LiveFolderPluginInstaller.beginReplacing(
            installed: fixture.installed,
            with: fixture.source
        )

        #expect(try fixture.text(of: fixture.installed) == "new")
        #expect(try fixture.text(of: replacement.backup) == "old")
        #expect(FileManager.default.fileExists(atPath: replacement.marker.path))
        #expect(FileManager.default.fileExists(atPath: fixture.source.path))  // copied, not moved

        replacement.commit()

        #expect(!FileManager.default.fileExists(atPath: replacement.backup.path))
        #expect(!FileManager.default.fileExists(atPath: replacement.marker.path))
    }

    @Test func rollbackRestoresTheOldCopy() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }

        let replacement = try LiveFolderPluginInstaller.beginReplacing(
            installed: fixture.installed,
            with: fixture.source
        )
        try replacement.rollback()

        #expect(try fixture.text(of: fixture.installed) == "old")
        #expect(try fixture.leftovers() == [])
    }

    @Test func repeatedRollbackLeavesTheRestoredCopyInstalled() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let replacement = try LiveFolderPluginInstaller.beginReplacing(
            installed: fixture.installed,
            with: fixture.source
        )

        try replacement.rollback()
        try replacement.rollback()

        #expect(try fixture.text(of: fixture.installed) == "old")
        #expect(try fixture.leftovers() == [])
    }

    @Test func rollbackAfterCommitLeavesTheCommittedCopyInstalled() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let replacement = try LiveFolderPluginInstaller.beginReplacing(
            installed: fixture.installed,
            with: fixture.source
        )

        replacement.commit()
        try replacement.rollback()

        #expect(try fixture.text(of: fixture.installed) == "new")
        #expect(try fixture.leftovers() == [])
    }

    @Test func rejectsASecondPendingReplacementForTheSameInstalledPath() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let replacement = try LiveFolderPluginInstaller.beginReplacing(
            installed: fixture.installed,
            with: fixture.source
        )
        #expect(try fixture.leftovers().count == 2)

        #expect(throws: (any Error).self) {
            try LiveFolderPluginInstaller.beginReplacing(
                installed: fixture.installed,
                with: fixture.source
            )
        }

        #expect(try fixture.text(of: fixture.installed) == "new")
        #expect(try fixture.text(of: replacement.backup) == "old")
        #expect(try fixture.leftovers().count == 2)
        try replacement.rollback()
        #expect(try fixture.text(of: fixture.installed) == "old")
        #expect(try fixture.leftovers() == [])
    }

    @Test func keepsTheOldPluginWhenTheNewOneCannotBeMovedIn() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var calls = 0

        #expect(throws: (any Error).self) {
            try LiveFolderPluginInstaller.beginReplacing(installed: fixture.installed, with: fixture.source, move: { from, to in
                calls += 1
                if to == fixture.installed && from.lastPathComponent.hasPrefix(".install-") {
                    throw CocoaError(.fileWriteUnknown)
                }
                try FileManager.default.moveItem(at: from, to: to)
            })
        }

        #expect(calls == 3)  // the old one out, the new one failing in, the old one back
        #expect(try fixture.text(of: fixture.installed) == "old")
        #expect(try fixture.leftovers() == [])
    }

    @Test func keepsTheOldPluginWhenItCannotBeMovedOut() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }

        #expect(throws: (any Error).self) {
            try LiveFolderPluginInstaller.beginReplacing(installed: fixture.installed, with: fixture.source, move: { _, _ in
                throw CocoaError(.fileWriteUnknown)
            })
        }

        #expect(try fixture.text(of: fixture.installed) == "old")
        #expect(try fixture.leftovers() == [])
    }

    @Test func keepsTheOldPluginWhenTheSourceIsMissing() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }

        #expect(throws: (any Error).self) {
            try LiveFolderPluginInstaller.beginReplacing(installed: fixture.installed, with: fixture.source.appendingPathComponent("missing"))
        }

        #expect(try fixture.text(of: fixture.installed) == "old")
        #expect(try fixture.leftovers() == [])
    }

    @Test func recoveryRestoresABackupWhenInstalledIsAbsent() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let replacement = try LiveFolderPluginInstaller.beginReplacing(
            installed: fixture.installed,
            with: fixture.source
        )
        try FileManager.default.removeItem(at: fixture.installed)

        try LiveFolderPluginInstaller.rollbackPending(installed: replacement.installed)

        #expect(try fixture.text(of: fixture.installed) == "old")
        #expect(try fixture.leftovers() == [])
    }

    @Test func rollbackPendingKeepsTheMarkerWhenInstalledAndBackupAreAbsent() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let replacement = try LiveFolderPluginInstaller.beginReplacing(
            installed: fixture.installed,
            with: fixture.source
        )
        try FileManager.default.removeItem(at: replacement.installed)
        try FileManager.default.removeItem(at: replacement.backup)

        do {
            try LiveFolderPluginInstaller.rollbackPending(installed: replacement.installed)
            Issue.record("Expected rollback recovery to fail")
        } catch let error as LiveFolderPluginReplacementError {
            #expect(error.backup == replacement.backup)
        }

        #expect(!FileManager.default.fileExists(atPath: replacement.installed.path))
        #expect(FileManager.default.fileExists(atPath: replacement.marker.path))
    }

    @Test func recoveryCommitsWhenInstalledAndBackupBothExist() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        _ = try LiveFolderPluginInstaller.beginReplacing(
            installed: fixture.installed,
            with: fixture.source
        )

        try LiveFolderPluginInstaller.recover(in: fixture.parent)

        #expect(try fixture.text(of: fixture.installed) == "new")
        #expect(try fixture.leftovers() == [])
    }

    @Test func recoveryRemovesAnAbandonedStagingCopy() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let replacement = try LiveFolderPluginInstaller.beginReplacing(
            installed: fixture.installed,
            with: fixture.source
        )
        try replacement.rollback()
        try FileManager.default.createDirectory(
            at: fixture.parent.appendingPathComponent(".install-abandoned"),
            withIntermediateDirectories: false
        )

        try LiveFolderPluginInstaller.recover(in: fixture.parent)

        #expect(try fixture.text(of: fixture.installed) == "old")
        #expect(try fixture.leftovers() == [])
    }

    @Test func rollbackFailureReportsTheBackup() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var movesToInstalled = 0
        let replacement = try LiveFolderPluginInstaller.beginReplacing(
            installed: fixture.installed,
            with: fixture.source,
            move: { from, to in
                if to == fixture.installed {
                    movesToInstalled += 1
                    if movesToInstalled == 2 { throw CocoaError(.fileWriteUnknown) }
                }
                try FileManager.default.moveItem(at: from, to: to)
            }
        )

        do {
            try replacement.rollback()
            Issue.record("Expected rollback to fail")
        } catch let error as LiveFolderPluginReplacementError {
            #expect(error.backup == replacement.backup)
            #expect(error.errorDescription?.contains(replacement.backup.path) == true)
            #expect(FileManager.default.fileExists(atPath: replacement.backup.path))
            #expect(FileManager.default.fileExists(atPath: replacement.marker.path))
        }
    }

    @Test(arguments: [
        #"{"backup":"../outside","installed":"example","staged":".install-invalid"}"#,
        #"{"backup":".replaced-invalid","installed":"../outside","staged":".install-invalid"}"#,
        #"{"backup":".replaced-invalid","installed":"example","staged":"../outside"}"#,
    ])
    func recoveryRejectsMarkerBasenamesOutsideThePluginDirectory(_ invalidMarker: String) throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let replacement = try LiveFolderPluginInstaller.beginReplacing(
            installed: fixture.installed,
            with: fixture.source
        )
        let outside = fixture.root.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: false)
        try Data(invalidMarker.utf8).write(to: replacement.marker, options: .atomic)

        #expect(throws: (any Error).self) {
            try LiveFolderPluginInstaller.recover(in: fixture.parent)
        }

        #expect(FileManager.default.fileExists(atPath: outside.path))
        #expect(FileManager.default.fileExists(atPath: replacement.marker.path))
    }

    @Test func recoveryRejectsMarkerPathsFromAnotherTransaction() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let replacement = try LiveFolderPluginInstaller.beginReplacing(
            installed: fixture.installed,
            with: fixture.source
        )
        let otherBackup = fixture.parent.appendingPathComponent(".replaced-other")
        try FileManager.default.createDirectory(at: otherBackup, withIntermediateDirectories: false)
        let invalidMarker = #"{"backup":".replaced-other","installed":"example","staged":".install-other"}"#
        try Data(invalidMarker.utf8).write(to: replacement.marker, options: .atomic)

        #expect(throws: (any Error).self) {
            try LiveFolderPluginInstaller.recover(in: fixture.parent)
        }

        #expect(try fixture.text(of: fixture.installed) == "new")
        #expect(FileManager.default.fileExists(atPath: otherBackup.path))
        #expect(FileManager.default.fileExists(atPath: replacement.backup.path))
        #expect(FileManager.default.fileExists(atPath: replacement.marker.path))
    }

    @Test func recoveryRejectsAnInstalledPathAliasedToTheBackup() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let replacement = try LiveFolderPluginInstaller.beginReplacing(
            installed: fixture.installed,
            with: fixture.source
        )
        let backupName = replacement.backup.lastPathComponent
        let stagedName = backupName.replacingOccurrences(of: ".replaced-", with: ".install-")
        let invalidMarker = """
            {"backup":"\(backupName)","installed":"\(backupName)","staged":"\(stagedName)"}
            """
        try Data(invalidMarker.utf8).write(to: replacement.marker, options: .atomic)

        #expect(throws: (any Error).self) {
            try LiveFolderPluginInstaller.recover(in: fixture.parent)
        }

        #expect(try fixture.text(of: fixture.installed) == "new")
        #expect(try fixture.text(of: replacement.backup) == "old")
        #expect(FileManager.default.fileExists(atPath: replacement.marker.path))
    }

    @Test func leavesTheOldPluginInItsWorkingCopyWhenPuttingItBackFails() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var calls = 0

        do {
            try LiveFolderPluginInstaller.beginReplacing(installed: fixture.installed, with: fixture.source, move: { from, to in
                calls += 1
                if calls == 2 { throw CocoaError(.fileWriteUnknown) }  // the new version in
                if calls == 3 { throw CocoaError(.fileWriteNoPermission) }  // the old version back
                try FileManager.default.moveItem(at: from, to: to)
            })
            Issue.record("Expected replacement to fail")
        } catch let error as LiveFolderPluginReplacementError {
            guard case .rollbackFailed(let primary as CocoaError, let recovery as CocoaError, let backup) = error else {
                Issue.record("Expected rollback failure details")
                return
            }
            #expect(primary.code == .fileWriteUnknown)
            #expect(recovery.code == .fileWriteNoPermission)
            #expect(error.backup == backup)
        }

        #expect(calls == 3)
        let kept = try fixture.leftovers()
        #expect(kept.count == 2)
        #expect(kept.contains { $0.hasPrefix(".replacement-") })
        if let name = kept.first(where: { $0.hasPrefix(".replaced-") }) {
            #expect(try fixture.text(of: fixture.parent.appendingPathComponent(name)) == "old")
        } else {
            Issue.record("Expected the old plugin backup")
        }
    }
}
