import AppKit
import Observation
import SwiftUI

// Arc setup places import before the Space editor, Favorites, ad blocking, Max and the default
// browser choice. The standalone importer starts at source and ends after the import result.
enum ImportStep: Int, Comparable {
    case cover
    case source, safariExport, passwordsFile, unlock, spaces, extensions, progress, credentialsResult
    case personalization, pinnedTabs, privacy, max, defaultBrowser, outro
    static func < (a: ImportStep, b: ImportStep) -> Bool { a.rawValue < b.rawValue }
}

/// One tile on the progress step (Dia's CategoryItemView).
struct ImportCategory: Identifiable {
    enum State { case waiting, working, done, failed }
    let id: String
    let title: String
    let symbol: String
    var detail: String
    var state: State = .waiting
    /// The tile's count of what came over; its skipped items open from the tile.
    var report: ImportReport?
}

extension ImportPlan {
    var isEmpty: Bool { spaces.isEmpty && favorites.isEmpty && archive.isEmpty }
}

/// What the app does once the flow ends: focus the first imported space and,
/// when extensions or passwords and cookies came in, relaunch so Chromium
/// loads them.
struct ImportOutcome {
    var focusSpaceID: UUID?
    var extensionsImported = 0
    var credentialsStaged = false
    var skipped = false
    var needsRelaunch: Bool { extensionsImported > 0 || credentialsStaged }
}

/// A site offered on the pinned tabs step (Dia's PinnedTabButton).
struct PinCandidate: Identifiable, Hashable {
    var id: String { host }
    let host: String
    let name: String
    let url: String
}

@MainActor
@Observable
final class ImportFlowModel {
    /// Browsers with something to bring over; only these can be picked.
    let sources = ImportSource.allCases.filter(\.isAvailable)

    var step: ImportStep

    /// Direction of the last step change, for the slide transition.
    var forward = true

    private(set) var source: ImportSource?

    private(set) var plan: ImportPlan?

    private(set) var loadError: String?

    /// Reads the picked browser's plan; a later pick drops an earlier one's.
    private let planLoader = ImportPlanLoader()

    /// macOS won't let Cra read the picked browser's folder until Cra has Full Disk Access.
    private(set) var needsFullDiskAccess = false

    var selectedSpaces: Set<Int> = []

    var includeFavorites = true

    var includeArchive = true

    var includeSettings = true

    /// The space the preview shows: the last one hovered or toggled.
    var previewSpace: Int? {
        didSet { if previewSpace != oldValue { openPreviewFolders = [] } }
    }

    /// The folders open in the preview (ImportPreviewRow.id). Another space starts with its own closed.
    private(set) var openPreviewFolders: Set<[Int]> = []

    private(set) var extensions: [ImportableExtension] = []

    var selectedExtensions: Set<String> = []

    private(set) var categories: [ImportCategory] = []

    private(set) var failures: [String] = []

    private(set) var finished = false

    private(set) var importedExtensionCount = 0

    private var importedSpaceID: UUID?
    /// The Cra profiles the import put the source's profiles on (Arc, GitHub #131).
    private var retryingCredentials = false
    private var importedProfiles = ImportProfileMap()

    var setAsDefault = true

    var launchAtLogin = LoginItemChoice()

    private(set) var applyingSystemOptions = false
    private(set) var applyingMax = false
    private(set) var maxError: String?

    let system = SystemIntegration.shared

    // Unlock step (Dia's ImportProfilePickerView): profiles whose passwords and cookies come over.
    private(set) var credentialProfiles: [ChromiumProfile] = []

    var selectedProfiles: Set<String> = []
    private var unlockID: UUID?
    var unlocking: Bool { unlockID != nil }


    /// Read and decrypted, staged for the next launch once the import runs.
    private(set) var credentials = ImportedCredentials()

    private(set) var credentialError: String?

    /// Dia's sidebar could not be unlocked or read; the unlock step says so and offers a retry.
    private(set) var unlockError: String?

    private(set) var credentialsAttempted = false

    private(set) var credentialsStaged = false

    // Safari export / Firefox passwords file.
    private(set) var exportFileName: String?

    private(set) var exportError: String?
    private var exportReadID: UUID?
    var readingExport: Bool { exportReadID != nil }


    private var exportTopSites: [TopSite] = []

    // Pinned tabs step.
    private(set) var pinCandidates: [PinCandidate] = []

    private(set) var pinIcons: [String: NSImage] = [:]
    private(set) var selectedPins: [String] = []


    private var pinsLoaded = false
    private var pinsEdited = false

    // Personalization step.
    private(set) var chosenTheme: SpaceTheme?
    private let initialSpaceID: UUID
    private(set) var previousImportStep: ImportStep = .source
    private var pendingAppearance: WebsiteAppearance?
    var websiteAppearance: WebsiteAppearance {
        get { pendingAppearance ?? store.settings.websiteAppearance }
        set { pendingAppearance = newValue }
    }
    private var setupSpace: Space? { store.space(importedSpaceID ?? initialSpaceID) }

    private var faviconCache: [String: NSImage] = [:]

    private let store: SidebarStore

    private let favicons: FaviconCache

    /// First launch: the flow is the onboarding, so it cannot be closed, only skipped or finished.
    let firstRun: Bool

    /// The first launch's intro over the cover (#1877), while it plays.
    private(set) var intro: FirstLaunchIntroPlayer?

    let onClose: () -> Void

    private let onFinish: (ImportOutcome) -> Void

    init(store: SidebarStore, favicons: FaviconCache, firstRun: Bool, onClose: @escaping () -> Void,
         onFinish: @escaping (ImportOutcome) -> Void) {
        self.store = store
        self.initialSpaceID = store.focusedSpace.id
        self.favicons = favicons
        self.firstRun = firstRun
        self.onClose = onClose
        self.onFinish = onFinish
        step = firstRun ? .cover : .source
        setAsDefault = !system.isDefaultBrowser
        if firstRun { startIntro() }
    }

