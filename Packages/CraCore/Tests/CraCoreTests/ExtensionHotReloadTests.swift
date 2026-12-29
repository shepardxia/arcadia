import Foundation
import Testing
@testable import CraCore

@Suite("ExtensionHotReload")
struct ExtensionHotReloadTests {
    @Test("Config defaults empty, records copies disabled, and prunes cleanly")
    func configLifecycle() throws {
        var config = ExtensionHotReloadConfig()
        #expect(config.isEmpty)
        #expect(!config.hasEnabledTargets)

        let recorded1 = config.recordUnpackedCopy(id: "ext-a", folderName: "my-ext", sourcePath: "/dev/my-ext")
        #expect(recorded1)
        let recorded2 = config.recordUnpackedCopy(id: "ext-a", folderName: "my-ext", sourcePath: "/dev/my-ext")
        #expect(!recorded2)
        #expect(!config.isEnabled(id: "ext-a"))
        #expect(!config.hasEnabledTargets)
        #expect(config.entry(for: "ext-a")?.kind.sourcePath == "/dev/my-ext")
        #expect(config.entry(for: "ext-a")?.kind.folderName == "my-ext")
        #expect(config.entry(for: "ext-a")?.kind.isCommandLineCopy == true)

        let copyKind = ExtensionHotReloadConfig.Kind.unpackedCopy(sourcePath: "/dev/my-ext", folderName: "my-ext")
        let enabledA = config.setEnabled(true, id: "ext-a", kind: copyKind)
        #expect(enabledA)
        #expect(config.hasEnabledTargets)

        let chromeKind = ExtensionHotReloadConfig.Kind.chromeUnpacked(sourcePath: "/dev/unpacked")
        let enabledB = config.setEnabled(true, id: "ext-b", kind: chromeKind)
        #expect(enabledB)
        #expect(config.entry(for: "ext-b")?.kind.isCommandLineCopy == false)
        #expect(config.entry(for: "ext-b")?.kind.folderName == nil)

        // Round-trip Codable
        let encoded = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(ExtensionHotReloadConfig.self, from: encoded)
        #expect(decoded == config)

        // Disabling chromeUnpacked removes entry; disabling unpackedCopy keeps sourcePath
        let disabledB = config.setEnabled(false, id: "ext-b", kind: chromeKind)
        #expect(disabledB)
        #expect(config.entry(for: "ext-b") == nil)
        let disabledBAgain = config.setEnabled(false, id: "ext-b", kind: chromeKind)
        #expect(!disabledBAgain)

        let disabledA = config.setEnabled(false, id: "ext-a", kind: copyKind)
        #expect(disabledA)
        #expect(config.entry(for: "ext-a")?.kind.sourcePath == "/dev/my-ext")
        #expect(!config.hasEnabledTargets)

        // Prune and remove
        let enabledC = config.setEnabled(true, id: "ext-c", kind: chromeKind)
        #expect(enabledC)
        let pruned1 = config.prune(keeping: ["ext-a"])
        #expect(pruned1)
        #expect(config.entry(for: "ext-c") == nil)
        #expect(config.entry(for: "ext-a") != nil)
        let pruned2 = config.prune(keeping: ["ext-a"])
        #expect(!pruned2)
        let removedA = config.remove(id: "ext-a")
        #expect(removedA)
        #expect(config.isEmpty)
    }

