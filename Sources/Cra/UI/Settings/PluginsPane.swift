import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PluginsPane: View {
    @State private var registry = LiveFolderPluginStore.shared
    @State private var error: String?
    @State private var preparing = false

    var body: some View {
        SettingsCardPane {
            SettingsHeader("Live folder plugins")
            SettingsCard {
                if registry.packages.isEmpty {
                    SettingsCardRow {
                        Text(L10n.tr("No plugins installed.")).font(.system(size: 13)).foregroundStyle(.secondary)
                    } trailing: { EmptyView() }
                }
                ForEach(Array(registry.packages.sorted { $0.manifest.name < $1.manifest.name }.enumerated()), id: \.element.manifest.id) { index, package in
                    if index > 0 { SettingsCardDivider() }
                    SettingsCardRow {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(L10n.lookup(package.manifest.name)) \(package.manifest.version)").font(.system(size: 13))
                            Text(registry.isBundled(package) ? L10n.tr("Built-in") : L10n.tr("Installed plugin"))
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    } trailing: {
                        HStack(spacing: 12) {
                            if !registry.isBundled(package) { Button(L10n.tr("Remove…")) { remove(package) } }
                            Toggle(L10n.tr("Enable \(L10n.lookup(package.manifest.name))"), isOn: Binding(
                                get: { registry.isEnabled(package.manifest.id) },
                                set: { enabled in Task { await registry.setEnabled(enabled, id: package.manifest.id) } }
                            )).labelsHidden().settingsSwitch()
                        }
                    }
                }
            }
            HStack {
                Button(L10n.tr("Add Plugin…")) { add() }
                Spacer()
                if registry.reloading { ProgressView().controlSize(.small) }
                Button(L10n.tr("Reload Plugins")) {
                    Task {
                        await registry.reload()
                        await LiveFolderManager.shared.migrateFolders()
                        LiveFolderManager.shared.refreshStale()
                    }
                }
            }.padding(.top, 7.5)
            SettingsFootnote("Create folders from the sidebar’s Live Folders menu. Disabling or removing a plugin keeps its existing folders and tabs.")
            if let error { SettingsFootnote(error: error) }
            ForEach(Array(registry.failures.enumerated()), id: \.offset) { _, message in
                SettingsFootnote(error: message)
            }
        }
        .disabled(registry.reloading || preparing)
    }

    private func add() {
        guard let window = AppDialog.parentWindow else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.zip]
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.tr("Choose Plugin")
        panel.message = L10n.tr("Choose a ZIP archive containing a live folder plugin.")
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            // Stays set until the install or update ends, so no second add starts meanwhile.
            error = nil
            preparing = true
            Task {
                do {
                    let archive = try await Task.detached { try LiveFolderPluginArchive(url: url) }.value
                    let package = archive.package
                    let confirmation = try registry.plan(for: package)
                    switch confirmation.decision {
                    case .install:
                        confirmInstall(archive, over: window)
                    case .update(let update):
                        confirmUpdate(archive, confirmation: confirmation, addedOrigins: update.addedOrigins, over: window)
                    default:
                        let installedVersion = confirmation.installed?.manifest.version ?? ""
                        error = confirmation.decision.refusal(
                            name: package.manifest.name,
                            version: package.manifest.version,
                            installedVersion: installedVersion
                        )?.message
                        preparing = false
                    }
                } catch {
                    self.error = error.localizedDescription
                    preparing = false
                }
            }
        }
    }

    private func confirmInstall(_ archive: LiveFolderPluginArchive, over window: NSWindow) {
        let package = archive.package
        var permissions = package.manifest.sessionOrigins.map { "• " + $0 }
        if package.manifest.sessionSetting != nil { permissions.append(L10n.tr("• The address you enter when you add its folder")) }
        // A plugin reads these sites signed in as you, and can pass what it read from one to
        // another in an address: say so, since that is what the user is trusting it with.
        let message = permissions.isEmpty
            ? L10n.tr("This plugin doesn’t use your browser session. It can’t read files or reach the network.")
            : L10n.tr("This plugin can load pages from these sites signed in as you, with the profile of the Space its folder is in, and can send what it reads to any of them:\n\n\(permissions.joined(separator: "\n"))\n\nOnly add plugins from people you trust.")
        AppDialog(title: L10n.tr("Add “\(package.manifest.name)”?"), message: message,
            actions: [DialogAction(L10n.tr("Add Plugin")), .cancel]).present(over: window) { result in
            guard result == .alertFirstButtonReturn else { preparing = false; return }
            Task {
                defer { preparing = false }
                do { try await registry.install(archive.package.directory); error = nil }
                catch { self.error = error.localizedDescription }
            }
        }
    }

    /// Asks before replacing the installed plugin; only the sites the new version adds are listed, since the user has already accepted the others.
    /// The store updates only while `confirmation`, the packages and decision the dialog shows, still holds.
    private func confirmUpdate(
        _ archive: LiveFolderPluginArchive,
        confirmation: LiveFolderPluginInstallConfirmation,
        addedOrigins: [String],
        over window: NSWindow
    ) {
        let package = archive.package
        let message = addedOrigins.isEmpty
            ? L10n.tr("Its folders and settings stay.")
            : L10n.tr("This version can also load pages from these sites signed in as you, with the profile of the Space its folders are in, and can send what it reads to any of them:\n\n\(addedOrigins.map { "• " + $0 }.joined(separator: "\n"))\n\nIts folders and settings stay. Only update plugins from people you trust.")
        AppDialog(title: L10n.tr("Update “\(package.manifest.name)” to \(package.manifest.version)?"), message: message,
            actions: [DialogAction(L10n.tr("Update Plugin")), .cancel]).present(over: window) { result in
            guard result == .alertFirstButtonReturn else { preparing = false; return }
            Task {
                defer { preparing = false }
                do { try await registry.update(archive.package.directory, confirmed: confirmation); error = nil }
                catch { self.error = error.localizedDescription }
            }
        }
    }

    private func remove(_ package: LiveFolderPluginPackage) {
        guard let window = AppDialog.parentWindow else { return }
        AppDialog(title: L10n.tr("Remove “\(package.manifest.name)”?"),
            message: L10n.tr("The plugin will move to the Trash. Its existing folders and tabs will stay in the sidebar."),
            actions: [DialogAction(L10n.tr("Remove Plugin"), role: .destructive), .cancel]).present(over: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            Task {
                do { try await registry.remove(package); error = nil }
                catch { self.error = error.localizedDescription }
            }
        }
    }
}