    /// Once per Mac, before the cover; never with Reduce Motion on.
    private func startIntro() {
        let start = FirstLaunchIntro.start(firstRun: firstRun, played: store.settings.introPlayed,
                                           reduceMotion: ReduceMotion.isOn)
        switch start {
        case .plays: CraLog.note("first launch intro: plays")
        case .notFirstLaunch: return
        case .alreadyPlayed: CraLog.note("first launch intro: not shown, played before")
        case .reduceMotion: CraLog.note("first launch intro: not shown, Reduce motion is on")
        }
        guard start == .plays else { return }
        store.settings.introPlayed = true
        intro = FirstLaunchIntroPlayer { [weak self] _ in self?.intro = nil }
    }

    func continueFromDefaultBrowser() {
        guard !applyingSystemOptions else { return }
        guard setAsDefault, !system.isDefaultBrowser else { go(.outro); return }
        applyingSystemOptions = true
        Task { @MainActor in
            await system.makeDefaultBrowser()
            applyingSystemOptions = false
            go(.outro)
        }
    }

    var memberCardVariation: UInt { store.settings.memberCardVariation }
    func randomizeMemberCard() { store.settings.memberCardVariation &+= 1 }

    var setupTheme: SpaceTheme { chosenTheme ?? setupSpace?.theme ?? SpaceThemeVariants.defaultSpace }

    var blockAds: Bool {
        get { store.settings.blockAdsAndTrackers }
        set {
            if newValue != blockAds { store.settings.blockAdsAndTrackers = newValue }
        }
    }

    func continueFromMax(enabling: Bool) {
        guard step == .max, !applyingMax else { return }
        guard enabling else {
            go(Self.offersDefaultBrowserStep ? .defaultBrowser : .outro)
            return
        }
        applyingMax = true
        maxError = nil
        Task {
            let profile = setupSpace?.profileID
            await store.setMaxFeatures(true, profile: profile)
            applyingMax = false
            maxError = ChatGPTCommandSearch.shared.errors[DownloadLocation.key(profileID: profile)]
            if maxError == nil { go(Self.offersDefaultBrowserStep ? .defaultBrowser : .outro) }
        }
    }

    // MARK: Source

    func startSetupImport(from choice: ImportSource?) {
        guard let choice else {
            retryingCredentials = false
            clearExport()
            source = nil
            plan = nil
            loadError = nil
            needsFullDiskAccess = false
            skipImport()
            return
        }
        guard sources.contains(choice) else { return }
        if source == choice && needsFullDiskAccess {
            openFullDiskAccessSettings()
            return
        }
        if source != choice || loadError != nil { load(choice) }
        continueFromSource()
    }

    /// The profiles an extension will load in, by name, while the picked spaces bring Arc profiles
    /// along; nil when it loads in every profile (GitHub #131).
    func extensionProfileLabels() -> [String: [String]] {
        guard let plan else { return [:] }
        var map = ImportProfileMap()
        var names = ["Default": store.profileName(nil)]
        for profile in store.profiles { names[profile.directoryName] = profile.name }
        var claimed = Set<String>()
        for (index, space) in plan.spaces.enumerated() where selectedSpaces.contains(index) {
            guard let source = space.profile else { map.folders["Default"] = "Default"; continue }
            guard map.folders[source.folder] == nil else { continue }
            let existing = store.matchingImportedProfile(browser: plan.source, folder: source.folder, name: source.name, excluding: claimed)
            let destination = existing?.directoryName ?? "import:" + source.folder
            claimed.insert(destination)
            map.folders[source.folder] = destination
            names[destination] = existing?.name ?? source.name
        }
        let allFolders = Set(names.keys)
        var labels: [String: [String]] = [:]
        for ext in extensions {
            guard let targets = map.extensionProfiles(sources: ext.sourceProfiles, allFolders: allFolders) else { continue }
            var titles = targets.subtracting(["Default"]).compactMap { names[$0] }.sorted()
            if targets.contains("Default") { titles.insert(store.profileName(nil), at: 0) }
            labels[ext.id] = titles
        }
        return labels
    }

    /// Back to the step that produced the passwords, for "Try Again".
    func prepareArcAccountImport() {
        guard SafeStorage.usesKeychain, SafeStorage.key != nil else { return }
        load(.arc)
        for profile in store.profiles {
            if let folder = profile.importedFolders?[ImportSource.arc.name] {
                importedProfiles.folders[folder] = profile.directoryName
            }
        }
        retryCredentials()
    }

    func continueFromPinnedTabs(skipping: Bool = false) {
        pinsEdited = true
        if skipping { selectedPins.removeAll() }
        go(.privacy)
    }

    private func applySelectedPins() {
        let picked = selectedPins.compactMap { host in pinCandidates.first { $0.host == host } }
        if let space = setupSpace, !picked.isEmpty {
            var plan = ImportPlan(source: "Onboarding")
            plan.favorites = picked.map { ImportedItem(customTitle: $0.name, pageTitle: $0.name, url: $0.url) }
            store.apply(plan, includeArchive: false, includeSettings: false, favoritesIn: space)
            for p in picked {
                if let icon = pinIcons[p.host], let key = FaviconKey.key(for: p.url) { favicons.store(icon, forKey: key) }
            }
        }
    }

