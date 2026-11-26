import AppKit
import UniformTypeIdentifiers

@MainActor
enum EaselExportPanel {
    static func show(over window: NSWindow, document id: UUID?, theme: SpaceTheme) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.canCreateDirectories = true
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd HH.mm"
        let name = id.map { EaselFiles.current($0).title.replacingOccurrences(of: "/", with: "-") } ?? "Easels"
        panel.nameFieldStringValue = "\(name) \(stamp.string(from: Date())).zip"
        if id == nil { panel.message = "Save an archive of all your Easels as web pages you can open anywhere." }
        panel.prompt = "Export"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let destination = panel.url else { return }
            let source = EaselFiles.exportSource(id)
            let progress = NSAlert()
            progress.messageText = id == nil ? "Saving your Easels…" : "Saving your Easel…"
            progress.informativeText = "Gathering your Easels…"
            progress.addButton(withTitle: "Cancel")
            let indicator = NSProgressIndicator(frame: NSRect(x: 0, y: 0, width: 260, height: 16))
            indicator.style = .bar
            indicator.isIndeterminate = true
            indicator.startAnimation(nil)
            progress.accessoryView = indicator
            let task = Task.detached(priority: .userInitiated) {
                guard let resources = Bundle.main.url(forResource: "easel-export", withExtension: nil) else {
                    throw CocoaError(.fileNoSuchFile)
                }
                return try await EaselWebExport.archive(source: source, resources: resources, destination: destination, theme: theme) { text in
                    Task { @MainActor in progress.informativeText = text }
                }
            }
            progress.beginSheetModal(for: window) { result in
                if result == .alertFirstButtonReturn { task.cancel() }
            }
            Task { @MainActor in
                let result = await task.result
                if let parent = progress.window.sheetParent { parent.endSheet(progress.window, returnCode: .stop) }
                switch result {
                case .success(let report):
                    let done = NSAlert()
                    if report.skipped > 0 {
                        done.messageText = "\(report.saved) of \(report.saved + report.skipped) Easels saved"
                        done.informativeText = "Some Easels couldn’t be loaded. The export log in README.md lists which ones, and trying again later usually picks them up."
                    } else {
                        done.messageText = id == nil ? "Your Easels are saved" : "Your Easel is saved"
                        done.informativeText = id == nil
                            ? "Your archive is ready. Unzip it and open index.html to browse your Easels and learn how to put them online."
                            : "Your archive is ready. Unzip it and open index.html to view your Easel, or read the README to put it online."
                        if report.missingImages { done.informativeText += " See README.md for images that could not be saved." }
                    }
                    done.addButton(withTitle: "Show in Finder")
                    done.addButton(withTitle: "Done")
                    done.beginSheetModal(for: window) {
                        if $0 == .alertFirstButtonReturn { NSWorkspace.shared.activateFileViewerSelecting([destination]) }
                    }
                case .failure(is CancellationError): break
                case .failure(let error):
                    CraLog.note("Easel export failed: \(error.localizedDescription)")
                    let failed = NSAlert()
                    failed.messageText = "Something went wrong"
                    failed.informativeText = "We couldn’t finish saving your Easels. Please try again."
                    await failed.beginSheetModal(for: window)
                }
            }
        }
    }
}