    @Test("Ignore policy filters VCS, node_modules, editor temps, and external paths")
    func ignorePolicy() {
        #expect(HotReloadIgnorePolicy.shouldIgnore(relativePath: ".git/HEAD"))
        #expect(HotReloadIgnorePolicy.shouldIgnore(relativePath: "node_modules/pkg/index.js"))
        #expect(HotReloadIgnorePolicy.shouldIgnore(relativePath: ".DS_Store"))
        #expect(HotReloadIgnorePolicy.shouldIgnore(relativePath: "sub/Thumbs.db"))
        #expect(HotReloadIgnorePolicy.shouldIgnore(relativePath: "src/app.js.swp"))
        #expect(HotReloadIgnorePolicy.shouldIgnore(relativePath: "src/app.js.swo"))
        #expect(HotReloadIgnorePolicy.shouldIgnore(relativePath: "dist/bundle.tmp"))
        #expect(HotReloadIgnorePolicy.shouldIgnore(relativePath: "dist/bundle.part"))
        #expect(HotReloadIgnorePolicy.shouldIgnore(relativePath: "manifest.json~"))
        #expect(HotReloadIgnorePolicy.shouldIgnore(relativePath: "src/.#background.js"))
        #expect(HotReloadIgnorePolicy.shouldIgnore(relativePath: "../escape.js"))

        #expect(!HotReloadIgnorePolicy.shouldIgnore(relativePath: ""))
        #expect(!HotReloadIgnorePolicy.shouldIgnore(relativePath: "manifest.json"))
        #expect(!HotReloadIgnorePolicy.shouldIgnore(relativePath: "dist/background.js"))
        #expect(!HotReloadIgnorePolicy.shouldIgnore(relativePath: ".well-known/info.json"))

        #expect(HotReloadIgnorePolicy.shouldIgnore(absolutePath: "/tmp/ext/.git/index", root: "/tmp/ext"))
        #expect(HotReloadIgnorePolicy.shouldIgnore(absolutePath: "/tmp/ext2/manifest.json", root: "/tmp/ext"))
        #expect(!HotReloadIgnorePolicy.shouldIgnore(absolutePath: "/tmp/ext/dist/popup.js", root: "/tmp/ext/"))
        #expect(!HotReloadIgnorePolicy.shouldIgnore(absolutePath: "/tmp/ext", root: "/tmp/ext"))

        // Chromium's own folder, at the root only; a path FSEvents reports for a file that is already gone.
        #expect(HotReloadIgnorePolicy.shouldIgnore(relativePath: "_metadata/generated_indexed_rulesets/_ruleset1"))
        #expect(HotReloadIgnorePolicy.shouldIgnore(relativePath: "_metadata"))
        #expect(!HotReloadIgnorePolicy.shouldIgnore(relativePath: "src/_metadata/a.js"))
        #expect(!HotReloadIgnorePolicy.shouldIgnore(absolutePath: "/private/tmp/cra-gone/a.js", root: "/private/tmp/cra-gone"))
    }