    func continueFromPersonalization(skipping: Bool = false) {
        if skipping {
            chosenTheme = nil
            pendingAppearance = nil
        }
        if let pendingAppearance { store.settings.websiteAppearance = pendingAppearance }
        if var space = setupSpace, let chosenTheme {
            space.theme = chosenTheme
            store.updateSpace(space, committingTheme: true)
        }
        go(offersPinnedTabs ? .pinnedTabs : .privacy)
    }

    private(set) var systemError: String?


    var addToDock = true
}

extension ImportFlowModel {
    /// What the browser step shows: every browser Cra imports from in ImportSourceList's order, the ones this Mac
    /// has something to bring over from first and the rest after them, dimmed (#1917).
    var listedSources: [ImportSource] {
        let byID = Dictionary(uniqueKeysWithValues: ImportSource.allCases.map { ($0.id, $0) })
        return ImportSourceList.ordered(ImportSource.allCases.map(\.id), importable: Set(sources.map(\.id))).compactMap { byID[$0] }
    }

    /// For scenarios (#1917): the browser step's cards in order, "*" after the ones that can be imported.
    var debugListedSources: String { listedSources.map { $0.id + (sources.contains($0) ? "*" : "") }.joined(separator: ",") }

    /// Nothing to offer once Cra already opens links.
    static var offersDefaultBrowserStep: Bool {
        let s = SystemIntegration.shared
        s.refreshDefaultBrowser()
        return !s.isDefaultBrowser
    }

    func finish() {
        if firstRun { applySelectedPins() }
        onFinish(ImportOutcome(focusSpaceID: importedSpaceID, extensionsImported: importedExtensionCount,
                               credentialsStaged: credentialsStaged))
    }

    func go(_ s: ImportStep) {
        if s != step {
            unlockID = nil
            exportReadID = nil
        }
        forward = s > step
        withAnimation(.easeInOut(duration: 0.28)) { step = s }
    }

    // MARK: Onboarding steps

    func continueFromCover() { go(.source) }

    /// Applies the ticked options in Dia's order (the default browser prompt first, then the login item), then moves on.
    /// Dia's "Add to Dock" row isn't here: it rewrote the Dock's preferences and restarted the Dock, which on macOS 26
    /// could leave the Mac with no Dock, wallpaper or ⌘Tab (#1962). Cra is in the Dock while it runs, and the Dock's
    /// own Options ▸ Keep in Dock keeps it there.
    func continueFromDefaultBrowser(applying: Bool = true) {
        guard !applyingSystemOptions else { return }
        Task { @MainActor in
            // After a refusal has been shown, Continue moves on instead of asking again.
            if applying && systemError == nil {
                applyingSystemOptions = true
                systemError = nil
                if setAsDefault && !system.isDefaultBrowser { await system.makeDefaultBrowser() }
                if let on = launchAtLogin.change(current: system.launchesAtLogin), let err = system.setLaunchAtLogin(on) { systemError = err }
                applyingSystemOptions = false
                // A refusal is worth reading before the step goes away.
                if systemError != nil { return }
            }
            go(.privacy)
        }
    }

    var blocksAdsStandard: Bool {
        get { store.settings.adBlockingChoice == .standard }
        set { store.settings.adBlockingChoice = newValue ? .standard : nil }
    }

    var blocksAdsStrict: Bool {
        get { store.settings.adBlockingChoice == .strict }
        set { store.settings.adBlockingChoice = newValue ? .strict : nil }
    }

    /// Dia's disclosure step, its other checkbox ("Help improve Dia by sharing content data"):
    /// usage stats and crash reports together, off until ticked (CraCore Sharing).
    var sharesToImproveCra: Bool {
        get { store.settings.sharesToImproveCra }
        set { store.settings.setSharesToImproveCra(newValue) }
    }

    func continueFromPrivacy() {
        go(.max)
    }

    /// Skipping the import on first launch still shows the rest of the onboarding.
    func skipImport() {
        if firstRun { goToOnboardingTail() } else { onClose() }
    }

    private func goToOnboardingTail() {
        previousImportStep = step
        go(.personalization)
    }

    /// Ends the import part: the rest of the onboarding, or close.
    func afterImport() {
        if firstRun { goToOnboardingTail() } else { finish() }
    }

    func select(_ s: ImportSource) {
        // Only a browser with something to bring over; the others are listed dimmed (ImportSourceList).
        guard s != source, sources.contains(s) else { return }
        load(s)
    }

    /// Back from System Settings: read the browser again once Full Disk Access is on.
    func recheckFullDiskAccess() {
        guard needsFullDiskAccess, let source, !source.needsFullDiskAccess else { return }
        load(source)
    }

    static let fullDiskAccessSettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!

    func openFullDiskAccessSettings() { NSWorkspace.shared.open(Self.fullDiskAccessSettings) }

    private func load(_ s: ImportSource) {
        retryingCredentials = false
        unlockID = nil
        clearExport()
        source = s
        loadError = nil
        needsFullDiskAccess = s.needsFullDiskAccess
        credentialError = nil
        unlockError = nil
        if s.needsExportedFile || needsFullDiskAccess {
            planLoader.cancel()
        } else {
            planLoader.load({ try s.plan() }) { result in
                switch result {
                case .success(let p): self.setPlan(p)
                case .failure(let error): self.loadError = error.localizedDescription
                }
            }
        }
        credentialProfiles = s.credentialProfiles
        selectedProfiles = Set(credentialProfiles.map(\.id))
        extensions = s.extensions()
        selectedExtensions = Set(extensions.filter { $0.isEnabled && !ExtensionStore.isInstalled(id: $0.id) }.map(\.id))
    }

    private func setPlan(_ p: ImportPlan) {
        plan = p
        selectedSpaces = Set(p.spaces.indices)
        previewSpace = p.spaces.isEmpty ? nil : 0
        includeFavorites = !p.favorites.isEmpty
        includeArchive = !p.archive.isEmpty
        includeSettings = !p.settings.isEmpty
    }

    var canContinueFromSource: Bool { source != nil && (plan != nil || source?.needsExportedFile == true) }

    func continueFromSource() {
        guard canContinueFromSource, let source else { return }
        switch source.kind {
        case .safari, .bookmarksFile: go(.safariExport)
        case .firefox, .zen: go(.passwordsFile)
        case .arc, .dia, .yab, .ardia, .phi, .crest, .chromium: credentialProfiles.isEmpty ? goToSpaces() : go(.unlock)
        }
    }

    /// The space picker, or straight on when the browser had nothing for the sidebar.
    func goToSpaces() {
        if retryingCredentials {
            retryingCredentials = false
            guard credentialsAttempted else { afterImport(); return }
            let creds = credentials, profiles = importedProfiles
            categories.removeAll { $0.id != "passwords" && $0.id != "cookies" }
            for i in categories.indices { categories[i].state = .working }
            finished = false
            go(.progress)
            Task { @MainActor in
                if credentialError == nil {
                    credentialsStaged = await Task.detached(priority: .userInitiated) {
                        CredentialImport.stage(creds, profiles: profiles)
                    }.value
                    if !credentialsStaged { credentialError = "Cra could not save the imported passwords and cookies." }
                }
                for i in categories.indices { categories[i].state = credentialsSucceeded ? .done : .failed }
                finished = true
                go(.credentialsResult)
            }
            return
        }
        if plan?.isEmpty ?? true { continueFromSpaces() } else { go(.spaces) }
    }

    func toggleSpace(_ i: Int) {
        if selectedSpaces.contains(i) { selectedSpaces.remove(i) } else { selectedSpaces.insert(i) }
        previewSpace = i
    }

    func toggleExtension(_ id: String) {
        if selectedExtensions.contains(id) { selectedExtensions.remove(id) } else { selectedExtensions.insert(id) }
    }

    var hasAnythingSelected: Bool {
        !selectedSpaces.isEmpty || (includeFavorites && !(plan?.favorites.isEmpty ?? true)) || includeArchive || includeSettings
    }

    func continueFromSpaces() { if extensions.isEmpty { startImport(withExtensions: false) } else { go(.extensions) } }

    /// The profiles an extension will load in, by name, while the picked spaces bring Arc profiles
    /// along; nil when it loads in every profile (GitHub #131).
    func profileNames(of e: ImportableExtension) -> [String]? {
        guard let plan else { return nil }
        var map = ImportProfileMap()
        var names = ["Default": store.profileName(nil)]
        for sp in plan.selecting(spaces: selectedSpaces, favorites: false).spaces {
            if let p = sp.profile { map.folders[p.folder] = p.folder; names[p.folder] = p.name } else { map.folders["Default"] = "Default" }
        }
        // Cra profiles the import doesn't reuse keep counting as profiles the extension may miss.
        let others = store.profiles.filter { p in !names.values.contains(p.name) }.map(\.directoryName)
        guard let targets = map.extensionProfiles(sources: e.sourceProfiles, allFolders: Set(["Default"] + map.folders.values + others)) else { return nil }
        return targets.sorted { $0 == "Default" || ($1 != "Default" && (names[$0] ?? $0) < (names[$1] ?? $1)) }.map { names[$0] ?? $0 }
    }

    // MARK: Passwords and cookies

    func toggleProfile(_ id: String) {
        if selectedProfiles.contains(id) { selectedProfiles.remove(id) } else { selectedProfiles.insert(id) }
    }

    /// Dia 1.55 encrypts its sidebar with the same Keychain secret as passwords and cookies.
    var unlockReadsSidebar: Bool {
        !retryingCredentials && source?.kind == .dia && DiaImporter.hasEncryptedSidebar
    }

    /// Reads the Keychain secret (macOS asks for the login password) and
    /// decrypts the picked profiles' passwords and cookies, then moves on.
    func unlock() { unlock(profiles: credentialProfiles.filter { selectedProfiles.contains($0.id) }) }

    private func unlock(profiles: [ChromiumProfile]) {
        guard let source, let service = source.keychainService, let account = source.keychainAccount, !unlocking else { return }
        let readsSidebar = unlockReadsSidebar
        guard !profiles.isEmpty || readsSidebar else { goToSpaces(); return }
        let attempt = UUID()
        unlockID = attempt
        credentialError = nil
        unlockError = nil
        Task { @MainActor in
            let (result, sidebar) = await Task.detached(priority: .userInitiated) { () -> (Result<ImportedCredentials, Error>, Result<ImportPlan, Error>?) in
                guard let secret = ChromiumCrypto.keychainSecret(service: service, account: account) else {
                    CraLog.note("import: no Keychain secret for \(service)")
                    let denied = CredentialImportError.keychainDenied(source.name)
                    return (.failure(denied), readsSidebar ? .failure(denied) : nil)
                }
                CraLog.note("import: unlocked \(service)\(readsSidebar ? ", reading the sidebar" : "")")
                let credentials = profiles.isEmpty ? .success(ImportedCredentials()) : Result {
                    try ChromiumImporter.credentials(browser: source.name, profiles: profiles, secret: secret, cookies: true, passwords: true)
                }
                return (credentials, readsSidebar ? Result { try DiaImporter.plan(secret: secret) } : nil)
            }.value
            guard unlockID == attempt else { return }
            unlockID = nil
            switch sidebar {
            case .success(let plan)?: setPlan(plan)
            case .failure(let error)?:
                // Dia's older files no longer match its sidebar: stay here rather than import them.
                unlockError = error is CredentialImportError
                    ? L10n.tr("macOS didn't unlock Dia's data. Dia encrypts your spaces and tabs, so Cra needs your computer password to bring them over.")
                    : L10n.tr("Cra couldn't read your Dia spaces and tabs. This version of Dia may store them differently.")
                return
            case nil: break
            }
            guard !profiles.isEmpty else { goToSpaces(); return }
            credentialsAttempted = true
            switch result {
            case .success(let c): credentials = c
            case .failure(let e): credentials = ImportedCredentials(); credentialError = e.localizedDescription
            }
            goToSpaces()
        }
    }