    @Test("Manifest sanity check accepts valid MV2/MV3 and rejects malformed manifests")
    func manifestSanityCheck() throws {
        let mv3 = Data(#"{"manifest_version":3,"name":"Demo","version":"1.2.0"}"#.utf8)
        #expect(ManifestSanityCheck.validate(data: mv3) == .valid(name: "Demo", version: "1.2.0", manifestVersion: 3))

        let mv2 = Data(#"{"manifest_version":2,"name":"Legacy","version":"0.1"}"#.utf8)
        #expect(ManifestSanityCheck.validate(data: mv2) == .valid(name: "Legacy", version: "0.1", manifestVersion: 2))

        #expect(ManifestSanityCheck.validate(data: Data("{broken".utf8)) == .invalid(.invalidJSON))
        #expect(ManifestSanityCheck.validate(data: Data(#"{"manifest_version":4,"name":"A","version":"1"}"#.utf8)) == .invalid(.unsupportedManifestVersion))
        #expect(ManifestSanityCheck.validate(data: Data(#"{"manifest_version":3,"name":"  ","version":"1"}"#.utf8)) == .invalid(.missingName))
        #expect(ManifestSanityCheck.validate(data: Data(#"{"manifest_version":3,"name":"A","version":""}"#.utf8)) == .invalid(.missingVersion))

        for reason: ManifestSanityCheck.Reason in [.missingManifest, .invalidJSON, .unsupportedManifestVersion, .missingName, .missingVersion] {
            #expect(!reason.message.isEmpty)
        }

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("cra-manifest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        #expect(ManifestSanityCheck.validate(folder: tmp) == .invalid(.missingManifest))
        let gone = tmp.appendingPathComponent("moved-away", isDirectory: true)
        #expect(ManifestSanityCheck.validate(folder: gone) == .invalid(.missingFolder))
        #expect(ManifestSanityCheck.Reason.missingFolder.message == HotReloadSyncLimits.Failure.sourceMissing.message)
        try mv3.write(to: tmp.appendingPathComponent("manifest.json"))
        #expect(ManifestSanityCheck.validate(folder: tmp) == .valid(name: "Demo", version: "1.2.0", manifestVersion: 3))
    }

    @Test("Coalescer debounces bursts and schedules a single trailing retry for mid-reload edits")
    func coalescerStateMachine() {
        var c = HotReloadCoalescer()
        #expect(c.phase == .idle)
        let idleDebounce = c.debounceFired()
        #expect(idleDebounce == .none)
        let idleFinish = c.reloadFinished()
        #expect(idleFinish == .none)

        // Burst of saves during debounce -> stays debouncing
        let a1 = c.eventReceived()
        let a2 = c.eventReceived()
        #expect(a1 == .scheduleDebounce)
        #expect(a2 == .scheduleDebounce)
        let a3 = c.debounceFired()
        #expect(a3 == .startReload)
        #expect(c.phase == .reloading)

        // Edits arriving during in-flight reload coalesce into one trailing debounce
        let a4 = c.eventReceived()
        let a5 = c.eventReceived()
        #expect(a4 == .none)
        #expect(a5 == .none)
        #expect(c.phase == .reloadingWithPending)
        let a6 = c.debounceFired()
        #expect(a6 == .none)
        let a7 = c.reloadFinished()
        #expect(a7 == .scheduleDebounce)
        #expect(c.phase == .debouncing)

        // Trailing reload completes cleanly to idle
        let a8 = c.debounceFired()
        #expect(a8 == .startReload)
        let a9 = c.reloadFinished()
        #expect(a9 == .none)
        #expect(c.phase == .idle)

        // Reset clears pending state
        _ = c.eventReceived()
        c.reset()
        #expect(c.phase == .idle)
        #expect(HotReloadStatus.failed("boom").errorMessage == "boom")
        #expect(HotReloadStatus.watching.errorMessage == nil)
    }

    @Test("Sync limits reject escaping symlinks, file/byte caps, and recover interrupted swaps")
    func syncLimitsAndRecovery() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("cra-sync-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        #expect(HotReloadSyncLimits.isWithinRoot("/tmp/ext/a.js", rootPath: "/tmp/ext"))
        #expect(!HotReloadSyncLimits.isWithinRoot("/tmp/ext2/a.js", rootPath: "/tmp/ext"))

        // Missing source
        #expect(throws: HotReloadSyncLimits.Failure.sourceMissing) {
            try HotReloadSyncLimits.copyFiltered(from: root.appendingPathComponent("missing"), to: root.appendingPathComponent("dst"))
        }

        // Valid tree with ignored files & internal symlink
        let src = root.appendingPathComponent("src", isDirectory: true)
        try fm.createDirectory(at: src.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try fm.createDirectory(at: src.appendingPathComponent("node_modules/pkg"), withIntermediateDirectories: true)
        try fm.createDirectory(at: src.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try Data(#"{"manifest_version":3,"name":"OK","version":"1.0"}"#.utf8).write(to: src.appendingPathComponent("manifest.json"))
        try Data("console.log(1);".utf8).write(to: src.appendingPathComponent("sub/bg.js"))
        try Data("ignored".utf8).write(to: src.appendingPathComponent(".git/HEAD"))
        try Data("ignored".utf8).write(to: src.appendingPathComponent("node_modules/pkg/a.js"))
        try Data("ignored".utf8).write(to: src.appendingPathComponent("temp.swp"))
        try fm.createSymbolicLink(at: src.appendingPathComponent("bg-link.js"), withDestinationURL: src.appendingPathComponent("sub/bg.js"))

        let dst = root.appendingPathComponent("dst", isDirectory: true)
        try HotReloadSyncLimits.copyFiltered(from: src, to: dst)
        #expect(fm.fileExists(atPath: dst.appendingPathComponent("manifest.json").path))
        #expect(fm.fileExists(atPath: dst.appendingPathComponent("sub/bg.js").path))
        #expect(fm.fileExists(atPath: dst.appendingPathComponent("bg-link.js").path))
        #expect(!fm.fileExists(atPath: dst.appendingPathComponent(".git").path))
        #expect(fm.fileExists(atPath: dst.appendingPathComponent("node_modules/pkg/a.js").path), "an extension may load files from it")
        #expect(!fm.fileExists(atPath: dst.appendingPathComponent("temp.swp").path))

        // File count cap & byte cap
        #expect(throws: HotReloadSyncLimits.Failure.tooManyFiles(2)) {
            try HotReloadSyncLimits.copyFiltered(from: src, to: dst, maxFiles: 1)
        }
        #expect(!fm.fileExists(atPath: dst.path))
        #expect(throws: HotReloadSyncLimits.Failure.self) {
            try HotReloadSyncLimits.copyFiltered(from: src, to: dst, maxTotalBytes: 10)
        }

        // Escaping symlink rejected
        let outside = root.appendingPathComponent("secret.txt")
        try Data("secret".utf8).write(to: outside)
        try fm.createSymbolicLink(at: src.appendingPathComponent("escape.txt"), withDestinationURL: outside)
        #expect(throws: HotReloadSyncLimits.Failure.symlinkEscapesRoot("escape.txt")) {
            try HotReloadSyncLimits.copyFiltered(from: src, to: dst)
        }
        #expect(!fm.fileExists(atPath: dst.path))
        try fm.removeItem(at: src.appendingPathComponent("escape.txt"))

        // Internal directory symlink loop rejected (no infinite recursion)
        try fm.createSymbolicLink(atPath: src.appendingPathComponent("sub/loop").path, withDestinationPath: "..")
        #expect(throws: HotReloadSyncLimits.Failure.symlinkLoop("sub/loop")) {
            try HotReloadSyncLimits.copyFiltered(from: src, to: dst)
        }
        #expect(!fm.fileExists(atPath: dst.path))

        // Crash recovery restores missing active folder from .backup and cleans leftover staging dirs
        let extDir = root.appendingPathComponent("Extensions", isDirectory: true)
        let stageDir = root.appendingPathComponent("Staging", isDirectory: true)
        try fm.createDirectory(at: extDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: stageDir.appendingPathComponent("my-ext.backup"), withIntermediateDirectories: true)
        try Data("good".utf8).write(to: stageDir.appendingPathComponent("my-ext.backup/manifest.json"))
        try fm.createDirectory(at: stageDir.appendingPathComponent("my-ext.staging"), withIntermediateDirectories: true)
        try fm.createDirectory(at: stageDir.appendingPathComponent("other.failed"), withIntermediateDirectories: true)

        let restored = HotReloadSyncLimits.recoverStagingIfNeeded(extensionsDir: extDir, stagingDir: stageDir)
        #expect(restored == ["my-ext"])
        #expect(fm.fileExists(atPath: extDir.appendingPathComponent("my-ext/manifest.json").path))
        #expect((try? fm.contentsOfDirectory(atPath: stageDir.path))?.isEmpty == true)

        for failure: HotReloadSyncLimits.Failure in [.sourceMissing, .symlinkEscapesRoot("x"), .symlinkLoop("loop"), .tooManyFiles(1), .tooLarge(1)] {
            #expect(!failure.message.isEmpty)
        }
    }

    @Test("A copy is up to date until a file of its source is edited, added or deleted")
    func copyUpToDate() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("cra-uptodate-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let src = root.appendingPathComponent("src", isDirectory: true), copy = root.appendingPathComponent("copy", isDirectory: true)
        try fm.createDirectory(at: src.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try fm.createDirectory(at: src.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: src.appendingPathComponent("manifest.json"))
        try Data("1".utf8).write(to: src.appendingPathComponent("sub/bg.js"))
        try fm.createSymbolicLink(atPath: src.appendingPathComponent("link.js").path, withDestinationPath: "sub/bg.js")
        #expect(!HotReloadSyncLimits.isUpToDate(copy: copy, with: src), "no copy yet")
        // As Add Unpacked Extension… leaves it, and as a reload does.
        try fm.copyItem(at: src, to: copy)
        #expect(HotReloadSyncLimits.isUpToDate(copy: copy, with: src))
        try HotReloadSyncLimits.copyFiltered(from: src, to: copy)
        #expect(HotReloadSyncLimits.isUpToDate(copy: copy, with: src))

        // What a reload leaves out doesn't count, Chromium's own folder in the copy neither.
        try Data("ref".utf8).write(to: src.appendingPathComponent(".git/HEAD"))
        try fm.createDirectory(at: copy.appendingPathComponent("_metadata"), withIntermediateDirectories: true)
        try Data("rules".utf8).write(to: copy.appendingPathComponent("_metadata/r"))
        #expect(HotReloadSyncLimits.isUpToDate(copy: copy, with: src))

        // Same size, another date.
        try Data("2".utf8).write(to: src.appendingPathComponent("sub/bg.js"))
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: src.appendingPathComponent("sub/bg.js").path)
        #expect(!HotReloadSyncLimits.isUpToDate(copy: copy, with: src))
        try HotReloadSyncLimits.copyFiltered(from: src, to: copy)
        #expect(HotReloadSyncLimits.isUpToDate(copy: copy, with: src))
        try fm.removeItem(at: src.appendingPathComponent("link.js"))
        #expect(!HotReloadSyncLimits.isUpToDate(copy: copy, with: src))
        try fm.removeItem(at: src)
        #expect(!HotReloadSyncLimits.isUpToDate(copy: copy, with: src))
    }

    @Test("The real path follows symlinks in every part, as FSEvents reports files")
    func realPath() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("cra-real-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root.appendingPathComponent("real/ext"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("link").path, withDestinationPath: "real")
        #expect(HotReloadSyncLimits.realPath(root.appendingPathComponent("link/ext").path).hasSuffix("/real/ext"))
        #expect(HotReloadSyncLimits.realPath("/tmp").hasPrefix("/private/"))
        #expect(HotReloadSyncLimits.realPath("/no/such/folder") == "/no/such/folder")
    }
}