    func skipCredentials() {
        credentials = ImportedCredentials()
        credentialsAttempted = false
        if unlockReadsSidebar { unlock(profiles: []) } else { goToSpaces() }
    }

    /// Safari's exported .zip or folder (bookmarks, history, passwords) or
    /// Firefox's (or Zen's) exported passwords CSV.
    func readExport(_ url: URL) {
        guard let source, !readingExport else { return }
        clearExport()
        let readID = UUID()
        exportReadID = readID
        let kind = source.kind
        Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) { () -> Result<SafariExport, Error> in
                Result {
                    if kind == .safari { return try SafariImporter.read(url) }
                    if kind == .bookmarksFile { return try BookmarksFileImporter.read(url) }
                    guard url.pathExtension.lowercased() == "csv", let text = try? String(contentsOf: url, encoding: .utf8) else {
                        throw SafariExportError.invalid
                    }
                    let logins = PasswordCSV.logins(in: text)
                    if logins.isEmpty { throw SafariExportError.invalid }
                    return SafariExport(plan: ImportPlan(source: source.name), logins: logins, topSites: [])
                }
            }.value
            guard exportReadID == readID else { return }
            exportReadID = nil
            switch result {
            case .success(let export):
                exportFileName = url.lastPathComponent
                if kind.takesExportedFile && !retryingCredentials { setPlan(export.plan) }
                if !retryingCredentials { exportTopSites = export.topSites }
                credentials = ImportedCredentials(logins: export.logins)
                credentialsAttempted = !export.logins.isEmpty
            case .failure(let e):
                exportFileName = nil
                exportError = e.localizedDescription
            }
        }
    }

    func clearExport() {
        exportReadID = nil
        if !retryingCredentials { exportTopSites = [] }
        exportFileName = nil
        exportError = nil
        credentials = ImportedCredentials()
        credentialsAttempted = false
        if source?.kind.takesExportedFile == true { plan = nil }
    }

    func continueFromExport() { goToSpaces() }

    func skipExport() {
        clearExport()
        if source?.kind.takesExportedFile == true && !retryingCredentials { afterImport() } else { goToSpaces() }
    }

    func retryCredentials() {
        guard let source else { return }
        credentialsStaged = false
        credentialError = nil
        retryingCredentials = true
        switch source.kind {
        case .safari, .bookmarksFile: go(.safariExport)
        case .firefox, .zen: go(.passwordsFile)
        default: go(.unlock)
        }
    }

    var credentialsSucceeded: Bool { credentialError == nil && credentialsStaged }

    func continueFromProgress() {
        if credentialsAttempted { go(.credentialsResult) } else { afterImport() }
    }

    // MARK: Preview data

    var previewTheme: SpaceTheme? {
        // Personalization previews the picked swatch, or the space's current theme.
        if step == .personalization { return chosenTheme ?? setupSpace?.theme }
        guard let plan, let i = previewSpace, i < plan.spaces.count else { return nil }
        return plan.spaces[i].theme
    }

    enum PreviewList: Int { case pinned, today }

    /// What opens in the preview: a folder with something in it. A split's panes share its row.
    static func previewChildren(_ item: ImportedItem) -> [ImportedItem]? {
        item.isFolder && item.split == nil && !item.children.isEmpty ? item.children : nil
    }

    func previewRows(_ items: [ImportedItem], _ list: PreviewList) -> [ImportPreviewRow<ImportedItem>] {
        ImportPreviewRows.rows(items, list: list.rawValue, open: openPreviewFolders, children: Self.previewChildren)
    }

    func previewFavorites(of space: ImportedSpace) -> [ImportedItem] {
        (space.favorites + (includeFavorites ? plan?.favorites ?? [] : [])).filter { !$0.isFolder }
    }

    func togglePreviewFolder(_ id: [Int]) {
        if openPreviewFolders.contains(id) { openPreviewFolders.remove(id) } else { openPreviewFolders.insert(id) }
    }

    func favicon(for item: ImportedItem) -> NSImage? {
        guard let url = item.url else { return nil }
        let key = item.faviconPath ?? url
        if let img = faviconCache[key] { return img }
        let img = item.faviconPath.flatMap { NSImage(contentsOfFile: $0) } ?? favicons.image(for: url)
        if let img { faviconCache[key] = img }
        return img
    }

    // MARK: Importing

    func startImport(withExtensions: Bool) {
        let plan = self.plan ?? ImportPlan(source: source?.name ?? "")
        let chosen = withExtensions ? extensions.filter { selectedExtensions.contains($0.id) } : []
        let selection = plan.selecting(spaces: selectedSpaces, favorites: includeFavorites)
        // A tile with only skips still shows, so a file that could not be read is seen.
        let expected = selection.report(includeArchive: includeArchive)
        var cats: [ImportCategory] = []
        if !selection.spaces.isEmpty {
            cats.append(ImportCategory(id: "spaces", title: L10n.tr("Spaces"), symbol: "square.stack.fill",
                                       detail: L10n.plural("%lld spaces", selection.spaces.count)))
        }
        if expected[.tabs].isShown {
            cats.append(ImportCategory(id: "tabs", title: L10n.tr("Tabs & Folders"), symbol: "pin.fill", detail: L10n.plural("%lld tabs", expected[.tabs].copied)))
        }
        if expected[.favorites].isShown {
            cats.append(ImportCategory(id: "favorites", title: L10n.tr("Favorites"), symbol: "star.fill", detail: L10n.plural("%lld favorites", expected[.favorites].copied)))
        }
        if expected[.archive].isShown {
            cats.append(ImportCategory(id: "archive", title: L10n.tr("Archive"), symbol: "archivebox.fill", detail: L10n.plural("%lld tabs", expected[.archive].copied)))
        }
        if !credentials.logins.isEmpty {
            cats.append(ImportCategory(id: "passwords", title: L10n.tr("Passwords"), symbol: "key.fill", detail: L10n.plural("%lld passwords", credentials.logins.count)))
        }
        if !credentials.cookies.isEmpty {
            cats.append(ImportCategory(id: "cookies", title: L10n.tr("Sign-ins"), symbol: "person.badge.key.fill", detail: L10n.plural("%lld cookies", credentials.cookies.count)))
        }
        if !chosen.isEmpty {
            cats.append(ImportCategory(id: "extensions", title: L10n.tr("Extensions"), symbol: "puzzlepiece.extension.fill", detail: L10n.plural("%lld extensions", chosen.count)))
        }
        if includeSettings && !plan.settings.isEmpty {
            cats.append(ImportCategory(id: "settings", title: L10n.tr("Settings"), symbol: "gearshape.fill", detail: L10n.tr("Auto-archive")))
        }
        categories = cats
        failures = []
        finished = false
        go(.progress)
        // From now on Cra may read this browser's folder for what follows from the import: its
        // native messaging manifests (1Password, Bitwarden…) link at once, and at every launch (#757).
        if let source { NativeMessagingHosts.recordImport(from: source, into: AppPaths.chromiumCache) }

        // A fresh install starts with one empty space; once real spaces arrive it only gets in the way.
        var replacing: [UUID] = []
        if firstRun, !selection.spaces.isEmpty, let initial = store.space(initialSpaceID),
           [initial.pinnedContainerID, initial.todayContainerID, initial.favoritesContainerID].allSatisfy({ store.children(of: $0).isEmpty }) {
            replacing = [initial.id]
        }
        let result = store.apply(selection, includeArchive: includeArchive, includeSettings: includeSettings,
                                 replacing: replacing)
        importedSpaceID = result.preferredSpaceID ?? result.spaceIDs.first
        importedProfiles = result.profiles
        // What was typed in the browser's profiles comes with their spaces, so ⌘T completes as it did there (#809).
        if let source, source.kind.keepsTypedHistory {
            store.importTypedHistory(userData: source.dataDir, sources: result.historySources, kind: source.kind)
        }
        favicons.reset()
        let creds = credentials, profiles = result.profiles
        Task { @MainActor in
            // Dia paces the tiles (ImportProgressController.progressUIIntervals) so
            // each category visibly lands; the sidebar work above is already done.
            for i in categories.indices {
                categories[i].state = .working
                switch categories[i].id {
                case "extensions":
                    await importExtensions(chosen, tile: i)
                case "passwords", "cookies":
                    // Both land in one staged file; the first tile writes it.
                    if !credentialsStaged && credentialError == nil {
                        let ok = await Task.detached(priority: .userInitiated) { CredentialImport.stage(creds, profiles: profiles) }.value
                        credentialsStaged = ok
                        if !ok { credentialError = L10n.tr("Cra could not save the imported passwords and cookies.") }
                    }
                    try? await Task.sleep(nanoseconds: 420_000_000)
                    categories[i].state = credentialsStaged ? .done : .failed
                default:
                    if categories[i].id == "spaces" { categories[i].detail = L10n.plural("%lld spaces", result.spaces) }
                    if let kind = ["tabs": ImportKind.tabs, "favorites": .favorites, "archive": .archive][categories[i].id] {
                        categories[i].detail = result.report[kind].summary
                        categories[i].report = result.report[kind]
                    }
                    try? await Task.sleep(nanoseconds: 420_000_000)
                    categories[i].state = .done
                }
            }
            // After the extensions are in: a reload drops pins of extensions Cra doesn't have.
            seedPinnedExtensions(profiles)
            finished = true
        }
    }

    /// Each profile the import used shows the toolbar pins its source profile had; Default first,
    /// so its list is in place before the file exists.
    private func seedPinnedExtensions(_ map: ImportProfileMap) {
        guard let source, map.bindsProfiles else { return }
        for (folder, target) in map.folders.sorted(by: { $0.value == "Default" && $1.value != "Default" }) {
            guard let ids = ExtensionImporter.pinnedIDs(inProfile: source.dataDir.appendingPathComponent(folder, isDirectory: true)) else { continue }
            ExtensionStore.shared.seedPinned(ids, inProfile: target)
        }
    }

    /// The Cra profiles an extension loads in: those the import put its source profiles on.
    private func targetProfiles(of ext: ImportableExtension) -> Set<String>? {
        importedProfiles.extensionProfiles(sources: ext.sourceProfiles, allFolders: Set(["Default"] + store.profiles.map(\.directoryName)))
    }

    private func importExtensions(_ chosen: [ImportableExtension], tile i: Int) async {
        guard let source else { return }
        let userData = source.dataDir, map = importedProfiles
        var failed: [String] = [], withoutData: [String] = []
        for ext in chosen {
            let profiles = targetProfiles(of: ext)
            let access = Set(ext.incognitoProfiles.intersection(ext.sourceProfiles).map { importedProfiles.craFolder(forSource: $0) })
            let newAccess = access.filter { profile in
                !ExtensionStore.shared.entries.contains { $0.extensionID == ext.id && $0.isInstalled(inProfile: profile) }
            }
            if let profiles { CraLog.note("import: extension \(ext.id) for \(profiles.sorted().joined(separator: ", "))") }
            let data = await Task.detached(priority: .userInitiated) {
                try? ExtensionStore.importExtension(ext, profiles: profiles, from: userData, map: map)
            }.value
            if data != nil {
                importedExtensionCount += 1
                ExtensionStore.shared.stageImportedIncognitoAccess(id: ext.id, profiles: newAccess)
            } else { failed.append(ext.name) }
            if data == .failed { withoutData.append(ext.name) }
        }
        if importedExtensionCount > 0 { store.settings.chromeEngine = true }
        categories[i].detail = L10n.plural("%lld extensions", importedExtensionCount)
        categories[i].state = failed.isEmpty ? .done : .failed
        if !failed.isEmpty { failures.append(L10n.tr("Extensions import failed for \(failed.joined(separator: ", "))")) }
        if !withoutData.isEmpty { failures.append(L10n.tr("Imported without settings and sign-ins: \(withoutData.joined(separator: ", "))")) }
    }

    /// Restarting is needed for extensions and for staged passwords and cookies.
    var needsRelaunch: Bool { importedExtensionCount > 0 || credentialsStaged }

    // MARK: Pinned tabs (Dia's PinnedTabsView)

    /// Shown unless the favorites grid already has a full row.
    var offersPinnedTabs: Bool { setupSpace.map { store.tabs(under: $0.favoritesContainerID).count < 4 } ?? false }

    static let presetPins: [PinCandidate] = [
        PinCandidate(host: "x.com", name: "X", url: "https://x.com/"),
        PinCandidate(host: "mail.google.com", name: "Gmail", url: "https://mail.google.com/"),
        PinCandidate(host: "calendar.google.com", name: "Google Calendar", url: "https://calendar.google.com/"),
        PinCandidate(host: "open.spotify.com", name: "Spotify", url: "https://open.spotify.com/"),
        PinCandidate(host: "youtube.com", name: "YouTube", url: "https://www.youtube.com/"),
        PinCandidate(host: "notion.so", name: "Notion", url: "https://www.notion.so/"),
        PinCandidate(host: "app.slack.com", name: "Slack", url: "https://app.slack.com/"),
        PinCandidate(host: "figma.com", name: "Figma", url: "https://www.figma.com/"),
        PinCandidate(host: "outlook.live.com", name: "Outlook", url: "https://outlook.live.com/"),
    ]

    /// Imported top sites take the first cells. The ordinary fresh install needs no network or history.
    func loadPinCandidates() {
        guard !pinsLoaded else { return }
        pinsLoaded = true
        let favorites = setupSpace.map { store.tabs(under: $0.favoritesContainerID) } ?? []
        let existing = Set(favorites.compactMap { $0.tab.flatMap { FaviconKey.key(for: $0.url) }.map(Boost.siteHost) })
        let presets = Self.presetPins.filter { !existing.contains($0.host) }
        pinCandidates = presets
        for pin in presets {
            if let url = Bundle.main.url(forResource: pin.host, withExtension: "png", subdirectory: "brand/setup-apps") {
                pinIcons[pin.host] = NSImage(contentsOf: url)
            }
        }
        let source = self.source?.kind == .safari || needsFullDiskAccess ? nil : self.source
        let fromExport = exportTopSites
        guard source != nil || !fromExport.isEmpty else { return }
        Task { @MainActor in
            let (sites, icons) = await Task.detached(priority: .userInitiated) { () -> ([TopSite], [String: NSImage]) in
                let sites = fromExport.isEmpty ? (source?.topSites(limit: 16) ?? []) : fromExport
                return (sites, source?.favicons(hosts: sites.map(\.host) + presets.map(\.host)) ?? [:])
            }.value
            pinIcons.merge(icons) { staged, _ in staged }
            guard !pinsEdited else { return }
            var seen = existing
            var out: [PinCandidate] = []
            for s in sites where out.count < 6 && seen.insert(Boost.siteHost(s.host)).inserted {
                let preset = presets.first { $0.host == Boost.siteHost(s.host) }
                out.append(preset ?? PinCandidate(host: s.host, name: Self.displayName(s), url: s.url))
            }
            let visited = out.prefix(4).map(\.host)
            for p in presets where seen.insert(p.host).inserted { out.append(p) }
            pinCandidates = out
            selectedPins = visited
        }
    }

    private static func displayName(_ s: TopSite) -> String {
        let title = s.title.split(whereSeparator: { "|–—-·:".contains($0) }).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        if !title.isEmpty && title.count <= 18 { return title }
        let base = s.host.split(separator: ".").dropLast().last.map(String.init) ?? s.host
        return base.prefix(1).uppercased() + base.dropFirst()
    }

    func togglePin(_ host: String) {
        pinsEdited = true
        if let index = selectedPins.firstIndex(of: host) { selectedPins.remove(at: index) }
        else { selectedPins.append(host) }
    }

    /// Adds the picked sites to the favorites grid and moves on.
    func continueFromPinnedTabs() {
        let picked = pinCandidates.filter { selectedPins.contains($0.host) }
        if !picked.isEmpty {
            var plan = ImportPlan(source: "Onboarding")
            plan.favorites = picked.map { ImportedItem(customTitle: $0.name, pageTitle: $0.name, url: $0.url) }
            store.apply(plan, includeArchive: false, includeSettings: false)
            for p in picked { if let icon = pinIcons[p.host], let key = FaviconKey.key(for: p.url) { favicons.store(icon, forKey: key) } }
        }
        go(.personalization)
    }

    func chooseTheme(_ theme: SpaceTheme) { chosenTheme = theme }

    var classicLayout: Bool {
        get { store.settings.showToolbar }
        set { store.settings.showToolbar = newValue }
    }

    func continueFromPersonalization() { go(.outro) }
}

/// Dia shows the import as its own 928×544 window with no title bar.
@MainActor
final class ImportWindowController: NSWindowController, NSWindowDelegate {
    static let size = NSSize(width: 928, height: 544)
    private let model: ImportFlowModel
    /// For scenarios (#1917): the browser step's cards in order, after going to that step as Get Started does.
    func debugShowSources() -> String {
        model.step = .source
        return model.debugListedSources
    }
    /// For scenarios: the space step's preview. "pick" reads Arc, "show" goes to the space step, "folder" clicks the first
    /// pinned folder's row, "bottom" scrolls to the end and "read" only reports: the rows, and how tall they are against
    /// the room the preview's scroll view has.
    func debugPreview(_ action: String) -> String {
        switch action {
        case "pick": model.step = .source; model.select(.arc)
        case "show": model.goToSpaces()
        case "folder": if let row = debugPreviewRows.first(where: { ImportFlowModel.previewChildren($0.item) != nil }) { model.togglePreviewFolder(row.id) }
        case "bottom": if let v = debugPreviewScroll, let d = v.documentView { d.scroll(NSPoint(x: 0, y: d.isFlipped ? d.frame.height : 0)) }
        default: break
        }
        guard let plan = model.plan, let i = model.previewSpace else { return "step=\(model.step) plan=none" }
        let scroll = debugPreviewScroll
        let tall = scroll?.documentView?.frame.height ?? 0, room = scroll?.contentView.bounds.height ?? 0
        return "step=\(model.step) favorites=\(model.previewFavorites(of: plan.spaces[i]).count) rows=\(debugPreviewRows.count)"
            + " tall=\(Int(tall)) room=\(Int(room)) at=\(Int(scroll?.contentView.bounds.minY ?? 0))"
    }

    private var debugPreviewRows: [ImportPreviewRow<ImportedItem>] {
        guard let plan = model.plan, let i = model.previewSpace else { return [] }
        return model.previewRows(plan.spaces[i].pinned, .pinned) + model.previewRows(plan.spaces[i].today, .today)
    }

    /// The preview's scroll view: the one in the art panel, right of the step's own list.
    private var debugPreviewScroll: NSScrollView? {
        func find(_ v: NSView) -> NSScrollView? {
            if let s = v as? NSScrollView, s.convert(s.bounds, to: nil).minX > ImportMetrics.artX { return s }
            for sub in v.subviews { if let s = find(sub) { return s } }
            return nil
        }
        return window?.contentView.flatMap(find)
    }
    /// For scenarios: the privacy step, and whether its rows' texts fit on their lines (PrivacyStep.debugRows).
    func debugShowPrivacy() -> String {
        model.step = .privacy
        return "step=\(model.step) \(PrivacyStep(model: model, c: ImportColors(dark: false)).debugRows)"
    }
    /// For scenarios: the privacy step with a click on one of its rows (PrivacyStep.debugTick).
    func debugTickPrivacy(_ row: String) -> String {
        model.step = .privacy
        return PrivacyStep(model: model, c: ImportColors(dark: false)).debugTick(row)
    }
    /// For scenarios (#1962): "show" goes to the default browser step, "continue" presses its Continue with nothing
    /// ticked that asks macOS (the default browser prompt, a login item change), the press that restarted the Dock, and
    /// "read" says which step is up.
    func debugDefaultBrowserStep(_ action: String) -> String {
        switch action {
        case "show": model.step = .defaultBrowser
        case "continue":
            model.setAsDefault = false
            model.launchAtLogin = LoginItemChoice()
            model.continueFromDefaultBrowser()
        default: break
        }
        return "step=\(model.step) applying=\(model.applyingSystemOptions) error=\(model.systemError ?? "none")"
    }
    private let onClosed: () -> Void

    init(store: SidebarStore, favicons: FaviconCache, firstRun: Bool,
         onFinish: @escaping (ImportOutcome) -> Void, onClosed: @escaping () -> Void) {
        self.onClosed = onClosed
        let windowSize = firstRun ? NSSize(width: 928, height: 580) : Self.size
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: windowSize),
                              styleMask: firstRun ? [.titled, .fullSizeContentView] : [.titled, .closable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = firstRun ? "Welcome to Arc" : L10n.tr("Import")
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { window.standardWindowButton(b)?.isHidden = true }
        var closeWindow: () -> Void = {}
        model = ImportFlowModel(store: store, favicons: favicons, firstRun: firstRun,
                                onClose: { closeWindow() },
                                onFinish: { outcome in closeWindow(); onFinish(outcome) })
        if !firstRun, ProcessInfo.processInfo.arguments.contains("--import-arc-accounts") {
            model.prepareArcAccountImport()
        }
        super.init(window: window)
        closeWindow = { [weak window] in window?.close() }
        window.delegate = self
        let host = NSHostingView(rootView: ImportFlowView(model: model))
        host.sizingOptions = []
        window.contentView = host
        // A titled window adds the title bar to the content rect; Dia's is 544 pt overall.
        window.setFrame(NSRect(origin: .zero, size: windowSize), display: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    var intro: FirstLaunchIntroPlayer? { model.intro }

    func show(over parent: NSWindow?) {
        guard let window else { return }
        if let p = parent {
            let f = p.frame
            window.setFrameOrigin(NSPoint(x: f.midX - window.frame.width / 2, y: f.midY - window.frame.height / 2))
        } else {
            window.centerOnTestScreen()
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        // The intro's clock starts once its window is up, so a slow first launch doesn't eat its start.
        model.intro?.begin()
    }

    func windowWillClose(_ notification: Notification) { onClosed() }
}
